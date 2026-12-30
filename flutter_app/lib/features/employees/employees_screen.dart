import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state.dart';
import '../../core/format.dart';
import '../../core/money.dart';
import '../../core/price_parse.dart';
import '../../data/cloud/sync_controller.dart';
import '../../data/owner_service.dart';
import 'phone_access_sheet.dart';
import '../../data/providers.dart';
import '../../domain/models.dart';
import '../shared/sample_badge.dart';

/// Employees (Task 4): real Drift-backed team records. The owner adds,
/// edits and deactivates employees; staff see a read-only list of
/// names/roles (salary details are owner-only). Employees are NEVER
/// deleted — deactivation preserves their attendance, advances and
/// invoice history.
class EmployeesScreen extends ConsumerStatefulWidget {
  const EmployeesScreen({super.key});

  @override
  ConsumerState<EmployeesScreen> createState() => _EmployeesScreenState();
}

class _EmployeesScreenState extends ConsumerState<EmployeesScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(employeesAdminProvider.notifier).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final employees = ref.watch(employeesAdminProvider);
    final isOwner = ref.watch(roleProvider) == AppRole.owner;
    // The owner's own record (when they also do services) comes first.
    final ownerId = ref.watch(brandingProvider).owner.employeeId ??
        ref.watch(ownerProvider).employeeId;
    final active = [
      ...employees.where((e) => e.isActive && e.id == ownerId),
      ...employees.where((e) => e.isActive && e.id != ownerId),
    ];
    final inactive = employees.where((e) => !e.isActive).toList();

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        ScreenHeader(
          title: termsOf(context).staffPlural,
          subtitle: isOwner
              ? 'Add people, edit their details or connect their phones.'
              : 'Your studio team. Only the owner can see salaries and '
                  'make changes.',
        ),
        if (isOwner)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                key: const ValueKey('add_employee_button'),
                onPressed: () => _openEditor(context),
                icon: const Icon(Icons.person_add_outlined),
                label: Text('Add ${termsOf(context).staffLower}'),
              ),
            ),
          ),
        if (employees.isEmpty)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text('No ${termsOf(context).staffPluralLower} yet.'),
          ),
        for (final employee in active)
          _EmployeeTile(
            employee: employee,
            isOwner: isOwner,
            isStudioOwner: employee.id == ownerId,
            onEdit: _openEditor,
          ),
        if (inactive.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Text('Inactive', style: theme.textTheme.titleSmall),
          ),
          for (final employee in inactive)
            _EmployeeTile(
              employee: employee,
              isOwner: isOwner,
              isStudioOwner: employee.id == ownerId,
              onEdit: _openEditor,
            ),
        ],
      ],
    );
  }

  Future<void> _openEditor(BuildContext context, [Employee? existing]) async {
    final saved = await showDialog<Employee>(
      context: context,
      builder: (_) => _EmployeeEditor(existing: existing),
    );
    if (saved == null) return;
    await ref.read(employeesAdminProvider.notifier).save(saved);
    if (saved.id == ref.read(brandingProvider).owner.employeeId) {
      // Keep the owner's name in step with their team record.
      await updateOwner(ref, name: saved.name);
    }
    // Billing's staff picker reads the same repository — refresh it.
    ref.invalidate(staffListProvider);
  }
}

class _EmployeeTile extends ConsumerWidget {
  const _EmployeeTile({
    required this.employee,
    required this.isOwner,
    required this.onEdit,
    this.isStudioOwner = false,
  });

  final Employee employee;

  /// Whether the person USING the app has owner rights.
  final bool isOwner;

