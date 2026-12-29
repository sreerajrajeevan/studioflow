import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/format.dart';
import '../../core/motion.dart';
import '../../core/motion_kit.dart';
import '../../core/price_parse.dart';
import 'cart.dart';

/// Custom amount (2026-12-28): a one-off typed amount on the bill —
/// a special price for a regular — alongside the service catalog.
/// Anyone billing can add one; the line is labelled "Custom …" on the
/// bill, invoice and history so the owner can audit it later.

/// Opens the custom-amount dialog. On Add, the line goes on the bill
/// and a token flies to the bill summary, exactly like tapping a
/// service tile. [source] is the tapped tile/button's context, used
/// as the flight origin.
Future<void> showCustomAmountDialog(
  BuildContext source,
  WidgetRef ref,
) async {
  final result =
      await showDialog<({int amountPaise, String label, String reason})>(
    context: source,
    builder: (_) => const _CustomAmountDialog(),
  );
  if (result == null || !source.mounted) return;
  Motion.selectionHaptic();
  FlyToCart.launch(
    source,
    token: const FlightToken(label: '₹'),
  );
  ref.read(cartProvider.notifier).addCustomAmount(
        amountPaise: result.amountPaise,
        label: result.label,
        reason: result.reason,
      );
}

class _CustomAmountDialog extends StatefulWidget {
  const _CustomAmountDialog();

  @override
  State<_CustomAmountDialog> createState() => _CustomAmountDialogState();
}

class _CustomAmountDialogState extends State<_CustomAmountDialog> {
  final _amount = TextEditingController();
  final _label = TextEditingController();
  final _reason = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _label.dispose();
    _reason.dispose();
    super.dispose();
  }

  void _submit() {
    final paise = parseInrToPaise(_amount.text);
    if (paise == null || paise <= 0) {
      setState(() => _error = 'Enter an amount more than ${currencySymbol()}0');
      return;
    }
    Navigator.of(context).pop((
      amountPaise: paise,
      label: _label.text.trim(),
      reason: _reason.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Custom amount'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'A special price for this bill only. The label shows as a '
            '“Custom” line on the invoice; the reason goes only to '
            'the owner.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('custom_amount_field'),
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: 'Amount (${currencySymbol()})',
              prefixText: '${currencySymbol()} ',
              hintText: '200',
              errorText: _error,
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('custom_label_field'),
            controller: _label,
            maxLength: 40,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Label — shown on bill (optional)',
              hintText: 'Special price',
              counterText: '',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('custom_reason_field'),
            controller: _reason,
            maxLength: 120,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'Reason for owner (optional)',
              hintText: 'e.g. my relative — not shown on bill',
              counterText: '',
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          key: const ValueKey('custom_amount_add'),
          onPressed: _submit,
          icon: const Icon(Icons.add_rounded),
          label: const Text('Add to bill'),
        ),
      ],
    );
  }
}

/// The gold-accented tile that sits first in the service grid. Shows
/// how many custom lines are already on the bill; tapping always
/// opens the dialog (each special price is its own amount).
class CustomAmountTile extends ConsumerWidget {
  const CustomAmountTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quantity = ref.watch(
      cartProvider.select(
        (c) => c.lines
            .where((l) => l.isCustom)
            .fold(0, (sum, l) => sum + l.quantity),
      ),
    );
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = BorderRadius.circular(14);

    return Pressable(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const ValueKey('custom_amount_tile'),
          borderRadius: radius,
          onTap: () => showCustomAmountDialog(context, ref),
          child: Container(
            decoration: BoxDecoration(
              color: scheme.primaryContainer.withValues(alpha: 0.45),
              borderRadius: radius,
              border: Border.all(color: scheme.primary, width: 1.6),
            ),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.price_change_outlined,
                      size: 22,
                      color: scheme.primary,
                    ),
                    const Spacer(),
                    if (quantity > 0)
                      PopOnChange(
                        value: quantity,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 26),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.primary,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '$quantity',
                            key: const ValueKey('custom_qty_badge'),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: scheme.onPrimary,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const Spacer(),
                Semantics(
                  button: true,
                  label: 'Add custom amount',
                  child: Text(
                    'Custom amount',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Special price',
                  style: theme.textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Button form for the empty-catalog / no-search-match states, so a
/// custom amount is reachable even with no services to tap.
class CustomAmountButton extends ConsumerWidget {
  const CustomAmountButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return OutlinedButton.icon(
      key: const ValueKey('custom_amount_button'),
      onPressed: () => showCustomAmountDialog(context, ref),
      icon: const Icon(Icons.price_change_outlined),
      label: const Text('Add custom amount'),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48),
      ),
    );
  }
}
