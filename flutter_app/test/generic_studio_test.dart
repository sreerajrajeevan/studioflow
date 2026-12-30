import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/app/state.dart';
import 'package:studioflow/branding/studio_branding.dart';
import 'package:studioflow/core/currency.dart';
import 'package:studioflow/core/phone_validation.dart';
import 'package:studioflow/core/price_parse.dart';
import 'package:studioflow/core/theme.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/data/providers.dart';
import 'package:studioflow/data/repositories_impl.dart';
import 'package:studioflow/domain/models.dart';
import 'package:studioflow/features/billing/invoice_document.dart';
import 'package:studioflow/features/dashboard/dashboard_screen.dart';
import 'package:studioflow/features/reports/report_data.dart';
import 'package:studioflow/features/reports/reports_screen.dart';
import 'package:studioflow/features/settings/settings_screen.dart';
import 'package:studioflow/features/setup/starter_menus.dart';
import 'package:studioflow/main.dart';
import 'test_database.dart';

/// Generic-studio release: customisation model, currencies, terminology,
/// starter menus, first-run setup, real dashboard/report figures.
void main() {
  tearDown(() => ActiveCurrency.set('INR'));

  group('currency', () {
    test('INR keeps Indian grouping and the rupee symbol', () {
      final inr = currencyFor('INR');
      expect(formatMoney(123456700, spec: inr), '₹12,34,567');
      expect(formatMoney(29950, spec: inr), '₹299.50');
      expect(formatMoney(-5000, spec: inr), '-₹50');
    });

    test('other currencies use thousands grouping and their symbol', () {
      expect(formatMoney(123456700, spec: currencyFor('USD')), r'$1,234,567');
      expect(formatMoney(100, spec: currencyFor('GBP')), '£1');
      expect(formatMoney(250000, spec: currencyFor('AED')), 'AED 2,500');
      expect(formatMoney(9900, spec: currencyFor('SEK')), '99 kr');
    });

    test('unknown codes fall back to INR', () {
      expect(currencyFor('XYZ').code, 'INR');
      expect(currencyFor(null).code, 'INR');
    });

    test('PDF-safe symbols avoid glyphs the PDF fonts lack', () {
      expect(formatMoney(30000, spec: currencyFor('INR'), pdfSafe: true),
          'Rs. 300');
      expect(formatMoney(30000, spec: currencyFor('USD'), pdfSafe: true),
          r'$300');
    });

    test('the active currency drives the app formatter and price input', () {
      ActiveCurrency.set('USD');
      expect(formatMoney(150000), r'$1,500');
      expect(parseInrToPaise(r'$1,500.25'), 150025);
      expect(currencySymbol(), r'$');
    });
  });

  group('terminology', () {
    test('defaults reproduce the original app wording', () {
      const terms = StudioTerms();
      expect(terms.staffPlural, 'Employees');
      expect(terms.servicePlural, 'Services');
      expect(terms.customer, 'Customer');
      expect(terms.aStaff, 'an employee');
    });

    test('plurals for the offered term lists', () {
      expect(pluralize('Class'), 'Classes');
      expect(pluralize('Staff'), 'Staff');
      expect(pluralize('Pet parent'), 'Pet parents');
      expect(pluralize('Therapy'), 'Therapies');
      expect(pluralize('Stylist'), 'Stylists');
      expect(const StudioTerms(staff: 'Stylist').aStaff, 'a stylist');
    });

    test('business types supply sensible defaults', () {
      expect(BusinessType.fitness.defaultCustomerTerm, 'Member');
      expect(BusinessType.yoga.defaultServiceTerm, 'Class');
      expect(BusinessType.mensParlour.defaultStaffTerm, 'Barber');
      expect(BusinessType.ladiesParlour.defaultStaffTerm, 'Beautician');
      expect(BusinessType.unisexParlour.defaultStaffTerm, 'Stylist');
      for (final type in BusinessType.values) {
        expect(type.label, isNotEmpty);
        expect(starterMenuFor(type), isNotEmpty, reason: type.name);
      }
    });

    test('studios saved with the old salon types still load', () {
      expect(BusinessType.fromName('barbershop'), BusinessType.mensParlour);
      expect(BusinessType.fromName('salon'), BusinessType.unisexParlour);
      expect(BusinessType.fromName('ladiesParlour'),
          BusinessType.ladiesParlour);
      expect(BusinessType.fromName('nope'), isNull);
      expect(BusinessType.values.map((t) => t.name),
          isNot(containsAll(['salon', 'barbershop'])));
      expect(
        genericStudioBranding
            .withPreferencesJson({'businessType': 'barbershop'}).businessType,
        BusinessType.mensParlour,
      );
    });
  });

  group('studio customisation persistence', () {
    test('preferences round-trip through the repository', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = DriftStudioConfigRepository(db);
      final branding = genericStudioBranding.copyWith(
        businessName: 'Iron Temple',
        currencyCode: 'USD',
        businessType: BusinessType.fitness,
        staffTerm: 'Trainer',
        customerTerm: 'Member',
        serviceTerm: 'Session',
        taxName: 'Sales tax',
        taxIdLabel: 'Tax ID',
        taxRatesBp: const [0, 725],
        defaultTaxBp: 725,
        phoneFormat: PhoneFormat.international,
        requireCustomerPhone: false,
        followSystemTheme: true,
      );
      await repo.save(branding);
      final loaded = (await repo.load())!;
      expect(loaded.businessName, 'Iron Temple');
      expect(loaded.currencyCode, 'USD');
      expect(loaded.businessType, BusinessType.fitness);
      expect(loaded.terms.staffPlural, 'Trainers');
      expect(loaded.customerTerm, 'Member');
      expect(loaded.serviceTerm, 'Session');
      expect(loaded.taxName, 'Sales tax');
      expect(loaded.taxIdLabel, 'Tax ID');
      expect(loaded.taxRatesBp, [0, 725]);
      expect(loaded.defaultTaxBp, 725);
      expect(loaded.phoneFormat, PhoneFormat.international);
      expect(loaded.requireCustomerPhone, isFalse);
      expect(loaded.themePreference, ThemePreference.system);
    });

    test('a profile saved before preferences existed loads with defaults',
        () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = DriftStudioConfigRepository(db);
      await repo.save(dpoiseDemoBranding);
      await (db.delete(db.syncMetadata)
            ..where((t) =>
                t.key.equals(DriftStudioConfigRepository.preferencesKey)))
          .go();
      final loaded = (await repo.load())!;
      expect(loaded.businessName, 'D POISE');
      expect(loaded.terms.staffPlural, 'Employees');
      expect(loaded.taxRatesBp, StudioBranding.defaultTaxRatesBp);
    });

    test('corrupt preference values are ignored, not fatal', () {
      final b = genericStudioBranding.withPreferencesJson({
        'businessType': 'spaceship',
        'taxRatesBp': ['x', -5, 99999],
        'defaultTaxBp': 'lots',
        'staffTerm': '',
      });
      expect(b.businessType, BusinessType.other);
      expect(b.taxRatesBp, StudioBranding.defaultTaxRatesBp);
      expect(b.defaultTaxBp, 0);
      expect(b.staffTerm, 'Employee');
    });

    test('copyWith can clear nullable fields', () {
      final b = dpoiseDemoBranding.copyWith(tagline: null, logoAssetPath: null);
      expect(b.tagline, isNull);
      expect(b.logoAssetPath, isNull);
      expect(b.copyWith().invoiceFooter, dpoiseDemoBranding.invoiceFooter);
    });
  });

  group('starter menus', () {
    test('seeding adds the menu once and never duplicates', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final expected = starterMenuFor(BusinessType.nails)
          .fold<int>(0, (n, c) => n + c.items.length);
      final added = await seedStarterMenu(
        db,
        BusinessType.nails,
        currencyCode: 'INR',
      );
      expect(added, expected);
      final again = await seedStarterMenu(
        db,
        BusinessType.nails,
        currencyCode: 'INR',
      );
      expect(again, 0);
      final services = await DriftServiceRepository(db).listActive();
      expect(services, hasLength(expected));
    });

    test('every business type seeds cleanly into an empty catalog', () async {
      for (final type in BusinessType.values) {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final added = await seedStarterMenu(db, type, currencyCode: 'GBP');
        expect(added, greaterThan(0), reason: type.name);
        await db.close();
      }
    });

    test('prices convert to friendly amounts in other currencies', () {
      expect(starterPriceMinor(400, 'INR'), 40000);
      final usd = starterPriceMinor(400, 'USD');
      expect(usd, greaterThan(0));
      expect(usd % 100, 0, reason: 'whole units');
      expect(starterPriceMinor(0, 'USD'), 0);
    });
  });

  group('phone rules', () {
    test('international numbers: 7–15 digits, optional +', () {
      expect(normalizeInternationalPhone('+44 20 7946 0958'), '+442079460958');
      expect(normalizeInternationalPhone('(415) 555-0132'), '4155550132');
      expect(normalizeInternationalPhone('12345'), isNull);
      expect(normalizeInternationalPhone('abc1234567'), isNull);
    });
  });

  group('sales summary', () {
    FinalizedBill bill(
      String id, {
      required int total,
      required DateTime at,
      FinalizedBillStatus status = FinalizedBillStatus.finalized,
      PaymentStatus payment = PaymentStatus.confirmedManual,
      PaymentMethod method = PaymentMethod.upi,
      String customer = 'Asha',
      String employee = 'Arun',
      List<BillLine> lines = const [],
    }) =>
        FinalizedBill(
          id: id,
          provisionalRef: 'INV-$id',
          localSeq: 1,
          draftId: 'draft-$id',
          customerName: customer,
          billingEmployeeName: employee,
          studio: const StudioSnapshot(businessName: 'Studio'),
          studioPrimaryColor: 0xFF4F46E5,
          lines: lines,
          payments: [
            BillPayment(
              id: 'p-$id',
              method: method,
              amountPaise: total,
              status: payment,
              createdAt: at,
            ),
          ],
          subtotalPaise: total,
          discountPercent: 0,
          flatDiscountPaise: 0,
          discountPaise: 0,
          taxBasisPoints: 0,
          taxPaise: 0,
          totalPaise: total,
          status: status,
          paymentStatus: payment,
          createdAt: at,
          finalizedAt: at,
        );

    test('revenue excludes voided bills; ranks services and staff', () {
      final day = DateTime(2026, 11, 20, 11);
      const haircut = BillLine(
        serviceId: 'h',
        serviceName: 'Haircut',
        pricePaise: 30000,
        quantity: 2,
      );
      const facial = BillLine(
        serviceId: 'f',
        serviceName: 'Facial',
        pricePaise: 90000,
      );
      final s = summarizeBills(
        [
          bill('1', total: 60000, at: day, lines: const [haircut]),
          bill(
            '2',
            total: 90000,
            at: day.add(const Duration(days: 1)),
            payment: PaymentStatus.pending,
            method: PaymentMethod.cash,
            customer: 'Ravi',
            employee: 'Vijay',
            lines: const [facial],
          ),
          bill(
            '3',
            total: 500000,
            at: day,
            status: FinalizedBillStatus.voided,
          ),
        ],
        from: DateTime(2026, 11, 18),
        to: DateTime(2026, 11, 25),
      );
      expect(s.revenuePaise, 150000);
      expect(s.billCount, 2);
      expect(s.voidedCount, 1);
      expect(s.averagePaise, 75000);
      expect(s.confirmedPaise, 60000);
      expect(s.pendingPaise, 90000);
      expect(s.uniqueCustomers, 2);
      expect(s.byMethod[PaymentMethod.upi], 60000);
      expect(s.byMethod[PaymentMethod.cash], 90000);
      expect(s.topServices.first.label, 'Facial');
      expect(s.topServices.last.count, 2);
      expect(s.byStaff.map((r) => r.label), containsAll(['Arun', 'Vijay']));
      expect(s.daily, hasLength(7));
      expect(
        s.daily.firstWhere((d) => d.day == DateTime(2026, 11, 20)).amountPaise,
        60000,
      );
      expect(s.recent.first.id, '2');
    });

    test('periods produce sane ranges', () {
      final now = DateTime(2026, 3, 15, 10);
      final (from, to) = ReportPeriod.lastMonth.range(now);
      expect(from, DateTime(2026, 2));
      expect(to, DateTime(2026, 3));
      final (tFrom, tTo) = ReportPeriod.today.range(now);
      expect(tTo.difference(tFrom).inHours, 24);
    });
  });

  group('invoice documents', () {
    test('the tax registration label follows the studio', () {
      final doc = InvoiceDocument.fromBill(
        FinalizedBill(
          id: 'x',
          provisionalRef: 'INV-1',
          localSeq: 1,
          draftId: 'd',
          studio: const StudioSnapshot(businessName: 'S', gstin: 'GB123'),
          studioPrimaryColor: 0xFF000000,
          lines: const [],
          payments: const [],
          subtotalPaise: 0,
          discountPercent: 0,
          flatDiscountPaise: 0,
          discountPaise: 0,
          taxBasisPoints: 0,
          taxPaise: 0,
          totalPaise: 0,
          status: FinalizedBillStatus.finalized,
          paymentStatus: PaymentStatus.pending,
          createdAt: DateTime(2026),
          finalizedAt: DateTime(2026),
        ),
        taxIdLabel: 'VAT No.',
      );
      expect(formatTextReceipt(doc), contains('VAT No.: GB123'));
    });
  });

  group('screens (real data, no overflow)', () {
    Future<AppDatabase> freshDb() async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      return db;
    }

    Future<void> pumpScreen(
      WidgetTester tester,
      Widget screen, {
      required AppDatabase db,
      Size size = const Size(390, 844),
      StudioBranding branding = genericStudioBranding,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            brandingProvider.overrideWith((ref) => branding),
          ],
          child: MaterialApp(
            theme: ThemeConfig.buildTheme(branding),
            home: Scaffold(body: screen),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final size in const [Size(390, 844), Size(1280, 800)]) {
      testWidgets('dashboard renders with no bills at $size', (tester) async {
        final db = await freshDb();
        await pumpScreen(tester, const DashboardScreen(), db: db, size: size);
        expect(tester.takeException(), isNull);
        expect(find.text('Today’s revenue'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('No bills yet'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('No bills yet'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('reports render with no bills at $size', (tester) async {
        final db = await freshDb();
        await pumpScreen(tester, const ReportsScreen(), db: db, size: size);
        expect(tester.takeException(), isNull);
        expect(find.textContaining('No sales in'), findsOneWidget);
      });

      testWidgets('settings render in dark mode at $size', (tester) async {
        final db = await freshDb();
        await pumpScreen(
          tester,
          const SettingsScreen(),
          db: db,
          size: size,
          branding: dpoiseDemoBranding,
        );
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(ListView).first, const Offset(0, -3000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final dataSection = find.byKey(const ValueKey('settings_section_Backup & data'));
        await tester.ensureVisible(dataSection);
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(of: dataSection, matching: find.text('Backup & data')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Run setup again'));
        expect(find.text('Run setup again'), findsOneWidget);
      });
    }

    testWidgets('settings save persists the edited studio', (tester) async {
      final db = await freshDb();
      await pumpScreen(tester, const SettingsScreen(), db: db);
      await tester.tap(find.text('Studio details'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Glow Studio');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('apply_settings_button')));
      await tester.pumpAndSettle();
      final saved = await DriftStudioConfigRepository(db).load();
      expect(saved?.businessName, 'Glow Studio');
      expect(find.text('All changes saved'), findsOneWidget);
    });
  });

  group('first-run setup', () {
    testWidgets('a new studio is configured and lands on home',
        (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            setupRequiredProvider.overrideWith((ref) => true),
          ],
          child: const StudioFlowApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('setup_name_field')), findsOneWidget);

      // Continue without a name is refused.
      await tester.tap(find.byKey(const ValueKey('setup_next')));
      await tester.pumpAndSettle();
      expect(find.text('Enter your studio name.'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('setup_name_field')),
        'Sharp Cuts',
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('business_type_mensParlour')),
      );
      await tester.tap(find.byKey(const ValueKey('business_type_mensParlour')));
      await tester.pumpAndSettle();
      // Look, then details.
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byKey(const ValueKey('setup_next')));
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const ValueKey('start_starter')), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('setup_owner_name')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('setup_owner_name')),
        'Sam Owner',
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('setup_owner_works')),
      );
      await tester.tap(find.byKey(const ValueKey('setup_owner_works')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('setup_next')));
      await tester.pumpAndSettle();

      // Landed on the simple home; New Bill opens billing with the
      // new studio's people and menu; the owner also works, so they
      // are listed, marked as the owner.
      expect(find.byKey(const ValueKey('home_new_bill_button')),
          findsOneWidget);
      await startNewBill(tester);
      expect(find.text("Who's billing?"), findsOneWidget);
      expect(find.text('Sam Owner'), findsOneWidget);
      expect(find.text('Owner'), findsOneWidget);
      expect(find.text('Choose a barber to start.'), findsOneWidget);
      final saved = await DriftStudioConfigRepository(db).load();
      expect(saved?.owner.name, 'Sam Owner');
      expect(saved?.owner.worksAsStaff, isTrue);
      final team = await DriftEmployeeRepository(db).listActive();
      expect(team.single.id, saved?.owner.employeeId);
      expect(team.single.role, 'Owner');
      expect(saved?.businessName, 'Sharp Cuts');
      expect(saved?.businessType, BusinessType.mensParlour);
      final services = await DriftServiceRepository(db).listActive();
      expect(services.map((s) => s.name), contains('Beard Trim'));
      expect(services.map((s) => s.name), isNot(contains('Gold Facial')),
          reason: 'demo data is never seeded behind the owner\'s back');
    });
  });

  group('owner', () {
    const asha = Employee(id: 'e_asha', name: 'Asha', role: 'Owner');
    const ravi = Employee(id: 'e_ravi', name: 'Ravi', role: 'Barber');

    test('studios set up earlier: the "Owner" team member is the owner', () {
      final owner = resolveOwner(const OwnerProfile(), [ravi, asha]);
      expect(owner.name, 'Asha');
      expect(owner.employeeId, 'e_asha');
      expect(ownerFirst([ravi, asha], owner).map((e) => e.id),
          ['e_asha', 'e_ravi']);
    });

    test('an owner who does not do services is not in the team', () {
      final owner = resolveOwner(
        const OwnerProfile(name: 'Priya', configured: true),
        [ravi, asha],
      );
      expect(owner.name, 'Priya');
      expect(owner.worksAsStaff, isFalse);
      expect(owner.isOwner(asha), isFalse,
          reason: 'a set-up profile wins over the old role guess');
      expect(ownerFirst([ravi, asha], owner), [ravi, asha]);
    });

    test('an owner whose team record is inactive is not billing', () {
      final owner = resolveOwner(
        const OwnerProfile(
            name: 'Asha', employeeId: 'e_asha', worksAsStaff: true,
            configured: true),
        [asha.copyWith(isActive: false), ravi],
      );
      expect(owner.worksAsStaff, isFalse);
      expect(const OwnerProfile().displayName, 'Owner');
    });

    test('the owner profile is saved with the studio settings', () {
      const profile = OwnerProfile(
          name: 'Asha', employeeId: 'e_asha', worksAsStaff: true,
          configured: true);
      final json = genericStudioBranding
          .copyWith(owner: profile)
          .preferencesToJson();
      final back = genericStudioBranding.withPreferencesJson(json).owner;
      expect(back, profile);
      expect(genericStudioBranding.preferencesToJson().containsKey('owner'),
          isFalse, reason: 'unset stays unset, so older studios fall back');
    });

    testWidgets('an owner who does not do services can add themself',
        (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            brandingProvider.overrideWith(
              (ref) => genericStudioBranding.copyWith(
                owner: const OwnerProfile(name: 'Priya', configured: true),
              ),
            ),
          ],
          child: const StudioFlowApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Priya'), findsNothing);
      await startNewBill(tester);
      await tester.tap(find.byKey(const ValueKey('owner_works_button')));
      await tester.pumpAndSettle();
      expect(find.text('Priya'), findsOneWidget);
      expect(find.text('Owner'), findsOneWidget);
      expect(find.byKey(const ValueKey('owner_works_button')), findsNothing);
      final container =
          ProviderScope.containerOf(tester.element(find.text('Priya')));
      final profile = container.read(brandingProvider).owner;
      expect(profile.worksAsStaff, isTrue);
      final team = await DriftEmployeeRepository(db).listActive();
      expect(team.single.id, profile.employeeId);
    });
  });

  group('empty catalog', () {
    testWidgets('billing shows a helpful empty state, never demo services',
        (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await DriftEmployeeRepository(db).upsert(
        const Employee(id: 'emp_a', name: 'Asha', role: 'Owner'),
      );
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db)],
          child: const StudioFlowApp(),
        ),
      );
      await tester.pumpAndSettle();
      await startNewBill(tester);
      await tester.tap(find.byKey(const ValueKey('employee_card_emp_a')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('customer_name_field')),
        'Walk-in',
      );
      await tester.enterText(
        find.byKey(const ValueKey('customer_phone_field')),
        '98765 43210',
      );
      await tester.tap(find.byKey(const ValueKey('continue_to_billing')));
      await tester.pumpAndSettle();
      expect(find.text('No services yet'), findsOneWidget);
      expect(find.text('Haircut'), findsNothing);
    });
  });
}
