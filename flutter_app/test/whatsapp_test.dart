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
import 'package:studioflow/features/billing/customer_details_screen.dart';
import 'package:studioflow/features/whatsapp/receipt_status.dart';
import 'package:studioflow/features/whatsapp/whatsapp_screen.dart';
import 'package:studioflow/features/whatsapp/whatsapp_service.dart';

class FakeWhatsappApi extends WhatsappApi {
  final List<String> actions = [];
  final List<Map<String, dynamic>> sent = [];
  bool connected = false;
  String state = 'delivered';
  @override
  Future<Map<String, dynamic>> call(String action,
      [Map<String, dynamic> fields = const {}]) async {
    actions.add(action);
    sent.add({'action': action, ...fields});
    return switch (action) {
      'overview' => {
          'connected': connected,
          'phone': connected ? '919000000001' : null,
          'settings': {'enabled': connected, 'autoReceipts': connected},
          'audience': connected ? 143 : 0,
          'feedback': [
            if (connected)
              {
                'rating': 'bad',
                'comment': 'Waited too long',
                'customerName': 'Anu',
                'phone': '919000000002',
                'invoiceNumber': 'INV-2027-000001'
              }
          ],
          'messages': [],
          'campaigns': []
        },
      'templates' => {
          'templates': [
            {
              'name': 'studio_bill_feedback',
              'language': 'en',
              'category': 'UTILITY',
              'text': 'Bill',
              'variables': 5,
              'header': 'DOCUMENT'
            },
            {
              'name': 'studio_offer',
              'language': 'en',
              'category': 'MARKETING',
              'text':
                  'Hello from {{1}}! {{2}} We look forward to seeing you again soon.',
              'variables': 2,
              'header': null
            },
          ],
          'standard': [
            {'name': 'studio_bill_feedback', 'status': 'APPROVED', 'category': 'UTILITY'},
            {'name': 'studio_offer', 'status': 'APPROVED', 'category': 'MARKETING'},
          ]
        },
      'previewCampaign' => {
          'id': 'c1',
          'count': 143,
          'excluded': 0,
          'preview': 'Hello'
        },
      'sendCampaign' => {'id': 'c1', 'count': 143},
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
    await tester.tap(find.text('Connect WhatsApp'));
    await tester.pumpAndSettle();
    expect(find.text('Connect this studio’s WhatsApp'), findsOneWidget);
    final phone = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Business number (optional)'));
    expect(phone.controller!.text, isEmpty);
    final token = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Business access token'));
    expect(token.obscureText, true);
    expect(find.text('9947319999'), findsNothing);
  });

  testWidgets('connecting needs only the account ID and token', (tester) async {
    final api = FakeWhatsappApi();
    await tester.pumpWidget(ProviderScope(
        overrides: [
          whatsappEnabledProvider.overrideWithValue(true),
          whatsappApiProvider.overrideWithValue(api)
        ],
        child: const MaterialApp(home: WhatsappScreen())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect WhatsApp'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'WhatsApp Business account ID'),
        '333333333');
    await tester.enterText(
        find.widgetWithText(TextField, 'Business access token'), 'test-token');
    api.connected = true;
    await tester.tap(find.text('Verify and connect'));
    await tester.pumpAndSettle();
    expect(api.sent.firstWhere((c) => c['action'] == 'connectNumber'), {
      'action': 'connectNumber',
      'phone': '',
      'businessAccountId': '333333333',
      'accessToken': 'test-token',
    });
    expect(find.text('Business number connected'), findsOneWidget);
  });

  testWidgets('one button messages every agreeing customer after a confirmation',
      (tester) async {
    tester.view.physicalSize = const Size(412, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = FakeWhatsappApi()..connected = true;
    await tester.pumpWidget(ProviderScope(
        overrides: [
          whatsappEnabledProvider.overrideWithValue(true),
          whatsappApiProvider.overrideWithValue(api)
        ],
        child: const MaterialApp(home: WhatsappScreen())));
    await tester.pumpAndSettle();
    expect(find.text('Not good · Anu'), findsOneWidget);
    expect(find.textContaining('Waited too long'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextField, 'Your message'), '20% off this weekend.');
    await tester.tap(find.text('Send to all 143 customers'));
    // The page shows a progress bar behind the dialog, so it never settles.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(api.actions, isNot(contains('sendCampaign')));
    await tester.tap(find.text('Send 143 messages'));
    await tester.pumpAndSettle();
    final preview =
        api.sent.firstWhere((c) => c['action'] == 'previewCampaign');
    expect(preview['everyone'], true);
    expect(preview.containsKey('phones'), false);
    expect((preview['values'] as List).last, '20% off this weekend.');
    expect(api.actions.where((a) => a == 'sendCampaign'), hasLength(1));
  });

  testWidgets('the bill message is ticked for a new customer and can be refused',
      (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(ProviderScope(
        overrides: [
          whatsappEnabledProvider.overrideWithValue(true),
          whatsappConsentProvider.overrideWithValue(WhatsappConsentStore(db)),
        ],
        child: const MaterialApp(
            home: Scaffold(body: CustomerDetailsScreen()))));
    await tester.pumpAndSettle();
    final box = find.byKey(const ValueKey('whatsapp_receipt_consent'));
    await tester.scrollUntilVisible(box, 200,
        scrollable: find.byType(Scrollable).first);
    expect(tester.widget<CheckboxListTile>(box).value, true);
    await tester.ensureVisible(box);
    await tester.tap(box);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(box).value, false);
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
