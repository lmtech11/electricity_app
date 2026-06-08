class Reading {
  final int id; final int subscriberId; final int collectorId;
  final double oldReading; final double newReading; final double consumption; final double amountDue;
  final int month; final int year; final String? date; final String? photoUri; final String? collectorName;

  Reading({required this.id, required this.subscriberId, required this.collectorId,
    required this.oldReading, required this.newReading, required this.consumption, required this.amountDue,
    required this.month, required this.year, this.date, this.photoUri, this.collectorName});

  factory Reading.fromJson(Map<String, dynamic> json) => Reading(
    id: json['id'], subscriberId: json['subscriber_id'], collectorId: json['collector_id'],
    oldReading: (json['old_reading'] ?? 0).toDouble(), newReading: (json['new_reading'] ?? 0).toDouble(),
    consumption: (json['consumption'] ?? 0).toDouble(), amountDue: (json['amount_due'] ?? 0).toDouble(),
    month: json['month'] ?? 1, year: json['year'] ?? 2026, date: json['date'], photoUri: json['photo_uri'],
    collectorName: json['collector_name']);
}
