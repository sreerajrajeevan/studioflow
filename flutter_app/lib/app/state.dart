import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../branding/studio_branding.dart';

/// Active studio branding. Settings edits and preset picks update this and
/// the whole app re-themes immediately (MaterialApp watches it).
final brandingProvider = StateProvider<StudioBranding>(
  (ref) => genericStudioBranding,
);

/// True on a brand-new installation (no saved studio profile): the
/// splash forwards to the first-run setup instead of billing. Set once
/// by main(); the setup flow clears it when the owner finishes.
final setupRequiredProvider = StateProvider<bool>((ref) => false);

/// The studio's own words for staff, customers and services.
final termsProvider = Provider<StudioTerms>(
  (ref) => ref.watch(brandingProvider).terms,
);

/// The studio's terms for widgets without a WidgetRef (dialogs, small
/// stateless pieces). Not reactive — fine for short-lived UI.
StudioTerms termsOf(BuildContext context) =>
    ProviderScope.containerOf(context, listen: false).read(termsProvider);

/// Two future roles. STAFF hides administrative destinations in the UI.
enum AppRole { owner, staff }

/// Who is using the app right now. Without an owner PIN the device runs
/// in owner mode (a single-person studio). Once the owner sets a PIN the
/// app starts LOCKED and each person unlocks with their own PIN; owner
/// screens (settings, payroll, prices, team) then need the owner's PIN.
final roleProvider = StateProvider<AppRole>((ref) => AppRole.owner);

/// True when the owner has set a PIN (the device lock is on).
final lockEnabledProvider = StateProvider<bool>((ref) => false);

/// True once someone has unlocked the device with their PIN.
final unlockedProvider = StateProvider<bool>((ref) => false);

/// The person who unlocked the device (null = the owner, or no lock).
class ActiveUser {
  const ActiveUser({required this.employeeId, required this.name});

  final String employeeId;
  final String name;
}

final activeStaffProvider = StateProvider<ActiveUser?>((ref) => null);

/// The label written on audit records (payment confirmations,
/// attendance marks, voids): "Owner" or "Staff: <name>".
final actorProvider = Provider<String>((ref) {
  if (ref.watch(roleProvider) == AppRole.owner) return 'Owner';
  final staff = ref.watch(activeStaffProvider);
  return staff == null ? 'Staff' : 'Staff: ${staff.name}';
});

/// Where the app should go when it needs a person: the lock screen when
/// the device lock is on and nobody has unlocked it.
bool isLocked(Ref ref) =>
    ref.read(lockEnabledProvider) && !ref.read(unlockedProvider);

/// Destinations a role may see in navigation. Staff keep the counter
/// workflows (home, billing, attendance, allowed history, dashboard).
bool roleCanSee(AppRole role, String location) {
  if (location == '/setup') return role == AppRole.owner;
  if (location == '/lock') return true;
  // The platform admin console: its own Google sign-in, any device.
  if (location == '/admin') return true;
  // "My pay" is a staff member's own page (their earnings and advance
  // requests); the owner manages everyone's advances in /advances.
  if (location == '/my-pay') return role == AppRole.staff;
  if (role == AppRole.owner) return true;
  const staffAllowed = {
    '/home',
    '/billing',
    '/attendance',
    '/history',
    '/dashboard',
  };
  // The billing FLOW has sub-routes (customer details, services) — all
  // of /billing is one counter workflow for staff.
  if (location.startsWith('/billing')) return true;
  return staffAllowed.contains(location);
}
