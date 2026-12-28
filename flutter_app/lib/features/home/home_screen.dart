import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/state.dart';
import '../../branding/brand_logo.dart';
import '../../branding/studio_branding.dart';
import '../../core/breakpoints.dart';
import '../../core/motion.dart';
import '../../core/motion_kit.dart';

/// The simple home (approved 2026-12-27): the studio's identity, one
/// big New Bill button, and a quiet row of links. Nothing else — the
/// counter workflow starts with a single tap, and who is billing is
/// picked on the next screen, exactly as before.
///
/// This is the landing screen inside the shell: splash, sign-in and
/// the studio lock all forward here, and the Home tab returns here.
/// The billing flow itself (/billing onwards) is unchanged.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branding = ref.watch(brandingProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final layout = context.layoutClass;
    final compact = layout == LayoutClass.compact;
    // The embedded original logo already carries the studio's name in
    // the artwork, so the name is not repeated under it — the same
    // rule the splash follows. Any other branding shows its name and
    // tagline from the studio profile (white-label safe).
    final logoCarriesName = branding.logoAssetPath == poiseLogoAssetKey;

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 32,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: revealEach([
                    BrandLogo(
                      branding: branding,
                      size: compact ? 168 : 208,
                    ),
                    if (!logoCarriesName) ...[
                      const SizedBox(height: 20),
                      Text(
                        branding.businessName,
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      if (branding.tagline != null &&
                          branding.tagline!.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          branding.tagline!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ],
                    SizedBox(height: compact ? 40 : 52),
                    Pressable(
                      scale: 0.97,
                      child: FilledButton.icon(
                        key: const ValueKey('home_new_bill_button'),
                        onPressed: () {
                          Motion.selectionHaptic();
                          context.go('/billing');
                        },
                        icon: const Icon(Icons.add_card_rounded, size: 24),
                        label: const Text('New Bill'),
                        style: FilledButton.styleFrom(
                          minimumSize: Size(compact ? 272 : 320, 64),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 36,
                          ),
                          textStyle: theme.textTheme.titleMedium?.copyWith(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.2,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 26),
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _HomeLink(
                          linkKey: const ValueKey('home_link_attendance'),
                          label: 'Attendance',
                          onTap: () => context.go('/attendance'),
                        ),
                        const _LinkDot(),
                        _HomeLink(
                          linkKey: const ValueKey('home_link_history'),
                          label: 'History',
                          onTap: () => context.go('/history'),
                        ),
                        const _LinkDot(),
                        _HomeLink(
                          linkKey: const ValueKey('home_link_dashboard'),
                          label: 'Dashboard',
                          onTap: () => context.go('/dashboard'),
                        ),
                      ],
                    ),
                  ]),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// One quiet text link under the New Bill button. Still a full-size
/// tap target — quiet is a look, not a smaller hit area.
class _HomeLink extends StatelessWidget {
  const _HomeLink({
    required this.linkKey,
    required this.label,
    required this.onTap,
  });

  final Key linkKey;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return TextButton(
      key: linkKey,
      onPressed: onTap,
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        foregroundColor: theme.colorScheme.onSurfaceVariant,
        textStyle: theme.textTheme.labelLarge?.copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
      child: Text(label),
    );
  }
}

class _LinkDot extends StatelessWidget {
  const _LinkDot();

  @override
  Widget build(BuildContext context) {
    return Text(
      '·',
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontSize: 16,
      ),
    );
  }
}
