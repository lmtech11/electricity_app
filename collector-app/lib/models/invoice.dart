class Invoice {
  final int id; final int readingId; final int subscriberId;
  final double total; final double paid; final double remaining; final String status;
  final int? invoiceNumber;
  final String? subscriberName; final String? collectorName; final String? zone;
  final int? month; final int? year; final double? oldReading; final double? newReading; final double? consumption;

  Invoice({required this.id, required this.readingId, required this.subscriberId,
    required this.total, required this.paid, required this.remaining, required this.status,
    this.invoiceNumber,
    this.subscriberName, this.collectorName, this.zone, this.month, this.year,
    this.oldReading, this.newReading, this.consumption});

  factory Invoice.fromJson(Map<String, dynamic> json) => Invoice(
    id: json['id'], readingId: json['reading_id'], subscriberId: json['subscriber_id'],
    total: (json['total'] ?? 0).toDouble(), paid: (json['paid'] ?? 0).toDouble(),
    remaining: (json['remaining'] ?? 0).toDouble(), status: json['status'] ?? 'debt',
    invoiceNumber: json['invoice_number'],
    subscriberName: json['subscriber_name'], collectorName: json['collector_name'],
    zone: json['zone'], month: json['month'], year: json['year'],
    oldReading: json['old_reading']?.toDouble(), newReading: json['new_reading']?.toDouble(),
    consumption: json['consumption']?.toDouble());

  String get statusLabel => status == 'paid' ? 'مدفوعة' : status == 'partial' ? 'جزئية' : 'دين';
}
