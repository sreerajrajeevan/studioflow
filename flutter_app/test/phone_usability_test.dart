import 'dart:io';
import 'package:flutter/services.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/app/state.dart';
import 'package:studioflow/branding/studio_branding.dart';
import 'package:studioflow/core/theme.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/data/providers.dart';
import 'package:studioflow/data/repositories_impl.dart';
import 'package:studioflow/features/home/home_screen.dart';
import 'package:studioflow/features/attendance/attendance_screen.dart';
import 'package:studioflow/features/employees/employees_screen.dart';
import 'package:studioflow/features/services/services_screen.dart';
import 'package:studioflow/features/settings/settings_screen.dart';
import 'package:studioflow/features/payroll/salary_screen.dart';

void main() {
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'];
    if (root == null) return;
    for (final entry in {'Roboto': 'Roboto-Regular.ttf',
        'MaterialIcons': 'MaterialIcons-Regular.otf'}.entries) {
      final bytes = await File('$root/bin/cache/artifacts/material_fonts/${entry.value}').readAsBytes();
      await (FontLoader(entry.key)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });
  Future<AppDatabase> pump(WidgetTester tester, Widget screen,
      {double scale = 1.0}) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await seedSampleDataIfEmpty(db);
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(db.close);
    await tester.pumpWidget(ProviderScope(overrides: [
      appDatabaseProvider.overrideWithValue(db),
      brandingProvider.overrideWith((ref) => genericStudioBranding),
    ], child: MaterialApp(
      theme: ThemeConfig.buildTheme(genericStudioBranding),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!),
      home: Scaffold(body: screen))));
    await tester.pumpAndSettle();
    return db;
  }

  for (final entry in <(String, Widget)>[
    ('home', const HomeScreen()), ('attendance', const AttendanceScreen()),
    ('team', const EmployeesScreen()), ('services', const ServicesScreen()),
    ('salary', const SalaryScreen()), ('settings', const SettingsScreen()),
  ]) {
    testWidgets('${entry.$1} fits a small phone with larger text', (tester) async {
      await pump(tester, entry.$2, scale: 1.3);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('settings retain an unsaved name when a section is closed', (tester) async {
    await pump(tester, const SettingsScreen());
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Studio details'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'My Studio');
    await tester.tap(find.text('Studio details'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Studio details'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, 'My Studio');
    expect(find.text('Save changes'), findsOneWidget);
  });

  testWidgets('employee deactivation requires an explicit confirmation', (tester) async {
    final db = await pump(tester, const EmployeesScreen());
    final before = await DriftEmployeeRepository(db).listActive();
    await tester.tap(find.byTooltip('Employee options').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deactivate employee'));
    await tester.pumpAndSettle();
    expect(find.text('Deactivate Arun Kumar?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect((await DriftEmployeeRepository(db).listActive()).map((e) => e.id),
        before.map((e) => e.id));
  });

  testWidgets('phone services have one add action and visible category management', (tester) async {
    await pump(tester, const ServicesScreen());
    expect(find.text('Add service'), findsOneWidget);
    expect(find.byKey(const ValueKey('manage_categories')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('manage_categories')));
    await tester.pumpAndSettle();
    expect(find.text('Categories'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
