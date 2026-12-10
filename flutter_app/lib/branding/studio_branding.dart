import 'package:flutter/material.dart';

import 'advance_policy.dart';
import 'business_type.dart';
import 'owner_profile.dart';

export 'advance_policy.dart';
export 'business_type.dart';
export 'owner_profile.dart';

/// Sentinel [StudioBranding.logoAssetPath] value meaning "the embedded
/// original D POISE logo" (see poise_logo_data.dart). Only the D POISE
/// preset uses it; other studios keep the typographic mark until they
/// can supply their own logo.
const poiseLogoAssetKey = 'embedded:poise-logo';

/// How customer mobile numbers are validated on the Customer Details
/// screen.
enum PhoneFormat {
  /// 10-digit Indian mobile (6–9 start, +91/0 prefixes accepted).
  india,

  /// Any international number: 7–15 digits, optional leading +.
  international,
}

/// Light / dark / follow-the-device.
enum ThemePreference { light, dark, system }

const _unset = Object();

/// White-label studio identity + configuration. This is the ONLY source of
/// studio name, colours, contact, tax, terminology and payment details in
/// the app — shared widgets and business logic never hardcode a brand.
///
/// The original fields mirror the Kotlin `StudioProfile` (legacy-android)
/// and live in the `studio_profiles` table. The customisation fields added
/// for the generic-studio release (business type, terminology, theme
/// preference, tax naming/rates, phone rules) are stored alongside as a
/// JSON document (see DriftStudioConfigRepository).
@immutable
class StudioBranding {
  const StudioBranding({
    required this.businessName,
    this.tagline,
    this.logoAssetPath,
    required this.primaryColor,
    required this.secondaryColor,
    this.address = '',
    this.phone = '',
    this.email,
    this.gstin,
    this.upiId,
    this.upiPayeeName,
    this.currencyCode = 'INR',
    this.invoicePrefix = 'INV',
    this.invoiceFooter,
    this.dark = false,
    this.followSystemTheme = false,
    this.businessType = BusinessType.other,
    this.staffTerm = 'Employee',
    this.customerTerm = 'Customer',
    this.serviceTerm = 'Service',
    this.taxName = 'GST',
    this.taxIdLabel = 'GSTIN',
    this.taxRatesBp = defaultTaxRatesBp,
    this.defaultTaxBp = 0,
    this.phoneFormat = PhoneFormat.india,
    this.requireCustomerPhone = true,
    this.advancePolicy = AdvancePolicy.standard,
    this.owner = const OwnerProfile(),
  });

  static const defaultTaxRatesBp = <int>[0, 500, 1200, 1800, 2800];

  final String businessName;
  final String? tagline;

  /// Path/URL of the studio logo image, or null for the typographic mark.
  final String? logoAssetPath;
  final Color primaryColor;
  final Color secondaryColor;
  final String address;
  final String phone;
  final String? email;

  /// The studio's tax registration number (GSTIN in India, VAT/TRN/ABN
  /// elsewhere — see [taxIdLabel]). Field name kept for storage
  /// compatibility.
  final String? gstin;

  /// The studio's OWN merchant UPI details (their soundbox/PSP account).
  /// Payments are always addressed to the studio — never to us.
  final String? upiId;
  final String? upiPayeeName;
  final String currencyCode;
  final String invoicePrefix;
  final String? invoiceFooter;

  /// Dark design system. When [followSystemTheme] is true the device
  /// setting wins and this is only the fallback.
  final bool dark;
  final bool followSystemTheme;

  /// What kind of studio this is — drives starter menus, icons and the
  /// default terminology.
  final BusinessType businessType;

  /// Words the studio uses for its people and offerings (singular).
  final String staffTerm;
  final String customerTerm;
  final String serviceTerm;

  /// Tax naming: "GST", "VAT", "Sales tax"…; and the label of the tax
  /// registration number on invoices ("GSTIN", "VAT No.", "TRN"…).
  final String taxName;
  final String taxIdLabel;

  /// Quick-pick tax rates in the bill sheet, in basis points (1800 = 18%).
  final List<int> taxRatesBp;

  /// Tax applied automatically to every NEW bill (basis points).
  final int defaultTaxBp;

  final PhoneFormat phoneFormat;
  final bool requireCustomerPhone;

  /// Rules for staff taking salary advances from "My pay".
  final AdvancePolicy advancePolicy;

  /// Who owns the studio and whether they also do services.
  final OwnerProfile owner;

  ThemePreference get themePreference => followSystemTheme
      ? ThemePreference.system
      : (dark ? ThemePreference.dark : ThemePreference.light);

  StudioTerms get terms => StudioTerms(
        staff: staffTerm,
        customer: customerTerm,
        service: serviceTerm,
      );

