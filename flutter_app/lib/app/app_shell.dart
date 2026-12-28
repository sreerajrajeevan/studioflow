import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../branding/brand_logo.dart';
import '../branding/studio_branding.dart';
import '../core/breakpoints.dart';
import '../core/motion.dart';
import '../core/motion_kit.dart';
import '../core/theme.dart';
import '../data/providers.dart';
import 'app_scaffold.dart';
import 'state.dart';

class NavDestinationDef {
  const NavDestinationDef({
    required this.location,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    this.inMoreMenu = false,
    this.moreGroup,
  });

  final String location;
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  /// Secondary destinations live under "More" to keep the counter
  /// workflow one tap away and the navigation uncluttered.
  final bool inMoreMenu;

  /// Heading this destination sits under in the More sheet
  /// ('People', 'Money' or 'Studio'). Null for the four tabs.
  final String? moreGroup;
}

/// The More sheet's group headings, in display order.
const moreGroupOrder = ['People', 'Money', 'Studio'];

/// The app's destinations, labelled in the studio's own words (an owner
/// who calls their people "Stylists" sees "Stylists", not "Employees").
///
/// Four tabs only (approved 2026-12-27): Home, Attendance, History and
/// More. The billing flow starts from Home's New Bill button, and
/// everything else lives in the grouped More sheet.
List<NavDestinationDef> destinationsFor(StudioBranding branding) {
  final terms = branding.terms;
  return [
    const NavDestinationDef(
      location: '/home',
      label: 'Home',
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
    ),
    const NavDestinationDef(
      location: '/attendance',
      label: 'Attendance',
      icon: Icons.event_available_outlined,
      selectedIcon: Icons.event_available_rounded,
    ),
    const NavDestinationDef(
      location: '/history',
      label: 'History',
      icon: Icons.receipt_long_outlined,
      selectedIcon: Icons.receipt_long_rounded,
    ),
    // People
    NavDestinationDef(
      location: '/employees',
      label: terms.staffPlural,
      icon: Icons.groups_outlined,
      selectedIcon: Icons.groups_rounded,
      inMoreMenu: true,
      moreGroup: 'People',
    ),
    // Money
    const NavDestinationDef(
      location: '/salary',
      label: 'Salary',
      icon: Icons.account_balance_wallet_outlined,
      selectedIcon: Icons.account_balance_wallet_rounded,
      inMoreMenu: true,
      moreGroup: 'Money',
    ),
    const NavDestinationDef(
      location: '/advances',
      label: 'Advances',
      icon: Icons.request_quote_outlined,
      selectedIcon: Icons.request_quote_rounded,
      inMoreMenu: true,
      moreGroup: 'Money',
    ),
    const NavDestinationDef(
      location: '/my-pay',
      label: 'My pay',
      icon: Icons.account_balance_wallet_outlined,
      selectedIcon: Icons.account_balance_wallet_rounded,
      inMoreMenu: true,
      moreGroup: 'Money',
    ),
    // Studio. Dashboard and Reports share one entry: the dashboard
    // already links through to Reports for the owner.
    NavDestinationDef(
      location: '/services',
      label: terms.servicePlural,
      icon: branding.businessType.serviceIcon,
      selectedIcon: branding.businessType.serviceIcon,
      inMoreMenu: true,
      moreGroup: 'Studio',
    ),
    const NavDestinationDef(
      location: '/dashboard',
      label: 'Dashboard & Reports',
      icon: Icons.space_dashboard_outlined,
      selectedIcon: Icons.space_dashboard_rounded,
      inMoreMenu: true,
      moreGroup: 'Studio',
    ),
    const NavDestinationDef(
      location: '/settings',
      label: 'Settings',
      icon: Icons.tune_outlined,
      selectedIcon: Icons.tune_rounded,
      inMoreMenu: true,
      moreGroup: 'Studio',
    ),
  ];
}

List<NavDestinationDef> visibleDestinations(
  AppRole role,
  StudioBranding branding,
) =>
    destinationsFor(branding)
        .where((d) => roleCanSee(role, d.location))
        .toList();

bool _matches(NavDestinationDef d, String location) =>
    d.location == location ||
    // The billing flow belongs to the Home tab: New Bill starts there.
    (d.location == '/home' &&
        (location == '/billing' || location.startsWith('/billing/'))) ||
    // Reports is reached through the Dashboard & Reports entry.
    (d.location == '/dashboard' && location == '/reports');

