import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../branding/studio_branding.dart';
import 'motion.dart';

/// StudioFlow design system (generic-studio redesign).
///
/// One modern, neutral system in a light and a dark variant. The studio
/// brings ONE thing — its accent colour (plus an optional secondary) —
/// and everything else is fixed, calm, and accessible:
///
/// - Cool neutral surfaces, hairline borders, no heavy shadows.
/// - Generous radii (cards 18, inputs 14, pills for chips).
/// - The accent is used for emphasis: primary actions, selection,
///   prices, active navigation — never as a wash over everything.
/// - Foregrounds are derived by WCAG contrast: a too-light accent is
///   deepened in light mode, a too-dark accent is brightened in dark
///   mode, so any colour a studio picks stays readable.
class ThemeConfig {
  // --- Light neutrals ---
  static const lightBackground = Color(0xFFF4F5F7);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightContainerLow = Color(0xFFF9FAFB);
  static const lightContainer = Color(0xFFF2F3F5);
  static const lightContainerHigh = Color(0xFFECEEF1);
  static const lightContainerHighest = Color(0xFFE5E8EC);
  static const lightText = Color(0xFF111318);
  static const lightMutedText = Color(0xFF5D6472);
  static const lightBorder = Color(0xFFE2E5EA);
  static const lightBorderSoft = Color(0xFFECEEF2);

  // --- Dark neutrals ---
  static const darkBackground = Color(0xFF0B0C0F);
  static const darkSurface = Color(0xFF141619);
  static const darkContainerLow = Color(0xFF111316);
  static const darkContainer = Color(0xFF181A1E);
  static const darkCard = Color(0xFF1B1E22);
  static const darkContainerHighest = Color(0xFF24272D);
  static const darkText = Color(0xFFF4F5F7);
  static const darkMutedText = Color(0xFF9CA3AF);
  static const darkBorder = Color(0xFF2A2E35);
  static const darkBorderSoft = Color(0xFF212429);

  static const radiusCard = 18.0;
  static const radiusControl = 14.0;