  /// Copy with changes. Nullable fields accept an explicit `null` to
  /// CLEAR them (omit the argument to keep the current value).
  StudioBranding copyWith({
    String? businessName,
    Object? tagline = _unset,
    Object? logoAssetPath = _unset,
    Color? primaryColor,
    Color? secondaryColor,
    String? address,
    String? phone,
    Object? email = _unset,
    Object? gstin = _unset,
    Object? upiId = _unset,
    Object? upiPayeeName = _unset,
    String? currencyCode,
    String? invoicePrefix,
    Object? invoiceFooter = _unset,
    bool? dark,
    bool? followSystemTheme,
    BusinessType? businessType,
    String? staffTerm,
    String? customerTerm,
    String? serviceTerm,
    String? taxName,
    String? taxIdLabel,
    List<int>? taxRatesBp,
    int? defaultTaxBp,
    PhoneFormat? phoneFormat,
    bool? requireCustomerPhone,
    AdvancePolicy? advancePolicy,
    OwnerProfile? owner,
  }) {
    return StudioBranding(
      businessName: businessName ?? this.businessName,
      tagline: identical(tagline, _unset) ? this.tagline : tagline as String?,
      logoAssetPath: identical(logoAssetPath, _unset)
          ? this.logoAssetPath
          : logoAssetPath as String?,
      primaryColor: primaryColor ?? this.primaryColor,
      secondaryColor: secondaryColor ?? this.secondaryColor,
      address: address ?? this.address,
      phone: phone ?? this.phone,
      email: identical(email, _unset) ? this.email : email as String?,
      gstin: identical(gstin, _unset) ? this.gstin : gstin as String?,
      upiId: identical(upiId, _unset) ? this.upiId : upiId as String?,
      upiPayeeName: identical(upiPayeeName, _unset)
          ? this.upiPayeeName
          : upiPayeeName as String?,
      currencyCode: currencyCode ?? this.currencyCode,
      invoicePrefix: invoicePrefix ?? this.invoicePrefix,
      invoiceFooter: identical(invoiceFooter, _unset)
          ? this.invoiceFooter
          : invoiceFooter as String?,
      dark: dark ?? this.dark,
      followSystemTheme: followSystemTheme ?? this.followSystemTheme,
      businessType: businessType ?? this.businessType,
      staffTerm: staffTerm ?? this.staffTerm,
      customerTerm: customerTerm ?? this.customerTerm,
      serviceTerm: serviceTerm ?? this.serviceTerm,
      taxName: taxName ?? this.taxName,
      taxIdLabel: taxIdLabel ?? this.taxIdLabel,
      taxRatesBp: taxRatesBp ?? this.taxRatesBp,
      defaultTaxBp: defaultTaxBp ?? this.defaultTaxBp,
      phoneFormat: phoneFormat ?? this.phoneFormat,
      requireCustomerPhone: requireCustomerPhone ?? this.requireCustomerPhone,
      advancePolicy: advancePolicy ?? this.advancePolicy,
      owner: owner ?? this.owner,
    );
  }

  /// Sets light/dark/system in one go.
  StudioBranding withThemePreference(ThemePreference preference) => copyWith(
        dark: preference == ThemePreference.dark
            ? true
            : preference == ThemePreference.light
                ? false
                : dark,
        followSystemTheme: preference == ThemePreference.system,
      );

  /// The customisation fields that are not columns of `studio_profiles`,
  /// as a JSON-safe map.
  Map<String, Object?> preferencesToJson() => {
        'v': 1,
        'businessType': businessType.name,
        'followSystemTheme': followSystemTheme,
        'staffTerm': staffTerm,
        'customerTerm': customerTerm,
        'serviceTerm': serviceTerm,
        'taxName': taxName,
        'taxIdLabel': taxIdLabel,
        'taxRatesBp': taxRatesBp,
        'defaultTaxBp': defaultTaxBp,
        'phoneFormat': phoneFormat.name,
        'requireCustomerPhone': requireCustomerPhone,
        'advancePolicy': advancePolicy.toJson(),
        if (owner.configured) 'owner': owner.toJson(),
      };

