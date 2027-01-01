import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';

import '../../branding/studio_branding.dart';
import '../../core/leave_rules.dart';
import '../../core/studio_time.dart';
import '../advance_service.dart';
import '../database.dart';
import '../../features/whatsapp/whatsapp_service.dart'
    show WhatsappConsentStore, whatsappEnabledByDefault;
import 'cloud_api.dart';
import 'cloud_store.dart';

/// What one sync run did.
class SyncResult {
  const SyncResult({
    this.pushed = 0,
    this.pulled = 0,
    this.billsUploaded = 0,
    this.problems = const [],
  });

  final int pushed;
  final int pulled;
  final int billsUploaded;

  /// Items the server refused (e.g. a bill whose total it computes
  /// differently). They stay local and are retried on the next sync.
  final List<String> problems;
}

/// Two-way sync between this device and the studio's account.
///
/// Push (local → server), then pull (server → local):
/// - Studio profile, categories, services, team and recent attendance
///   are pushed when their content changed since the last push (a content
///   hash per item), so syncing is cheap when nothing changed and every
///   PUT is idempotent if a run is interrupted.
/// - Finalized bills are uploaded once (the server is idempotent on the
///   bill id) and receive their OFFICIAL invoice number, which replaces
///   the local provisional reference. Voids and payment confirmations
///   made afterwards are sent as their own actions.
/// - Pull applies everything changed on the server since the stored
///   cursor (other devices of the studio), page by page.
///
/// - Salary advances (staff requests, the owner's decisions, reversals)
///   are pushed when they change and pulled from the studio's other
///   devices, so a request made at the counter reaches the owner's phone.
///
/// Payroll runs stay on the device (and in backups) in this version.
class SyncService {
  SyncService({
    required AppDatabase db,
    required CloudStore store,
    required CloudApi api,
    this.deviceId,
    this.owner = true,
    this.whatsappEnabled = whatsappEnabledByDefault,
  })  : _db = db,
        _store = store,
        _api = api;

  final AppDatabase _db;
  final CloudStore _store;
  final CloudApi _api;

  /// This installation, sent with advances so the phone a request was
  /// made on isn't notified about it.
  final String? deviceId;

  /// False on a team member's own phone: they can't change the studio,
  /// menu or team, so only their bills, attendance and advances go up.
  final bool owner;

  /// Disabled releases never upload messaging permissions.
  final bool whatsappEnabled;

  static String hashOf(Object payload) =>
      sha1.convert(utf8.encode(jsonEncode(payload))).toString();

