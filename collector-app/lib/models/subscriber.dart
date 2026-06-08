class Subscriber {
  final int id;
  final String name;
  final String? address;
  final String? zone;
  final double ampere;
  final double monthlyRate;
  final int? collectorId;
  final String? collectorName;
  final int isActive;
  final bool hasReadingThisMonth;
  final double? debtTotal;
  final Map<String, dynamic>? lastReading;
  final double initialReading;

  Subscriber({
    required this.id, required this.name, this.address, this.zone, required this.ampere,
    required this.monthlyRate, this.collectorId, this.collectorName, this.isActive = 1,
    this.hasReadingThisMonth = false, this.debtTotal, this.lastReading,
    this.initialReading = 0,
  });

  factory Subscriber.fromJson(Map<String, dynamic> json) => Subscriber(
    id: json['id'], name: json['name'] ?? '', address: json['address'], zone: json['zone'],
    ampere: (json['ampere'] ?? 0).toDouble(), monthlyRate: (json['monthly_rate'] ?? 0).toDouble(),
    collectorId: json['collector_id'], collectorName: json['collector_name'],
    isActive: json['is_active'] ?? 1, hasReadingThisMonth: json['hasReadingThisMonth'] ?? false,
    debtTotal: json['debtTotal']?.toDouble(), lastReading: json['lastReading'],
    initialReading: (json['initial_reading'] ?? 0).toDouble(),
  );
}
