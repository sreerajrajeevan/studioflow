import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/app/state.dart';
import 'package:studioflow/branding/studio_branding.dart';
import 'package:studioflow/data/billing_repository.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/data/providers.dart';
import 'package:studioflow/data/repositories_impl.dart';
import 'package:studioflow/data/security_store.dart';
import 'package:studioflow/data/cloud/sync_controller.dart';
import 'package:studioflow/features/setup/welcome_screen.dart';
import 'package:studioflow/data/cloud/device_gate.dart';
import 'package:studioflow/features/admin/admin_console_screen.dart';
import 'package:studioflow/domain/models.dart';
import 'package:studioflow/domain/repositories.dart';
import 'package:studioflow/features/billing/cart.dart';
import 'package:studioflow/main.dart';

/// Design-review renders (not part of the test suite). Run with:
///   flutter test --update-goldens tool/preview_shots_test.dart
/// Output: tool/shots/*.png, rendered from the real widgets.
void main() {
  setUpAll(() async {
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    if (flutterRoot == null) return;
    final fontsDir = '$flutterRoot/bin/cache/artifacts/material_fonts';
    Future<void> load(String family, String file) async {
      final f = File('$fontsDir/$file');
      if (await f.exists()) {
        final loader = FontLoader(family)
          ..addFont(Future.value(ByteData.view((await f.readAsBytes()).buffer)));
        await loader.load();
      }
    }

    await load('Roboto', 'Roboto-Regular.ttf');
    await load('Roboto', 'Roboto-Medium.ttf');
    await load('Roboto', 'Roboto-Bold.ttf');
    await load('MaterialIcons', 'MaterialIcons-Regular.otf');
  });

  final salon = genericStudioBranding.copyWith(
    businessName: 'Urban Edge Salon',
    tagline: 'Hair · Beauty · Spa',
    businessType: BusinessType.unisexParlour,
    staffTerm: 'Stylist',
    customerTerm: 'Client',
  );

  Future<AppDatabase> seeded({bool bills = true}) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await seedSampleDataIfEmpty(db);
    if (bills) {
      final repo = DriftBillingRepository(db);
      final services = await DriftServiceRepository(db).listActive();
      final people = ['Ananya R', 'Kiran M', 'Rahul S', 'Meera P', 'Joel T'];
      for (var i = 0; i < 5; i++) {
        final a = services[i % services.length];
        final b = services[(i * 3 + 1) % services.length];
        final cart = CartState(
          draftId: 'draft-preview-$i',
          customerName: people[i],
          customerPhone: '98765432${10 + i}',
          billingEmployeeId: 'emp_${i % 3 + 1}',
          billingEmployeeName: ['Arun Kumar', 'Vijay Menon', 'Rahul Nair'][i % 3],
          lines: [
            CartLine(
              serviceId: a.id,
              serviceName: a.name,
              pricePaise: a.pricePaise,
              durationMinutes: a.durationMinutes,
              quantity: 1 + i % 2,
            ),
            CartLine(
              serviceId: b.id,
              serviceName: b.name,
              pricePaise: b.pricePaise,
              durationMinutes: b.durationMinutes,
              quantity: 1,
            ),
          ],
        );
        await repo.finalizeDraft(
          cart: cart,
          studio: const StudioSnapshot(businessName: 'Urban Edge Salon'),
          studioPrimaryColor: 0xFF4F46E5,
          payments: [
            PaymentDraft(
              id: 'pay-$i',
              method: PaymentMethod.values[i % 3],
              amountPaise: cart.totals.totalPaise,
              status: i == 2 ? PaymentStatus.pending : PaymentStatus.confirmedManual,
            ),
          ],
          actor: 'Owner',
          customerName: people[i],
        );
      }
    }
    return db;
  }

  Future<void> pumpApp(
    WidgetTester tester,
    AppDatabase db,
    StudioBranding branding,
    Size size, {
    bool setup = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          brandingProvider.overrideWith((ref) => branding),
          setupRequiredProvider.overrideWith((ref) => setup),
        ],
        child: const StudioFlowApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> shot(WidgetTester tester, String name) async {
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('shots/$name.png'),
    );
  }

  Future<void> toServices(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('employee_card_emp_1')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('customer_name_field')), 'Ajay Kumar');
    await tester.enterText(
        find.byKey(const ValueKey('customer_phone_field')), '98765 43210');
    await tester.tap(find.byKey(const ValueKey('continue_to_billing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('service_tile_svc_haircut')));
    await tester.tap(find.byKey(const ValueKey('service_tile_svc_beard_trim')));
    await tester.pumpAndSettle();
  }

  const phone = Size(390, 844);
  const tablet = Size(1280, 800);

  testWidgets('01 setup — studio', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await pumpApp(tester, db, genericStudioBranding, phone, setup: true);
    await tester.enterText(
        find.byKey(const ValueKey('setup_name_field')), 'Urban Edge Salon');
    await tester.tap(find.byKey(const ValueKey('business_type_unisexParlour')));
    await shot(tester, '01_setup_studio');
    await tester.tap(find.byKey(const ValueKey('setup_next')));
    await shot(tester, '02_setup_look');
    await tester.tap(find.byKey(const ValueKey('setup_next')));
    await shot(tester, '03_setup_details');
    await tester.tap(find.byKey(const ValueKey('setup_next')));
    await shot(tester, '04_setup_start');
  });

  testWidgets('05 setup tablet', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await pumpApp(tester, db, genericStudioBranding, tablet, setup: true);
    await tester.enterText(
        find.byKey(const ValueKey('setup_name_field')), 'Iron Temple Gym');
    await tester.tap(find.byKey(const ValueKey('business_type_fitness')));
    await tester.tap(find.byKey(const ValueKey('setup_next')));
    await shot(tester, '05_setup_tablet_look');
  });

  testWidgets('06 who is billing', (tester) async {
    await pumpApp(tester, await seeded(), salon, phone);
    await shot(tester, '06_phone_who_bills');
  });

  const ownerArun = OwnerProfile(
    name: 'Arun Kumar',
    employeeId: 'emp_1',
    worksAsStaff: true,
    configured: true,
  );

  testWidgets('17 owner who bills', (tester) async {
    await pumpApp(tester, await seeded(),
        dpoiseDemoBranding.copyWith(owner: ownerArun), phone);
    await shot(tester, '17_phone_owner_who_bills');
  });

  testWidgets('18 owner lock', (tester) async {
    final db = await seeded(bills: false);
    final store = SecurityStore(db);
    await store.setOwnerPin('2580');
    await store.setStaffPin('emp_1', '1111');
    await store.setStaffPin('emp_2', '1357');
    await store.setStaffPin('emp_3', '2468');
    tester.view.physicalSize = phone;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          brandingProvider.overrideWith(
              (ref) => dpoiseDemoBranding.copyWith(owner: ownerArun)),
          setupRequiredProvider.overrideWith((ref) => false),
          lockEnabledProvider.overrideWith((ref) => true),
        ],
        child: const StudioFlowApp(),
      ),
    );
    await tester.pumpAndSettle();
    await shot(tester, '18_phone_lock_owner');
  });

  testWidgets('19 welcome and counter', (tester) async {
    tester.view.physicalSize = phone;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider
              .overrideWithValue(AppDatabase.forTesting(NativeDatabase.memory())),
          brandingProvider.overrideWith((ref) => dpoiseDemoBranding),
          setupRequiredProvider.overrideWith((ref) => true),
          onlineSignInAvailableProvider.overrideWithValue(true),
        ],
        child: const StudioFlowApp(),
      ),
    );
    await tester.pumpAndSettle();
    await shot(tester, '19_phone_welcome');

    final db = await seeded(bills: false);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          brandingProvider.overrideWith(
              (ref) => dpoiseDemoBranding.copyWith(owner: ownerArun)),
          setupRequiredProvider.overrideWith((ref) => false),
          lockEnabledProvider.overrideWith((ref) => true),
          counterModeProvider.overrideWith((ref) => true),
        ],
        child: const StudioFlowApp(),
      ),
    );
    await tester.pumpAndSettle();
    await shot(tester, '20_phone_counter');
  });

  testWidgets('21 gate and admin', (tester) async {
    tester.view.physicalSize = phone;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    Future<void> gate(GateState state, String name) async {
      final db = await seeded(bills: false);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            brandingProvider.overrideWith((ref) => dpoiseDemoBranding),
            setupRequiredProvider.overrideWith((ref) => false),
            deviceGateProvider.overrideWith((ref) => _FixedGate(ref, state)),
          ],
          child: const StudioFlowApp(),
        ),
      );
      await tester.pumpAndSettle();
      await shot(tester, name);
    }

    await gate(GateState.locked, '21_phone_locked');
    await gate(GateState.needsInternet, '22_phone_turn_on_internet');

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider
              .overrideWithValue(AppDatabase.forTesting(NativeDatabase.memory())),
          brandingProvider.overrideWith((ref) => dpoiseDemoBranding),
          adminApiProvider.overrideWithValue(_FakeAdminApi()),
        ],
        child: const MaterialApp(home: AdminConsoleScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await shot(tester, '23_phone_admin');
  });

  testWidgets('07 phone billing', (tester) async {
    await pumpApp(tester, await seeded(), salon, phone);
    await toServices(tester);
    await shot(tester, '07_phone_billing');
  });

  testWidgets('08 tablet billing', (tester) async {
    await pumpApp(tester, await seeded(), salon, tablet);
    await toServices(tester);
    await shot(tester, '08_tablet_billing');
  });

  testWidgets('09 tablet dashboard', (tester) async {
    await pumpApp(tester, await seeded(), salon, tablet);
    await tester.tap(find.text('Dashboard').first);
    await shot(tester, '09_tablet_dashboard');
  });

  testWidgets('10 phone dashboard dark', (tester) async {
    await pumpApp(tester, await seeded(), dpoiseDemoBranding, phone);
    await tester.tap(find.text('Dashboard').first);
    await shot(tester, '10_phone_dashboard_dark');
  });

  testWidgets('11 phone reports', (tester) async {
    await pumpApp(tester, await seeded(), salon, phone);
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
    await shot(tester, '11_phone_more');
    await tester.tap(find.text('Reports'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report_period_today')));
    await shot(tester, '12_phone_reports');
  });

  testWidgets('13 tablet settings', (tester) async {
    await pumpApp(tester, await seeded(bills: false), salon, tablet);
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await shot(tester, '13_tablet_settings');
    await tester.drag(find.byType(ListView).first, const Offset(0, -900));
    await shot(tester, '14_tablet_settings_appearance');
  });

  testWidgets('15 tablet dark billing', (tester) async {
    await pumpApp(tester, await seeded(), dpoiseDemoBranding, tablet);
    await toServices(tester);
    await shot(tester, '15_tablet_billing_dark');
  });

  testWidgets('16 tablet history', (tester) async {
    await pumpApp(tester, await seeded(), salon, tablet);
    await tester.tap(find.text('History').first);
    await shot(tester, '16_tablet_history');
  });
}

/// Shows one gate screen, whatever happens.
class _FixedGate extends DeviceGateController {
  _FixedGate(super.ref, GateState fixed) {
    state = fixed;
  }

  @override
  DeviceLease get lease => const DeviceLease(
        locked: true,
        message: 'This studio is locked. Contact admin to continue using the app.',
        contact: '+91 98470 12345 · sree@studioflow.app',
      );

  @override
  void evaluate() {}
}

class _FakeAdminApi extends AdminApi {
  _FakeAdminApi() : super(baseUrl: 'https://api.example.com') {
    email = 'sree@studioflow.app';
  }

  @override
  bool get signedIn => true;

  @override
  Future<List<AdminStudio>> studios() async => [
        AdminStudio(
          id: '1', name: 'D POISE Groom Studio', ownerName: 'Arun Kumar',
          ownerEmail: 'arun.dpoise@gmail.com', activeTeam: 4,
          createdAt: DateTime(2026, 11, 2), lastSignIn: DateTime(2026, 12, 11)),
        AdminStudio(
          id: '2', name: 'Glow Ladies Parlour', ownerName: 'Priya Nair',
          ownerEmail: 'priya.glow@gmail.com', activeTeam: 3,
          createdAt: DateTime(2026, 11, 20), lastSignIn: DateTime(2026, 12, 9),
          locked: true, lockReason: 'Subscription unpaid. Contact admin to continue using the app.'),
        AdminStudio(
          id: '3', name: 'Sharp Cuts Unisex', ownerName: 'Rahul Menon',
          ownerEmail: 'rahul.sharp@gmail.com', activeTeam: 6,
          createdAt: DateTime(2026, 12, 1), lastSignIn: DateTime(2026, 12, 12)),
      ];
}
