import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/app/router.dart';
import 'package:studioflow/main.dart';
import 'test_database.dart';

void main() {
  Future<ProviderContainer> open(WidgetTester tester) async {
    final db = await seededTestDatabase();
    await tester.pumpWidget(ProviderScope(overrides: [db], child: const StudioFlowApp()));
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(StudioFlowApp)));
  }

  testWidgets('Android keeps predictive Back inside sections and allows Home exit', (tester) async {
    final handled = <bool>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.setFrameworkHandlesBack') handled.add(call.arguments as bool);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final container = await open(tester);
    final router = container.read(routerProvider);
    router.go('/attendance');
    await tester.pumpAndSettle();
    expect(handled.last, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/home');
    expect(handled.last, isFalse);
  });

  testWidgets('Android Back returns from every section opened directly', (tester) async {
    final container = await open(tester);
    final router = container.read(routerProvider);
    for (final path in ['/attendance', '/employees', '/services', '/salary',
        '/advances', '/history', '/settings', '/dashboard']) {
      router.go(path);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/home', reason: path);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('Back returns to the previous pushed section and dismisses More first', (tester) async {
    final container = await open(tester);
    final router = container.read(routerProvider);
    router.push<void>('/salary');
    await tester.pumpAndSettle();
    router.push<void>('/advances');
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('salary_open_advances')), findsOneWidget);
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
    expect(find.text('MONEY'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('MONEY'), findsNothing);
    expect(find.byKey(const ValueKey('salary_open_advances')), findsOneWidget);
  });

  testWidgets('Back follows the billing steps without resetting the app', (tester) async {
    final container = await open(tester);
    final router = container.read(routerProvider);
    router.go('/billing/services');
    await tester.pumpAndSettle();
    for (final parent in ['/billing/customer', '/billing', '/home']) {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, parent);
    }
  });
}
