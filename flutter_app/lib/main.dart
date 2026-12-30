import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app/router.dart';
import 'app/state.dart';
import 'branding/studio_branding.dart';
import 'core/currency.dart';
import 'core/error_reporting.dart';
import 'core/studio_time.dart';
import 'core/theme.dart';
import 'data/backup.dart';
import 'data/cloud/device_gate.dart';
import 'data/cloud/push_service.dart';
import 'data/cloud/sync_controller.dart';
import 'data/providers.dart';
import 'features/billing/cart.dart';
import 'features/gate/device_gate_view.dart';

/// Startup sequence:
/// 1. Open the database.
/// 2. Load the saved studio profile (branding). A brand-new installation
///    has none — it opens the first-run setup instead, where the owner
///    names the studio, picks its look and chooses whether to start with
///    a starter menu, demo data or nothing at all. Demo data is never
///    seeded behind the owner's back.
/// 3. RECOVER the most recent unfinished draft into the cart — if the app
///    crashed or the tablet lost power mid-bill, the bill is simply there
///    again, with the same draft id, quantities and snapshot prices.
/// Any storage failure still starts the app on in-memory state:
/// a POS that won't open is worse than one that can't persist.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ErrorReporting.install();
  // Edge-to-edge on every Android version (Task 5.2): target SDK 36
  // forces it on Android 15+ anyway; opting in explicitly keeps older
  // versions identical. The bars are transparent (see
  // ThemeConfig.overlayStyle); content insets are owned by
  // ShellInsets and the bottom bars, never by the window.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // Business dates follow the studio's own clock, wherever it is.
  StudioTime.useDeviceTimeZone = true;
  final container = ProviderContainer();
  var needsSetup = false;
  try {
    final profile = await container.read(studioConfigRepositoryProvider).load();
    if (profile != null) {
      container.read(brandingProvider.notifier).state = profile;
    } else {
      needsSetup = true;
    }
    if (await container.read(securityStoreProvider).isLockEnabled()) {
      container.read(lockEnabledProvider.notifier).state = true;
    }
    // Who this device belongs to, BEFORE the first screen: a team
    // member's own phone opens as them, and the counter opens locked to
    // owner screens.
    final cloudStore = container.read(cloudStoreProvider);
    final account = await cloudStore.account();
    if (account != null && account.isStaff) {
      container.read(roleProvider.notifier).state = AppRole.staff;
      container.read(activeStaffProvider.notifier).state = ActiveUser(
        employeeId: account.employeeId,
        name: account.ownerName,
      );
      container.read(lockEnabledProvider.notifier).state = false;
    } else if (account != null && await cloudStore.counterMode()) {
      container.read(counterModeProvider.notifier).state = true;
      container.read(lockEnabledProvider.notifier).state = true;
    }
    final drafts = await container.read(draftStoreProvider).listDrafts();
    if (drafts.isNotEmpty) {
      container.read(cartProvider.notifier).restore(drafts.first);
      container.read(draftAutosaverProvider).noteClean(drafts.first);
    }
  } catch (_) {
    // Persistence unavailable — continue in-memory (see header comment).
  }
  container.read(setupRequiredProvider.notifier).state = needsSetup;
  // Daily on-device safety copy, off the startup path.
  unawaited(
    Future<void>.delayed(const Duration(seconds: 8), () async {
      try {
        await autoBackupIfDue(container.read(appDatabaseProvider));
      } catch (_) {
        // A failed automatic backup must never disturb the counter.
      }
    }),
  );
  _startNotifications(container);
  // Account first, then the gate: a locked or long-offline device must
  // never show the app, not even for a moment.
  try {
    await container.read(cloudProvider.notifier).load();
  } catch (_) {
    // Offline or storage trouble: the gate decides from what it has.
  }
  await container.read(deviceGateProvider.notifier).start();
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const StudioFlowApp(),
    ),
  );
}

/// Shows app-wide messages (e.g. a notification that arrives while the
/// app is open).
final rootMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// Owner notifications (staff advances, custom amounts). Off unless this build has the
/// studio's Firebase project (docs/NOTIFICATIONS.md).
void _startNotifications(ProviderContainer container) {
  final push = container.read(pushProvider.notifier);
  void openAdvances() => container.read(routerProvider).go('/advances');
  void openHistory() => container.read(routerProvider).go('/history');
  // Advance notices open Advances; custom-amount notices open History,
  // where the bill (and its Custom line) can be audited.
  void openForType(String? type) =>
      type == 'salary_activity' ? container.read(routerProvider).go('/salary/activity') :
      type == 'custom_amount' ? openHistory() : openAdvances();
  push
    ..onOpened = openForType
      ..onForegroundNotice = (notice) {
        rootMessengerKey.currentState?.showSnackBar(
          SnackBar(
            content: Text(
              notice.title.isEmpty
                  ? notice.body
                  : '${notice.title}: ${notice.body}',
            ),
            duration: const Duration(seconds: 6),
            action: SnackBarAction(
              label: 'View',
              onPressed: () => openForType(notice.type),
            ),
          ),
        );
      };
  // Signing in or out of the cloud changes what this phone can do.
  container.listen(
    cloudProvider.select((s) => s.account?.studioId),
    (_, __) => unawaited(push.refresh()),
  );
  unawaited(push.start());
}

/// StudioFlow — white-label studio management (Flutter).
/// The active [brandingProvider] drives the entire theme, currency and
/// terminology; no widget or business rule hardcodes a studio.
class StudioFlowApp extends ConsumerWidget {
  const StudioFlowApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(persistenceBootstrapProvider);
    final branding = ref.watch(brandingProvider);
    final router = ref.watch(routerProvider);
    // Pure formatting helpers (receipts, labels, reports) read the
    // studio's currency from here.
    ActiveCurrency.set(branding.currencyCode);
    return MaterialApp.router(
      title: branding.businessName,
      debugShowCheckedModeBanner: false,
      theme: ThemeConfig.buildLightTheme(branding),
      darkTheme: ThemeConfig.buildDarkTheme(branding),
      themeMode: switch (branding.themePreference) {
        ThemePreference.system => ThemeMode.system,
        ThemePreference.dark => ThemeMode.dark,
        ThemePreference.light => ThemeMode.light,
      },
      // Android's predictive Back must reach our section fallback even
      // when go() left the section with a single page in its Navigator.
      onNavigationNotification: (notification) {
        final path = router.routeInformationProvider.value.uri.path;
        final section = !{'/home','/splash','/setup','/lock'}.contains(path);
        unawaited(SystemNavigator.setFrameworkHandlesBack(section || notification.canHandlePop));
        return true;
      },
      routerConfig: router,
      scaffoldMessengerKey: rootMessengerKey,
      // App-wide status/navigation bar contrast — shell screens have
      // no AppBar to carry the style, so it is applied here, once, from
      // the brightness actually in effect (system mode included).
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: ThemeConfig.overlayStyle(Theme.of(context).brightness),
        // Locked studio / offline too long / not online yet: covers it all.
        child: DeviceGateView(child: child ?? const SizedBox.shrink()),
      ),
    );
  }
}
