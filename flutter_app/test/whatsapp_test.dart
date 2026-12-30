import 'package:drift/native.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/app/state.dart';
import 'package:studioflow/branding/studio_branding.dart';
import 'package:studioflow/data/billing_repository.dart';
import 'package:studioflow/data/cloud/cloud_store.dart';
import 'package:studioflow/data/cloud/firestore_api.dart';
import 'package:studioflow/data/cloud/sync_service.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/domain/models.dart';
import 'package:studioflow/features/billing/cart.dart';
import 'package:studioflow/features/whatsapp/receipt_status.dart';
import 'package:studioflow/features/whatsapp/whatsapp_screen.dart';
import 'package:studioflow/features/whatsapp/whatsapp_service.dart';

class FakeWhatsappApi extends WhatsappApi {
  final List<String> actions = [];
  String state = 'delivered';
  @override
  Future<Map<String, dynamic>> call(String action,
      [Map<String, dynamic> fields = const {}]) async {
    actions.add(action);
    return switch (action) {
      'overview' => {
          'connected': false,
          'settings': {'enabled': false, 'autoReceipts': false},
          'messages': [],
          'campaigns': []
        },
      'contacts' => {'contacts': [], 'next': null},
      'receiptStatus' => {
          'message': {'state': state}
        },
      _ => {'ok': true},
    };
  }
}