  /// The system-bar treatment for a brightness: transparent bars over
  /// the app's own background (edge-to-edge), icon contrast matched to
  /// the theme. Applied app-wide via AnnotatedRegion in the app root.
  static SystemUiOverlayStyle overlayStyle(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      statusBarBrightness: dark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness:
          dark ? Brightness.light : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
      systemStatusBarContrastEnforced: false,
    );
  }

  /// The theme for the studio's CURRENT light/dark choice.
  static ThemeData buildTheme(StudioBranding branding) =>
      branding.dark ? buildDarkTheme(branding) : buildLightTheme(branding);

  static ThemeData buildLightTheme(StudioBranding branding) {
    final raw = branding.primaryColor;
    final primary = ensureReadablePrimary(raw);
    final secondary = branding.secondaryColor;
    final scheme = ColorScheme.fromSeed(
      seedColor: raw,
      brightness: Brightness.light,
    ).copyWith(
      primary: primary,
      onPrimary: onColorFor(primary),
      primaryContainer: blend(raw, lightSurface, 0.12),
      onPrimaryContainer: deepen(raw, lightSurface),
      secondary: secondary,
      onSecondary: onColorFor(secondary),
      secondaryContainer: blend(secondary, lightSurface, 0.16),
      onSecondaryContainer: deepen(secondary, lightSurface),
      tertiary: primary,
      onTertiary: onColorFor(primary),
      tertiaryContainer: blend(raw, lightSurface, 0.08),
      onTertiaryContainer: deepen(raw, lightSurface),
      surface: lightSurface,
      onSurface: lightText,
      onSurfaceVariant: lightMutedText,
      surfaceContainerLowest: lightSurface,
      surfaceContainerLow: lightContainerLow,
      surfaceContainer: lightContainer,
      surfaceContainerHigh: lightContainerHigh,
      surfaceContainerHighest: lightContainerHighest,
      outline: lightBorder,
      outlineVariant: lightBorderSoft,
      error: const Color(0xFFD92D20),
      onError: Colors.white,
      errorContainer: const Color(0xFFFEE4E2),
      onErrorContainer: const Color(0xFF7A271A),
      surfaceTint: Colors.transparent,
      shadow: const Color(0xFF101828),
    );
    return _build(scheme, background: lightBackground);
  }

  static ThemeData buildDarkTheme(StudioBranding branding) {
    final raw = branding.primaryColor;
    final accent = ensureReadableOnDark(raw);
    final secondary = ensureReadableOnDark(branding.secondaryColor);
    final scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: accent,
      onPrimary: onColorFor(accent),
      primaryContainer: blend(accent, darkSurface, 0.18),
      onPrimaryContainer: accent,
      secondary: secondary,
      onSecondary: onColorFor(secondary),
      secondaryContainer: blend(secondary, darkSurface, 0.18),
      onSecondaryContainer: const Color(0xFFE8EAED),
      tertiary: accent,
      onTertiary: onColorFor(accent),
      tertiaryContainer: blend(accent, darkSurface, 0.12),
      onTertiaryContainer: accent,
      error: const Color(0xFFFF8A80),
      onError: const Color(0xFF3B0A06),
      errorContainer: const Color(0xFF4A1512),
      onErrorContainer: const Color(0xFFFFDAD6),
      surface: darkSurface,
      onSurface: darkText,
      onSurfaceVariant: darkMutedText,
      surfaceContainerLowest: darkBackground,
      surfaceContainerLow: darkContainerLow,
      surfaceContainer: darkContainer,
      surfaceContainerHigh: darkCard,
      surfaceContainerHighest: darkContainerHighest,
      outline: darkBorder,
      outlineVariant: darkBorderSoft,
      inverseSurface: const Color(0xFFF2F3F5),
      onInverseSurface: const Color(0xFF16181C),
      inversePrimary: deepen(raw, lightSurface),
      shadow: Colors.black,
      scrim: Colors.black,
      surfaceTint: Colors.transparent,
    );
    return _build(scheme, background: darkBackground);
  }

  static ThemeData _build(ColorScheme scheme, {required Color background}) {
    final dark = scheme.brightness == Brightness.dark;
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: scheme.brightness,
      scaffoldBackgroundColor: background,
      canvasColor: background,
      visualDensity: VisualDensity.standard,
    );
    final text = _textTheme(base.textTheme, scheme);
    final controlShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusControl),
    );
    OutlineInputBorder inputBorder(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusControl),
          borderSide: BorderSide(color: color, width: width),
        );

    return base.copyWith(
      pageTransitionsTheme: appPageTransitionsTheme,
      textTheme: text,
      extensions: [
        AppPalette(
          success: dark ? const Color(0xFF4ADE80) : const Color(0xFF15803D),
          successContainer:
              dark ? const Color(0xFF12301F) : const Color(0xFFDCFCE7),
          warning: dark ? const Color(0xFFFBBF24) : const Color(0xFFB45309),
          warningContainer:
              dark ? const Color(0xFF3A2A0A) : const Color(0xFFFEF3C7),
          navBackground: dark ? darkContainerLow : lightSurface,
        ),
      ],
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        foregroundColor: scheme.onSurface,
        titleTextStyle: text.titleLarge,
        systemOverlayStyle: overlayStyle(scheme.brightness),
      ),
      cardTheme: CardThemeData(
        color: scheme.surface,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusCard),
          side: BorderSide(color: scheme.outline),
        ),
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 52),
          padding: const EdgeInsets.symmetric(horizontal: 22),
          shape: controlShape,
          textStyle: text.labelLarge?.copyWith(
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.1,
          ),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(48, 52),
          elevation: 0,
          shape: controlShape,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          foregroundColor: scheme.onSurface,
          side: BorderSide(color: scheme.outline),
          shape: controlShape,
          textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 44),
          shape: controlShape,
          textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(44, 44),
          shape: controlShape,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          minimumSize: const Size(48, 44),
          side: BorderSide(color: scheme.outline),
          selectedBackgroundColor: scheme.primaryContainer,
          selectedForegroundColor: scheme.onPrimaryContainer,
          shape: controlShape,
          textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        backgroundColor: scheme.surface,
        selectedColor: scheme.primary,
        checkmarkColor: scheme.onPrimary,
        showCheckmark: false,
        shape: const StadiumBorder(),
        side: BorderSide(color: scheme.outline),
        labelStyle: text.labelLarge?.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w500,
        ),
        secondaryLabelStyle: text.labelLarge?.copyWith(
          color: scheme.onPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? darkContainer : lightContainerLow,
        hintStyle: TextStyle(color: scheme.onSurfaceVariant),
        labelStyle: TextStyle(color: scheme.onSurfaceVariant),
        floatingLabelStyle: TextStyle(color: scheme.primary),
        prefixIconColor: scheme.onSurfaceVariant,
        suffixIconColor: scheme.onSurfaceVariant,
        border: inputBorder(scheme.outline),
        enabledBorder: inputBorder(scheme.outline),
        disabledBorder: inputBorder(scheme.outlineVariant),
        focusedBorder: inputBorder(scheme.primary, 1.6),
        errorBorder: inputBorder(scheme.error),
        focusedErrorBorder: inputBorder(scheme.error, 1.6),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: dark ? darkContainerLow : lightSurface,
        indicatorColor: scheme.primaryContainer,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusControl),
        ),
        selectedIconTheme: IconThemeData(color: scheme.primary, size: 24),
        unselectedIconTheme:
            IconThemeData(color: scheme.onSurfaceVariant, size: 24),
        selectedLabelTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelTextStyle: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
        minWidth: 84,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: dark ? darkContainerLow : lightSurface,
        indicatorColor: scheme.primaryContainer,
        height: 68,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
          );
        }),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titleTextStyle: text.titleLarge,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surface,
        modalBackgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: scheme.outline,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: dark ? darkContainerHighest : lightText,
        contentTextStyle: text.bodyMedium?.copyWith(
          color: dark ? darkText : Colors.white,
          fontWeight: FontWeight.w500,
        ),
        actionTextColor: scheme.primary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusControl),
          side: BorderSide(color: scheme.outline),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        textColor: scheme.onSurface,
        selectedColor: scheme.primary,
        selectedTileColor: scheme.primaryContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusControl),
        ),
      ),
      switchTheme: SwitchThemeData(
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.transparent
              : scheme.outline,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: dark ? darkContainerHighest : lightText,
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: TextStyle(
          color: dark ? darkText : Colors.white,
          fontSize: 12,
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
      ),
      badgeTheme: BadgeThemeData(
        backgroundColor: scheme.primary,
        textColor: scheme.onPrimary,
      ),
    );
  }

  static TextTheme _textTheme(TextTheme base, ColorScheme scheme) {
    final on = scheme.onSurface;
    final muted = scheme.onSurfaceVariant;
    return base.copyWith(
      displaySmall: base.displaySmall?.copyWith(
        fontWeight: FontWeight.w700,
        color: on,
        letterSpacing: -1.0,
      ),
      headlineLarge: base.headlineLarge?.copyWith(
        fontWeight: FontWeight.w700,
        color: on,
        letterSpacing: -0.8,
      ),
      headlineMedium: base.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        color: on,
        letterSpacing: -0.6,
      ),
      headlineSmall: base.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
        color: on,
        letterSpacing: -0.4,
      ),
      titleLarge: base.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        color: on,
        letterSpacing: -0.2,
      ),
      titleMedium: base.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
        color: on,
      ),
      titleSmall: base.titleSmall?.copyWith(
        fontWeight: FontWeight.w600,
        color: on,
      ),
      bodyLarge: base.bodyLarge?.copyWith(color: on),
      bodyMedium: base.bodyMedium?.copyWith(color: on),
      bodySmall: base.bodySmall?.copyWith(color: muted, height: 1.35),
      labelLarge: base.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      labelMedium: base.labelMedium?.copyWith(
        fontWeight: FontWeight.w600,
        color: muted,
      ),
      labelSmall: base.labelSmall?.copyWith(
        fontWeight: FontWeight.w600,
        color: muted,
        letterSpacing: 0.6,
      ),
    );
  }

  // --- Contrast helpers ---

  /// Best foreground (near-black or white) to sit ON [background].
  static Color onColorFor(Color background) {
    const darkFg = Color(0xFF111318);
    const lightFg = Color(0xFFFFFFFF);
    return contrastRatio(background, darkFg) >=
            contrastRatio(background, lightFg)
        ? darkFg
        : lightFg;
  }

  static double contrastRatio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final lighter = la > lb ? la : lb;
    final darker = la > lb ? lb : la;
    return (lighter + 0.05) / (darker + 0.05);
  }

  static bool meetsAa(Color fg, Color bg) => contrastRatio(fg, bg) >= 4.5;

  /// [color] laid over [base] at [amount] opacity, as an opaque colour.
  static Color blend(Color color, Color base, double amount) => Color.from(
        alpha: 1,
        red: base.r + (color.r - base.r) * amount,
        green: base.g + (color.g - base.g) * amount,
        blue: base.b + (color.b - base.b) * amount,
      );

  /// A light tint of [color] (kept for callers of the previous system).
  static Color containerTint(Color color) => blend(color, Colors.white, 0.14);

  static Color shade(Color color) => Color.from(
        alpha: 1,
        red: color.r * 0.82,
        green: color.g * 0.82,
        blue: color.b * 0.82,
      );

  static Color lighten(Color color) => Color.from(
        alpha: 1,
        red: color.r + (1 - color.r) * 0.18,
        green: color.g + (1 - color.g) * 0.18,
        blue: color.b + (1 - color.b) * 0.18,
      );

  /// [color] darkened until it reads as text on [background] (AA).
  static Color deepen(Color color, Color background) {
    var candidate = color;
    var guard = 0;
    while (!meetsAa(candidate, background) && guard < 14) {
      candidate = shade(candidate);
      guard++;
    }
    return candidate;
  }

  /// Deepens a too-light primary until white text passes WCAG AA on it.
  static Color ensureReadablePrimary(Color color) {
    var candidate = color;
    var guard = 0;
    while (!meetsAa(const Color(0xFFFBF9F4), candidate) && guard < 12) {
      candidate = shade(candidate);
      guard++;
    }
    return candidate;
  }

  /// Brightens a too-dark accent until it stands out on the dark
  /// surfaces (3:1 — the WCAG threshold for UI components and large
  /// text). Bright accents (gold, lime…) are returned unchanged.
  static Color ensureReadableOnDark(Color color) {
    var candidate = color;
    var guard = 0;
    while (contrastRatio(candidate, darkSurface) < 3.0 && guard < 14) {
      candidate = lighten(candidate);
      guard++;
    }
    return candidate;
  }
}

