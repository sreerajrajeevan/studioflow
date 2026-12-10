import 'package:flutter/foundation.dart';

/// How staff may take salary advances themselves (from "My pay").
enum AdvanceApproval {
  /// Each request waits until the owner approves it.
  ownerApproves,

  /// Requests within the staff member's limit count as taken straight
  /// away; the owner still sees every one and can reverse it.
  automatic,
}

/// The studio's rules for staff salary advances. Lives in the studio
/// settings (so it syncs to every device of the studio with the profile).
@immutable
class AdvancePolicy {
  const AdvancePolicy({
    this.staffCanRequest = true,
    this.approval = AdvanceApproval.ownerApproves,
    this.limitPercent = 50,
    this.dailyLimitPaise = 0,
  });

  /// The defaults: staff may ask, the owner approves each request, and
  /// a person can have up to half of what they have earned so far this
  /// month as advances.
  static const standard = AdvancePolicy();

  /// Whether "My pay" offers the advance form at all.
  final bool staffCanRequest;
  final AdvanceApproval approval;

  /// Advances (taken + waiting) may reach this share of the salary
  /// earned so far this month. 1–100.
  final int limitPercent;

  /// Most a person can ask for in one day (taken + waiting today).
  /// 0 = no daily cap.
  final int dailyLimitPaise;

  AdvancePolicy copyWith({
    bool? staffCanRequest,
    AdvanceApproval? approval,
    int? limitPercent,
    int? dailyLimitPaise,
  }) =>
      AdvancePolicy(
        staffCanRequest: staffCanRequest ?? this.staffCanRequest,
        approval: approval ?? this.approval,
        limitPercent: limitPercent ?? this.limitPercent,
        dailyLimitPaise: dailyLimitPaise ?? this.dailyLimitPaise,
      );

  Map<String, Object?> toJson() => {
        'staffCanRequest': staffCanRequest,
        'approval': approval.name,
        'limitPercent': limitPercent,
        'dailyLimitMinor': dailyLimitPaise,
      };

  /// Unknown or out-of-range values keep the defaults.
  static AdvancePolicy fromJson(Object? raw) {
    if (raw is! Map) return standard;
    final approvalName = raw['approval'];
    final percent = raw['limitPercent'];
    final daily = raw['dailyLimitMinor'];
    return AdvancePolicy(
      staffCanRequest: raw['staffCanRequest'] is bool
          ? raw['staffCanRequest'] as bool
          : standard.staffCanRequest,
      approval: AdvanceApproval.values.firstWhere(
        (a) => a.name == approvalName,
        orElse: () => standard.approval,
      ),
      limitPercent: percent is int && percent >= 1 && percent <= 100
          ? percent
          : standard.limitPercent,
      dailyLimitPaise:
          daily is int && daily >= 0 ? daily : standard.dailyLimitPaise,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AdvancePolicy &&
      other.staffCanRequest == staffCanRequest &&
      other.approval == approval &&
      other.limitPercent == limitPercent &&
      other.dailyLimitPaise == dailyLimitPaise;

  @override
  int get hashCode =>
      Object.hash(staffCanRequest, approval, limitPercent, dailyLimitPaise);
}
