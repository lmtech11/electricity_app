import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;

class ApiConfig {
  static String get baseUrl {
    if (kIsWeb) return 'http://localhost:3000';
    if (Platform.isWindows) return 'http://localhost:3000';
    // Real Android device - change IP to your computer's IP
    return 'http://192.168.10.78:3000';
  }

  static String get loginUrl => '$baseUrl/api/auth/login';
  static String get collectorsUrl => '$baseUrl/api/collectors';
  static String collectorStatsUrl(int id) =>
      '$baseUrl/api/collectors/$id/stats';
  static String get subscribersUrl => '$baseUrl/api/subscribers';
  static String subscriberUrl(int id) => '$baseUrl/api/subscribers/$id';
  static String get invoicesUrl => '$baseUrl/api/invoices';
  static String get paymentsUrl => '$baseUrl/api/payments';
  static String get debtsUrl => '$baseUrl/api/debts';
  static String settleDebtUrl(int id) => '$baseUrl/api/debts/settle/$id';
  static String partialSettleDebtUrl(int id) =>
      '$baseUrl/api/debts/settle/$id/partial';
  static String get dashboardStatsUrl => '$baseUrl/api/dashboard/stats';
  static String get zoneStatsUrl => '$baseUrl/api/zones/stats';
  static String get zonesSummaryUrl => '$baseUrl/api/zones/summary';
  static String get zoneDashboardStatsUrl =>
      '$baseUrl/api/zones/dashboard/stats';
  static String get usersUrl => '$baseUrl/api/users';
  static String userUrl(int id) => '$baseUrl/api/users/$id';
  static String get discountsUrl => '$baseUrl/api/discounts';
  static String subscriberDiscountsUrl(int id) => '$baseUrl/api/discounts/subscriber/$id';
  static String pricingUrl(String zone) => '$baseUrl/api/pricing/$zone';
  static String pricingAmpereUrl(String zone, String ampere) => '$baseUrl/api/pricing/$zone/$ampere';
  static String pricingKwhUrl(String zone) => '$baseUrl/api/pricing/kwh/$zone';

  static String expensesFuelUrl(String zone) => '$baseUrl/api/expenses/fuel/$zone';
  static String expensesFuelByIdUrl(int id) => '$baseUrl/api/expenses/fuel/$id';
  static String expensesOilUrl(String zone) => '$baseUrl/api/expenses/oil/$zone';
  static String expensesOilByIdUrl(int id) => '$baseUrl/api/expenses/oil/$id';
  static String expensesSettingsUrl(String zone) => '$baseUrl/api/expenses/settings/$zone';
  static String expensesSummaryUrl(String zone) => '$baseUrl/api/expenses/summary/$zone';
}
