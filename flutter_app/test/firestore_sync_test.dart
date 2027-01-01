import 'package:drift/native.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/core/studio_time.dart';
import 'package:studioflow/data/cloud/cloud_api.dart';
import 'package:studioflow/data/cloud/cloud_store.dart';
import 'package:studioflow/data/cloud/firestore_api.dart';
import 'package:studioflow/data/cloud/sync_service.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/branding/studio_branding.dart';

void main() {
  test(
    'owner publishes once, staff joins, syncs only their work and loses access',
    () async {
      final db = FakeFirebaseFirestore();
      FirestoreApi device(String uid) {
        final local = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(local.close);
        return FirestoreApi(
          CloudStore(local),
          database: db,
          uid: uid,
          email: '$uid@example.com',
        );
      }

      Future<void> connect(FirestoreApi api, Map<String, dynamic> user) async {
        await api.bindLocal(user, fresh: true, opening: true);
        await api.store.saveAccount(
          CloudAccount(
            serverUrl: firebaseEndpoint,
            email: api.email,
            studioId: user['studioId'],
            studioName: user['studioName'],
            ownerName: user['name'],
            employeeId: user['employeeId'],
            role: user['role'],
          ),
        );
      }

      final owner = device('owner');
      final staff = device('stylist');
      final brand = genericStudioBranding.copyWith(
        businessName: 'Test Studio',
        invoicePrefix: 'TS',
      );
      final registration = await owner.googleRegister(
        idToken: '',
        studioName: brand.businessName,
        profile: brand.toCloudJson(),
      );
      await connect(owner, registration);
      await owner.put('/studio', SyncService.studioPayload(brand));
      await owner.put('/catalog/categories/c', {
        'name': 'Hair',
        'active': true,
      });
      await owner.put('/catalog/services/h', {
        'categoryId': 'c',
        'name': 'Cut',
        'priceMinor': 25000,
      });
      for (final e in ['e1', 'e2']) {
        await owner.put('/employees/$e', {
          'name': e,
          'active': true,
          'salaryMinor': 2000000,
        });
      }
      await owner.put('/attendance/${StudioTime.todayKey()}/e2', {'status': 'PRESENT'});
      final invitation = await owner.post('/employees/e1/invite');
      final code = invitation['code'] as String;
      expect(code.replaceAll('-', '').length, 16);
      final joined = await staff.join(idToken: '', code: code.toLowerCase());
      expect(joined['role'], 'STAFF');
      await connect(staff, joined);
      await expectLater(
        device('stranger').join(idToken: '', code: code),
        throwsA(isA<CloudApiException>()),
      );
      final data = await staff.get('/sync/changes', query: {'since': 0});
      expect(data['studio']['name'], 'Test Studio');
      expect(data['employees'], hasLength(1));
      expect(data['employees'].single['id'], 'e1');
      expect(data['services'].single['priceMinor'], 25000);
      expect(data['attendance'], isNull);
      expect(
        (await staff.get(
          '/sync/changes',
          query: {'since': data['cursor']},
        ))['studio'],
        isNull,
      );
      await staff.put('/attendance/${StudioTime.todayKey()}/e1', {'status': 'PRESENT'});
      final bill = <String, dynamic>{
        'id': 'b1',
        'billingEmployeeId': 'e1',
        'createdAt': '2026-12-25T10:00:00Z',
        'lines': [
          {
            'priceMinor': 25000,
            'quantity': 1,
            'serviceId': 'h',
            'serviceName': 'Cut',
          },
        ],
        'discountPercent': 0,
        'flatDiscountMinor': 0,
        'taxBasisPoints': 0,
        'totalMinor': 25000,
        'payments': [
          {
            'id': 'p',
            'status': 'PENDING',
            'method': 'UPI',
            'amountMinor': 25000,
          },
        ],
      };
      final first = await staff.post('/bills', bill);
      expect(first['invoiceNumber'], 'TS-2026-000001');
      expect(
        (await staff.post('/bills', bill))['invoiceNumber'],
        first['invoiceNumber'],
      );
      expect(
        (await owner.post('/bills', {...bill, 'id': 'b2'}))['invoiceNumber'],
        'TS-2026-000002',
      );
      await staff.post('/bills/b1/payments/p/confirm');
      await owner.post('/bills/b1/void', {'reason': 'Mistake'});
      final changes = await owner.get('/sync/changes', query: {'since': 0});
      expect(changes['attendance'], hasLength(2));
      final updated = (changes['bills'] as List).singleWhere(
        (row) => row['id'] == 'b1',
      );
      expect(updated['status'], 'VOIDED');
      expect(updated['paymentStatus'], 'CONFIRMED_MANUAL');
      await expectLater(
        staff.post('/bills', {...bill, 'id': 'wrong', 'totalMinor': 1}),
        throwsA(isA<CloudApiException>()),
      );
      await expectLater(
        owner.bindLocal(joined, fresh: false, opening: true),
        throwsA(isA<CloudApiException>()),
      );
      await owner.delete('/employees/e1/access');
      expect((await staff.get('/device/status'))['access'], 'REMOVED');
    },
  );
}