  /// Applies a stored preferences map (unknown/invalid values fall back
  /// to the current value — a corrupt document must never stop the app).
  StudioBranding withPreferencesJson(Map<String, Object?> json) {
    T? pick<T>(String key) {
      final value = json[key];
      return value is T ? value : null;
    }

    BusinessType? type;
    final typeName = pick<String>('businessType');
    for (final t in BusinessType.values) {
      if (t.name == typeName) type = t;
    }
    PhoneFormat? phoneFmt;
    final phoneName = pick<String>('phoneFormat');
    for (final f in PhoneFormat.values) {
      if (f.name == phoneName) phoneFmt = f;
    }
    List<int>? rates;
    final rawRates = json['taxRatesBp'];
    if (rawRates is List) {
      final parsed = <int>[
        for (final r in rawRates)
          if (r is int && r >= 0 && r <= 10000) r,
      ];
      if (parsed.isNotEmpty) rates = parsed;
    }
    final defaultTax = pick<int>('defaultTaxBp');
    String? term(String key) {
      final v = pick<String>(key)?.trim();
      return v == null || v.isEmpty ? null : v;
    }

    return copyWith(
      businessType: type,
      followSystemTheme: pick<bool>('followSystemTheme'),
      staffTerm: term('staffTerm'),
      customerTerm: term('customerTerm'),
      serviceTerm: term('serviceTerm'),
      taxName: term('taxName'),
      taxIdLabel: term('taxIdLabel'),
      taxRatesBp: rates,
      defaultTaxBp: defaultTax != null && defaultTax >= 0 && defaultTax <= 10000
          ? defaultTax
          : null,
      phoneFormat: phoneFmt,
      requireCustomerPhone: pick<bool>('requireCustomerPhone'),
      advancePolicy: json.containsKey('advancePolicy')
          ? AdvancePolicy.fromJson(json['advancePolicy'])
          : null,
      owner: json['owner'] is Map ? OwnerProfile.fromJson(json['owner']) : null,
    );
  }
}

/// The whole studio profile as the JSON document the server stores
/// (`studios.profile`), so every device of the studio shows the same
/// identity, look and rules.
extension StudioBrandingCloud on StudioBranding {
  Map<String, Object?> toCloudJson() => {
        ...preferencesToJson(),
        'businessName': businessName,
        'tagline': tagline,
        'logo': logoAssetPath,
        'primaryColor': primaryColor.toARGB32(),
        'secondaryColor': secondaryColor.toARGB32(),
        'address': address,
        'phone': phone,
        'email': email,
        'gstin': gstin,
        'upiId': upiId,
        'upiPayeeName': upiPayeeName,
        'currencyCode': currencyCode,
        'invoicePrefix': invoicePrefix,
        'invoiceFooter': invoiceFooter,
        'dark': dark,
      };

  /// Applies a server profile on top of this branding. Unknown or invalid
  /// values keep the current value.
  StudioBranding withCloudJson(Map<String, Object?> json) {
    String? str(String k) => json[k] is String ? json[k] as String : null;
    String? optional(String k) {
      final v = str(k)?.trim();
      return v == null || v.isEmpty ? null : v;
    }

    Color? color(String k) => json[k] is int ? Color(json[k] as int) : null;
    final name = optional('businessName');
    return copyWith(
      businessName: name,
      tagline: json.containsKey('tagline') ? optional('tagline') : tagline,
      logoAssetPath: json.containsKey('logo') ? optional('logo') : logoAssetPath,
      primaryColor: color('primaryColor'),
      secondaryColor: color('secondaryColor'),
      address: str('address'),
      phone: str('phone'),
      email: json.containsKey('email') ? optional('email') : email,
      gstin: json.containsKey('gstin') ? optional('gstin') : gstin,
      upiId: json.containsKey('upiId') ? optional('upiId') : upiId,
      upiPayeeName: json.containsKey('upiPayeeName')
          ? optional('upiPayeeName')
          : upiPayeeName,
      currencyCode: optional('currencyCode'),
      invoicePrefix: optional('invoicePrefix'),
      invoiceFooter: json.containsKey('invoiceFooter')
          ? optional('invoiceFooter')
          : invoiceFooter,
      dark: json['dark'] is bool ? json['dark'] as bool : null,
    ).withPreferencesJson(json);
  }
}

/// The studio's own words for staff, customers and services, with
/// plurals. Defaults reproduce the original app copy exactly.
@immutable
class StudioTerms {
  const StudioTerms({
    this.staff = 'Employee',
    this.customer = 'Customer',
    this.service = 'Service',
  });

  final String staff;
  final String customer;
  final String service;

  String get staffPlural => pluralize(staff);
  String get customerPlural => pluralize(customer);
  String get servicePlural => pluralize(service);

  String get staffLower => staff.toLowerCase();
  String get customerLower => customer.toLowerCase();
  String get serviceLower => service.toLowerCase();
  String get staffPluralLower => staffPlural.toLowerCase();
  String get servicePluralLower => servicePlural.toLowerCase();

  /// "an employee" / "a stylist".
  String get aStaff => '${_article(staff)} $staffLower';

  static String _article(String word) =>
      RegExp(r'^[aeiouAEIOU]').hasMatch(word) ? 'an' : 'a';
}

