import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../../core/money.dart';
import '../../core/daily_pay_engine.dart';
import '../../core/leave_rules.dart';
import '../daily_pay.dart';
import 'cloud_api.dart';
import 'cloud_store.dart';
import 'push_service.dart' show firebaseOptionsFromEnvironment;
import 'token_store.dart';

typedef _Json = Map<String, dynamic>;
typedef _Ref = DocumentReference<_Json>;

/// Keeps SQLite as the only durable offline queue. Firestore reads must come
/// from the server, particularly for membership checks and cursor advancement.
class FirestoreApi extends CloudApi {
  FirestoreApi(
    this.store, {
    FirebaseFirestore? database,
    String? uid,
    String? email,
  }) : _database = database,
       _testUid = uid,
       _testEmail = email,
       super(baseUrl: 'https://unused.invalid', tokens: MemoryTokenStore());

  @override
  bool get supportsLeave => true;

  final CloudStore store;
  final FirebaseFirestore? _database;
  final String? _testUid;
  final String? _testEmail;
  static const _server = GetOptions(source: Source.server);
  static FirebaseFirestore? _shared;
  static FirebaseFirestore _open() {
    final db = FirebaseFirestore.instance;
    db.settings = const Settings(persistenceEnabled: false);
    return db;
  }

  static FirebaseFirestore get sharedDatabase => _shared ??= _open();
  FirebaseFirestore get db => _database ?? sharedDatabase;
  String get uid =>
      _testUid ??
      FirebaseAuth.instance.currentUser?.uid ??
      (throw CloudApiException('Sign in again with Google.', status: 403));
  String get email =>
      _testEmail ?? FirebaseAuth.instance.currentUser?.email ?? '';
  _Ref get account => db.collection('accounts').doc(uid);
  _Ref studio(String id) => db.collection('studios').doc(id);
  _Ref marker(_Ref s) => s.collection('meta').doc('changes');
  FieldValue get now => FieldValue.serverTimestamp();
  _Json get stamp => {'updated': now};

  Future<T> _run<T>(Future<T> Function() action) async {
    try {
      return await action().timeout(const Duration(seconds: 40));
    } on TimeoutException {
      throw CloudApiException('Connection timed out. Retry when online.');
    } on FirebaseException catch (e) {
      if ([
        'unavailable',
        'deadline-exceeded',
        'network-request-failed',
      ].contains(e.code)) {
        throw CloudApiException('Connect to the internet and try again.');
      }
      if (e.code == 'permission-denied') {
        throw CloudApiException(
          'Access denied. Check your Google account or ask for a new invite.',
          status: 403,
        );
      }
      if (e.code == 'resource-exhausted') {
        throw CloudApiException(
          'Sync quota reached. Local changes will retry later.',
          status: 429,
        );
      }
      throw CloudApiException(
        'Firebase sync failed (${e.code}). Retry or sign in again.',
        status: 503,
      );
    }
  }

