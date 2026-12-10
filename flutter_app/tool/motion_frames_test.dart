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
import 'package:studioflow/domain/models.dart';
import 'package:studioflow/domain/repositories.dart';
import 'package:studioflow/features/billing/cart.dart';
import 'package:studioflow/main.dart';

/// Motion-review film (not part of the test suite). Drives the real app
/// through a bill and records every frame of its animations. Run with:
///   flutter test --update-goldens tool/motion_frames_test.dart
/// Output: tool/frames/f_NNNN.png plus tool/frames/list.txt (an ffmpeg
/// concat list with per-frame durations), e.g.
///   ffmpeg -f concat -i tool/frames/list.txt -vf fps=30 -pix_fmt yuv420p motion.mp4
void main() {
  setUpAll(() async {
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    if (flutterRoot == null) return;
    final fontsDir = '$flutterRoot/bin/cache/artifacts/material_fonts';
    Future<void> load(String family, String file) async {
      final f = File('$fontsDir/$file');
      if (await f.exists()) {
        final loader = FontLoader(family)
          ..addFont(
              Future.value(ByteData.view((await f.readAsBytes()).buffer)));
        await loader.load();
      }
    }

    // Buttons and chips use theme text styles without a family, which
    // the test engine renders in its block font; give that default
    // family real glyphs so the film reads like the device.
    for (final family in ['FlutterTest', 'Ahem']) {
      await load(family, 'Roboto-Regular.ttf');
      await load(family, 'Roboto-Medium.ttf');
      await load(family, 'Roboto-Bold.ttf');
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
          billingEmployeeName: [
            'Arun Kumar',
            'Vijay Menon',
            'Rahul Nair'
          ][i % 3],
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
              status: i == 2
                  ? PaymentStatus.pending
                  : PaymentStatus.confirmedManual,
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
    Size size,
  ) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          brandingProvider.overrideWith((ref) => branding),
          setupRequiredProvider.overrideWith((ref) => false),
        ],
        child: const StudioFlowApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('motion film', (tester) async {
    var n = 0;
    // Name the frame (and the widget chain) of any framework error, so
    // a glitch seen in the film can be traced to its widget.
    final reporter = FlutterError.onError;
    FlutterError.onError = (details) {
      var chain = '';
      for (final node in details.informationCollector?.call() ??
          const <DiagnosticsNode>[]) {
        final value = node.value;
        if (value is DebugCreator) {
          chain = value.element.debugGetCreatorChain(60);
        }
      }
      debugPrint('FILM ERROR near frame $n: '
          '${details.exceptionAsString().split('\n').first}\n$chain');
      reporter?.call(details);
    };
    final list = StringBuffer();
    const step = 40; // 25 fps

    Future<void> frame(int ms) async {
      n++;
      final name = 'f_${n.toString().padLeft(4, '0')}';
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('frames/$name.png'),
      );
      list
        ..writeln("file '$name.png'")
        ..writeln('duration ${(ms / 1000).toStringAsFixed(3)}');
    }

    /// Records [ms] of animation, one frame every [step] ms.
    Future<void> film(int ms) async {
      for (var t = 0; t < ms; t += step) {
        await frame(step);
        await tester.pump(const Duration(milliseconds: step));
      }
    }

    /// Lets everything settle and holds the result on screen.
    Future<void> hold(int ms) async {
      await tester.pumpAndSettle();
      await frame(ms);
    }

    /// A press that the camera can see: finger down, squeeze, release.
    Future<void> press(Finder target, {int downMs = 160}) async {
      final g = await tester.startGesture(tester.getCenter(target));
      await tester.pump();
      await film(downMs);
      await g.up();
    }

    await pumpApp(tester, await seeded(), salon, const Size(390, 844));
    await hold(700);

    // 1. Dashboard: fade-through, the page builds up, figures count,
    //    bars rise.
    await tester.tap(find.text('Dashboard').first);
    await tester.pump();
    await film(1500);
    await hold(600);

    // 2. Back to billing: who is billing deals in.
    await tester.tap(find.text('New Bill').first);
    await tester.pump();
    await film(1000);
    await hold(400);

    // 3. Pick a stylist (press squeeze) -> client details builds in.
    await press(find.byKey(const ValueKey('employee_card_emp_1')));
    await tester.pump();
    await film(1000);
    await tester.enterText(
        find.byKey(const ValueKey('customer_name_field')), 'Ajay Kumar');
    await tester.enterText(
        find.byKey(const ValueKey('customer_phone_field')), '98765 43210');
    await tester.pumpAndSettle();
    await hold(500);
    await tester.tap(find.byKey(const ValueKey('continue_to_billing')));
    await tester.pump();
    // Services deal in; the bill bar slides up and fills.
    await film(1300);
    await hold(400);

    // 4. Throw services into the bill.
    await press(find.byKey(const ValueKey('service_tile_svc_haircut')),
        downMs: 120);
    await tester.pump();
    await film(1100);
    await press(find.byKey(const ValueKey('service_tile_svc_beard_trim')),
        downMs: 120);
    await tester.pump();
    await film(1100);
    await tester.tap(find.byKey(const ValueKey('service_tile_svc_haircut')));
    await tester.pump();
    await film(900);
    await hold(400);

    // 5. Open the bill: rows deal in; swipe one away.
    await tester.tap(find.byKey(const ValueKey('view_bill_button')));
    await tester.pump();
    await film(900);
    await hold(400);
    final row = find.byWidgetPredicate((w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('line_svc_beard_trim'));
    if (row.evaluate().isNotEmpty) {
      final g = await tester.startGesture(tester.getCenter(row));
      for (var i = 0; i < 8; i++) {
        await g.moveBy(const Offset(-22, 0));
        await tester.pump(const Duration(milliseconds: step));
        await frame(step);
      }
      await g.moveBy(const Offset(-160, 0));
      await g.up();
      await tester.pump();
      await film(700);
      await hold(400);
    }
    // Close the sheet.
    await tester.tapAt(const Offset(195, 40));
    await tester.pump();
    await film(500);

    // 6. Checkout: fade-through, sections build in.
    await tester.tap(find.byKey(const ValueKey('checkout_button')).last);
    await tester.pump();
    await film(1200);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('complete_payment_button')),
      300,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('checkout_list')),
        matching: find.byType(Scrollable),
      ).first,
    );
    await hold(500);

    // Record the cash as received, so the bill is fully paid.
    final confirmCash = find.text('Confirm cash received');
    if (confirmCash.evaluate().isNotEmpty) {
      await tester.tap(confirmCash.first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('complete_payment_button')),
        200,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('checkout_list')),
          matching: find.byType(Scrollable),
        ).first,
      );
      await hold(500);
    }

    // 7. Swipe to finalize -> success fill, check, confetti -> invoice.
    final swipe = find.byKey(const ValueKey('complete_payment_button'));
    final start = tester.getTopLeft(swipe) + const Offset(32, 32);
    final g = await tester.startGesture(start);
    for (var i = 0; i < 16; i++) {
      await g.moveBy(Offset(i == 0 ? 24 : 20, 0));
      await tester.pump(const Duration(milliseconds: step));
      await frame(step);
    }
    await g.up();
    await tester.pump();
    await film(2200);
    await hold(900);

    // 8. History: the list deals in; a row grows into its invoice.
    await tester.tap(find.text('New Bill').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('History').first);
    await tester.pump();
    await film(900);
    await hold(400);
    await tester.tap(find.byType(ListTile).first);
    await tester.pump();
    await film(700);
    await hold(1200);

    FlutterError.onError = reporter;
    File('tool/frames/list.txt').writeAsStringSync(
      // ffmpeg's concat demuxer needs the last file repeated.
      '$list'
      "file 'f_${n.toString().padLeft(4, '0')}.png'\n",
    );
  });
}