/// Extra semantic colours the Material scheme has no slot for.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.success,
    required this.successContainer,
    required this.warning,
    required this.warningContainer,
    required this.navBackground,
  });

  final Color success;
  final Color successContainer;
  final Color warning;
  final Color warningContainer;
  final Color navBackground;

  static AppPalette of(BuildContext context) =>
      Theme.of(context).extension<AppPalette>() ??
      const AppPalette(
        success: Color(0xFF15803D),
        successContainer: Color(0xFFDCFCE7),
        warning: Color(0xFFB45309),
        warningContainer: Color(0xFFFEF3C7),
        navBackground: Color(0xFFFFFFFF),
      );

  @override
  AppPalette copyWith({
    Color? success,
    Color? successContainer,
    Color? warning,
    Color? warningContainer,
    Color? navBackground,
  }) =>
      AppPalette(
        success: success ?? this.success,
        successContainer: successContainer ?? this.successContainer,
        warning: warning ?? this.warning,
        warningContainer: warningContainer ?? this.warningContainer,
        navBackground: navBackground ?? this.navBackground,
      );

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    return AppPalette(
      success: Color.lerp(success, other.success, t)!,
      successContainer:
          Color.lerp(successContainer, other.successContainer, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningContainer:
          Color.lerp(warningContainer, other.warningContainer, t)!,
      navBackground: Color.lerp(navBackground, other.navBackground, t)!,
    );
  }
}
