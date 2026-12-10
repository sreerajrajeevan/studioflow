import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/studio_time.dart';
import '../../core/theme.dart';
import '../../domain/models.dart';

/// Where an advance stands, in words a staff member understands.
String advanceStatusLabel(SalaryAdvance a, {bool reversed = false}) {
  if (a.isReversal) return 'Reversal';
  if (reversed) return 'Reversed';
  return switch (a.status) {
    AdvanceStatus.pending => 'Waiting for owner',
    AdvanceStatus.approved => 'Given',
    AdvanceStatus.declined => 'Declined',
  };
}

class AdvanceStatusPill extends StatelessWidget {
  const AdvanceStatusPill(
      {super.key, required this.advance, this.reversed = false});

  final SalaryAdvance advance;
  final bool reversed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette = AppPalette.of(context);
    final (bg, fg) = advance.isReversal || reversed
        ? (scheme.surfaceContainerHighest, scheme.onSurfaceVariant)
        : switch (advance.status) {
            AdvanceStatus.pending => (
                palette.warningContainer,
                ThemeConfig.onColorFor(palette.warningContainer),
              ),
            AdvanceStatus.approved => (
                palette.successContainer,
                ThemeConfig.onColorFor(palette.successContainer),
              ),
            AdvanceStatus.declined => (
                scheme.errorContainer,
                scheme.onErrorContainer,
              ),
          };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        advanceStatusLabel(advance, reversed: reversed),
        style: TextStyle(
          color: fg,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// "12 Dec · 4:05 pm" for an advance row.
String advanceWhen(SalaryAdvance a) {
  final (y, m, d) = StudioTime.parseKey(a.businessDateKey);
  final day = formatShortDate(DateTime(y, m, d));
  return '$day · ${formatTime(a.recordedAt.toLocal())}';
}

/// One label/value line of a money breakdown.
class MoneyRow extends StatelessWidget {
  const MoneyRow({
    super.key,
    required this.label,
    required this.value,
    this.caption,
    this.strong = false,
    this.valueKey,
  });

  final String label;
  final String value;
  final String? caption;
  final bool strong;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = strong
        ? theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)
        : theme.textTheme.bodyLarge;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: style),
                if (caption != null)
                  Text(caption!, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(value, key: valueKey, style: style),
        ],
      ),
    );
  }
}
