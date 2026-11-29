import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/motion.dart';

/// A large numeric keypad for 4–6 digit PINs.
///
/// [onSubmit] receives the PIN and returns null when accepted or an error
/// message to show (the entry is then cleared). Submits automatically at
/// [autoSubmitLength] digits when given, otherwise with the ✓ key.
class PinPad extends StatefulWidget {
  const PinPad({
    super.key,
    required this.title,
    required this.onSubmit,
    this.subtitle,
    this.autoSubmitLength,
  });

  final String title;
  final String? subtitle;
  final Future<String?> Function(String pin) onSubmit;
  final int? autoSubmitLength;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  String _pin = '';
  String? _error;
  bool _busy = false;

  Future<void> _submit() async {
    if (_busy || _pin.length < 4) return;
    setState(() => _busy = true);
    final error = await widget.onSubmit(_pin);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      if (error != null) {
        _pin = '';
        HapticFeedback.heavyImpact();
      }
    });
  }

  void _press(String digit) {
    if (_busy || _pin.length >= 6) return;
    Motion.selectionHaptic();
    setState(() {
      _pin += digit;
      _error = null;
    });
    if (widget.autoSubmitLength != null &&
        _pin.length == widget.autoSubmitLength) {
      _submit();
    }
  }

  void _backspace() {
    if (_busy || _pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dots = widget.autoSubmitLength ?? (_pin.length < 4 ? 4 : _pin.length);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.title,
            style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
        if (widget.subtitle != null) ...[
          const SizedBox(height: 4),
          Text(widget.subtitle!,
              style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
        ],
        const SizedBox(height: 20),
        Semantics(
          label: '${_pin.length} digits entered',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < dots; i++)
                AnimatedContainer(
                  duration: Motion.durationOf(context, Motion.fast),
                  margin: const EdgeInsets.symmetric(horizontal: 7),
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < _pin.length ? scheme.primary : Colors.transparent,
                    border: Border.all(
                      color: _error != null ? scheme.error : scheme.outline,
                      width: 1.6,
                    ),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(
          height: 32,
          child: Center(
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    _error ?? '',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: scheme.error),
                  ),
          ),
        ),
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ])
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [for (final d in row) _Key(label: d, onTap: () => _press(d))],
          ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Key(
              icon: Icons.backspace_outlined,
              semanticLabel: 'Delete',
              onTap: _backspace,
            ),
            _Key(label: '0', onTap: () => _press('0')),
            _Key(
              key: const ValueKey('pin_submit'),
              icon: Icons.check_rounded,
              semanticLabel: 'Done',
              filled: true,
              onTap: _pin.length >= 4 ? _submit : null,
            ),
          ],
        ),
      ],
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({
    super.key,
    this.label,
    this.icon,
    this.semanticLabel,
    this.filled = false,
    required this.onTap,
  });

  final String? label;
  final IconData? icon;
  final String? semanticLabel;
  final bool filled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bg = filled
        ? (onTap == null ? scheme.surfaceContainerHighest : scheme.primary)
        : scheme.surfaceContainer;
    final fg = filled
        ? (onTap == null ? scheme.onSurfaceVariant : scheme.onPrimary)
        : scheme.onSurface;
    return Padding(
      padding: const EdgeInsets.all(6),
      child: Semantics(
        button: true,
        label: semanticLabel ?? label,
        child: Material(
          color: bg,
          shape: const CircleBorder(),
          child: InkWell(
            key: label == null ? null : ValueKey('pin_key_$label'),
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 68,
              height: 68,
              child: Center(
                child: label != null
                    ? Text(
                        label!,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          color: fg,
                          fontWeight: FontWeight.w600,
                        ),
                      )
                    : Icon(icon, color: fg),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Asks for a new PIN twice. Returns the PIN, or null when cancelled.
Future<String?> askNewPin(BuildContext context, {required String title}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: _NewPinFlow(title: title),
      ),
    ),
  );
}

class _NewPinFlow extends StatefulWidget {
  const _NewPinFlow({required this.title});

  final String title;

  @override
  State<_NewPinFlow> createState() => _NewPinFlowState();
}

class _NewPinFlowState extends State<_NewPinFlow> {
  String? _first;

  @override
  Widget build(BuildContext context) {
    return PinPad(
      key: ValueKey(_first == null ? 'first' : 'confirm'),
      title: _first == null ? widget.title : 'Enter it again',
      subtitle: _first == null ? '4 to 6 digits' : 'To make sure it’s right',
      onSubmit: (pin) async {
        if (_first == null) {
          if (RegExp(r'^(\d)\1+$').hasMatch(pin) ||
              const {'1234', '123456', '0123', '4321'}.contains(pin)) {
            return 'Too easy to guess — choose another';
          }
          setState(() => _first = pin);
          return null;
        }
        if (pin != _first) {
          setState(() => _first = null);
          return 'PINs didn’t match — start again';
        }
        Navigator.of(context).pop(pin);
        return null;
      },
    );
  }
}
