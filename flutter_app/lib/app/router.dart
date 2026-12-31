import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/motion.dart';
import '../features/advances/advances_screen.dart';
import '../features/advances/my_pay_screen.dart';
import '../features/attendance/attendance_screen.dart';
import '../features/billing/billing_screen.dart';
import '../features/billing/grooming_screen.dart';
import '../features/billing/checkout_screen.dart';
import '../features/billing/customer_details_screen.dart';
import '../features/billing/employee_select_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/employees/employees_screen.dart';
import '../features/history/history_screen.dart';
import '../features/home/home_screen.dart';
import '../features/payroll/salary_screen.dart';
import '../features/payroll/monthly_salary_screen.dart';
import '../features/reports/reports_screen.dart';
import '../features/services/services_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/setup/setup_screen.dart';
import '../features/admin/admin_console_screen.dart';
import '../features/lock/lock_screen.dart';
import 'app_shell.dart';
import 'back_navigation.dart';
import 'splash_screen.dart';
import 'state.dart';

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/splash',
    redirect: (context, state) {
      // Role-preview guard: staff preview cannot open admin destinations.
      // (UI-level only — the backend will enforce real authorization.)
      final role = ref.read(roleProvider);
      final location = state.matchedLocation;
      // Device lock: nobody reaches the app until they unlock.
      const lockFree = {'/splash', '/setup', '/lock', '/admin'};
      if (isLocked(ref) && !lockFree.contains(location)) return '/lock';
      if (!roleCanSee(role, location) && location != '/checkout') {
        return '/home';
      }
      return null;
    },
    routes: [
      GoRoute(
        path: '/splash',
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(path: '/setup', builder: (context, state) => const SetupScreen()),
      GoRoute(path: '/lock', builder: (context, state) => const LockScreen()),
      GoRoute(
        path: '/admin',
        builder: (context, state) =>
            const AppBackNavigation(child: AdminConsoleScreen()),
      ),
      ShellRoute(
        builder: (context, state, child) => AppBackNavigation(
          child: AppShell(location: state.matchedLocation, child: child),
        ),
        routes: [
          // The simple home: studio identity, one New Bill button and
          // quiet links. The app lands here after splash, sign-in and
          // the studio lock.
          GoRoute(
            path: '/home',
            pageBuilder: (context, state) =>
                fadeThroughPage(key: state.pageKey, child: const HomeScreen()),
          ),
          GoRoute(
            path: '/grooming',
            builder: (context, state) => const GroomingScreen(),
          ),
          // The billing flow (Task 5.1): employee selection is the
          // section root; customer details and services are its steps.
          GoRoute(
            path: '/billing',
            pageBuilder: (context, state) => fadeThroughPage(
              key: state.pageKey,
              child: const EmployeeSelectScreen(),
            ),
          ),
          GoRoute(
            path: '/billing/customer',
            pageBuilder: (context, state) => fadeThroughPage(
              key: state.pageKey,
              child: const CustomerDetailsScreen(),
            ),
          ),
          GoRoute(
            path: '/billing/services',
            pageBuilder: (context, state) => fadeThroughPage(
              key: state.pageKey,
              child: const BillingScreen(),
            ),
          ),
          GoRoute(
            path: '/dashboard',
            pageBuilder: (context, state) => fadeThroughPage(
              key: state.pageKey,
              child: const DashboardScreen(),
            ),
          ),
          GoRoute(
            path: '/attendance',
            pageBuilder: (context, state) => fadeThroughPage(
              key: state.pageKey,
              child: const AttendanceScreen(),
            ),
          ),
          GoRoute(
            path: '/advances',
            pageBuilder: (context, state) => fadeThroughPage(
              key: state.pageKey,
              child: const AdvancesScreen(),
            ),
          ),
          GoRoute(
            path: '/my-pay',
            pageBuilder: (context, state) =>
                fadeThroughPage(key: state.pageKey, child: const MyPayScreen()),
          ),
          GoRoute(
            path: '/employees',
            pageBuilder: (context, state) => fadeThroughPage(
              key: state.pageKey,
              child: const EmployeesScreen(),
            ),
          ),
          GoRoute(
            path: '/salary',
            pageBuilder: (context, state) => fadeThroughPage(
              key: state.pageKey,
              child: const SalaryScreen(),
            ),
          ),
          GoRoute(
            path: '/salary/activity',
            builder: (context, state) => const SalaryActivityScreen(),
          ),
          GoRoute(
            path: '/salary/earlier',
            builder: (context, state) => const SalaryScreen(earlier: true),
          ),
          GoRoute(
            path: '/history',
            pageBuilder: (context, state) => fadeThroughPage(
              key: state.pageKey,
              child: const HistoryScreen(),
            ),
          ),
          GoRoute(
            path: '/reports',
            pageBuilder: (context, state) => fadeThroughPage(
              key: state.pageKey,
              child: const ReportsScreen(),
            ),
          ),
          GoRoute(
            path: '/services',
            pageBuilder: (context, state) => fadeThroughPage(
              key: state.pageKey,
              child: const ServicesScreen(),
            ),
          ),
          GoRoute(
            path: '/settings',
            pageBuilder: (context, state) => fadeThroughPage(
              key: state.pageKey,
              child: const SettingsScreen(),
            ),
          ),
        ],
      ),
      GoRoute(
        path: '/checkout',
        builder: (context, state) =>
            const AppBackNavigation(child: CheckoutScreen()),
      ),
    ],
  );
});
