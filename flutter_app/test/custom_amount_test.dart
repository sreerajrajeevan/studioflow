import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/data/billing_repository.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/data/repositories_impl.dart';
import 'package:studioflow/domain/models.dart';
import 'package:studioflow/features/billing/cart.dart';
import 'package:studioflow/features/billing/invoice_document.dart';
import 'package:studioflow/features/services/sample_catalog.dart';
import 'package:studioflow/main.dart';
import 'test_database.dart';

/// Custom amount (2026-12-28): a typed special-price line alongside
/// the catalog. It must behave exactly like a service line — totals,
/// discounts, tax, steppers, draft restore, invoice — while staying
/// clearly labelled "Custom …" for the owner to audit.
void main() {
  final haircut =
      SampleCatalog.services.firstWhere((s) => s.id == 'svc_haircut');

  group('cart custom lines', () {
    test('adds with label, amount and billing employee; totals update', () {
      final cart = CartNotifier();
      cart.setBillingEmployee('emp_1', 'Arun Kumar');
      cart.addService(haircut); // ₹300
      cart.addCustomAmount(amountPaise: 20000, label: 'Special price');
      expect(cart.state.lines, hasLength(2));
      final custom = cart.state.lines.last;
      expect(custom.isCustom, isTrue);
      expect(custom.serviceName, 'Custom · Special price');
      expect(custom.pricePaise, 20000);
      expect(custom.employeeId, 'emp_1');
      expect(custom.employeeName, 'Arun Kumar');
      expect(cart.state.totalPaise, 30000 + 20000);
    });

    test('empty label defaults to "Custom"', () {
      final cart = CartNotifier();
      cart.addCustomAmount(amountPaise: 15000);
      expect(cart.state.lines.single.serviceName, 'Custom');
      expect(cart.state.totalPaise, 15000);
    });

    test('same label/amount with different reasons stays separate', () {
      final cart = CartNotifier();
      cart.addCustomAmount(
        amountPaise: 20000,
        label: 'Special price',
        reason: 'its my relative',
      );
      cart.addCustomAmount(
        amountPaise: 20000,
        label: 'Special price',
        reason: 'regular customer',
      );
      expect(cart.state.lines, hasLength(2));
      expect(
        cart.state.lines.map((l) => l.customReason),
        containsAll(['its my relative', 'regular customer']),
      );
      // Exact repeat merges.
      cart.addCustomAmount(
        amountPaise: 20000,
        label: 'Special price',
        reason: 'its my relative',
      );
      expect(cart.state.lines, hasLength(2));
      expect(cart.state.totalPaise, 60000);
    });

    test('same label + amount merges; different label/amount separates',
        () {
      final cart = CartNotifier();
      cart.addCustomAmount(amountPaise: 20000, label: 'Special price');
      cart.addCustomAmount(amountPaise: 20000, label: 'special  price');
      expect(cart.state.lines, hasLength(1));
      expect(cart.state.lines.single.quantity, 2);

      // Same amount, different label: its own auditable line.
      cart.addCustomAmount(amountPaise: 20000, label: 'Family');
      expect(cart.state.lines, hasLength(2));
      // Same label, different amount: separate snapshot line.
      cart.addCustomAmount(amountPaise: 25000, label: 'Special price');
      expect(cart.state.lines, hasLength(3));
      expect(cart.state.totalPaise, 20000 * 3 + 25000);
    });

    test('steppers and remove act on the exact custom line', () {
      final cart = CartNotifier();
      cart.addService(haircut);
      cart.addCustomAmount(amountPaise: 20000, label: 'Special price');
      final id = cart.state.lines.last.serviceId;
      cart.incrementLine(id, 20000);
      expect(cart.state.totalPaise, 30000 + 40000);
      cart.decrementLine(id, 20000);
      expect(cart.state.totalPaise, 30000 + 20000);
      cart.decrementLine(id, 20000); // final unit removes the line
      expect(cart.state.lines.single.serviceId, 'svc_haircut');
      cart.addCustomAmount(amountPaise: 20000, label: 'Special price');
      cart.removeLineAt(id, 20000);
      expect(cart.state.lines.single.serviceId, 'svc_haircut');
      expect(cart.state.totalPaise, 30000);
    });

    test('discounts and tax apply like any line (engine order)', () {
      final cart = CartNotifier();
      cart.addService(haircut); // 30000
      cart.addCustomAmount(amountPaise: 20000, label: 'Special price');
      cart.setDiscountPercent(10);
      cart.setFlatDiscountPaise(5000);
      cart.setTaxBasisPoints(1800);
      // Subtotal 50000; 10% = 5000; flat 5000; taxable 40000;
      // 18% tax = 7200; total 47200.
      expect(cart.state.subtotalPaise, 50000);
      expect(cart.state.discountPaise, 10000);
      expect(cart.state.taxPaise, 7200);
      expect(cart.state.totalPaise, 47200);
    });

    test('zero and negative amounts are rejected', () {
      final cart = CartNotifier();
      expect(
        () => cart.addCustomAmount(amountPaise: 0),
        throwsArgumentError,
      );
      expect(
        () => cart.addCustomAmount(amountPaise: -500),
        throwsArgumentError,
      );
      expect(cart.state.lines, isEmpty);
    });
  });

  group('persistence', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
    tearDown(() => db.close());

    test('draft autosave/restore preserves the custom line', () async {
      final cart = CartNotifier();
      cart.setBillingEmployee('emp_1', 'Arun Kumar');
      cart.setCustomer(name: 'Ajay Kumar', phone: '9876543210');
      cart.addService(haircut);
      cart.addCustomAmount(
        amountPaise: 20000,
        label: 'Special price',
        reason: 'its my relative',
      );
      cart.incrementLine(cart.state.lines.last.serviceId, 20000);
      final store = DriftDraftStore(db);
      await store.saveDraft(cart.state);
      final loaded = await store.loadDraft(cart.state.draftId!);
      expect(loaded, isNotNull);
      expect(loaded!.lines, hasLength(2));
      final custom = loaded.lines.last;
      expect(custom.isCustom, isTrue);
      expect(custom.serviceName, 'Custom · Special price');
      expect(custom.pricePaise, 20000);
      expect(custom.quantity, 2);
      expect(custom.employeeName, 'Arun Kumar');
      expect(custom.customReason, 'its my relative');
      expect(loaded.totalPaise, 30000 + 40000);
    });

    test('finalized bill and invoice text carry the custom label',
        () async {
      final cart = CartNotifier();
      cart.setBillingEmployee('emp_1', 'Arun Kumar');
      cart.setCustomer(name: 'Ajay Kumar', phone: '9876543210');
      cart.addCustomAmount(
        amountPaise: 20000,
        label: 'Special price',
        reason: 'its my relative',
      );
      final repo = DriftBillingRepository(db);
      final bill = await repo.finalizeDraft(
        cart: cart.state,
        studio: const StudioSnapshot(businessName: 'D POISE'),
        studioPrimaryColor: 0,
        payments: const [],
        actor: 'Owner',
      );
      expect(bill.totalPaise, 20000);
      expect(bill.lines.single.isCustom, isTrue);
      expect(bill.lines.single.serviceName, 'Custom · Special price');
      // Reason persists with the bill for owner audit…
      expect(bill.lines.single.customReason, 'its my relative');
      final text = formatTextReceipt(InvoiceDocument.fromBill(bill));
      expect(text, contains('Custom · Special price'));
      // …but never prints on the customer invoice.
      expect(text, isNot(contains('its my relative')));
    });
  });

  test('v7 -> v8 migration adds custom_reason, data preserved', () async {
    final dir = await Directory.systemTemp.createTemp('sf_v8_');
    final file = File('${dir.path}/studioflow.db');
    try {
      var db = AppDatabase.forTesting(NativeDatabase(file));
      final cart = CartNotifier();
      cart.setBillingEmployee('emp_1', 'Arun Kumar');
      cart.addService(haircut);
      await DriftDraftStore(db).saveDraft(cart.state);
      // Roll the file back to a v7 shape: no custom_reason columns.
      await db.customStatement(
        'ALTER TABLE draft_lines DROP COLUMN custom_reason',
      );
      await db.customStatement(
        'ALTER TABLE bill_lines DROP COLUMN custom_reason',
      );
      await db.customStatement('PRAGMA user_version = 7');
      await db.close();

      db = AppDatabase.forTesting(NativeDatabase(file));
      final loaded = await DriftDraftStore(db).loadDraft(cart.state.draftId!);
      expect(loaded, isNotNull);
      expect(loaded!.lines.single.serviceId, 'svc_haircut');
      expect(loaded.lines.single.customReason, isNull);
      final version =
          await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.read<int>('user_version'), 8);
      await db.close();
    } finally {
      await dir.delete(recursive: true);
    }
  });

  group('billing screen', () {
    late Override dbOverride;
    setUpAll(() async {
      dbOverride = await seededTestDatabase();
    });

    Future<void> pumpToServices(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(overrides: [dbOverride], child: const StudioFlowApp()),
      );
      await tester.pumpAndSettle();
      await startNewBill(tester);
      await tester.tap(find.byKey(const ValueKey('employee_card_emp_1')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('customer_name_field')),
        'Ajay Kumar',
      );
      await tester.enterText(
        find.byKey(const ValueKey('customer_phone_field')),
        '9876543210',
      );
      await tester.tap(find.byKey(const ValueKey('continue_to_billing')));
      await tester.pumpAndSettle();
    }

    testWidgets('custom tile leads the grid; dialog adds the line',
        (tester) async {
      await pumpToServices(tester);
      expect(find.byKey(const ValueKey('custom_amount_tile')), findsOneWidget);
      expect(find.text('Custom amount'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('custom_amount_tile')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('custom_amount_field')),
        '200',
      );
      await tester.enterText(
        find.byKey(const ValueKey('custom_label_field')),
        'Special price',
      );
      await tester.enterText(
        find.byKey(const ValueKey('custom_reason_field')),
        'its my relative',
      );
      await tester.tap(find.byKey(const ValueKey('custom_amount_add')));
      await tester.pumpAndSettle();

      // Badge on the tile and the bill summary both show it.
      expect(find.byKey(const ValueKey('custom_qty_badge')), findsOneWidget);
      expect(find.textContaining('₹200'), findsWidgets);
    });

    testWidgets('invalid amounts are rejected in the dialog',
        (tester) async {
      await pumpToServices(tester);
      await tester.tap(find.byKey(const ValueKey('custom_amount_tile')));
      await tester.pumpAndSettle();

      // Empty.
      await tester.tap(find.byKey(const ValueKey('custom_amount_add')));
      await tester.pumpAndSettle();
      expect(find.textContaining('more than'), findsOneWidget);
      expect(find.byKey(const ValueKey('custom_amount_field')), findsOneWidget);

      // Zero.
      await tester.enterText(
        find.byKey(const ValueKey('custom_amount_field')),
        '0',
      );
      await tester.tap(find.byKey(const ValueKey('custom_amount_add')));
      await tester.pumpAndSettle();
      expect(find.textContaining('more than'), findsOneWidget);
      expect(find.byKey(const ValueKey('custom_amount_field')), findsOneWidget);

      // Non-numeric cannot even be typed (formatter), letters stripped.
      await tester.enterText(
        find.byKey(const ValueKey('custom_amount_field')),
        'abc',
      );
      await tester.tap(find.byKey(const ValueKey('custom_amount_add')));
      await tester.pumpAndSettle();
      expect(find.textContaining('more than'), findsOneWidget);

      // Cancel leaves the bill untouched.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('custom_qty_badge')), findsNothing);
    });
  });
}
