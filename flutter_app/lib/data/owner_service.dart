import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/state.dart';
import '../branding/studio_branding.dart';

export '../branding/owner_profile.dart';
import '../core/money.dart' show newDraftId;
import '../domain/models.dart';
import 'providers.dart';

/// The studio's owner as everyone sees it: name, and their team record
/// when they also do services.
final ownerProvider = Provider<ResolvedOwner>((ref) {
  final profile = ref.watch(brandingProvider.select((b) => b.owner));
  final team = ref.watch(employeesAdminProvider);
  return resolveOwner(profile, team);
});

/// A new team id for the owner's record.
String newOwnerEmployeeId() =>
    'emp_${newDraftId().substring('draft-'.length)}';

/// Changes the owner's name and/or whether they also do services.
///
/// Turning [worksAsStaff] on creates their team record (role "Owner")
/// or re-activates the one they had; turning it off deactivates it, so
/// past bills keep their name. Renaming renames that record too.
Future<void> updateOwner(
  WidgetRef ref, {
  String? name,
  bool? worksAsStaff,
}) async {
  final branding = ref.read(brandingProvider);
  final team = ref.read(employeesAdminProvider);
  final current = branding.owner;
  // Studios set up before the owner profile: adopt the "Owner" record.
  final legacy = current.configured ? null : resolveOwner(current, team);
  var profile = current.configured
      ? current
      : OwnerProfile(
          name: legacy?.employeeId != null ? legacy!.name : '',
          employeeId: legacy?.employeeId,
          worksAsStaff: legacy?.employeeId != null,
          configured: true,
        );
  profile = profile.copyWith(
    name: name?.trim(),
    worksAsStaff: worksAsStaff,
  );

  final admin = ref.read(employeesAdminProvider.notifier);
  Employee? record;
  for (final e in team) {
    if (e.id == profile.employeeId) record = e;
  }
  if (profile.worksAsStaff) {
    if (record == null) {
      record = Employee(
        id: newOwnerEmployeeId(),
        name: profile.displayName,
        role: OwnerProfile.ownerRole,
        joiningDate: DateTime.now(),
      );
      profile = profile.copyWith(employeeId: record.id);
      await admin.save(record);
    } else if (!record.isActive || record.name != profile.displayName) {
      await admin.save(
        record.copyWith(isActive: true, name: profile.displayName),
      );
    }
  } else if (record != null && record.isActive) {
    await admin.setActive(record.id, false);
  }

  ref.read(brandingProvider.notifier).state =
      ref.read(brandingProvider).copyWith(owner: profile);
  ref.invalidate(staffListProvider);
}
