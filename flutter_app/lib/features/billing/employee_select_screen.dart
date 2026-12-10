import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/state.dart';
import '../../branding/brand_logo.dart';
import '../../core/breakpoints.dart';
import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/motion_kit.dart';
import '../../data/owner_service.dart';
import '../../data/providers.dart';
import '../../domain/models.dart';
import 'cart.dart';
import 'drafts_sheet.dart';

/// Screen 1 of the billing flow (Task 5.1): "Who's billing?"
///
/// Lists ACTIVE employees from the repository as large selection cards.
/// Selecting one stores the employee ID in the billing session (the
/// cart) and advances immediately to Customer Details. Inactive
/// employees are never listed, so one can never be silently selected.
///
/// When an unfinished bill exists (crash recovery or a paused draft), a
/// resume card offers a straight path back into it with its employee
/// and customer intact.
class EmployeeSelectScreen extends ConsumerWidget {
  const EmployeeSelectScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branding = ref.watch(brandingProvider);
    final employees = ref.watch(staffListProvider);
    final cart = ref.watch(cartProvider);
    final theme = Theme.of(context);
    final layout = context.layoutClass;
    final hasResumable = !cart.isEmpty || cart.hasSession;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  BrandLogo(branding: branding, size: 38),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          branding.businessName,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (branding.tagline != null)
                          Text(
                            branding.tagline!,
                            style: theme.textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('drafts_button'),
                    tooltip: 'Saved drafts',
                    onPressed: () => showDraftsSheet(context),
                    icon: const Icon(Icons.drafts_outlined),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              ...revealEach([
                Text(
                  "Who's billing?",
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Choose ${branding.terms.aStaff} to start.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ]),
            ],
          ),
        ),
        if (hasResumable)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: Reveal(index: 2, child: _ResumeCard(cart: cart)),
          ),
        const SizedBox(height: 18),
        Expanded(
          child: employees.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'Could not load employees. $e',
                style: theme.textTheme.bodyMedium,
              ),
            ),
            data: (team) {
              final owner = ref.watch(ownerProvider);
              final list = ownerFirst(team, owner);
              if (list.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: _NoEmployees(),
                  ),
                );
              }
              if (layout == LayoutClass.compact) {
                // Premium compact rows (Task 5.2): lazy list, 84dp rows.
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 2, 20, 24),
                  itemCount: list.length,
                  itemBuilder: (context, i) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Reveal(
                      index: i,
                      delay: Motion.stagger * 2,
                      child: Pressable(
                        scale: 0.97,
                        child: _EmployeeRow(
                          employee: list[i],
                          selected: cart.billingEmployeeId == list[i].id,
                          isOwner: owner.isOwner(list[i]),
                        ),
                      ),
                    ),
                  ),
                );
              }
              return GridView.builder(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 24),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: layout == LayoutClass.expanded ? 3 : 2,
                  crossAxisSpacing: 14,
                  mainAxisSpacing: 14,
                  mainAxisExtent: 168,
                ),
                itemCount: list.length,
                itemBuilder: (context, i) => Reveal(
                  index: i,
                  delay: Motion.stagger * 2,
                  child: Pressable(
                    child: _EmployeeCard(
                      employee: list[i],
                      selected: cart.billingEmployeeId == list[i].id,
                      isOwner: owner.isOwner(list[i]),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ResumeCard extends ConsumerWidget {
  const _ResumeCard({required this.cart});

  final CartState cart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final who = cart.customerName.isNotEmpty
        ? cart.customerName
        : (cart.billingEmployeeName ?? 'Bill in progress');
    return Card(
      key: const ValueKey('resume_card'),
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(Icons.receipt_long_outlined, color: scheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Bill in progress — $who',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: scheme.onPrimaryContainer,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    cart.isEmpty
                        ? 'No services added yet'
                        : '${cart.itemCount} item${cart.itemCount == 1 ? '' : 's'} · ${inr(cart.totalPaise)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ],
              ),
            ),
            FilledButton(
              key: const ValueKey('resume_button'),
              onPressed: () => context.go('/billing/services'),
              child: const Text('Resume'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact premium employee row for phones (Task 5.2): 84dp tall,
/// avatar + name + role, a chevron that becomes a gold check with a
/// gold accent line when this employee is the session's biller.
/// Tap feedback is immediate (ink + selection haptic) and navigation
/// is never delayed by the animation system.
class _EmployeeRow extends ConsumerWidget {
  const _EmployeeRow({
    required this.employee,
    required this.selected,
    this.isOwner = false,
  });

  final Employee employee;
  final bool selected;

  /// The studio owner: filled with the studio colour and crowned.
  final bool isOwner;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = isOwner ? scheme.onPrimary : scheme.onSurface;
    final soft = isOwner
        ? scheme.onPrimary.withValues(alpha: 0.8)
        : scheme.onSurfaceVariant;
    return Material(
      color: isOwner ? scheme.primary : scheme.surface,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('employee_card_${employee.id}'),
        onTap: () {
          Motion.selectionHaptic();
          startBillWith(ref, employee);
          context.go('/billing/customer');
        },
        child: Container(
          height: 84,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isOwner
                  ? scheme.primary
                  : selected
                      ? scheme.primary
                      : scheme.outline,
              width: 1,
            ),
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: Motion.durationOf(context, Motion.fast),
                curve: Motion.curve,
                width: selected ? 3 : 0,
                color: isOwner ? scheme.onPrimary : scheme.primary,
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      _Avatar(employee: employee, size: 48, isOwner: isOwner),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              employee.name,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight:
                                    isOwner ? FontWeight.w800 : FontWeight.w600,
                                color: ink,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (isOwner || employee.role.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                isOwner ? 'Owner' : employee.role,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: soft,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (selected)
                        Icon(Icons.check_circle,
                            color: isOwner ? scheme.onPrimary : scheme.primary,
                            size: 22)
                      else
                        Icon(Icons.chevron_right, color: soft, size: 22),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmployeeCard extends ConsumerWidget {
  const _EmployeeCard({
    required this.employee,
    required this.selected,
    this.isOwner = false,
  });

  final Employee employee;
  final bool selected;
  final bool isOwner;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = isOwner ? scheme.onPrimary : null;
    return Material(
      color: isOwner
          ? scheme.primary
          : selected
              ? scheme.primaryContainer
              : scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: ValueKey('employee_card_${employee.id}'),
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          Motion.selectionHaptic();
          startBillWith(ref, employee);
          context.go('/billing/customer');
        },
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isOwner
                  ? (selected ? scheme.onPrimary : scheme.primary)
                  : selected
                      ? scheme.primary
                      : scheme.outline,
              width: selected ? 2 : 1,
            ),
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _Avatar(employee: employee, size: 52, isOwner: isOwner),
              const SizedBox(height: 10),
              Text(
                employee.name,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: ink,
                  fontWeight: isOwner ? FontWeight.w800 : null,
                ),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (isOwner || employee.role.isNotEmpty)
                Text(
                  isOwner ? 'Owner' : employee.role,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: isOwner
                        ? scheme.onPrimary.withValues(alpha: 0.8)
                        : null,
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              if (selected) ...[
                const SizedBox(height: 6),
                Icon(Icons.check_circle,
                    color: isOwner ? scheme.onPrimary : scheme.primary,
                    size: 20),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Employee avatar: the stored photo when one exists on disk, otherwise
/// initials on the accent-tinted disc. Never a stock image.
class _Avatar extends StatelessWidget {
  const _Avatar({
    required this.employee,
    required this.size,
    this.isOwner = false,
  });

  final Employee employee;
  final double size;

  /// Adds a small crown on the avatar's corner.
  final bool isOwner;

  @override
  Widget build(BuildContext context) {
    final face = _face(context);
    if (!isOwner) return face;
    final scheme = Theme.of(context).colorScheme;
    final badge = size * 0.42;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          face,
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              width: badge,
              height: badge,
              decoration: BoxDecoration(
                color: scheme.onPrimary,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.primary, width: 2),
              ),
              child: Icon(
                Icons.workspace_premium_rounded,
                size: badge * 0.66,
                color: scheme.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _face(BuildContext context) {
    final path = employee.photoPath;
    if (path != null && path.isNotEmpty && File(path).existsSync()) {
      return ClipOval(
        child: Image.file(
          File(path),
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _initials(context),
        ),
      );
    }
    return _initials(context);
  }

  Widget _initials(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final parts = employee.name.trim().split(RegExp(r'\s+'));
    final initials =
        parts.take(2).map((p) => p.isEmpty ? '' : p[0].toUpperCase()).join();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        initials.isEmpty ? '?' : initials,
        style: TextStyle(
          fontSize: size * 0.36,
          fontWeight: FontWeight.w700,
          color: scheme.onSecondaryContainer,
        ),
      ),
    );
  }
}

class _NoEmployees extends ConsumerWidget {
  const _NoEmployees();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final terms = ref.watch(termsProvider);
    final isOwner = ref.watch(roleProvider) == AppRole.owner;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          children: [
            Icon(
              Icons.groups_outlined,
              size: 40,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              'No active ${terms.staffPluralLower} yet',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              'Add ${terms.aStaff} first — every bill needs someone billing it.',
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            if (isOwner)
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('add_employees_button'),
                    onPressed: () => context.go('/employees'),
                    icon: const Icon(Icons.person_add_outlined),
                    label: Text('Add ${terms.staffPluralLower}'),
                  ),
                  // Owners who do the work themselves can start right away.
                  if (!ref.watch(ownerProvider).worksAsStaff)
                    OutlinedButton.icon(
                      key: const ValueKey('owner_works_button'),
                      onPressed: () => updateOwner(ref, worksAsStaff: true),
                      icon: const Icon(Icons.workspace_premium_rounded),
                      label: const Text('I do the work myself'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Starts (or continues) the bill with [employee] as the biller. A brand
/// new bill also picks up the studio's default tax rate.
void startBillWith(WidgetRef ref, Employee employee) {
  final cart = ref.read(cartProvider);
  final notifier = ref.read(cartProvider.notifier);
  final isNewBill = cart.draftId == null && cart.isEmpty;
  notifier.setBillingEmployee(employee.id, employee.name);
  final defaultTax = ref.read(brandingProvider).defaultTaxBp;
  if (isNewBill && defaultTax > 0) notifier.setTaxBasisPoints(defaultTax);
}