  /// [branding] is the current local studio; [onStudio] receives the
  /// server's studio profile when another device changed it.
  Future<SyncResult> sync({
    required StudioBranding branding,
    Future<void> Function(StudioBranding remote)? onStudio,
  }) async {
    final hashes = await _store.pushedHashes();
    var pushed = 0;
    final problems = <String>[];

    Future<void> pushIfChanged(
      String key,
      Object payload,
      Future<void> Function() send,
    ) async {
      final h = hashOf(payload);
      if (hashes[key] == h) return;
      await send();
      hashes[key] = h;
      pushed++;
    }

    try {
      if (owner) {
        // --- Push: studio profile ---
        final studio = studioPayload(branding);
        await pushIfChanged(
            'studio', studio, () => _api.put('/studio', studio));

        // --- Push: catalog ---
        for (final c in await _db.select(_db.serviceCategories).get()) {
          final payload = categoryPayload(c);
          await pushIfChanged('cat:${c.id}', payload,
              () => _api.put('/catalog/categories/${_seg(c.id)}', payload));
        }
        for (final s in await _db.select(_db.services).get()) {
          final payload = servicePayload(s);
          await pushIfChanged('svc:${s.id}', payload,
              () => _api.put('/catalog/services/${_seg(s.id)}', payload));
        }

        // --- Push: team ---
        for (final e in await _db.select(_db.employees).get()) {
          final payload = employeePayload(e);
          await pushIfChanged('emp:${e.id}', payload,
              () => _api.put('/employees/${_seg(e.id)}', payload));
        }
      }

      // --- Push: attendance (recent two months) ---
      final since = StudioTime.dateKeyOf(
        DateTime.now().subtract(const Duration(days: 62)),
      );
      final marks = await (_db.select(_db.attendanceRecords)
            ..where((t) => t.dateKey.isBiggerOrEqualValue(since)))
          .get();
      final today = StudioTime.todayKey();
      for (final a in marks) {
        // A team member's login that missed its own day is the owner's to
        // add: the server would refuse it for good.
        if (_api.supportsLeave && !owner && a.dateKey != today) continue;
        final payload = attendancePayload(a);
        try {
          await pushIfChanged(
              'att:${a.employeeId}:${a.dateKey}',
              payload,
              () => _api.put(
                  '/attendance/${a.dateKey}/${_seg(a.employeeId)}', payload));
        } on CloudApiException catch (e) {
          if (e.status != 409) rethrow;
          problems.add('Attendance ${a.dateKey}: ${e.message}');
        }
      }

      // --- Push: leave requests and decisions ---
      if (_api.supportsLeave) {
        final leaves = await (_db.select(_db.leaveRequests)
              ..where((t) => t.dateKey.isBiggerOrEqualValue(since)))
            .get();
        for (final l in leaves) {
          if (!owner && l.dateKey.compareTo(today) < 0) continue;
          final payload = leavePayload(l);
          try {
            await pushIfChanged('leave:${l.id}', payload,
                () => _api.put('/leaves/${_seg(l.id)}', payload));
          } on CloudApiException catch (e) {
            // Settled differently on another phone: the pull below brings
            // that answer and it wins.
            if (e.status != 409) rethrow;
          }
        }
      }
    } finally {
      // Whatever got through stays recorded even if a later step failed.
      await _store.savePushedHashes(hashes);
    }

    // --- Push: salary advances (requests, decisions, reversals) ---
    // Oldest first, so an original always reaches the server before its
    // reversal. A 409 means another device already decided differently;
    // the pull below brings the server's answer and settles this device.
    try {
      final advances = await (_db.select(_db.salaryAdvances)
            ..orderBy([(t) => OrderingTerm.asc(t.recordedAt)]))
          .get();
      for (final a in advances) {
        final key = 'adv:${a.id}';
        final payload = advancePayload(a, deviceId: deviceId);
        final h = hashOf(payload);
        if (hashes[key] == h) continue;
        try {
          await _api.put('/advances/${_seg(a.id)}', payload);
          hashes[key] = h;
          pushed++;
        } on CloudApiException catch (e) {
          if (e.isOffline || e.isAuth) rethrow;
          if (e.status != 409) {
            problems.add('Advance ${a.id}: ${e.message}');
          }
        }
      }
    } finally {
      await _store.savePushedHashes(hashes);
    }

    // --- Push: bills ---
    final uploaded = await _store.uploadedBills();
    var billsUploaded = 0;
    for (final bill in await _db.select(_db.bills).get()) {
      final lines = await (_db.select(_db.billLines)
            ..where((t) => t.billId.equals(bill.id))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();
      final payments = await (_db.select(_db.payments)
            ..where((t) => t.billId.equals(bill.id)))
          .get();
      final state = billState(bill, payments);
      final known = uploaded[bill.id];
      if (known == state) continue;
      try {
        if (known == null) {
          final payload =
              billPayload(bill, lines, payments, branding.currencyCode,
                  deviceId: deviceId);
          if (whatsappEnabled &&
              (await _store.account())?.serverUrl == firebaseEndpoint) {
            final consent = await WhatsappConsentStore(_db).forBill(bill);
            if (consent != null) payload['whatsapp'] = consent;
          }
          final response = await _api.post(
            '/bills',
            payload,
          ) as Map;
          final number = response['invoiceNumber'] as String;
          await (_db.update(_db.bills)..where((t) => t.id.equals(bill.id)))
              .write(BillsCompanion(provisionalRef: Value(number)));
          billsUploaded++;
          final remoteState = _stateFromServer(response);
          await _store.markBillUploaded(bill.id, remoteState);
          if (remoteState == state) continue;
          await _pushBillActions(bill, payments, remoteState);
        } else {
          await _pushBillActions(bill, payments, known);
        }
        await _store.markBillUploaded(bill.id, state);
      } on CloudApiException catch (e) {
        if (e.isOffline || e.isAuth) rethrow;
        problems.add('Bill ${bill.provisionalRef}: ${e.message}');
      }
    }

    // --- Pull ---
    var pulled = 0;
    var cursor = await _store.cursor();
    for (var page = 0; page < 200; page++) {
      final changes = await _api.get(
        '/sync/changes',
        query: {'since': cursor, 'limit': 500},
      ) as Map;
      pulled += await _apply(changes, branding, hashes, onStudio);
      await _store.savePushedHashes(hashes);
      cursor = (changes['cursor'] as num).toInt();
      await _store.setCursor(cursor);
      if (changes['hasMore'] != true) break;
    }

    await _store.setLastSync(DateTime.now());
    return SyncResult(
      pushed: pushed,
      pulled: pulled,
      billsUploaded: billsUploaded,
      problems: problems,
    );
  }

  /// Sends a void and/or payment confirmations the server doesn't have.
  Future<void> _pushBillActions(
    BillRow bill,
    List<PaymentRow> payments,
    String serverState,
  ) async {
    final serverConfirmed = _confirmedIdsIn(serverState);
    for (final p in payments) {
      if (p.status != 'pending' && !serverConfirmed.contains(p.id)) {
        await _api.post(
          '/bills/${_seg(bill.id)}/payments/${_seg(p.id)}/confirm',
        );
      }
    }
    if (bill.status == 'voided' && !serverState.startsWith('voided|')) {
      await _api.post('/bills/${_seg(bill.id)}/void', {
        'reason': (bill.voidReason ?? '').trim().isEmpty
            ? 'Voided on device'
            : bill.voidReason,
      });
    }
  }

  Future<int> _apply(
    Map changes,
    StudioBranding branding,
    Map<String, String> hashes,
    Future<void> Function(StudioBranding remote)? onStudio,
  ) async {
    var count = 0;
    final studio = changes['studio'];
    if (studio is Map && studio['profile'] is Map) {
      final remote = branding.withCloudJson(
        (studio['profile'] as Map).cast<String, Object?>(),
      );
      hashes['studio'] = hashOf(studioPayload(remote));
      if (onStudio != null) await onStudio(remote);
      count++;
    }
    await _db.transaction(() async {
      for (final c in (changes['categories'] as List? ?? const [])) {
        final m = (c as Map).cast<String, Object?>();
        final companion = ServiceCategoriesCompanion(
          id: Value(m['id'] as String),
          name: Value(m['name'] as String),
          sortOrder: Value((m['sortOrder'] as num?)?.toInt() ?? 0),
          isActive: Value(m['active'] as bool? ?? true),
        );
        await _db.into(_db.serviceCategories).insertOnConflictUpdate(companion);
        final row = await (_db.select(_db.serviceCategories)
              ..where((t) => t.id.equals(m['id'] as String)))
            .getSingle();
        hashes['cat:${row.id}'] = hashOf(categoryPayload(row));
        count++;
      }
      for (final s in (changes['services'] as List? ?? const [])) {
        final m = (s as Map).cast<String, Object?>();
        await _db.into(_db.services).insertOnConflictUpdate(
              ServicesCompanion(
                id: Value(m['id'] as String),
                categoryId: Value(m['categoryId'] as String),
                name: Value(m['name'] as String),
                description: Value(m['description'] as String?),
                pricePaise: Value((m['priceMinor'] as num).toInt()),
                durationMinutes:
                    Value((m['durationMinutes'] as num?)?.toInt() ?? 0),
                isActive: Value(m['active'] as bool? ?? true),
                sortOrder: Value((m['sortOrder'] as num?)?.toInt() ?? 0),
                updatedAt: Value(DateTime.now()),
              ),
            );
        final row = await (_db.select(_db.services)
              ..where((t) => t.id.equals(m['id'] as String)))
            .getSingle();
        hashes['svc:${row.id}'] = hashOf(servicePayload(row));
        count++;
      }
      for (final e in (changes['employees'] as List? ?? const [])) {
        final m = (e as Map).cast<String, Object?>();
        final joining = m['joiningDate'] is String
            ? DateTime.tryParse(m['joiningDate'] as String)
            : null;
        await _db.into(_db.employees).insertOnConflictUpdate(
              EmployeesCompanion(
                id: Value(m['id'] as String),
                name: Value(m['name'] as String),
                role: Value(m['role'] as String? ?? ''),
                phone: m.containsKey('phone')
                    ? Value(m['phone'] as String? ?? '')
                    : const Value.absent(),
                salaryType: m['salaryType'] is String
                    ? Value((m['salaryType'] as String).toLowerCase())
                    : const Value.absent(),
                monthlySalaryPaise: m['salaryMinor'] is num
                    ? Value((m['salaryMinor'] as num).toInt())
                    : const Value.absent(),
                isActive: Value(m['active'] as bool? ?? true),
                joiningDate: m.containsKey('joiningDate')
                    ? Value(joining)
                    : const Value.absent(),
                updatedAt: Value(DateTime.now()),
              ),
            );
        final row = await (_db.select(_db.employees)
              ..where((t) => t.id.equals(m['id'] as String)))
            .getSingle();
        hashes['emp:${row.id}'] = hashOf(employeePayload(row));
        count++;
      }
      for (final a in (changes['attendance'] as List? ?? const [])) {
        final m = (a as Map).cast<String, Object?>();
        final employeeId = m['employeeId'] as String;
        final dateKey = m['date'] as String;
        final status = attendanceStatusFromServer(m['status'] as String);
        final existing = await (_db.select(_db.attendanceRecords)
              ..where((t) =>
                  t.employeeId.equals(employeeId) & t.dateKey.equals(dateKey)))
            .getSingleOrNull();
        final now = DateTime.now();
        final checkInAt = _instant(m['checkInAt']);
        final receivedAt = _instant(m['receivedAt']);
        if (owner && existing != null) {
          // Corrected here while this sync was running: keep it, the next
          // sync sends it.
          final sent = hashes['att:$employeeId:$dateKey'];
          if (sent != null && sent != hashOf(attendancePayload(existing))) {
            continue;
          }
        }
        if (existing == null) {
          final employee = await (_db.select(_db.employees)
                ..where((t) => t.id.equals(employeeId)))
              .getSingleOrNull();
          if (employee == null) continue; // not on this device yet
          await _db.into(_db.attendanceRecords).insert(
                AttendanceRecordsCompanion.insert(
                  employeeId: employeeId,
                  dateKey: dateKey,
                  status: status,
                  markedBy: m['markedBy'] as String? ?? 'Other device',
                  markedAt: now,
                  updatedAt: now,
                  checkInAt: Value(checkInAt),
                  receivedAt: Value(receivedAt),
                ),
              );
        } else if (existing.status != status ||
            existing.checkInAt != checkInAt ||
            existing.receivedAt != receivedAt) {
          await (_db.update(_db.attendanceRecords)
                ..where((t) => t.id.equals(existing.id)))
              .write(AttendanceRecordsCompanion(
            status: Value(status),
            markedBy: Value(m['markedBy'] as String? ?? existing.markedBy),
            updatedAt: Value(now),
            checkInAt: _api.supportsLeave
                ? Value(checkInAt)
                : const Value.absent(),
            receivedAt: Value(receivedAt),
          ));
        }
        final saved = await (_db.select(_db.attendanceRecords)
              ..where((t) =>
                  t.employeeId.equals(employeeId) & t.dateKey.equals(dateKey)))
            .getSingle();
        hashes['att:$employeeId:$dateKey'] = hashOf(attendancePayload(saved));
        count++;
      }
      for (final l in (changes['leaves'] as List? ?? const [])) {
        if (await _applyLeave((l as Map).cast<String, Object?>(), hashes)) {
          count++;
        }
      }
      for (final b in (changes['bills'] as List? ?? const [])) {
        await _applyBill((b as Map).cast<String, Object?>());
        count++;
      }
      for (final a in (changes['advances'] as List? ?? const [])) {
        final id = await _applyAdvance((a as Map).cast<String, Object?>());
        if (id == null) continue;
        final row = await (_db.select(_db.salaryAdvances)
              ..where((t) => t.id.equals(id)))
            .getSingle();
        hashes['adv:$id'] = hashOf(advancePayload(row, deviceId: deviceId));
        count++;
      }
    });
    return count;
  }

  static DateTime? _instant(Object? iso) =>
      iso is String ? DateTime.tryParse(iso)?.toLocal() : null;

  /// Stores a leave day from the server. False when the person isn't on
  /// this device yet, or this device has a newer change still to send.
  Future<bool> _applyLeave(
    Map<String, Object?> m,
    Map<String, String> hashes,
  ) async {
    final id = m['id'] as String;
    final employeeId = m['employeeId'] as String;
    final local = await (_db.select(_db.leaveRequests)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (local != null && hashes['leave:$id'] != hashOf(leavePayload(local))) {
      LeaveVersion version(Map<String, Object?> v) => (
            status: LeaveStatus.parse(v['status'] as String),
            requestedAt: DateTime.parse(v['requestedAt'] as String),
            cancelRequestedAt: DateTime.tryParse('${v['cancelRequestedAt']}'),
          );
      final server = version(m), mine = version(leavePayload(local));
      if (server.status != mine.status && leaveCanReplace(server, mine)) {
        return false;
      }
    }
    final employee = await (_db.select(_db.employees)
          ..where((t) => t.id.equals(employeeId)))
        .getSingleOrNull();
    if (employee == null) return false;
    await _db.into(_db.leaveRequests).insertOnConflictUpdate(
          LeaveRequestsCompanion.insert(
            id: id,
            employeeId: employeeId,
            dateKey: m['date'] as String,
            status: m['status'] as String,
            reason: Value(m['reason'] as String?),
            requestedAt: _instant(m['requestedAt'])!,
            requestedBy: m['requestedBy'] as String? ?? '',
            cancelRequestedAt: Value(_instant(m['cancelRequestedAt'])),
            decidedBy: Value(m['decidedBy'] as String?),
            decidedAt: Value(_instant(m['decidedAt'])),
          ),
        );
    final row = await (_db.select(_db.leaveRequests)
          ..where((t) => t.id.equals(id)))
        .getSingle();
    hashes['leave:$id'] = hashOf(leavePayload(row));
    return true;
  }

  /// Stores an advance from the server (another device's request, or
  /// the owner's decision on one). The server is authoritative for the
  /// decision; amounts and people never change. Returns the id, or null
  /// when the person isn't on this device yet.
  Future<String?> _applyAdvance(Map<String, Object?> m) async {
    final id = m['id'] as String;
    final employeeId = m['employeeId'] as String;
    final status = (m['status'] as String? ?? 'APPROVED').toLowerCase();
    DateTime? instant(String key) => m[key] is String
        ? DateTime.tryParse(m[key] as String)?.toLocal()
        : null;
    final method = (m['method'] as String? ?? 'CASH').toLowerCase();
    final existing = await (_db.select(_db.salaryAdvances)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (existing == null) {
      final employee = await (_db.select(_db.employees)
            ..where((t) => t.id.equals(employeeId)))
          .getSingleOrNull();
      if (employee == null) return null;
      await _db.into(_db.salaryAdvances).insert(
            SalaryAdvancesCompanion.insert(
              id: id,
              employeeId: employeeId,
              amountPaise: (m['amountMinor'] as num).toInt(),
              businessDateKey: m['date'] as String,
              recordedAt: instant('recordedAt') ?? DateTime.now(),
              method: method,
              notes: Value(m['notes'] as String?),
              recordedBy: m['recordedBy'] as String? ?? 'Other device',
              reversalOfId: Value(m['reversalOfId'] as String?),
              status: Value(status),
              decidedBy: Value(m['decidedBy'] as String?),
              decidedAt: Value(instant('decidedAt')),
              decisionNote: Value(m['decisionNote'] as String?),
            ),
          );
      return id;
    }
    await (_db.update(_db.salaryAdvances)..where((t) => t.id.equals(id))).write(
      SalaryAdvancesCompanion(
        status: Value(status),
        method: Value(method),
        businessDateKey: Value(m['date'] as String),
        decidedBy: Value(m['decidedBy'] as String?),
        decidedAt: Value(instant('decidedAt')),
        decisionNote: Value(m['decisionNote'] as String?),
      ),
    );
    return id;
  }

  Future<void> _applyBill(Map<String, Object?> m) async {
    final id = m['id'] as String;
    final existing = await (_db.select(_db.bills)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    final status = (m['status'] as String) == 'VOIDED' ? 'voided' : 'finalized';
    final paymentStatus =
        _paymentStatusFromServer(m['paymentStatus'] as String);
    final payments = (m['payments'] as List? ?? const [])
        .map((p) => (p as Map).cast<String, Object?>())
        .toList();
    DateTime? time(String k) =>
        m[k] is String ? DateTime.tryParse(m[k] as String)?.toLocal() : null;

    if (existing == null) {
      final snapshot =
          (m['studioSnapshot'] as Map? ?? const {}).cast<String, Object?>();
      String? snap(String k) =>
          snapshot[k] is String ? snapshot[k] as String : null;
      final createdAt = time('createdAt') ?? DateTime.now();
      await _db.into(_db.bills).insert(
            BillsCompanion.insert(
              id: id,
              provisionalRef: m['invoiceNumber'] as String,
              localSeq: 0,
              draftId: 'remote-$id',
              customerName: Value(m['customerName'] as String? ?? ''),
              customerPhone: Value(m['customerPhone'] as String? ?? ''),
              customerNotes: Value(m['customerNotes'] as String? ?? ''),
              billingEmployeeId: Value(m['billingEmployeeId'] as String?),
              billingEmployeeName: Value(m['billingEmployeeName'] as String?),
              snapshotBusinessName: snap('businessName') ?? '',
              snapshotTagline: Value(snap('tagline')),
              snapshotAddress: Value(snap('address') ?? ''),
              snapshotPhone: Value(snap('phone') ?? ''),
              snapshotEmail: Value(snap('email')),
              snapshotGstin: Value(snap('gstin')),
              snapshotUpiId: Value(snap('upiId')),
              snapshotInvoiceFooter: Value(snap('invoiceFooter')),
              snapshotPrimaryColor: snapshot['primaryColor'] is int
                  ? snapshot['primaryColor'] as int
                  : 0xFF4F46E5,
              subtotalPaise: (m['subtotalMinor'] as num).toInt(),
              discountPercent: (m['discountPercent'] as num).toInt(),
              discountFlatPaise: (m['flatDiscountMinor'] as num).toInt(),
              discountPaise: (m['discountMinor'] as num).toInt(),
              taxBasisPoints: (m['taxBasisPoints'] as num).toInt(),
              taxPaise: (m['taxMinor'] as num).toInt(),
              totalPaise: (m['totalMinor'] as num).toInt(),
              status: status,
              paymentStatus: paymentStatus,
              createdAt: createdAt,
              finalizedAt: time('finalizedAt') ?? createdAt,
              voidedAt: Value(time('voidedAt')),
              voidReason: Value(m['voidReason'] as String?),
              voidedBy: Value(m['voidedBy'] as String?),
            ),
          );
      final lines = (m['lines'] as List? ?? const []);
      for (var i = 0; i < lines.length; i++) {
        final l = (lines[i] as Map).cast<String, Object?>();
        await _db.into(_db.billLines).insert(
              BillLinesCompanion.insert(
                billId: id,
                serviceId: l['serviceId'] as String,
                serviceName: l['serviceName'] as String,
                pricePaise: (l['priceMinor'] as num).toInt(),
                durationMinutes:
                    Value((l['durationMinutes'] as num?)?.toInt() ?? 0),
                quantity: (l['quantity'] as num).toInt(),
                employeeId: Value(l['employeeId'] as String?),
                employeeName: Value(l['employeeName'] as String?),
                customReason: Value(l['customReason'] as String?),
                position: i,
              ),
            );
      }
    } else {
      await (_db.update(_db.bills)..where((t) => t.id.equals(id))).write(
        BillsCompanion(
          provisionalRef: Value(m['invoiceNumber'] as String),
          status: Value(status),
          paymentStatus: Value(paymentStatus),
          voidedAt: Value(time('voidedAt')),
          voidReason: Value(m['voidReason'] as String?),
          voidedBy: Value(m['voidedBy'] as String?),
        ),
      );
    }
    for (final p in payments) {
      final pid = p['id'] as String;
      final row = PaymentsCompanion(
        id: Value(pid),
        billId: Value(id),
        method: Value((p['method'] as String).toLowerCase()),
        amountPaise: Value((p['amountMinor'] as num).toInt()),
        status: Value(_paymentStatusFromServer(p['status'] as String)),
        confirmedBy: Value(p['confirmedBy'] as String?),
        confirmedAt: Value(
          p['confirmedAt'] is String
              ? DateTime.tryParse(p['confirmedAt'] as String)?.toLocal()
              : null,
        ),
        createdAt: Value(
          (p['createdAt'] is String
                  ? DateTime.tryParse(p['createdAt'] as String)?.toLocal()
                  : null) ??
              DateTime.now(),
        ),
      );
      await _db.into(_db.payments).insertOnConflictUpdate(row);
    }
    await _store.markBillUploaded(id, _stateFromServer(m));
  }

  // --- Payloads (also used for change detection) ---

  static String _seg(String id) => Uri.encodeComponent(id);

  static String _sanitizePrefix(String prefix) {
    final cleaned = prefix.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    if (cleaned.isEmpty) return 'INV';
    return cleaned.length > 8 ? cleaned.substring(0, 8) : cleaned;
  }

  static Map<String, Object?> studioPayload(StudioBranding b) => {
        'name': b.businessName,
        'invoicePrefix': _sanitizePrefix(b.invoicePrefix),
        'profile': b.toCloudJson(),
      };

  static Map<String, Object?> categoryPayload(ServiceCategoryRow c) => {
        'name': c.name,
        'sortOrder': c.sortOrder,
        'active': c.isActive,
      };

  static Map<String, Object?> servicePayload(Service s) => {
        'categoryId': s.categoryId,
        'name': s.name,
        'priceMinor': s.pricePaise,
        'durationMinutes': s.durationMinutes,
        'description': s.description,
        'sortOrder': s.sortOrder,
        'active': s.isActive,
      };

  static Map<String, Object?> employeePayload(EmployeeRow e) => {
        'name': e.name,
        'role': e.role,
        'phone': e.phone,
        'salaryType': e.salaryType == 'daily' ? 'DAILY' : 'MONTHLY',
        'salaryMinor': e.monthlySalaryPaise,
        'active': e.isActive,
        'joiningDate':
            e.joiningDate == null ? null : StudioTime.dateKeyOf(e.joiningDate!),
      };

  /// Pending requests and advances taken under the automatic rule were
  /// made by staff (from My pay): the owner's phone is notified.
  static bool madeByStaff(AdvanceRow a) =>
      a.reversalOfId == null &&
      (a.status == 'pending' || a.decidedBy == AdvanceService.automaticDecider);

  static Map<String, Object?> advancePayload(
    AdvanceRow a, {
    String? deviceId,
  }) =>
      {
        'source': madeByStaff(a) ? 'STAFF' : 'OWNER',
        'originDeviceId': deviceId,
        'employeeId': a.employeeId,
        'amountMinor': a.amountPaise,
        'date': a.businessDateKey,
        'recordedAt': a.recordedAt.toUtc().toIso8601String(),
        'method': a.method.toUpperCase(),
        'notes': a.notes,
        'recordedBy': a.recordedBy,
        'reversalOfId': a.reversalOfId,
        'status': a.status.toUpperCase(),
        'decidedBy': a.decidedBy,
        'decidedAt': a.decidedAt?.toUtc().toIso8601String(),
        'decisionNote': a.decisionNote,
      };

  Map<String, Object?> attendancePayload(AttendanceRow a) => {
        'status': attendanceStatusToServer(a.status),
        // Left out when empty, so days sent by earlier versions are not
        // uploaded again.
        if (_api.supportsLeave && a.checkInAt != null)
          'checkInAt': a.checkInAt!.toUtc().toIso8601String(),
      };

  static Map<String, Object?> leavePayload(LeaveRow l) => {
        'employeeId': l.employeeId,
        'date': l.dateKey,
        'status': l.status,
        'reason': l.reason,
        'requestedAt': l.requestedAt.toUtc().toIso8601String(),
        'requestedBy': l.requestedBy,
        'cancelRequestedAt': l.cancelRequestedAt?.toUtc().toIso8601String(),
        'decidedBy': l.decidedBy,
        'decidedAt': l.decidedAt?.toUtc().toIso8601String(),
      };

  static String attendanceStatusToServer(String local) => switch (local) {
        'half_day' || 'halfDay' => 'HALF_DAY',
        _ => local.toUpperCase(),
      };

  static String attendanceStatusFromServer(String remote) => switch (remote) {
        'HALF_DAY' => 'half_day',
        _ => remote.toLowerCase(),
      };

  static String _paymentStatusFromServer(String remote) => switch (remote) {
        'CONFIRMED_MANUAL' => 'confirmed_manual',
        'VERIFIED_PROVIDER' => 'verified_provider',
        _ => 'pending',
      };

  /// "<status>|<confirmed payment ids, sorted>" — what has to match the
  /// server for a bill to be fully synced.
  static String billState(BillRow bill, List<PaymentRow> payments) {
    final confirmed = payments
        .where((p) => p.status != 'pending')
        .map((p) => p.id)
        .toList()
      ..sort();
    return '${bill.status}|${confirmed.join(',')}';
  }

  static String _stateFromServer(Map m) {
    final status = m['status'] == 'VOIDED' ? 'voided' : 'finalized';
    final confirmed = (m['payments'] as List? ?? const [])
        .map((p) => p as Map)
        .where((p) => p['status'] != 'PENDING')
        .map((p) => p['id'] as String)
        .toList()
      ..sort();
    return '$status|${confirmed.join(',')}';
  }

  static Set<String> _confirmedIdsIn(String state) {
    final parts = state.split('|');
    if (parts.length < 2 || parts[1].isEmpty) return {};
    return parts[1].split(',').toSet();
  }

  static Map<String, Object?> billPayload(
    BillRow bill,
    List<BillLineRow> lines,
    List<PaymentRow> payments,
    String currency, {
    String? deviceId,
  }) =>
      {
        'id': bill.id,
        'customerName': bill.customerName,
        'customerPhone': bill.customerPhone,
        'customerNotes': bill.customerNotes,
        'billingEmployeeId': bill.billingEmployeeId,
        'billingEmployeeName': bill.billingEmployeeName,
        'lines': [
          for (final l in lines)
            {
              'serviceId': l.serviceId,
              'serviceName': l.serviceName,
              'priceMinor': l.pricePaise,
              'quantity': l.quantity,
              'durationMinutes': l.durationMinutes,
              'employeeId': l.employeeId,
              'employeeName': l.employeeName,
              'customReason': l.customReason,
            },
        ],
        'discountPercent': bill.discountPercent,
        'flatDiscountMinor': bill.discountFlatPaise,
        'taxBasisPoints': bill.taxBasisPoints,
        'payments': [
          for (final p in payments)
            {
              'id': p.id,
              'method': p.method.toUpperCase(),
              'amountMinor': p.amountPaise,
              // Confirmations are replayed as actions after the upload,
              // so the server records who confirmed and when.
              'status': p.status == 'pending' ? 'PENDING' : 'CONFIRMED_MANUAL',
              'confirmedBy': p.confirmedBy,
              'confirmedAt': p.confirmedAt?.toUtc().toIso8601String(),
              'createdAt': p.createdAt.toUtc().toIso8601String(),
            },
        ],
        'totalMinor': bill.totalPaise,
        'currency': currency,
        // Lets the server skip notifying this phone about its own
        // custom-amount bills (owner notification, docs/NOTIFICATIONS.md).
        'originDeviceId': deviceId,
        'createdAt': bill.createdAt.toUtc().toIso8601String(),
        'studioSnapshot': {
          'businessName': bill.snapshotBusinessName,
          'tagline': bill.snapshotTagline,
          'address': bill.snapshotAddress,
          'phone': bill.snapshotPhone,
          'email': bill.snapshotEmail,
          'gstin': bill.snapshotGstin,
          'upiId': bill.snapshotUpiId,
          'invoiceFooter': bill.snapshotInvoiceFooter,
          'primaryColor': bill.snapshotPrimaryColor,
        },
      };
}
