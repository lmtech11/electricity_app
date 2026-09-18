import 'dart:io';
import 'package:flutter/foundation.dart';

class ApiConfig {
  static const String _serverIP = '129.121.94.189';
  static const String _envBaseUrl = String.fromEnvironment('API_BASE_URL');

  static String get baseUrl {
    if (_envBaseUrl.isNotEmpty) return _envBaseUrl;
    return 'http://$_serverIP:3000';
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
  static String markPrintedUrl(int id) => '$baseUrl/api/invoices/$id/mark-printed';

  static String invoiceCheckUrl(int subscriberId) =>
      '$baseUrl/api/invoices/subscriber/$subscriberId';

  static String get exchangeRateUrl => '$baseUrl/api/exchange-rate';
}