  @override
  Future<bool> hasSession() async {
    if (_testUid != null) return true;
    final options = firebaseOptionsFromEnvironment();
    if (options == null) return false;
    if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: options);
    return FirebaseAuth.instance.currentUser != null;
  }

  @override
  Future<void> logout() async {
    if (_testUid == null && Firebase.apps.isNotEmpty)
      await FirebaseAuth.instance.signOut();
  }

  Future<void> checkNewOwner() async {
    final bound = await store.binding();
    if (bound != null && bound != '$uid|$uid|') throw _wrongAccount();
  }

  CloudApiException _wrongAccount() => CloudApiException(
    'This phone already has a studio. Use its original Google account. To join a team, use a fresh installation without existing records.',
    status: 409,
  );

  Future<void> bindLocal(
    _Json user, {
    required bool fresh,
    required bool opening,
  }) async {
    final key = "$uid|${user['studioId']}|${user['employeeId'] ?? ''}";
    final bound = await store.binding();
    if ((bound != null && key != bound) ||
        (opening && !fresh && bound == null)) {
      throw _wrongAccount();
    }
    await store.bind(key);
  }

  Future<CloudAccount> _local() async {
    final a = await store.account();
    if (a == null ||
        await store.binding() != '$uid|${a.studioId}|${a.employeeId}') {
      throw _wrongAccount();
    }
    return a;
  }

  Future<_Json> _identity() async {
    final link = (await account.get(_server)).data();
    if (link == null) throw CloudApiException('No studio linked.', status: 404);
    final s = studio(link['studioId'] as String);
    final profile = (await s.get(_server)).data()!;
    final e = link['employeeId'] as String;
    final employee = e.isEmpty
        ? null
        : (await s.collection('employees').doc(e).get(_server)).data();
    return {
      ...link,
      'studioName': profile['name'],
      'name': employee?['name'] ?? profile['ownerName'] ?? '',
    };
  }

  @override
  Future<_Json> googleSignIn(String idToken) => _run(_identity);
  @override
  Future<_Json> whoIs(String idToken) => googleSignIn(idToken);

  @override
  Future<_Json> googleRegister({
    required String idToken,
    required String studioName,
    String? ownerName,
    Map<String, Object?>? profile,
  }) => _run(() async {
    await checkNewOwner();
    final s = studio(uid);
    final link = {'studioId': uid, 'role': 'OWNER', 'employeeId': ''};
    await db.runTransaction((tx) async {
      if ((await tx.get(account)).exists) throw _wrongAccount();
      tx.set(account, link);
      tx.set(s, {
        'name': studioName,
        'ownerName': ownerName ?? '',
        'profile': profile ?? {},
        ...stamp,
      });
      tx.set(marker(s), stamp);
    });
    return {...link, 'studioName': studioName, 'name': ownerName ?? ''};
  });

  static String _digest(String code) =>
      sha256.convert(utf8.encode(code)).toString();
  static String newCode() {
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final random = Random.secure();
    return List.generate(
      4,
      (_) => List.generate(
        4,
        (_) => alphabet[random.nextInt(alphabet.length)],
      ).join(),
    ).join('-');
  }

  @override
  Future<_Json> join({required String idToken, required String code}) =>
      _run(() async {
        final clean = code.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
        final hash = _digest(clean);
        final invite = db.collection('invites').doc(hash);
        await db.runTransaction((tx) async {
          if ((await tx.get(account)).exists)
            throw CloudApiException(
              'This Google account is already linked. Choose Open my studio.',
              status: 409,
            );
          final data = (await tx.get(invite)).data();
          if (data == null)
            throw CloudApiException('Invalid or expired invite.', status: 400);
          final s = studio(data['studioId'] as String);
          final employee = data['employeeId'] as String;
          tx.set(account, {
            'studioId': s.id,
            'role': 'STAFF',
            'employeeId': employee,
          });
          tx.update(s.collection('access').doc(employee), {
            'uid': uid,
            'email': email,
            'claimed': now,
            'code': hash,
          });
          tx.delete(invite);
        });
        return _identity();
      });

  Future<_Json> _access(
    _Ref s,
    String employee, {
    bool revoke = false,
    _Json? inactive,
  }) async {
    final slot = s.collection('access').doc(employee);
    final emp = s.collection('employees').doc(employee);
    final code = newCode();
    final hash = _digest(code.replaceAll('-', ''));
    await db.runTransaction((tx) async {
      final old = (await tx.get(slot)).data();
      if (!revoke && (await tx.get(emp)).data()?['active'] != true) {
        throw CloudApiException(
          'Sync this active team member first.',
          status: 409,
        );
      }
      if (old != null) {
        if (old['uid'] != '') {
          tx.delete(db.collection('accounts').doc(old['uid'] as String));
        } else {
          tx.delete(db.collection('invites').doc(old['code'] as String));
        }
      }
      if (inactive != null) {
        tx.set(emp, inactive);
        tx.set(marker(s), stamp);
      }
      if (revoke) {
        if (old != null) tx.delete(slot);
      } else {
        tx.set(slot, {'code': hash, 'uid': '', 'issued': now});
        tx.set(db.collection('invites').doc(hash), {
          'studioId': s.id,
          'employeeId': employee,
          'issued': now,
        });
      }
    });
    return {
      'code': code,
      'expiresAt': DateTime.now()
          .toUtc()
          .add(const Duration(days: 7))
          .toIso8601String(),
    };
  }

  @override
  Future<dynamic> delete(String path) => _run(() async {
    final a = await _local();
    final parts = Uri.parse(path).pathSegments;
    if (parts.length == 2 && parts.first == 'devices' && !a.isStaff) {
      await studio(a.studioId).collection('pushDevices').doc(parts[1]).delete();
      return null;
    }
    if (parts.length == 3 &&
        parts.first == 'employees' &&
        parts.last == 'access') {
      return _access(studio(a.studioId), parts[1], revoke: true);
    }
    throw CloudApiException('Unsupported action.', status: 400);
  });

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _run(() async {
        final a = await _local();
        final s = studio(a.studioId);
        if (path == '/device/status') {
          final link = (await account.get(_server)).data();
          if (link == null ||
              link['studioId'] != a.studioId ||
              link['employeeId'] != a.employeeId) {
            if (!a.isStaff) throw _wrongAccount();
            return <String, dynamic>{'access': 'REMOVED'};
          }
          return <String, dynamic>{'access': 'ACTIVE', 'maxOfflineHours': 24};
        }
        if (path == '/team/access') {
          final docs = (await s.collection('access').get(_server)).docs;
          return [
            for (final d in docs)
              <String, dynamic>{
                'employeeId': d.id,
                'email': d.data()['email'],
                'lastSignIn': (d.data()['claimed'] as Timestamp?)
                    ?.toDate()
                    .toUtc()
                    .toIso8601String(),
                if (d.data()['uid'] == '')
                  'inviteExpiresAt': (d.data()['issued'] as Timestamp)
                      .toDate()
                      .toUtc()
                      .add(const Duration(days: 7))
                      .toIso8601String(),
              },
          ];
        }
        if (path == '/sync/changes') return _pull(s, a, query!['since'] as int);
        throw CloudApiException('Unknown Firebase query.', status: 400);
      });

  Future<_Json> _pull(_Ref s, CloudAccount a, int cursor) async {
    // Capture the watermark BEFORE the reads. Concurrent commits may be
    // returned twice, never skipped. An idle sync usually costs one get.
    final mark =
        (await marker(s).get(_server)).data()?['updated'] as Timestamp?;
    if (mark == null) throw CloudApiException('Studio not ready.', status: 409);
    final out = <String, dynamic>{
      'cursor': mark.microsecondsSinceEpoch,
      'hasMore': false,
    };
    if (cursor >= mark.microsecondsSinceEpoch) return out;
    final after = Timestamp.fromMicrosecondsSinceEpoch(cursor);
    final root = (await s.get(_server)).data()!;
    if ((root['updated'] as Timestamp).compareTo(after) > 0)
      out['studio'] = root;
    Future<List<_Json>> changed(Query<_Json> query) async {
      final result = <_Json>[];
      QueryDocumentSnapshot<_Json>? last;
      while (true) {
        var q = query
            .where('updated', isGreaterThan: after)
            .orderBy('updated')
            .limit(250);
        if (last != null) q = q.startAfterDocument(last);
        final page = await q.get(_server);
        result.addAll(page.docs.map((d) => d.data()));
        if (page.docs.length < 250) return result;
        last = page.docs.last;
      }
    }

    out['categories'] = await changed(s.collection('categories'));
    out['services'] = await changed(s.collection('services'));
    final employees = s.collection('employees');
    if (a.isStaff) {
      final own = (await employees.doc(a.employeeId).get(_server)).data()!;
      out['employees'] = [own];
    } else {
      out['employees'] = await changed(employees);
    }
    Query<_Json> records = s.collection('records');
    if (a.isStaff)
      records = records.where('employeeId', isEqualTo: a.employeeId);
    for (final row in await changed(records)) {
      final kind = row['kind'] as String;
      final data = switch (kind) {
        'bills' => _billView(checkedBill(row)),
        'attendance' => {
            ...row,
            for (final key in ['checkInAt', 'receivedAt'])
              key: (row[key] as Timestamp?)?.toDate().toUtc().toIso8601String(),
          },
        _ => row,
      };
      (out[kind] ??= <_Json>[]).add(data);
    }
    return out;
  }

  @override
  Future<dynamic> put(String path, Object body) => _run(() async {
    final a = await _local();
    final s = studio(a.studioId);
    final parts = Uri.parse(path).pathSegments;
    final data = <String, dynamic>{
      ...(body as Map).cast<String, dynamic>(),
      ...stamp,
    };
    final id = parts.last;
    final batch = db.batch();
    batch.set(marker(s), stamp);
    switch (parts.first) {
      case 'devices':
        if (a.isStaff)
          throw CloudApiException('Owner access required.', status: 403);
        batch.set(s.collection('pushDevices').doc(id), {
          ...data,
          'ownerUid': uid,
        });
      case 'studio':
        batch.set(s, data, SetOptions(merge: true));
      case 'catalog':
        batch.set(s.collection(parts[1]).doc(id), {...data, 'id': id});
      case 'employees':
        data['id'] = id;
        if (data['active'] == false)
          return _access(s, id, revoke: true, inactive: data);
        batch.set(s.collection('employees').doc(id), data);
      case 'attendance':
        await _putAttendance(s, a, parts[1], id, data);
        await DailyPayRepository(db, a.studioId)
            .reconcile('att_${parts[1]}_$id');
        return null;
      case 'leaves':
        await _putLeave(s, id, data);
        return null;
      case 'advances':
        final ref = s.collection('records').doc('adv_$id');
        await db.runTransaction((tx) async {
          final old = (await tx.get(ref)).data();
          if (old != null && (a.isStaff || old['status'] != 'PENDING')) {
            if (old['status'] != data['status'])
              throw CloudApiException('Advance already decided.', status: 409);
            return;
          }
          tx.set(ref, {...data, 'kind': 'advances', 'id': id});
          tx.set(marker(s), stamp);
        });
        return null;
      default:
        throw CloudApiException('Unsupported write.', status: 400);
    }
    await batch.commit();
    return null;
  });

  /// A team member can only add today's login, once. Only the owner can
  /// add or change any other day (firestore.rules enforces the same).
  Future<void> _putAttendance(
    _Ref s,
    CloudAccount a,
    String date,
    String employeeId,
    _Json data,
  ) => _refusable(() async {
    final ref = s.collection('records').doc('att_${date}_$employeeId');
    await db.runTransaction((tx) async {
      final old = (await tx.get(ref)).data();
      if (a.isStaff) {
        if (old != null) {
          // An interrupted upload is retried; anything else is the owner's.
          if (old['status'] == data['status']) return;
          throw CloudApiException('The owner has set this day.', status: 409);
        }
        if (date != payDateFields(DateTime.now())['payDate']) {
          throw CloudApiException(
            'This day has passed. Ask the owner to add it.',
            status: 409,
          );
        }
      }
      final checkIn = data['checkInAt'] as String?;
      tx.set(ref, {
        ...data,
        if (checkIn != null)
          'checkInAt': Timestamp.fromDate(DateTime.parse(checkIn)),
        if (checkIn != null) 'receivedAt': old?['receivedAt'] ?? now,
        'kind': 'attendance',
        'employeeId': employeeId,
        'date': date,
        ...payDateFields(
          DateTime.parse('${date}T00:00:00Z')
              .subtract(const Duration(minutes: 330)),
        ),
        'markedBy': a.ownerName,
      });
      tx.set(marker(s), stamp);
    });
  });

  Future<void> _putLeave(_Ref s, String id, _Json data) => _refusable(() async {
    final ref = s.collection('records').doc('leave_$id');
    await db.runTransaction((tx) async {
      final old = (await tx.get(ref)).data();
      if (!leaveCanReplace(
        old == null ? null : leaveVersionOf(old),
        leaveVersionOf(data),
      )) {
        throw CloudApiException('This leave has changed.', status: 409);
      }
      tx.set(ref, {...data, 'kind': 'leaves', 'id': id});
      tx.set(marker(s), stamp);
    });
  });

  /// The rules can refuse one record (a passed date, a wrong phone
  /// clock) without this phone having lost access: report it as that
  /// record's conflict so the rest of the sync goes on.
  static Future<void> _refusable(Future<void> Function() write) async {
    try {
      await write();
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      throw CloudApiException(
        'The studio did not accept this. Check the date on this phone, or '
        'ask the owner.',
        status: 409,
      );
    }
  }

  static LeaveVersion leaveVersionOf(Map<String, Object?> m) => (
    status: LeaveStatus.parse(m['status'] as String),
    requestedAt: DateTime.parse(m['requestedAt'] as String),
    cancelRequestedAt: DateTime.tryParse('${m['cancelRequestedAt']}'),
  );

  static _Json _billView(_Json row) {
    final confirmations = row['confirmed'] as Map? ?? {};
    final payments = [
      for (final p in (row['payments'] as List).cast<Map>())
        {
          ...p,
          if (confirmations[p['id']] != null) ...{
            'status': 'CONFIRMED_MANUAL',
            'confirmedBy': confirmations[p['id']]['by'],
            'confirmedAt': confirmations[p['id']]['at'],
          },
        },
    ];
    final paid = payments
        .where((p) => p['status'] != 'PENDING')
        .fold<int>(0, (v, p) => v + (p['amountMinor'] as int));
    final number = (row['serial'] as int).toString().padLeft(6, '0');
    return {
      ...row,
      'payments': payments,
      'invoiceNumber': "${row['prefix']}-${row['year']}-$number",
      'paymentStatus': paid == row['totalMinor']
          ? 'CONFIRMED_MANUAL'
          : 'PENDING',
    };
  }

  static _Json checkedBill(_Json data) {
    final totals = MoneyEngine.calculate(
      lines: [
        for (final l in data['lines'] as List)
          PricedLine(
            pricePaise: l['priceMinor'] as int,
            quantity: l['quantity'] as int,
          ),
      ],
      discountPercent: data['discountPercent'] as int,
      flatDiscountPaise: data['flatDiscountMinor'] as int,
      taxBasisPoints: data['taxBasisPoints'] as int,
    );
    if (totals.totalPaise != data['totalMinor'])
      throw CloudApiException('Bill total mismatch.', status: 422);
    return {
      ...data,
      'subtotalMinor': totals.subtotalPaise,
      'discountMinor': totals.discountPaise,
      'taxMinor': totals.taxPaise,
    };
  }

  @override
  Future<dynamic> post(String path, [Object? body]) => _run(() async {
    final a = await _local();
    final s = studio(a.studioId);
    final parts = Uri.parse(path).pathSegments;
    if (parts.first == 'employees' && parts.last == 'invite')
      return _access(s, parts[1]);
    if (parts.first != 'bills')
      throw CloudApiException('Unsupported action.', status: 400);
    final input = (body as Map? ?? {}).cast<String, dynamic>();
    final create = parts.length == 1;
    final id = create ? input['id'] as String : parts[1];
    final ref = s.collection('records').doc('bill_$id');
    final result = await db.runTransaction((tx) async {
      final existing = (await tx.get(ref)).data();
      if (create && existing != null) return _billView(existing);
      if (create) {
        final data = checkedBill(input);
        Map<String, dynamic>? grooming;
        final request = (input['groomingRequest'] as Map?)
            ?.cast<String, dynamic>();
        if (request != null) {
          final setup = (await tx.get(
            s.collection('paySetups').doc(input['billingEmployeeId'] as String),
          )).data();
          final rates = (await tx.get(
            s.collection('paySettings').doc('grooming'),
          )).data();
          if (setup == null || setup['groomingEnabled'] != true)
            throw StateError('Grooming is not enabled for this employee.');
          grooming = groomingEarnings(
            payProfile(setup['grade'] as String),
            GroomingRates.fromJson(rates),
            packagePrice: request['packagePrice'] as int,
            kmHundredths: request['kmHundredths'] as int,
            halfHours: request['halfHours'] as int,
          ).toJson();
          if (data['subtotalMinor'] != grooming['packagePrice'] ||
              data['totalMinor'] != grooming['packagePrice'] ||
              data['discountMinor'] != 0 ||
              data['taxMinor'] != 0)
            throw StateError(
              'A grooming customer pays the selected package price.',
            );
        }
        data.remove('groomingRequest');
        data['grooming'] = grooming;
        final year = DateTime.parse(data['createdAt'] as String)
            .toLocal()
            .year
            .toString();
        final counter = s.collection('sequences').doc(year);
        final number =
            (((await tx.get(counter)).data()?['serial'] as int?) ?? 0) + 1;
        final prefix = (await tx.get(s)).data()?['invoicePrefix'] ?? 'INV';
        final bill = {
          ...data,
          'kind': 'bills',
          ...payDateFields(DateTime.parse(input['createdAt'] as String)),
          'employeeId': input['billingEmployeeId'] ?? '',
          'year': year,
          'serial': number,
          'prefix': prefix,
          'status': 'FINALIZED',
          'finalizedAt': input['createdAt'],
          'confirmed': <String, dynamic>{},
          ...stamp,
        };
        tx.set(counter, {'serial': number, 'bill': ref.id});
        tx.set(ref, bill);
        tx.set(marker(s), stamp);
        return _billView(bill);
      }
      if (existing == null)
        throw CloudApiException('Bill not found.', status: 404);
      final at = DateTime.now().toUtc().toIso8601String();
      if (parts.last == 'void') {
        // The source may have committed before a payroll retry was interrupted.
        if(existing['status']=='VOIDED')return <String,dynamic>{};
        tx.update(ref, {
          'status': 'VOIDED',
          'voidReason': input['reason'],
          'voidedAt': at,
          'voidedBy': a.ownerName,
          ...stamp,
        });
      } else if (parts.last == 'confirm') {
        final confirmed = (existing['confirmed'] as Map)
            .cast<String, dynamic>();
        tx.update(ref, {
          'confirmed': {
            ...confirmed,
            parts[3]: {'by': a.ownerName, 'at': at},
          },
          ...stamp,
        });
      } else {
        throw CloudApiException('Unknown bill action.', status: 400);
      }
      tx.set(marker(s), stamp);
      return <String, dynamic>{};
    });
    await DailyPayRepository(db, a.studioId).reconcile('bill_$id');
    return result;
  });
}
