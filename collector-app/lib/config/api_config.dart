import 'dart:io';
import 'package:flutter/foundation.dart';

class ApiConfig {
  // ⚠️ IMPORTANT: Change this IP to your computer's local IP
  // Run 'ipconfig' in CMD to find your IPv4 address
  // Example: 192.168.10.78
  static const String _localIP = '172.20.10.4'; // CHANGE THIS

  static String get baseUrl {
    if (kIsWeb) {
      return 'http://localhost:3000';
    } else if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      return 'http://localhost:3000';
    } else {
      // Android or iOS real device
      return 'http://$_localIP:3000';
    }
  }

  static String get loginUrl => '$baseUrl/api/auth/login';
  static String get collectorsUrl => '$baseUrl/api/collectors';
  static String collectorStatsUrl(int id) =>
      '$baseUrl/api/collectors/$id/stats';
  static String zoneSubscribersUrl(String zone) =>
      '$baseUrl/api/subscribers/zone/$zone';
  static String subscriberUrl(int id) => '$baseUrl/api/subscribers/$id';
  static String subscriberReadingsUrl(int id) =>
      '$baseUrl/api/readings/subscriber/$id';
  static String get readingsUrl => '$baseUrl/api/readings';
  static String get invoicesUrl => '$baseUrl/api/invoices';
  static String invoiceUrl(int id) => '$baseUrl/api/invoices/$id';
  static String get paymentsUrl => '$baseUrl/api/payments';
  static String pricingUrl(String zone) => '$baseUrl/api/pricing/$zone';
}
