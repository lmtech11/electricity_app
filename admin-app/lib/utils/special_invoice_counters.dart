/// Works out the counter values the "فاتورة خاصة" form should open with.
///
/// The form follows the subscriber's own page (المشتركون): when the collector has already read
/// that meter for the month being billed, both counters come straight from that reading, so the
/// admin is not retyping it. When there is no reading for the period, the old counter is where the
/// meter last stood and the new one is left blank for the admin to type.
class SpecialInvoiceCounters {
  /// The reading the collector already took for this subscriber in this exact month, or null.
  ///
  /// [readings] is whatever the readings endpoint returned, newest first.
  static Map<dynamic, dynamic>? readingForPeriod(
    List<dynamic> readings,
    int month,
    int year,
  ) {
    for (final r in readings) {
      if (r is Map &&
          r['month'].toString() == '$month' &&
          r['year'].toString() == '$year') {
        return r;
      }
    }
    return null;
  }

  /// Where the meter stood before the period being billed: the newest reading's new counter, and
  /// failing that the initial reading for a subscriber that has never been read.
  ///
  /// This is the same figure the المشتركون page shows, so the two agree.
  static double counterBefore(dynamic subscriber, List<dynamic> readings) {
    for (final r in readings) {
      if (r is Map && r['new_reading'] != null) {
        return toDouble(r['new_reading']);
      }
    }
    final last = subscriber is Map ? subscriber['lastReading'] : null;
    if (last is Map && last['new_reading'] != null) {
      return toDouble(last['new_reading']);
    }
    return toDouble(subscriber is Map ? subscriber['initial_reading'] : null);
  }

  /// A meter counter as it should be typed into the box: whole numbers with no decimal tail,
  /// fractions left as they are.
  static String counterText(dynamic value) {
    if (value == null) return '0';
    final d = toDouble(value);
    if (d == 0) return '0';
    return d == d.roundToDouble() ? d.toStringAsFixed(0) : d.toString();
  }

  static double toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;
}
