class BillingPeriod {
  final int month;
  final int year;

  const BillingPeriod(this.month, this.year);

  static const arabicMonths = ['', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];

  String get label => '${arabicMonths[month]} $year';

  static BillingPeriod forReading([DateTime? date]) {
    final d = date ?? DateTime.now();
    if (d.day >= 25) return BillingPeriod(d.month, d.year);
    final prev = DateTime(d.year, d.month, 0);
    return BillingPeriod(prev.month, prev.year);
  }

  static BillingPeriod forCollection([DateTime? date]) {
    final d = date ?? DateTime.now();
    if (d.day >= 30) return BillingPeriod(d.month, d.year);
    final prev = DateTime(d.year, d.month, 0);
    return BillingPeriod(prev.month, prev.year);
  }
}
