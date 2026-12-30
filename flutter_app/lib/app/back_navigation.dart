import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// Let dialogs and pushed pages go back first. A section opened with go()
/// has no page underneath it, so return to its parent instead of closing
/// Android. Only Home and the entry screens may leave the app.
class AppBackNavigation extends StatelessWidget {
  const AppBackNavigation({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => BackButtonListener(
    onBackButtonPressed: () async {
      final router = GoRouter.of(context);
      if (await router.routerDelegate.popRoute()) return true;
      final location = router.routeInformationProvider.value.uri.path;
      final parent = switch (location) {
        '/home' || '/splash' || '/setup' || '/lock' => null,
        '/checkout' => '/billing/services',
        '/billing/services' => '/billing/customer',
        '/billing/customer' => '/billing',
        '/reports' => '/dashboard',
        '/salary/activity' || '/salary/earlier' => '/salary',
        _ => '/home',
      };
      if (parent == null) return false;
      router.go(parent);
      return true;
    },
    child: child,
  );
}
