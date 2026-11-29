/// Studio currency (white-label). Money is still integer MINOR units
/// everywhere (the codebase calls them "paise"); only currencies with
/// exactly two decimal places are offered, so 1 major unit is always
/// 100 minor units and the money engine is unchanged.
library;

/// One selectable currency.
class CurrencySpec {
  const CurrencySpec({
    required this.code,
    required this.symbol,
    required this.name,
    this.pdfSymbol,
    this.indianGrouping = false,
    this.symbolAfter = false,
  });

  /// ISO 4217 code, stored on the studio profile.
  final String code;

  /// Symbol shown in the app UI.
  final String symbol;
  final String name;

  /// A symbol the standard PDF fonts can draw (Helvetica has no ₹, ৳,
  /// ₦ …). Null means [symbol] is already safe.
  final String? pdfSymbol;

  /// Lakh/crore grouping (12,34,567) instead of thousands (1,234,567).
  final bool indianGrouping;

  /// "100 kr" style instead of "kr100".
  final bool symbolAfter;

  String get safePdfSymbol => pdfSymbol ?? symbol;
}

const supportedCurrencies = <CurrencySpec>[
  CurrencySpec(
    code: 'INR',
    symbol: '₹',
    name: 'Indian Rupee',
    pdfSymbol: 'Rs. ',
    indianGrouping: true,
  ),
  CurrencySpec(code: 'USD', symbol: r'$', name: 'US Dollar'),
  CurrencySpec(code: 'EUR', symbol: '€', name: 'Euro', pdfSymbol: 'EUR '),
  CurrencySpec(code: 'GBP', symbol: '£', name: 'British Pound'),
  CurrencySpec(code: 'AED', symbol: 'AED ', name: 'UAE Dirham'),
  CurrencySpec(code: 'SAR', symbol: 'SAR ', name: 'Saudi Riyal'),
  CurrencySpec(code: 'QAR', symbol: 'QAR ', name: 'Qatari Riyal'),
  CurrencySpec(code: 'AUD', symbol: r'A$', name: 'Australian Dollar'),
  CurrencySpec(code: 'CAD', symbol: r'C$', name: 'Canadian Dollar'),
  CurrencySpec(code: 'NZD', symbol: r'NZ$', name: 'New Zealand Dollar'),
  CurrencySpec(code: 'SGD', symbol: r'S$', name: 'Singapore Dollar'),
  CurrencySpec(code: 'MYR', symbol: 'RM', name: 'Malaysian Ringgit'),
  CurrencySpec(
    code: 'LKR',
    symbol: 'Rs ',
    name: 'Sri Lankan Rupee',
  ),
  CurrencySpec(
    code: 'NPR',
    symbol: 'Rs ',
    name: 'Nepalese Rupee',
  ),
  CurrencySpec(
    code: 'PKR',
    symbol: 'Rs ',
    name: 'Pakistani Rupee',
  ),
  CurrencySpec(
    code: 'BDT',
    symbol: '৳',
    name: 'Bangladeshi Taka',
    pdfSymbol: 'BDT ',
  ),
  CurrencySpec(code: 'ZAR', symbol: 'R', name: 'South African Rand'),
  CurrencySpec(
    code: 'NGN',
    symbol: '₦',
    name: 'Nigerian Naira',
    pdfSymbol: 'NGN ',
  ),
  CurrencySpec(code: 'KES', symbol: 'KSh ', name: 'Kenyan Shilling'),
  CurrencySpec(
    code: 'PHP',
    symbol: '₱',
    name: 'Philippine Peso',
    pdfSymbol: 'PHP ',
  ),
  CurrencySpec(
    code: 'THB',
    symbol: '฿',
    name: 'Thai Baht',
    pdfSymbol: 'THB ',
  ),
  CurrencySpec(code: 'CHF', symbol: 'CHF ', name: 'Swiss Franc'),
  CurrencySpec(
    code: 'SEK',
    symbol: ' kr',
    name: 'Swedish Krona',
    symbolAfter: true,
  ),
];

/// The spec for [code], falling back to INR for unknown/legacy codes.
CurrencySpec currencyFor(String? code) {
  for (final c in supportedCurrencies) {
    if (c.code == code) return c;
  }
  return supportedCurrencies.first;
}

/// The studio's active currency. Set by the app root whenever the
/// studio profile changes; pure formatting helpers read it so that
/// every screen, receipt and report follows the studio's choice
/// without threading a parameter through hundreds of call sites.
abstract final class ActiveCurrency {
  static CurrencySpec spec = supportedCurrencies.first;

  static void set(String? code) => spec = currencyFor(code);
}

/// Formats integer minor units in [spec] (default: the active currency).
/// Whole amounts show no decimals; a remainder shows two.
String formatMoney(int minor, {CurrencySpec? spec, bool pdfSafe = false}) {
  final c = spec ?? ActiveCurrency.spec;
  final negative = minor < 0;
  final abs = minor.abs();
  final major = abs ~/ 100;
  final remainder = abs % 100;
  final grouped = c.indianGrouping
      ? indianGrouping(major.toString())
      : thousandsGrouping(major.toString());
  final number = remainder == 0
      ? grouped
      : '$grouped.${remainder.toString().padLeft(2, '0')}';
  final symbol = pdfSafe ? c.safePdfSymbol : c.symbol;
  final body = c.symbolAfter ? '$number$symbol' : '$symbol$number';
  return '${negative ? '-' : ''}$body';
}

/// The active currency's symbol, trimmed — for field labels like
/// "Price (₹)".
String currencySymbol() => ActiveCurrency.spec.symbol.trim();

/// Indian grouping: last 3 digits, then pairs. 1234567 -> 12,34,567.
String indianGrouping(String digits) {
  if (digits.length <= 3) return digits;
  final head = digits.substring(0, digits.length - 3);
  final tail = digits.substring(digits.length - 3);
  final buffer = StringBuffer();
  for (var i = 0; i < head.length; i++) {
    buffer.write(head[i]);
    final remaining = head.length - i - 1;
    if (remaining > 0 && remaining % 2 == 0) buffer.write(',');
  }
  return '$buffer,$tail';
}

/// International grouping: 1234567 -> 1,234,567.
String thousandsGrouping(String digits) {
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    buffer.write(digits[i]);
    final remaining = digits.length - i - 1;
    if (remaining > 0 && remaining % 3 == 0) buffer.write(',');
  }
  return buffer.toString();
}
