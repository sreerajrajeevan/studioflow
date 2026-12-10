/// Money formatting. All money in StudioFlow is integer minor units
/// (paise for INR) — never double.
library;

import 'currency.dart';

export 'currency.dart' show formatMoney, currencySymbol, ActiveCurrency;

/// Formats minor units in the studio's ACTIVE currency (INR by default),
/// e.g. 1245000 -> ₹12,450 for INR, $12,450 for USD.
///
/// The historical name is kept because it is used across the app; it is
/// no longer INR-only — see [ActiveCurrency].
String inr(int paise) => formatMoney(paise);

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

const _monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// Full month name for 1..12 ("December").
String formatMonthName(int month) => _monthNames[month - 1];

/// "Sun, 29 Nov 2026".
String formatLongDate(DateTime d) =>
    '${_weekdays[d.weekday - 1]}, ${d.day} ${_months[d.month - 1]} ${d.year}';

/// "29 Nov".
String formatShortDate(DateTime d) => '${d.day} ${_months[d.month - 1]}';

/// "Mon".
String formatWeekday(DateTime d) => _weekdays[d.weekday - 1];

/// "14:05".
String formatTime(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
