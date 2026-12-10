import '../domain/models.dart';

/// The studio's owner: the person who set the studio up and has full
/// access. Owners don't always do services themselves, so taking part in
/// billing as one of the team is a separate choice ([worksAsStaff]).
///
/// When the owner works, [employeeId] points at their team record (role
/// "Owner"); the record is kept (inactive) if they stop, so their past
/// bills and attendance stay attached to them.
class OwnerProfile {
  const OwnerProfile({
    this.name = '',
    this.employeeId,
    this.worksAsStaff = false,
    this.configured = false,
  });

  /// The owner's name. Empty → shown as "Owner".
  final String name;
  final String? employeeId;
  final bool worksAsStaff;

  /// False for studios set up before the owner profile existed; those
  /// fall back to a team member whose role is "Owner" ([resolveOwner]).
  final bool configured;

  static const ownerRole = 'Owner';

  String get displayName => name.trim().isEmpty ? 'Owner' : name.trim();

  OwnerProfile copyWith({
    String? name,
    String? employeeId,
    bool? worksAsStaff,
  }) =>
      OwnerProfile(
        name: name ?? this.name,
        employeeId: employeeId ?? this.employeeId,
        worksAsStaff: worksAsStaff ?? this.worksAsStaff,
        configured: true,
      );

  Map<String, Object?> toJson() => {
        'name': name,
        'employeeId': employeeId,
        'worksAsStaff': worksAsStaff,
      };

  /// Reads a stored profile; anything malformed falls back to defaults.
  static OwnerProfile fromJson(Object? json) {
    if (json is! Map) return const OwnerProfile();
    final name = json['name'];
    final id = json['employeeId'];
    final works = json['worksAsStaff'];
    return OwnerProfile(
      name: name is String ? name : '',
      employeeId: id is String && id.isNotEmpty ? id : null,
      worksAsStaff: works is bool && works,
      configured: true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is OwnerProfile &&
      other.name == name &&
      other.employeeId == employeeId &&
      other.worksAsStaff == worksAsStaff &&
      other.configured == configured;

  @override
  int get hashCode => Object.hash(name, employeeId, worksAsStaff, configured);
}

/// Who the owner is right now, worked out from the stored profile and the
/// team list.
class ResolvedOwner {
  const ResolvedOwner({required this.name, this.employeeId});

  final String name;

  /// The owner's ACTIVE team record when they also do services, else null.
  final String? employeeId;

  bool get worksAsStaff => employeeId != null;

  bool isOwner(Employee e) => employeeId != null && e.id == employeeId;
}

ResolvedOwner resolveOwner(OwnerProfile profile, List<Employee> team) {
  if (profile.configured) {
    final id = profile.employeeId;
    final active = profile.worksAsStaff &&
        id != null &&
        team.any((e) => e.id == id && e.isActive);
    return ResolvedOwner(
      name: profile.displayName,
      employeeId: active ? id : null,
    );
  }
  // Studios set up earlier: the first-run "your name" became a team
  // member with the role "Owner".
  for (final e in team) {
    if (e.isActive &&
        e.role.trim().toLowerCase() == OwnerProfile.ownerRole.toLowerCase()) {
      return ResolvedOwner(name: e.name, employeeId: e.id);
    }
  }
  return const ResolvedOwner(name: 'Owner');
}

/// Owner first, then everyone else in their existing order.
List<Employee> ownerFirst(List<Employee> team, ResolvedOwner owner) {
  if (!owner.worksAsStaff) return team;
  return [
    ...team.where(owner.isOwner),
    ...team.where((e) => !owner.isOwner(e)),
  ];
}
