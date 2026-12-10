import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../branding/brand_logo.dart';
import '../../branding/studio_branding.dart';
import '../../core/currency.dart';
import '../../core/theme.dart';

/// Pickers shared by the first-run setup and Settings, so both screens
/// customise a studio in exactly the same way.

/// Opens the gallery and returns the chosen logo as a `custom:` data
/// value for [StudioBranding.logoAssetPath], or null when cancelled.
/// Shows a snackbar for images that are too large or unreadable.
Future<String?> pickStudioLogo(BuildContext context) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 768,
      maxHeight: 768,
      imageQuality: 85,
    );
    if (picked == null) return null;
    if (await picked.length() > 512 * 1024) {
      throw const FormatException('Choose an image smaller than 512 KB.');
    }
    final bytes = await picked.readAsBytes();
    return 'custom:${base64Encode(bytes)}';
  } catch (_) {
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('Unable to load logo. Choose a smaller image.'),
      ),
    );
    return null;
  }
}

/// Round accent swatches.
class AccentPicker extends StatelessWidget {
  const AccentPicker({
    super.key,
    required this.selected,
    required this.onChanged,
    this.colors = accentPalette,
  });

  final Color selected;
  final ValueChanged<Color> onChanged;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final options = [
      ...colors,
      if (!colors.any((c) => c.toARGB32() == selected.toARGB32())) selected,
    ];
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final color in options)
          Semantics(
            button: true,
            selected: color.toARGB32() == selected.toARGB32(),
            label: 'Accent colour',
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => onChanged(color),
              child: Container(
                width: 42,
                height: 42,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: color.toARGB32() == selected.toARGB32()
                        ? scheme.onSurface
                        : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: Container(
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: scheme.outline.withValues(alpha: 0.6),
                    ),
                  ),
                  child: color.toARGB32() == selected.toARGB32()
                      ? Icon(
                          Icons.check_rounded,
                          size: 18,
                          color: ThemeConfig.onColorFor(color),
                        )
                      : null,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Light / Dark / Auto.
class ThemePreferenceSelector extends StatelessWidget {
  const ThemePreferenceSelector({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final ThemePreference value;
  final ValueChanged<ThemePreference> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: SegmentedButton<ThemePreference>(
        segments: const [
          ButtonSegment(
            value: ThemePreference.light,
            label: Text('Light'),
            icon: Icon(Icons.light_mode_outlined),
          ),
          ButtonSegment(
            value: ThemePreference.dark,
            label: Text('Dark'),
            icon: Icon(Icons.dark_mode_outlined),
          ),
          ButtonSegment(
            value: ThemePreference.system,
            label: Text('Auto'),
            icon: Icon(Icons.brightness_auto_outlined),
          ),
        ],
        selected: {value},
        showSelectedIcon: false,
        onSelectionChanged: (s) => onChanged(s.first),
      ),
    );
  }
}

/// Grid of business types.
class BusinessTypeGrid extends StatelessWidget {
  const BusinessTypeGrid({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final BusinessType selected;
  final ValueChanged<BusinessType> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 720
            ? 4
            : constraints.maxWidth >= 420
                ? 3
                : 2;
        const spacing = 10.0;
        final width =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final type in BusinessType.values)
              SizedBox(
                width: width,
                child: Material(
                  color: type == selected
                      ? scheme.primaryContainer
                      : scheme.surface,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    key: ValueKey('business_type_${type.name}'),
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => onChanged(type),
                    child: Container(
                      height: 84,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: type == selected
                              ? scheme.primary
                              : scheme.outline,
                          width: type == selected ? 1.6 : 1,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            type.icon,
                            size: 24,
                            color: type == selected
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            type.label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: type == selected
                                  ? scheme.onPrimaryContainer
                                  : scheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Dropdown over a fixed list of terms; keeps an unknown stored value.
class TermDropdown extends StatelessWidget {
  const TermDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final String value;
  final List<String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final items = [...options, if (!options.contains(value)) value];
    return DropdownButtonFormField<String>(
      key: ValueKey('term_${label}_$value'),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final option in items)
          DropdownMenuItem(value: option, child: Text(option)),
      ],
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    );
  }
}

/// Currency dropdown.
class CurrencyDropdown extends StatelessWidget {
  const CurrencyDropdown({
    super.key,
    required this.code,
    required this.onChanged,
  });

  final String code;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final selected = currencyFor(code).code;
    return DropdownButtonFormField<String>(
      key: ValueKey('currency_$selected'),
      initialValue: selected,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Currency',
        prefixIcon: Icon(Icons.payments_outlined),
      ),
      items: [
        for (final c in supportedCurrencies)
          DropdownMenuItem(
            value: c.code,
            child: Text(
              '${c.code} · ${c.name} (${c.symbol.trim()})',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    );
  }
}

/// A small live mock-up of the app in the studio's look: header, a
/// service tile and the primary action. Render it inside a [Theme] built
/// from the same branding to preview unsaved changes.
class BrandPreviewCard extends StatelessWidget {
  const BrandPreviewCard({super.key, required this.branding});

  final StudioBranding branding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final terms = branding.terms;
    final spec = currencyFor(branding.currencyCode);
    return Container(
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: scheme.outline),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              BrandLogo(branding: branding, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      branding.businessName.trim().isEmpty
                          ? 'Your studio'
                          : branding.businessName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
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
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _PreviewTile(
                  name: 'Your ${terms.serviceLower}',
                  price: formatMoney(50000, spec: spec),
                  selected: true,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _PreviewTile(
                  name: 'Another ${terms.serviceLower}',
                  price: formatMoney(120000, spec: spec),
                  selected: false,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          IgnorePointer(
            child: FilledButton.icon(
              onPressed: () {},
              icon: const Icon(Icons.qr_code_2_rounded),
              label: Text('Checkout · ${formatMoney(50000, spec: spec)}'),
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewTile extends StatelessWidget {
  const _PreviewTile({
    required this.name,
    required this.price,
    required this.selected,
  });

  final String name;
  final String price;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      height: 86,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: selected ? scheme.primaryContainer : scheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: selected ? scheme.primary : scheme.outline,
          width: selected ? 1.6 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelLarge?.copyWith(
              color: selected ? scheme.onPrimaryContainer : scheme.onSurface,
            ),
          ),
          Text(
            price,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: selected ? scheme.onPrimaryContainer : scheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

/// Wraps [child] in the theme the studio [branding] would produce, for
/// live previews of unsaved changes.
class BrandingThemePreview extends StatelessWidget {
  const BrandingThemePreview({
    super.key,
    required this.branding,
    required this.child,
  });

  final StudioBranding branding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final platformDark =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final dark = switch (branding.themePreference) {
      ThemePreference.system => platformDark,
      ThemePreference.dark => true,
      ThemePreference.light => false,
    };
    return Theme(
      data: dark
          ? ThemeConfig.buildDarkTheme(branding)
          : ThemeConfig.buildLightTheme(branding),
      child: child,
    );
  }
}
