import 'package:drift/native.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/features/setup/welcome_screen.dart';
import 'package:studioflow/branding/studio_branding.dart';
import 'package:studioflow/data/billing_repository.dart';
import 'package:studioflow/data/cloud/cloud_store.dart';
import 'package:studioflow/data/cloud/firestore_api.dart';
import 'package:studioflow/data/cloud/sync_service.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/data/repositories_impl.dart';
import 'package:studioflow/features/billing/cart.dart';
import 'package:studioflow/features/whatsapp/whatsapp_service.dart';
import 'package:studioflow/domain/models.dart';

void main() {
  testWidgets('Firebase release accepts the owner's full 16-character invite',
      (tester) async {
    String? joined;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      return Scaffold(body: TextButton(
        onPressed: () async {
          joined = await showDialog<String>(context: context,
              builder: (_) => const JoinCodeDialog());
        }, child: const Text('Join test studio')));
    })));
    await tester.tap(find.text('Join test studio'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('join_code_field')), 'ABCD-EFGH');
    await tester.tap(find.byKey(const ValueKey('join_code_continue')));
    await tester.pumpAndSettle();
    expect(find.text('Enter the 16 letters and numbers from your invite.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('join_code_field')), 'ABCD-EFGH-JKLM-NPQR');
    await tester.tap(find.byKey(const ValueKey('join_code_continue')));
    await tester.pumpAndSettle();
    expect(joined, 'ABCDEFGHJKLMNPQR');
  }, skip: !usingFirestore);

  test('fresh team phone downloads the studio and custom bills sync once', () async {
    final cloud = FakeFirebaseFirestore();
    final ownerDb = AppDatabase.forTesting(NativeDatabase.memory());
    final staffDb = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(ownerDb.close);
    addTearDown(staffDb.close);
    await seedSampleDataIfEmpty(ownerDb);
    final ownerStore = CloudStore(ownerDb);
    final staffStore = CloudStore(staffDb);
    final owner = FirestoreApi(ownerStore, database: cloud,
        uid: 'rollout-owner', email: 'owner@example.com');
    final staff = FirestoreApi(staffStore, database: cloud,
        uid: 'rollout-staff', email: 'staff@example.com');
    final branding = genericStudioBranding.copyWith(
        businessName: 'Rollout Studio', invoicePrefix: 'ROL');

    Future<void> connect(FirestoreApi api, Map<String, dynamic> user) async {
      await api.bindLocal(user, fresh: true, opening: true);
      await api.store.saveAccount(CloudAccount(
        serverUrl: firebaseEndpoint, email: api.email,
        studioId: user['studioId'], studioName: user['studioName'],
        ownerName: user['name'], employeeId: user['employeeId'],
        role: user['role']));
    }

    await connect(owner, await owner.googleRegister(idToken: '',
        studioName: branding.businessName, profile: branding.toCloudJson()));
    final ownerSync = SyncService(db: ownerDb, store: ownerStore, api: owner);
    await ownerSync.sync(branding: branding);
    final invite = await owner.post('/employees/emp_1/invite') as Map;
    await connect(staff, await staff.join(idToken: '', code: invite['code']));
    StudioBranding? downloaded;
    final staffSync = SyncService(db: staffDb, store: staffStore, api: staff,
        owner: false, deviceId: 'staff-phone');
    await staffSync.sync(branding: genericStudioBranding,
        onStudio: (remote) async { downloaded = remote; });
    expect(downloaded?.businessName, 'Rollout Studio');
    expect((await staffDb.select(staffDb.employees).get()).map((e) => e.id),
        ['emp_1']);
    expect((await staffDb.select(staffDb.services).get()).length,
        (await ownerDb.select(ownerDb.services).get()).length);

    final cart = CartState(
      draftId: 'rollout-custom-bill', customerName: 'Demo client',
      customerPhone: '9876543210', billingEmployeeId: 'emp_1',
      billingEmployeeName: 'Demo staff',
      lines: const [CartLine(serviceId: 'custom:rollout', serviceName: 'Custom',
        pricePaise: 20000, durationMinutes: 0, quantity: 1,
        customReason: 'Family price')],
    );
    await DriftBillingRepository(staffDb).finalizeDraft(
      cart: cart, studio: const StudioSnapshot(businessName: 'Rollout Studio'),
      studioPrimaryColor: 0xFF4F46E5, payments: const [], actor: 'Demo staff');
    await WhatsappConsentStore(staffDb).save(
        draftId: cart.draftId!, phone: cart.customerPhone, india: true,
        receipt: true, offers: 'optIn', actor: 'Demo staff');
    final uploaded = await staffSync.sync(branding: branding);
    expect(uploaded.problems, isEmpty);
    expect(uploaded.billsUploaded, 1);
    await ownerSync.sync(branding: branding);

    final bill = await ownerDb.select(ownerDb.bills).getSingle();
    expect(bill.totalPaise, 20000);
    expect(bill.provisionalRef, startsWith('ROL-'));
    final line = await ownerDb.select(ownerDb.billLines).getSingle();
    expect(line.customReason, 'Family price');
    expect(line.serviceId, 'custom:rollout');
    final remote = (await cloud.collection('studios/rollout-owner/records')
        .doc('bill_${bill.id}').get()).data()!;
    expect(remote['whatsapp'], isNull,
        reason: 'The rollout build must not queue requests from hidden choices.');
    expect(remote['originDeviceId'], 'staff-phone');

    expect((await staffSync.sync(branding: branding)).billsUploaded, 0);
    await ownerSync.sync(branding: branding);
    expect(await ownerDb.select(ownerDb.bills).get(), hasLength(1));
    expect((await cloud.collection('studios/rollout-owner/records')
        .where('kind', isEqualTo: 'bills').get()).docs, hasLength(1));
  });
}
