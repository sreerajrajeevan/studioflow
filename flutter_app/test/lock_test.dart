import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/app/state.dart';
import 'package:studioflow/branding/studio_branding.dart';
import 'package:studioflow/core/pin_hash.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/data/providers.dart';
import 'package:studioflow/data/repositories_impl.dart';
import 'package:studioflow/data/security_store.dart';
import 'package:studioflow/main.dart';

/// Real device lock: owner + team PINs replace the old role preview.
void main() {
  group('PIN hashing', () {
    test('hash verifies only the right PIN and is salted', () {
      final a = PinHash.hash('2580', iterations: 1000);
      final b = PinHash.hash('2580', iterations: 1000);
      expect(a, isNot(b), reason: 'random salt');
      expect(PinHash.verify('2580', a), isTrue);
      expect(PinHash.verify('2581', a), isFalse);
      expect(PinHash.verify('2580', 'garbage'), isFalse);
      expect(a, isNot(contains('2580')));
    });

    test('only 4 to 6 digits are PINs', () {
      expect(PinHash.isValidPin('1234'), isTrue);
      expect(PinHash.isValidPin('123456'), isTrue);
      expect(PinHash.isValidPin('123'), isFalse);
      expect(PinHash.isValidPin('12a4'), isFalse);
      expect(() => PinHash.hash('12'), throwsArgumentError);
    });
  });

  group('security store', () {
    test('owner PIN turns the lock on; turning it off clears team PINs',
        () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final store = SecurityStore(db);
      expect(await store.isLockEnabled(), isFalse);
      await store.setOwnerPin('2580');
      await store.setStaffPin('emp_1', '1357');
      expect(await store.isLockEnabled(), isTrue);
      expect(await store.verifyOwnerPin('2580'), isTrue);
      expect(await store.verifyOwnerPin('0000'), isFalse);
      expect(await store.verifyStaffPin('emp_1', '1357'), isTrue);
      expect(await store.staffWithPins(), {'emp_1'});
      await store.disableLock();
      expect(await store.isLockEnabled(), isFalse);
      expect(await store.staffWithPins(), isEmpty);
    });
  });

  group('lock screen', () {
    Future<void> enterPin(WidgetTester tester, String pin) async {
      for (final d in pin.split('')) {
        await tester.tap(find.byKey(ValueKey('pin_key_$d')));
        await tester.pump();
      }
      await tester.tap(find.byKey(const ValueKey('pin_submit')));
      await tester.pumpAndSettle();
    }

    testWidgets('staff unlock with their PIN; owner screens stay hidden',
        (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seedSampleDataIfEmpty(db);
      final store = SecurityStore(db);
      await store.setOwnerPin('2580');
      await store.setStaffPin('emp_1', '1357');

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            lockEnabledProvider.overrideWith((ref) => true),
          ],
          child: const StudioFlowApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Who’s using StudioFlow?'), findsOneWidget);
      expect(find.byKey(const ValueKey('lock_staff_emp_1')), findsOneWidget);
      // No PIN, no tile.
      expect(find.byKey(const ValueKey('lock_staff_emp_2')), findsNothing);

      // Wrong PIN keeps the app locked.
      await tester.tap(find.byKey(const ValueKey('lock_staff_emp_1')));
      await tester.pumpAndSettle();
      await enterPin(tester, '0000');
      expect(find.text('Wrong PIN'), findsOneWidget);
      await enterPin(tester, '1357');
      // Unlock lands on the simple home; New Bill opens billing.
      expect(find.byKey(const ValueKey('home_new_bill_button')),
          findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('home_new_bill_button')));
      await tester.pumpAndSettle();
      expect(find.text("Who's billing?"), findsOneWidget);

      final container = ProviderScope.containerOf(
        tester.element(find.text("Who's billing?")),
      );
      expect(container.read(roleProvider), AppRole.staff);
      expect(container.read(actorProvider), 'Staff: Arun Kumar');

      // Owner destinations are not offered.
      await tester.tap(find.byIcon(Icons.more_horiz));
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsNothing);
      expect(find.text('Salary'), findsNothing);

      // Lock returns to the lock screen.
      await tester.tap(find.byKey(const ValueKey('lock_now')));
      await tester.pumpAndSettle();
      expect(find.text('Who’s using StudioFlow?'), findsOneWidget);

      // The owner PIN opens owner mode.
      await tester.tap(find.byKey(const ValueKey('lock_owner')));
      await tester.pumpAndSettle();
      await enterPin(tester, '2580');
      expect(container.read(roleProvider), AppRole.owner);
      expect(container.read(actorProvider), 'Owner');
    });

    testWidgets('the owner has their own card and is never a staff tile',
        (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seedSampleDataIfEmpty(db);
      final store = SecurityStore(db);
      await store.setOwnerPin('2580');
      await store.setStaffPin('emp_1', '1111');
      await store.setStaffPin('emp_2', '1357');

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            lockEnabledProvider.overrideWith((ref) => true),
            brandingProvider.overrideWith(
              (ref) => genericStudioBranding.copyWith(
                owner: const OwnerProfile(
                  name: 'Arun Kumar',
                  employeeId: 'emp_1',
                  worksAsStaff: true,
                  configured: true,
                ),
              ),
            ),
          ],
          child: const StudioFlowApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('lock_owner')), findsOneWidget);
      expect(find.text('Arun Kumar'), findsOneWidget);
      expect(find.text('Studio owner'), findsOneWidget);
      expect(find.byKey(const ValueKey('lock_staff_emp_1')), findsNothing);
      expect(find.byKey(const ValueKey('lock_staff_emp_2')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('lock_owner')));
      await tester.pumpAndSettle();
      expect(find.text('Hi Arun'), findsOneWidget);
    });
  });
}
