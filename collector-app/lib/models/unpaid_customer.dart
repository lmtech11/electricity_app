import '../utils/money.dart';

/// One customer who owes money, as the unpaid list reports them.
///
/// The three figures are kept apart on purpose. `invoiceRemaining` is the newest bill, `oldDebt` is
/// arrears that stand on their own, and `totalDue` is what the collector asks for in one visit. A
/// bill's own remainder is not part of `oldDebt`: it is already `invoiceRemaining`, and adding it
/// twice is what used to make a 14.50 bill read as 29.
class UnpaidCustomer {
  final int subscriberId;
  final String name;
  final String phone;
  final String meterNumber;
  final String ampere;
  final String neighborhood;
  final String address;
  final String zone;
  final bool isActive;

  final int? invoiceId;
  final String invoiceNumber;
  final int? invoiceMonth;
  final int? invoiceYear;
  final double invoiceTotal;
  final double invoiceRemaining;

  final double oldDebt;
  final int oldDebtCount;
  final double installDue;
  final double totalDue;

  const UnpaidCustomer({
    required this.subscriberId,
    required this.name,
    required this.phone,
    required this.meterNumber,
    required this.ampere,
    required this.neighborhood,
    required this.address,
    required this.zone,
    required this.isActive,
    required this.invoiceId,
    required this.invoiceNumber,
    required this.invoiceMonth,
    required this.invoiceYear,
    required this.invoiceTotal,
    required this.invoiceRemaining,
    required this.oldDebt,
    required this.oldDebtCount,
    required this.installDue,
    required this.totalDue,
  });

  factory UnpaidCustomer.fromJson(Map<String, dynamic> j) {
    final inv = (j['invoice'] as Map<String, dynamic>?) ?? const {};
    double num_(Object? v) => v == null ? 0 : (v as num).toDouble();
    return UnpaidCustomer(
      subscriberId: (j['subscriber_id'] as num).toInt(),
      name: (j['subscriber_name'] ?? '').toString(),
      phone: (j['phone'] ?? '').toString().trim(),
      meterNumber: (j['meter_number'] ?? '').toString(),
      ampere: (j['ampere'] ?? '').toString(),
      neighborhood: (j['neighborhood'] ?? '').toString(),
      address: (j['address'] ?? '').toString(),
      zone: (j['zone'] ?? '').toString(),
      isActive: (j['is_active'] as num?)?.toInt() != 0,
      invoiceId: inv['id'] == null ? null : (inv['id'] as num).toInt(),
      invoiceNumber: (inv['invoice_number'] ?? '').toString(),
      invoiceMonth: inv['month'] == null ? null : (inv['month'] as num).toInt(),
      invoiceYear: inv['year'] == null ? null : (inv['year'] as num).toInt(),
      invoiceTotal: round2(num_(inv['total'])),
      invoiceRemaining: round2(num_(inv['remaining'])),
      oldDebt: round2(num_(j['old_debt_total'])),
      oldDebtCount: (j['old_debt_count'] as num?)?.toInt() ?? 0,
      installDue: round2(num_(j['install_due'])),
      // Rounded again here so the figure on screen is the figure the receipt prints, whatever the
      // server summed.
      totalDue: round2(num_(j['total_due'])),
    );
  }

  /// A receipt cannot be sent without a number, so the button is disabled rather than failing
  /// silently at the moment the collector taps it.
  bool get canSend => phone.replaceAll(RegExp(r'\D'), '').length >= 7;

  /// True when nothing is owed on a bill, only arrears. The receipt says so in words instead of
  /// printing a bill of zero.
  bool get debtOnly => invoiceRemaining <= 0.005 && oldDebt > 0.005;

  /// The bill month in Arabic, e.g. 'أيلول 2026'. Empty when there is no bill, which is the case
  /// for a customer owing only arrears.
  String get invoicePeriodLabel {
    final m = invoiceMonth;
    final y = invoiceYear;
    const months = [
      '', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران',
      'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول',
    ];
    if (m == null || y == null || m < 1 || m > 12) return '';
    return '${months[m]} $y';
  }

  /// What the customer is asked for, spelled out rather than blended, so the collector can say it
  /// out loud: the bill first, then what is behind, then the installation value.
  String get breakdownLabel {
    final parts = <String>[];
    if (invoiceRemaining > 0.005) parts.add('فاتورة ${invoiceRemaining.toStringAsFixed(2)}');
    if (oldDebt > 0.005) parts.add('دين سابق ${oldDebt.toStringAsFixed(2)}');
    if (installDue > 0.005) parts.add('توصيل ${installDue.toStringAsFixed(2)}');
    return parts.isEmpty ? 'لا يوجد مستحق' : parts.join(' + ');
  }
}

/// The list plus the two counts the screen puts to use: how many of these people have no number on
/// file, so the collector is not left wondering why a receipt could not go out.
class UnpaidList {
  final List<UnpaidCustomer> customers;
  final double total;
  final int withoutPhone;
  final int withoutInvoice;

  const UnpaidList({
    required this.customers,
    required this.total,
    required this.withoutPhone,
    required this.withoutInvoice,
  });

  static const empty = UnpaidList(
    customers: [],
    total: 0,
    withoutPhone: 0,
    withoutInvoice: 0,
  );
}
