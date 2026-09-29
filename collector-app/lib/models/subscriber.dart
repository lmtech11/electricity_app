class Subscriber {
  final int id;
  final String name;
  final String? address;
  final String? zone;
  final int? zoneId;
  final String ampere;
  final double monthlyRate;
  final int? collectorId;
  final String? collectorName;
  final int isActive;
  final bool hasReadingThisMonth;
  final double? debtTotal;
  final String meterNumber;
  final String neighborhood;
  final String phone;
  final Map<String, dynamic>? lastReading;
  final double initialReading;

  Subscriber({
    required this.id, required this.name, this.address, this.zone, this.zoneId,
    required this.ampere, required this.monthlyRate, this.collectorId, this.collectorName,
    this.isActive = 1, this.hasReadingThisMonth = false, this.debtTotal, this.lastReading,
    this.initialReading = 0, this.meterNumber = '', this.neighborhood = '', this.phone = '',
  });

  factory Subscriber.fromJson(Map<String, dynamic> json) => Subscriber(
    id: json['id'], name: json['name'] ?? '', address: json['address'], zone: json['zone'],
    zoneId: json['zone_id'],
    ampere: (json['ampere'] is num) ? '${(json['ampere'] as num).toInt()}A' : (json['ampere'] as String? ?? '0A'),
    monthlyRate: (json['monthly_rate'] ?? 0).toDouble(),
    collectorId: json['collector_id'], collectorName: json['collector_name'],
    isActive: json['is_active'] ?? 1, hasReadingThisMonth: json['hasReadingThisMonth'] ?? false,
    debtTotal: json['debtTotal']?.toDouble(), lastReading: json['lastReading'],
    meterNumber: json['meter_number'] ?? '',
    neighborhood: json['neighborhood'] ?? '',
    phone: json['phone'] ?? '',
    initialReading: (json['initial_reading'] ?? 0).toDouble(),
  );

  String get neighborhoodLetter {
    final n = neighborhood.isNotEmpty ? neighborhood : meterNumber;
    final idx = n.indexOf('/');
    return idx > 0 ? n.substring(0, idx).trim() : (n.isNotEmpty ? n.trim() : '');
  }
}
