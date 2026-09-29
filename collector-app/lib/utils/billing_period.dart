class BillingPeriod {
  final int month;
  final int year;

  const BillingPeriod(this.month, this.year);

  static const arabicMonths = ['', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];

  String get label => '${arabicMonths[month]} $year';

  // Reading window: taken on day >= 25 counts for the CURRENT month; day 1-24 counts for the
  // previous month (catch-up for missed readings).
  static BillingPeriod forReading([DateTime? date]) {
    final d = date ?? DateTime.now();
    if (d.day >= 25) return BillingPeriod(d.month, d.year);
    final prev = DateTime(d.year, d.month, 0);
    return BillingPeriod(prev.month, prev.year);
  }

  // Collection window: a given month's invoices are collected from the 30th of that month through
  // the 29th of the following month.
  static BillingPeriod forCollection([DateTime? date]) {
    final d = date ?? DateTime.now();
    if (d.day >= 30) return BillingPeriod(d.month, d.year);
    final prev = DateTime(d.year, d.month, 0);
    return BillingPeriod(prev.month, prev.year);
  }

  // Readings are taken between day 25 and day 30. Short months clamp instead of overflowing,
  // so February offers 25-28, and a leap February 25-29.
  static const readingWindowStart = 25;
  static const readingWindowEnd = 30;

  /// The selectable reading days for this period, always clamped to the real month length.
  List<int> get readingDays {
    final lastDay = DateTime(year, month + 1, 0).day;
    return [
      for (var d = readingWindowStart; d <= readingWindowEnd; d++)
        if (d <= lastDay) d,
    ];
  }

  /// Clamps [day] into the period's valid reading window, returning the closest allowed day.
  int clampReadingDay(int day) {
    final days = readingDays;
    if (day < days.first) return days.first;
    if (day > days.last) return days.last;
    return day;
  }
}