void main() {
  test(
      'WhatsApp numbers use the studio country and require + for international studios',
      () {
    expect(whatsappPhone('9876543210', india: true), '919876543210');
    expect(whatsappPhone('+91 98765 43210', india: true), '919876543210');
    expect(whatsappPhone('07700900123', india: false), isNull);
    expect(whatsappPhone('+44 7700 900123', india: false), '447700900123');
    expect(whatsappPhone('+0 9876543210', india: false), isNull);
  });

  group('receipt choices', () {
    late AppDatabase db;
    late WhatsappConsentStore store;
    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      store = WhatsappConsentStore(db);
    });
    tearDown(() => db.close());

    Future<void> save(
            {String phone = '9876543210',
            bool receipt = true,
            String offers = 'unchanged'}) =>
        store.save(
            draftId: 'draft-test',
            phone: phone,
            india: true,
            receipt: receipt,
            offers: offers,
            actor: 'Owner');

    Future<BillRow> finalize({String phone = '9876543210'}) async {
      await DriftBillingRepository(db).finalizeDraft(
          cart: CartState(
              draftId: 'draft-test',
              customerName: 'Test customer',
              customerPhone: phone,
              lines: const [
                CartLine(
                    serviceId: 'cut',
                    serviceName: 'Haircut',
                    pricePaise: 10000,
                    durationMinutes: 20,
                    quantity: 1)
              ]),
          studio: const StudioSnapshot(businessName: 'Test Studio'),
          studioPrimaryColor: 0,
          payments: const [],
          actor: 'Owner');
      return db.select(db.bills).getSingle();
    }

    test(
        'receipt choice persists independently and never defaults to promotional opt-in',
        () async {
      await save();
      final c = await WhatsappConsentStore(db).load('draft-test');
      expect(c!['phone'], '919876543210');
      expect(c['receipt'], true);
      expect(c['offers'], 'unchanged');
      expect(c['capturedAt'], isNotEmpty);
    });
    test('unchanged draft preserves original permission time', () async {
      await save();
      final first = await store.load('draft-test');
      await save();
      expect((await store.load('draft-test'))!['capturedAt'],
          first!['capturedAt']);
    });
    test('switching off unsubmitted choices removes that draft permission',
        () async {
      await save();
      await save(receipt: false);
      expect(await store.load('draft-test'), isNull);
    });
    test('invalid or absent phones cannot receive consent flags', () async {
      await expectLater(save(phone: '123'), throwsArgumentError);
      await expectLater(save(phone: ''), throwsArgumentError);
    });
    test('a different customer number cannot inherit a draft permission',
        () async {
      await save();
      expect(await store.forBill(await finalize(phone: '9123456789')), isNull);
    });
    test('the matching finalized bill keeps its explicit receipt request',
        () async {
      await save();
      expect((await store.forBill(await finalize()))!['receipt'], true);
    });
    test('a historical bill has no messaging permission', () async {
      expect(await store.forBill(await finalize()), isNull);
    });
    test('a bill voided before its first sync cannot request a receipt',
        () async {
      await save();
      final bill = await finalize();
      expect(await store.forBill(bill.copyWith(status: 'voided')), isNull);
    });
    test('original Firebase bill upload carries the saved permission once',
        () async {
      await save(offers: 'optIn');
      final bill = await finalize();
      final cloud = FakeFirebaseFirestore();
      final cloudStore = CloudStore(db);
      final api = FirestoreApi(cloudStore,
          database: cloud, uid: 'owner', email: 'owner@example.com');
      final brand = genericStudioBranding.copyWith(businessName: 'Test Studio');
      final user = await api.googleRegister(
          idToken: '', studioName: 'Test Studio', profile: brand.toCloudJson());
      await api.bindLocal(user, fresh: true, opening: true);
      await cloudStore.saveAccount(const CloudAccount(
          serverUrl: firebaseEndpoint,
          email: 'owner@example.com',
          studioId: 'owner',
          studioName: 'Test Studio',
          ownerName: 'Owner'));
      final sync = SyncService(db: db, store: cloudStore, api: api,
          whatsappEnabled: true);
      await sync.sync(branding: brand);
      final remote = (await cloud
              .collection('studios/owner/records')
              .doc('bill_${bill.id}')
              .get())
          .data()!;
      expect(remote['whatsapp']['receipt'], true);
      expect(remote['whatsapp']['offers'], 'optIn');
      expect(remote['whatsapp']['phone'], '919876543210');
      await sync.sync(branding: brand);
      expect((await cloud.collection('studios/owner/records').get()).docs,
          hasLength(1));
    });
  });

  testWidgets(
      'each owner can configure their own number without a shared D POISE default',
      (tester) async {
    final api = FakeWhatsappApi();
    await tester.pumpWidget(ProviderScope(
        overrides: [whatsappEnabledProvider.overrideWithValue(true),
          whatsappApiProvider.overrideWithValue(api)],
        child: const MaterialApp(home: WhatsappScreen())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect business number'));
    await tester.pumpAndSettle();
    expect(find.text('Connect this studio’s WhatsApp'), findsOneWidget);
    final phone = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Business number with country code'));
    expect(phone.controller!.text, isEmpty);
    final token = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Business access token'));
    expect(token.obscureText, true);
    expect(find.text('9947319999'), findsNothing);
  });

  testWidgets('staff have no campaign controls and make no owner API request',
      (tester) async {
    final api = FakeWhatsappApi();
    await tester.pumpWidget(ProviderScope(overrides: [
      roleProvider.overrideWith((ref) => AppRole.staff),
      whatsappApiProvider.overrideWithValue(api)
    ], child: const MaterialApp(home: WhatsappScreen())));
    await tester.pumpAndSettle();
    expect(find.text('Only the owner can manage WhatsApp.'), findsOneWidget);
    expect(api.actions, isEmpty);
  });
  testWidgets('receipt status distinguishes delivery from read',
      (tester) async {
    final api = FakeWhatsappApi();
    await tester.pumpWidget(ProviderScope(
        overrides: [whatsappEnabledProvider.overrideWithValue(true),
          whatsappApiProvider.overrideWithValue(api)],
        child: const MaterialApp(
            home: Scaffold(body: WhatsappReceiptStatus(billId: 'b1')))));
    await tester.pumpAndSettle();
    expect(find.text('Delivered'), findsOneWidget);
    api.state = 'read';
    await tester.tap(find.byTooltip('Refresh receipt status'));
    await tester.pumpAndSettle();
    expect(find.text('Read'), findsOneWidget);
  });
  testWidgets('disabled release never calls the messaging backend', (tester) async {
    final api = FakeWhatsappApi();
    await tester.pumpWidget(ProviderScope(overrides: [
      whatsappEnabledProvider.overrideWithValue(false),
      whatsappApiProvider.overrideWithValue(api),
    ], child: const MaterialApp(home: WhatsappScreen())));
    await tester.pumpAndSettle();
    expect(find.text('WhatsApp is not enabled in this version.'), findsOneWidget);
    expect(api.actions, isEmpty);
    await tester.pumpWidget(ProviderScope(overrides: [
      whatsappEnabledProvider.overrideWithValue(false),
      whatsappApiProvider.overrideWithValue(api),
    ], child: const MaterialApp(home: Scaffold(
      body: WhatsappReceiptStatus(billId: 'disabled')))));
    await tester.pumpAndSettle();
    expect(find.text('WhatsApp receipt'), findsNothing);
    expect(api.actions, isEmpty);
  });
}