/// Simple English plural for the fixed term lists the app offers.
String pluralize(String word) {
  final w = word.trim();
  if (w.isEmpty) return w;
  final lower = w.toLowerCase();
  if (lower.endsWith('staff')) return w;
  if (lower.endsWith('s') ||
      lower.endsWith('sh') ||
      lower.endsWith('ch') ||
      lower.endsWith('x')) {
    return '${w}es';
  }
  if (lower.endsWith('y') &&
      !RegExp(r'[aeiou]y$').hasMatch(lower)) {
    return '${w.substring(0, w.length - 1)}ies';
  }
  return '${w}s';
}

/// Selectable branding presets. The D POISE preset is the demonstration
/// brand — optional, never forced on a new installation.
class BrandingPreset {
  const BrandingPreset({
    required this.id,
    required this.label,
    required this.primary,
    required this.secondary,
    this.businessName,
    this.tagline,
    this.isDemo = false,
    this.dark = false,
    this.logoAssetPath,
  });

  final String id;
  final String label;
  final Color primary;
  final Color secondary;
  final String? businessName;
  final String? tagline;
  final bool isDemo;
  final bool dark;
  final String? logoAssetPath;
}

/// Neutral out-of-the-box identity for a brand-new installation.
const genericStudioBranding = StudioBranding(
  businessName: 'StudioFlow',
  primaryColor: Color(0xFF4F46E5),
  secondaryColor: Color(0xFF14B8A6),
);

const dpoiseDemoBranding = StudioBranding(
  businessName: 'D POISE',
  tagline: 'Groom Studio',
  primaryColor: Color(0xFFF5D442),
  secondaryColor: Color(0xFFC9A96A),
  invoicePrefix: 'DP',
  invoiceFooter: 'Thank you for visiting D POISE.',
  logoAssetPath: poiseLogoAssetKey,
  dark: true,
  businessType: BusinessType.salon,
);

/// Accent palette offered in setup and settings — modern, saturated
/// colours that read well on both the light and dark systems.
const accentPalette = <Color>[
  Color(0xFF4F46E5), // indigo
  Color(0xFF2563EB), // blue
  Color(0xFF0891B2), // cyan
  Color(0xFF0D9488), // teal
  Color(0xFF16A34A), // green
  Color(0xFF65A30D), // lime
  Color(0xFFD97706), // amber
  Color(0xFFF5D442), // gold
  Color(0xFFEA580C), // orange
  Color(0xFFDC2626), // red
  Color(0xFFDB2777), // pink
  Color(0xFFC026D3), // fuchsia
  Color(0xFF7C3AED), // violet
  Color(0xFF9F1239), // wine
  Color(0xFF78716C), // stone
  Color(0xFF111827), // ink
];

const brandingPresets = <BrandingPreset>[
  BrandingPreset(
    id: 'modern_indigo',
    label: 'Modern Indigo',
    primary: Color(0xFF4F46E5),
    secondary: Color(0xFF14B8A6),
  ),
  BrandingPreset(
    id: 'midnight_gold',
    label: 'Midnight Gold',
    primary: Color(0xFFF5D442),
    secondary: Color(0xFFC9A96A),
    dark: true,
  ),
  BrandingPreset(
    id: 'ocean',
    label: 'Ocean Blue',
    primary: Color(0xFF14486B),
    secondary: Color(0xFF7FB3D5),
  ),
  BrandingPreset(
    id: 'rose',
    label: 'Rose Studio',
    primary: Color(0xFFDB2777),
    secondary: Color(0xFFF9A8D4),
  ),
  BrandingPreset(
    id: 'forest',
    label: 'Forest Spa',
    primary: Color(0xFF0D9488),
    secondary: Color(0xFFA7F3D0),
  ),
  BrandingPreset(
    id: 'maroon',
    label: 'Royal Maroon',
    primary: Color(0xFF5E2129),
    secondary: Color(0xFFD4AF37),
  ),
  BrandingPreset(
    id: 'plum',
    label: 'Modern Plum',
    primary: Color(0xFF3E2A56),
    secondary: Color(0xFFB79CED),
  ),
  BrandingPreset(
    id: 'classic_charcoal',
    label: 'Classic Charcoal',
    primary: Color(0xFF232323),
    secondary: Color(0xFFC9A96A),
  ),
  BrandingPreset(
    id: 'dpoise_demo',
    label: 'D POISE — Demo',
    primary: Color(0xFFF5D442),
    secondary: Color(0xFFC9A96A),
    businessName: 'D POISE',
    tagline: 'Groom Studio',
    isDemo: true,
    dark: true,
    logoAssetPath: poiseLogoAssetKey,
  ),
];
