/// Studio-local dates (Task 4). Attendance and advance business dates
/// are keyed by studio-local calendar dates ('yyyy-MM-dd'), never UTC.
///
/// The generic-studio release runs anywhere, so the app uses the
/// DEVICE's time zone (DST-correct via [DateTime.toLocal]) once
/// [useDeviceTimeZone] is switched on at startup. Until then — and in
/// tests — the original fixed Asia/Kolkata offset (UTC+05:30, no DST)
/// applies, which is exact without a timezone database.
class StudioTime {
  StudioTime._();

  /// Asia/Kolkata offset from UTC.
  static const Duration kolkataOffset = Duration(hours: 5, minutes: 30);

  static String _two(int v) => v.toString().padLeft(2, '0');

  /// The studio-local calendar date containing [instant], as
  /// 'yyyy-MM-dd'.
  /// Set by main(): follow the device's time zone instead of the fixed
  /// Kolkata offset.
  static bool useDeviceTimeZone = false;

  static String dateKeyOf(DateTime instant) {
    final local = useDeviceTimeZone
        ? instant.toLocal()
        : instant.toUtc().add(kolkataOffset);
    return '${local.year}-${_two(local.month)}-${_two(local.day)}';
  }

  /// Today's studio-local date key.
  static String todayKey([DateTime? now]) => dateKeyOf(now ?? DateTime.now());

  /// The date key [days] after (or before) [key].
  static String addDays(String key, int days) {
    final (y, m, d) = parseKey(key);
    final at = DateTime.utc(y, m, d + days);
    return '${at.year}-${_two(at.month)}-${_two(at.day)}';
  }

  /// A date key as a plain calendar date, for formatting.
  static DateTime dateOf(String key) {
    final (y, m, d) = parseKey(key);
    return DateTime(y, m, d);
  }

  /// 'yyyy-MM' prefix of a date key (or of any instant's month).
  static String monthKeyOf(DateTime instant) => dateKeyOf(instant).substring(0, 7);

  static int daysInMonth(int year, int month) =>
      DateTime.utc(year, month + 1, 0).day;

  /// All date keys of a month, in order.
  static List<String> dateKeysOfMonth(int year, int month) => [
        for (var day = 1; day <= daysInMonth(year, month); day++)
          '$year-${_two(month)}-${_two(day)}',
      ];

  /// Parses a 'yyyy-MM-dd' key into (year, month, day).
  static (int, int, int) parseKey(String key) {
    final parts = key.split('-');
    return (
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
  }
}
