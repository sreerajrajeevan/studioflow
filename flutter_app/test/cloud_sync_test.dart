import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/branding/studio_branding.dart';
import 'package:studioflow/data/billing_repository.dart';
import 'package:studioflow/data/cloud/cloud_api.dart';
import 'package:studioflow/data/cloud/cloud_store.dart';
import 'package:studioflow/data/cloud/sync_service.dart';
import 'package:studioflow/data/cloud/token_store.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/data/repositories_impl.dart';
import 'package:studioflow/domain/models.dart';
import 'package:studioflow/domain/repositories.dart';
import 'package:studioflow/features/billing/cart.dart';
import 'package:studioflow/features/billing/invoice_document.dart';

/// An in-memory stand-in for the StudioFlow API (backend/), speaking the
/// same JSON, so the app's sync engine is tested end to end.
class FakeServer implements HttpClientAdapter {
  int seq = 0;
  int invoiceCounter = 0;
  int tokenGeneration = 0;
  bool expireNextAccess = false;
  final requests = <String>[];
  final Map<String, Map<String, Object?>> categories = {};
  final Map<String, Map<String, Object?>> services = {};
  final Map<String, Map<String, Object?>> employees = {};
  final Map<String, Map<String, Object?>> attendance = {};
  final Map<String, Map<String, Object?>> bills = {};
  Map<String, Object?>? studio;

  String get validToken => 'access-$tokenGeneration';