/// Stagger beat where [groupIndex]'s heading lands in the More sheet:
/// every earlier group's heading and tiles come first.
int _moreBeat(List<NavDestinationDef> moreDests, int groupIndex) {
  var beat = 0;
  for (var g = 0; g < groupIndex; g++) {
    final count =
        moreDests.where((d) => d.moreGroup == moreGroupOrder[g]).length;
    if (count > 0) beat += 1 + count;
  }
  return beat;
}

/// Typographic brand mark — used until a studio uploads a real logo.
/// Never an invented pictorial logo.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, required this.branding, this.size = 44});

  final StudioBranding branding;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final words = branding.businessName
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final initials = words.isEmpty
        ? 'S'
        : words.take(2).map((w) => w[0].toUpperCase()).join();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.primary,
            Color.lerp(scheme.primary, scheme.secondary, 0.55)!,
          ],
        ),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      alignment: Alignment.center,
      child: Text(
        initials,
        style: TextStyle(
          fontSize: size * (initials.length > 1 ? 0.38 : 0.48),
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
          color: scheme.onPrimary,
        ),
      ),
    );
  }
}

class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.child, required this.location});

  final Widget child;
  final String location;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branding = ref.watch(brandingProvider);
    final role = ref.watch(roleProvider);
    final visible = visibleDestinations(role, branding);
    final layout = context.layoutClass;
    // Staff advance requests waiting for the owner: a dot on "More" and
    // a count on the Advances tile.
    final pendingAdvances = role == AppRole.owner
        ? ref.watch(pendingAdvanceCountProvider).valueOrNull ?? 0
        : 0;

    if (layout == LayoutClass.compact) {
      return Scaffold(
        body: ShellInsets(child: child),
        bottomNavigationBar: _BottomBar(
          visible: visible,
          location: location,
          moreAlert: pendingAdvances > 0,
          onMore: () => _showMoreSheet(context, ref, visible),
        ),
      );
    }

    final railDests = visible.where((d) => !d.inMoreMenu).toList();
    final moreDests = visible.where((d) => d.inMoreMenu).toList();
    final moreSelected = moreDests.any((d) => _matches(d, location));
    final extended = layout == LayoutClass.expanded;

    return Scaffold(
      body: ShellInsets(
        child: Row(
          children: [
            _SideNav(
              branding: branding,
              role: role,
              destinations: railDests,
              location: location,
              moreSelected: moreSelected,
              extended: extended,
              moreAlert: pendingAdvances > 0,
              onMore: () => _showMoreSheet(context, ref, visible),
            ),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }

  void _showMoreSheet(
    BuildContext context,
    WidgetRef ref,
    List<NavDestinationDef> visible,
  ) {
    final moreDests = visible.where((d) => d.inMoreMenu).toList();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('More', style: theme.textTheme.titleLarge),
                if (moreDests.isNotEmpty) ...[
                  // Grouped so the sheet scans in one glance: People,
                  // Money, Studio. Groups with nothing visible to this
                  // role are skipped entirely.
                  for (final (groupIndex, group) in moreGroupOrder.indexed)
                    if (moreDests.any((d) => d.moreGroup == group)) ...[
                      const SizedBox(height: 18),
                      // Headings and tiles deal in top to bottom as
                      // the sheet rises: one running stagger across
                      // all three groups, never blocking a tap.
                      Reveal(
                        index: _moreBeat(moreDests, groupIndex),
                        offset: 10,
                        child: Text(
                          group.toUpperCase(),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.4,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final columns = constraints.maxWidth >= 520 ? 5 : 3;
                          const spacing = 10.0;
                          final width =
                              (constraints.maxWidth - spacing * (columns - 1)) /
                                  columns;
                          final groupDests = moreDests
                              .where((d) => d.moreGroup == group)
                              .toList();
                          return Wrap(
                            spacing: spacing,
                            runSpacing: spacing,
                            children: [
                              for (final (i, d) in groupDests.indexed)
                                SizedBox(
                                  width: width,
                                  // Tiles deal in as the sheet rises.
                                  child: Reveal(
                                    index: _moreBeat(moreDests, groupIndex) +
                                        1 +
                                        i,
                                    child: Pressable(
                                      child: _MoreTile(
                                        destination: d,
                                        selected: _matches(d, location),
                                        badge: d.location == '/advances'
                                            ? ref
                                                    .read(
                                                      pendingAdvanceCountProvider,
                                                    )
                                                    .valueOrNull ??
                                                0
                                            : 0,
                                        onTap: () {
                                          Navigator.of(sheetContext).pop();
                                          context.go(d.location);
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ],
                  const SizedBox(height: 18),
                ],
                _LockPanel(
                  location: location,
                  onDone: () => Navigator.of(sheetContext).pop(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Bottom of the More sheet: who is signed in, and Lock / switch user.
class _LockPanel extends ConsumerWidget {
  const _LockPanel({required this.location, required this.onDone});

  final String location;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final lockEnabled = ref.watch(lockEnabledProvider);
    final role = ref.watch(roleProvider);
    final staff = ref.watch(activeStaffProvider);
    final who = role == AppRole.owner ? 'Owner' : (staff?.name ?? 'Staff');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: scheme.primaryContainer,
            foregroundColor: scheme.onPrimaryContainer,
            child: Icon(
              role == AppRole.owner
                  ? Icons.verified_user_outlined
                  : Icons.badge_outlined,
              size: 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(who, style: theme.textTheme.titleSmall),
                Text(
                  lockEnabled
                      ? 'Lock the app when you step away'
                      : 'Add PINs in Settings → Security to protect owner '
                          'screens',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (lockEnabled)
            FilledButton.tonalIcon(
              key: const ValueKey('lock_now'),
              onPressed: () {
                ref.read(unlockedProvider.notifier).state = false;
                ref.read(activeStaffProvider.notifier).state = null;
                onDone();
                context.go('/lock');
              },
              icon: const Icon(Icons.lock_outline_rounded),
              label: const Text('Lock'),
            ),
        ],
      ),
    );
  }
}

class _MoreTile extends StatelessWidget {
  const _MoreTile({
    required this.destination,
    required this.selected,
    required this.onTap,
    this.badge = 0,
  });

  final NavDestinationDef destination;
  final bool selected;
  final VoidCallback onTap;

  /// Items waiting on this destination (e.g. advance requests).
  final int badge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: selected ? scheme.primaryContainer : scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          height: 92,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? scheme.primary : scheme.outlineVariant,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Badge.count(
                key: ValueKey('more_badge_${destination.location}'),
                count: badge,
                isLabelVisible: badge > 0,
                child: Icon(
                  selected ? destination.selectedIcon : destination.icon,
                  color: selected ? scheme.primary : scheme.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                destination.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelLarge?.copyWith(
                  color:
                      selected ? scheme.onPrimaryContainer : scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tablet/desktop navigation: a compact icon rail on portrait tablets,
/// a labelled sidebar on landscape tablets and desktops.
class _SideNav extends StatelessWidget {
  const _SideNav({
    required this.branding,
    required this.role,
    required this.destinations,
    required this.location,
    required this.moreSelected,
    required this.extended,
    required this.onMore,
    this.moreAlert = false,
  });

  final StudioBranding branding;
  final AppRole role;
  final List<NavDestinationDef> destinations;
  final String location;
  final bool moreSelected;
  final bool extended;
  final VoidCallback onMore;
  final bool moreAlert;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final palette = AppPalette.of(context);
    final width = extended ? 232.0 : 92.0;
    return Container(
      width: width,
      decoration: BoxDecoration(
        color: palette.navBackground,
        border: Border(right: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              extended ? 18 : 10,
              16,
              extended ? 18 : 10,
              18,
            ),
            child: extended
                ? Row(
                    children: [
                      BrandLogo(branding: branding, size: 42),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              branding.businessName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              branding.tagline?.isNotEmpty == true
                                  ? branding.tagline!
                                  : branding.businessType.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  )
                : Column(
                    children: [
                      BrandLogo(branding: branding, size: 44),
                      const SizedBox(height: 8),
                      Text(
                        branding.businessName,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.symmetric(horizontal: extended ? 12 : 10),
              children: [
                for (final d in destinations)
                  _SideNavItem(
                    icon: _matches(d, location) ? d.selectedIcon : d.icon,
                    label: d.label,
                    selected: _matches(d, location),
                    extended: extended,
                    onTap: () => context.go(d.location),
                  ),
                _SideNavItem(
                  icon: Icons.more_horiz,
                  label: 'More',
                  selected: moreSelected,
                  extended: extended,
                  alert: moreAlert,
                  onTap: onMore,
                ),
              ],
            ),
          ),
          if (extended)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
              child: Row(
                children: [
                  Icon(
                    role == AppRole.owner
                        ? Icons.verified_user_outlined
                        : Icons.badge_outlined,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Consumer(
                      builder: (context, ref, _) {
                        final staff = ref.watch(activeStaffProvider);
                        return Text(
                          role == AppRole.owner
                              ? 'Owner'
                              : (staff?.name ?? 'Staff'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SideNavItem extends StatelessWidget {
  const _SideNavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.extended,
    required this.onTap,
    this.alert = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool extended;
  final VoidCallback onTap;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final duration = Motion.durationOf(context, Motion.fast);
    final fg = selected ? scheme.primary : scheme.onSurfaceVariant;
    final labelStyle = theme.textTheme.labelLarge?.copyWith(
      color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: extended
              ? AnimatedContainer(
                  duration: duration,
                  curve: Motion.curve,
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color:
                        selected ? scheme.primaryContainer : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      PopOnChange(
                        value: selected,
                        peak: 1.18,
                        child: Badge(
                          isLabelVisible: alert,
                          smallSize: 8,
                          child: Icon(icon, size: 22, color: fg),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: labelStyle,
                        ),
                      ),
                    ],
                  ),
                )
              : SizedBox(
                  height: 68,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AnimatedContainer(
                        duration: duration,
                        curve: Motion.curve,
                        width: 56,
                        height: 32,
                        decoration: BoxDecoration(
                          color: selected
                              ? scheme.primaryContainer
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: PopOnChange(
                          value: selected,
                          peak: 1.18,
                          child: Badge(
                            isLabelVisible: alert,
                            smallSize: 8,
                            child: Icon(icon, size: 22, color: fg),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: labelStyle?.copyWith(fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.visible,
    required this.location,
    required this.onMore,
    this.moreAlert = false,
  });

  final List<NavDestinationDef> visible;
  final String location;
  final VoidCallback onMore;

  /// Something under "More" needs attention (a dot on its icon).
  final bool moreAlert;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final palette = AppPalette.of(context);
    final primary = visible.where((d) => !d.inMoreMenu).toList();
    final selected = primary.indexWhere((d) => _matches(d, location));
    final moreSelected =
        visible.where((d) => d.inMoreMenu).any((d) => _matches(d, location));
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    // The bar's background paints through the gesture area; its CONTENT
    // pads by the real bottom inset.
    return Container(
      decoration: BoxDecoration(
        color: palette.navBackground,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SizedBox(
        height: 66,
        child: Row(
          children: [
            for (var i = 0; i < primary.length; i++)
              _BarItem(
                icon: i == selected ? primary[i].selectedIcon : primary[i].icon,
                label: primary[i].label,
                selected: i == selected,
                onTap: () => context.go(primary[i].location),
              ),
            _BarItem(
              icon: Icons.more_horiz,
              label: 'More',
              selected: moreSelected,
              alert: moreAlert,
              onTap: onMore,
            ),
          ],
        ),
      ),
    );
  }
}

class _BarItem extends StatelessWidget {
  const _BarItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.alert = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final duration = Motion.durationOf(context, Motion.standard);
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: Pressable(
          scale: 0.9,
          child: InkWell(
            onTap: onTap,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedContainer(
                  duration: duration,
                  curve: Motion.curve,
                  width: selected ? 54 : 40,
                  height: 30,
                  decoration: BoxDecoration(
                    color:
                        selected ? scheme.primaryContainer : Colors.transparent,
                    borderRadius: BorderRadius.circular(15),
                  ),
                  // The icon pops as its tab becomes active, so the
                  // switch is felt as well as seen. Never blocks the
                  // tap; collapses under reduced motion.
                  child: PopOnChange(
                    value: selected,
                    peak: 1.18,
                    child: Badge(
                      isLabelVisible: alert,
                      smallSize: 8,
                      child: Icon(
                        icon,
                        size: 22,
                        color:
                            selected ? scheme.primary : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                AnimatedDefaultTextStyle(
                  duration: duration,
                  style: theme.textTheme.labelSmall!.copyWith(
                    fontSize: 11.5,
                    letterSpacing: 0,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color:
                        selected ? scheme.onSurface : scheme.onSurfaceVariant,
                  ),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