  /// Whether this record is the studio owner themself.
  final bool isStudioOwner;
  final void Function(BuildContext, [Employee?]) onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    // Online as the owner: each team member can be invited to their phone.
    final account = ref.watch(cloudProvider).account;
    final canInvite = isOwner &&
        account != null &&
        !account.isStaff &&
        employee.isActive &&
        !isStudioOwner;
    final accessByTeam = canInvite
        ? ref.watch(phoneAccessProvider).valueOrNull
        : null;
    final access = accessByTeam == null ? null : accessByTeam[employee.id];
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.fromLTRB(20, 6, 20, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
          key: ValueKey('team_${employee.id}'),
          contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          leading: CircleAvatar(
            backgroundColor: scheme.primaryContainer,
            foregroundColor: scheme.onPrimaryContainer,
            child: isStudioOwner ? const Icon(Icons.workspace_premium_outlined)
                : Text(employee.name.isEmpty ? '?' : employee.name[0].toUpperCase())),
          title: Text(employee.name, style: theme.textTheme.titleMedium),
          subtitle: Text([
            if (isStudioOwner) 'Owner' else if (employee.role.isNotEmpty) employee.role,
            if (isOwner) employee.salaryType == SalaryType.monthly
                ? '${inr(employee.monthlySalaryPaise)} per month'
                : '${inr(employee.monthlySalaryPaise)} per day',
            if (!employee.isActive) 'Inactive',
          ].join(' · ')),
          onTap: isOwner ? () => onEdit(context, employee) : null,
        ),
        if (isOwner) Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: Wrap(spacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
            TextButton.icon(onPressed: () => onEdit(context, employee),
                icon: const Icon(Icons.edit_outlined, size: 17), label: const Text('Edit details')),
            if (canInvite) TextButton.icon(
              key: ValueKey('phone_access_${employee.id}'),
              onPressed: () => showPhoneAccessSheet(context, employee),
              icon: Icon(access?.joined ?? false ? Icons.mobile_friendly : Icons.phone_android_outlined,
                  size: 17), label: const Text('Phone access')),
            PopupMenuButton<bool>(
              tooltip: 'Employee options',
              itemBuilder: (_) => [PopupMenuItem(value: !employee.isActive,
                child: Text(employee.isActive ? 'Deactivate employee' : 'Reactivate employee'))],
              onSelected: (value) async {
                final confirmed = await showDialog<bool>(context: context,
                  builder: (dialog) => AlertDialog(
                    title: Text(value ? 'Reactivate ${employee.name}?' : 'Deactivate ${employee.name}?'),
                    content: Text(value ? 'They will appear in your active team again.'
                        : isStudioOwner
                            ? 'You will stop appearing in the billing team. Your owner access and past records will stay.'
                            : 'Past bills and salary records will be kept. Their phone access will be removed.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
                      FilledButton(onPressed: () => Navigator.pop(dialog, true),
                          child: Text(value ? 'Reactivate' : 'Deactivate')),
                    ],
                  ));
                if (confirmed != true) return;
                if (isStudioOwner) {
                  await updateOwner(ref, worksAsStaff: value);
                } else {
                  await ref.read(employeesAdminProvider.notifier).setActive(employee.id, value);
                }
                ref.invalidate(staffListProvider);
              },
            ),
          ]),
        ),
      ]),
    );
  }
}

class _EmployeeEditor extends StatefulWidget {
  const _EmployeeEditor({this.existing});

  final Employee? existing;

  @override
  State<_EmployeeEditor> createState() => _EmployeeEditorState();
}

class _EmployeeEditorState extends State<_EmployeeEditor> {
  late final TextEditingController _name =
      TextEditingController(text: widget.existing?.name ?? '');
  late final TextEditingController _role =
      TextEditingController(text: widget.existing?.role ?? '');
  late final TextEditingController _phone =
      TextEditingController(text: widget.existing?.phone ?? '');
  late final TextEditingController _salary = TextEditingController(
    text: widget.existing == null
        ? ''
        : formatPaiseForInput(widget.existing!.monthlySalaryPaise),
  );
  late SalaryType _salaryType =
      widget.existing?.salaryType ?? SalaryType.monthly;
  late DateTime? _joining = widget.existing?.joiningDate;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _role.dispose();
    _phone.dispose();
    _salary.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        '${widget.existing == null ? 'Add' : 'Edit'} ${termsOf(context).staffLower}',
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _name,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'Full name',
                  errorText: _error,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _role,
                decoration: const InputDecoration(
                  labelText: 'Job role (e.g. Barber, Receptionist)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone (optional)',
                ),
              ),
              const SizedBox(height: 14),
              SegmentedButton<SalaryType>(
                segments: const [
                  ButtonSegment(
                    value: SalaryType.monthly,
                    label: Text('Monthly salary'),
                  ),
                  ButtonSegment(
                    value: SalaryType.daily,
                    label: Text('Daily wage'),
                  ),
                ],
                selected: {_salaryType},
                onSelectionChanged: (s) =>
                    setState(() => _salaryType = s.first),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _salary,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: _salaryType == SalaryType.monthly
                      ? 'Base salary per month (${currencySymbol()})'
                      : 'Wage per day (${currencySymbol()})',
                ),
              ),
              const SizedBox(height: 10),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Joining date'),
                subtitle: Text(
                  _joining == null
                      ? 'Not set'
                      : '${_joining!.day}/${_joining!.month}/${_joining!.year}',
                ),
                trailing: TextButton(
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _joining ?? DateTime.now(),
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (picked != null) setState(() => _joining = picked);
                  },
                  child: const Text('Pick'),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          child: Text('Save ${termsOf(context).staffLower}'),
        ),
      ],
    );
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Name is required.');
      return;
    }
    final salary = parseInrToPaise(_salary.text);
    if (salary == null) {
      setState(() => _error = 'Enter a valid salary amount.');
      return;
    }
    Navigator.of(context).pop(
      Employee(
        id: widget.existing?.id ??
            'emp_${newDraftId().substring('draft-'.length)}',
        name: name,
        role: _role.text.trim(),
        phone: _phone.text.trim(),
        salaryType: _salaryType,
        monthlySalaryPaise: salary,
        isActive: widget.existing?.isActive ?? true,
        joiningDate: _joining,
        photoPath: widget.existing?.photoPath,
        createdAt: widget.existing?.createdAt,
      ),
    );
  }
}