  ResponseBody _json(Object? body, int status) => ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );

  Map<String, Object?> _session() {
    tokenGeneration++;
    return {
      'accessToken': validToken,
      'refreshToken': 'refresh-$tokenGeneration',
      'expiresInSeconds': 900,
      'tokenType': 'Bearer',
      'user': {
        'id': 'u1',
        'name': 'Owner',
        'role': 'OWNER',
        'studioId': 'studio-1',
        'studioName': 'Glow Studio',
      },
    };
  }

  Map<String, Object?> stamp(Map<String, Object?> row) =>
      {...row, 'changeSeq': ++seq};

  /// What another device would do: add a bill on the server.
  void addRemoteBill(String id, int total) {
    invoiceCounter++;
    bills[id] = stamp({
      'id': id,
      'invoiceNumber': 'INV-2026-${invoiceCounter.toString().padLeft(6, '0')}',
      'customerName': 'Remote Customer',
      'customerPhone': '',
      'customerNotes': '',
      'studioSnapshot': {'businessName': 'Glow Studio'},
      'lines': [
        {
          'serviceId': 'svc_haircut',
          'serviceName': 'Haircut',
          'priceMinor': total,
          'quantity': 1,
        },
      ],
      'payments': [
        {'id': '$id-p', 'method': 'CASH', 'amountMinor': total, 'status': 'CONFIRMED_MANUAL'},
      ],
      'subtotalMinor': total,
      'discountPercent': 0,
      'flatDiscountMinor': 0,
      'discountMinor': 0,
      'taxBasisPoints': 0,
      'taxMinor': 0,
      'totalMinor': total,
      'status': 'FINALIZED',
      'paymentStatus': 'CONFIRMED_MANUAL',
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'finalizedAt': DateTime.now().toUtc().toIso8601String(),
    });
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path.replaceFirst('/api/v1', '');
    final method = options.method;
    requests.add('$method $path');
    final body = options.data is Map
        ? (options.data as Map).cast<String, Object?>()
        : <String, Object?>{};
    if (path == '/auth/login' || path == '/auth/register') {
      return _json(_session(), path == '/auth/register' ? 201 : 200);
    }
    if (path == '/auth/refresh') {
      return body['refreshToken'] == 'refresh-$tokenGeneration'
          ? _json(_session(), 200)
          : _json({'detail': 'Session expired'}, 401);
    }
    final auth = options.headers['Authorization'];
    if (expireNextAccess) {
      expireNextAccess = false;
      return _json({'detail': 'expired'}, 401);
    }
    if (auth != 'Bearer $validToken') {
      return _json({'detail': 'Not signed in'}, 401);
    }
    final parts = path.split('/').where((p) => p.isNotEmpty).toList();
    if (method == 'PUT' && path == '/studio') {
      studio = stamp({'name': body['name'], 'profile': body['profile']});
      return _json(studio, 200);
    }
    if (method == 'PUT' && parts.length == 3 && parts[0] == 'catalog') {
      final id = Uri.decodeComponent(parts[2]);
      final target = parts[1] == 'categories' ? categories : services;
      target[id] = stamp({...body, 'id': id});
      return _json(target[id], 200);
    }
    if (method == 'PUT' && parts.length == 2 && parts[0] == 'employees') {
      final id = Uri.decodeComponent(parts[1]);
      employees[id] = stamp({...body, 'id': id});
      return _json(employees[id], 200);
    }
    if (method == 'PUT' && parts.length == 3 && parts[0] == 'attendance') {
      final key = '${parts[2]}|${parts[1]}';
      attendance[key] = stamp({
        'employeeId': Uri.decodeComponent(parts[2]),
        'date': parts[1],
        'status': body['status'],
        'markedBy': 'Owner',
      });
      return _json(attendance[key], 200);
    }
    if (method == 'POST' && path == '/bills') {
      final id = body['id'] as String;
      if (bills.containsKey(id)) return _json(bills[id], 200);
      invoiceCounter++;
      bills[id] = stamp({
        ...body,
        'invoiceNumber': 'INV-2026-${invoiceCounter.toString().padLeft(6, '0')}',
        'payments': body['payments'],
        'subtotalMinor': body['totalMinor'],
        'discountMinor': 0,
        'taxMinor': 0,
        'status': 'FINALIZED',
        'paymentStatus': 'PENDING',
      });
      return _json(bills[id], 201);
    }
    if (method == 'POST' && parts.length == 5 && parts[2] == 'payments') {
      final bill = bills[Uri.decodeComponent(parts[1])]!;
      final pid = Uri.decodeComponent(parts[3]);
      bill['payments'] = [
        for (final p in bill['payments'] as List)
          (p as Map)['id'] == pid ? {...p, 'status': 'CONFIRMED_MANUAL'} : p,
      ];
      bills[parts[1]] = stamp(bill);
      return _json(bills[parts[1]], 200);
    }
    if (method == 'POST' && parts.length == 3 && parts[2] == 'void') {
      final id = Uri.decodeComponent(parts[1]);
      bills[id] = stamp({...bills[id]!, 'status': 'VOIDED', 'voidReason': body['reason']});
      return _json(bills[id], 200);
    }
    if (method == 'GET' && path == '/sync/changes') {
      final since = int.parse(options.uri.queryParameters['since'] ?? '0');
      List<Object?> after(Map<String, Map<String, Object?>> m) => [
            for (final v in m.values)
              if ((v['changeSeq'] as int) > since) v,
          ];
      return _json({
        'cursor': seq,
        'hasMore': false,
        if (studio != null && (studio!['changeSeq'] as int) > since) 'studio': studio,
        'categories': after(categories),
        'services': after(services),
        'employees': after(employees),
        'attendance': after(attendance),
        'bills': after(bills),
      }, 200);
    }
    return _json({'detail': 'No route $method $path'}, 404);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late AppDatabase db;
  late FakeServer server;
  late CloudApi api;
  late CloudStore store;
  late MemoryTokenStore tokens;

  const branding = StudioBranding(
    businessName: 'Glow Studio',
    primaryColor: Color(0xFF4F46E5),
    secondaryColor: Color(0xFF14B8A6),
  );

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await seedSampleDataIfEmpty(db);
    server = FakeServer();
    tokens = MemoryTokenStore();
    api = CloudApi(
      baseUrl: 'https://fake.example.com/',
      tokens: tokens,
      dio: Dio()..httpClientAdapter = server,
    );
    store = CloudStore(db);
    await api.login(email: 'owner@example.com', password: 'correct-horse');
  });
  tearDown(() => db.close());

  Future<FinalizedBill> localBill({bool paid = false}) {
    const haircut = CartLine(
      serviceId: 'svc_haircut',
      serviceName: 'Haircut',
      pricePaise: 30000,
      durationMinutes: 30,
      quantity: 2,
    );
    return DriftBillingRepository(db).finalizeDraft(
      cart: CartState(
        draftId: 'draft-${DateTime.now().microsecondsSinceEpoch}',
        lines: const [haircut],
        customerName: 'Asha',
        billingEmployeeId: 'emp_1',
        billingEmployeeName: 'Arun Kumar',
      ),
      studio: const StudioSnapshot(businessName: 'Glow Studio'),
      studioPrimaryColor: 0xFF4F46E5,
      payments: [
        PaymentDraft(
          id: 'pay-${DateTime.now().microsecondsSinceEpoch}',
          method: PaymentMethod.upi,
          amountPaise: 60000,
          status: paid ? PaymentStatus.confirmedManual : PaymentStatus.pending,
        ),
      ],
      actor: 'Owner',
      customerName: 'Asha',
    );
  }

  SyncService service() => SyncService(db: db, store: store, api: api);

  test('first sync uploads everything and bills get official numbers',
      () async {
    final bill = await localBill();
    final result = await service().sync(branding: branding);

    expect(server.studio?['name'], 'Glow Studio');
    expect(server.categories, hasLength(3));
    expect(server.services, hasLength(10));
    expect(server.employees.keys, contains('emp_1'));
    expect(server.bills.keys, contains(bill.id));
    expect(result.billsUploaded, 1);
    expect(result.problems, isEmpty);

    final updated = await DriftBillingRepository(db).getBill(bill.id);
    expect(updated!.provisionalRef, 'INV-2026-000001');
    expect(isOfficialInvoiceNumber(updated.provisionalRef), isTrue);
    expect(isOfficialInvoiceNumber(bill.provisionalRef), isFalse);
    expect(await store.cursor(), server.seq);

    // Nothing changed: a second sync sends nothing.
    server.requests.clear();
    final again = await service().sync(branding: branding);
    expect(again.pushed, 0);
    expect(again.billsUploaded, 0);
    expect(server.requests, ['GET /sync/changes']);
  });

  test('only changed items are pushed', () async {
    await service().sync(branding: branding);
    await DriftServiceRepository(db).upsert(
      const ServiceItem(
        id: 'svc_haircut',
        name: 'Haircut',
        category: 'Hair',
        categoryId: 'hair',
        pricePaise: 35000,
        durationMinutes: 30,
      ),
    );
    server.requests.clear();
    final result = await service().sync(branding: branding);
    expect(result.pushed, 1);
    expect(server.requests.where((r) => r.startsWith('PUT')),
        ['PUT /catalog/services/svc_haircut']);
    expect(server.services['svc_haircut']!['priceMinor'], 35000);
  });

  test('changes from another device are applied locally', () async {
    await service().sync(branding: branding);
    server.services['svc_haircut'] = server.stamp({
      ...server.services['svc_haircut']!,
      'priceMinor': 45000,
    });
    server.addRemoteBill('remote-bill-1', 45000);

    final result = await service().sync(branding: branding);
    expect(result.pulled, greaterThanOrEqualTo(2));
    final services = await DriftServiceRepository(db).listActive();
    expect(
      services.firstWhere((s) => s.id == 'svc_haircut').pricePaise,
      45000,
    );
    final remote = await DriftBillingRepository(db).getBill('remote-bill-1');
    expect(remote, isNotNull);
    expect(remote!.provisionalRef, 'INV-2026-000001');
    expect(remote.totalPaise, 45000);
    expect(remote.lines.single.serviceName, 'Haircut');
    expect(remote.paymentStatus, PaymentStatus.confirmedManual);

    // Applying the pull must not echo those changes back.
    server.requests.clear();
    final again = await service().sync(branding: branding);
    expect(again.pushed, 0);
  });

  test('payments confirmed and voids after upload are sent as actions',
      () async {
    final bill = await localBill();
    await service().sync(branding: branding);
    final repo = DriftBillingRepository(db);
    await repo.confirmPayment(bill.id, bill.payments.single.id, actor: 'Owner');
    await repo.voidBill(bill.id, reason: 'Wrong customer', actor: 'Owner');

    server.requests.clear();
    await service().sync(branding: branding);
    expect(
      server.requests,
      containsAll([
        'POST /bills/${bill.id}/payments/${bill.payments.single.id}/confirm',
        'POST /bills/${bill.id}/void',
      ]),
    );
    expect(server.bills[bill.id]!['status'], 'VOIDED');
  });

  test('an expired access token is refreshed once and the call retried',
      () async {
    server.expireNextAccess = true;
    final result = await service().sync(branding: branding);
    expect(result.problems, isEmpty);
    expect(server.requests, contains('POST /auth/refresh'));
    expect(server.studio, isNotNull);
  });

  test('server errors carry the server\'s message', () async {
    await tokens.writeRefreshToken('stale');
    final fresh = CloudApi(
      baseUrl: 'https://fake.example.com',
      tokens: tokens,
      dio: Dio()..httpClientAdapter = server,
    );
    expect(
      () => fresh.get('/studio'),
      throwsA(isA<CloudApiException>()
          .having((e) => e.isAuth, 'isAuth', isTrue)),
    );
  });
}
