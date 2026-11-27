import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;

class ApiConfig {
  // Production/override URL supplied at build time, e.g.:
  //   flutter build appbundle --release --dart-define=API_BASE_URL=https://api.yourdomain.com
  // When empty (no --dart-define), falls back to the local dev defaults below.
  static const String _envBaseUrl = String.fromEnvironment('API_BASE_URL');

  static String get baseUrl {
    if (_envBaseUrl.isNotEmpty) return _envBaseUrl;
    if (kIsWeb) return 'http://129.121.94.189:3000';
    if (Platform.isWindows) return 'http://129.121.94.189:3000';
    return 'http://129.121.94.189:3000';
  }

  static String get loginUrl => '$baseUrl/api/auth/login';
  static String get collectorsUrl => '$baseUrl/api/collectors';
  static String collectorStatsUrl(int id) =>
      '$baseUrl/api/collectors/$id/stats';
  static String collectorOpeningBalanceUrl(int id) =>
      '$baseUrl/api/collectors/$id/opening-balance';
  static String collectorReceiveUrl(int id) =>
      '$baseUrl/api/collectors/$id/receive';
  // Settlement history and the single-row delete that reverses a تسوية.
  static String collectorSettlementsUrl(int id) =>
      '$baseUrl/api/collectors/$id/settlements';
  static String collectorSettlementUrl(int id, int settlementId) =>
      '$baseUrl/api/collectors/$id/settlements/$settlementId';
  static String get subscribersUrl => '$baseUrl/api/subscribers';
  static String get subscribersTotalsUrl => '$baseUrl/api/subscribers/totals';
  static String get importExcelUrl => '$baseUrl/api/subscribers/import-excel';
  static String subscriberUrl(int id) => '$baseUrl/api/subscribers/$id';
  static String get invoicesUrl => '$baseUrl/api/invoices';
  static String get paymentsUrl => '$baseUrl/api/payments';
  static String get debtsUrl => '$baseUrl/api/debts';
  static String debtPaymentUndoUrl(int receiptId) => '$baseUrl/api/debts/payments/$receiptId/undo';
  static String debtUrl(int id) => '$baseUrl/api/debts/$id';
  static String settleDebtUrl(int id) => '$baseUrl/api/debts/settle/$id';
  static String partialSettleDebtUrl(int id) =>
      '$baseUrl/api/debts/settle/$id/partial';
  static String get collectPaymentUrl => '$baseUrl/api/payments/collect';
  static String subscriberDebtsSettleUrl(int id) =>
      '$baseUrl/api/debts/subscriber/$id/settle';
  static String get dashboardStatsUrl => '$baseUrl/api/dashboard/stats';
  static String get zoneStatsUrl => '$baseUrl/api/zones/stats';
  static String get zonesSummaryUrl => '$baseUrl/api/zones/summary';
  static String get zoneDashboardStatsUrl =>
      '$baseUrl/api/zones/dashboard/stats';
  static String get usersUrl => '$baseUrl/api/users';
  static String userUrl(int id) => '$baseUrl/api/users/$id';
  static String get discountsUrl => '$baseUrl/api/discounts';
  static String discountUrl(int id) => '$baseUrl/api/discounts/$id';
  static String subscriberDiscountsUrl(int id) => '$baseUrl/api/discounts/subscriber/$id';
  static String pricingUrl(String zone) => '$baseUrl/api/pricing/$zone';
  static String pricingAmpereUrl(String zone, String ampere) => '$baseUrl/api/pricing/$zone/$ampere';
  static String pricingKwhUrl(String zone) => '$baseUrl/api/pricing/kwh/$zone';

  static String generatorsUrl(String zone) => '$baseUrl/api/generators/$zone';

  static String expensesFuelUrl(String zone) => '$baseUrl/api/expenses/fuel/$zone';
  static String expensesFuelByIdUrl(int id) => '$baseUrl/api/expenses/fuel/$id';
  static String expensesOilUrl(String zone) => '$baseUrl/api/expenses/oil/$zone';
  static String expensesOilByIdUrl(int id) => '$baseUrl/api/expenses/oil/$id';
  static String expensesSettingsUrl(String zone) => '$baseUrl/api/expenses/settings/$zone';
  static String expensesSummaryUrl(String zone) => '$baseUrl/api/expenses/summary/$zone';

  static String generalExpenseCategoriesUrl(String zone) => '$baseUrl/api/general-expenses/categories/$zone';
  static String generalExpenseCategoryUrl(String zone) => '$baseUrl/api/general-expenses/category/$zone';
  static String generalExpenseCategoryByIdUrl(int id) => '$baseUrl/api/general-expenses/category/$id';
  static String generalExpensesUrl(String zone) => '$baseUrl/api/general-expenses/$zone';
  static String generalExpenseByIdUrl(int id) => '$baseUrl/api/general-expenses/$id';

  static String expensesMaintenanceUrl(String zone) => '$baseUrl/api/expenses/maintenance/$zone';
  static String expensesMaintenanceByIdUrl(int id) => '$baseUrl/api/expenses/maintenance/$id';
  static String expensesMotorsUrl(String zone) => '$baseUrl/api/expenses/motors/$zone';
  static String expensesMotorUrl(int generatorId, int motorNumber) => '$baseUrl/api/expenses/motors/$generatorId/$motorNumber';

  static String annualSubscribersUrl(String zone) => '$baseUrl/api/annual-subscribers/$zone';
  static String annualSubscriberUrl(int id) => '$baseUrl/api/annual-subscribers/$id';
  static String annualSubscriberPayUrl(int id) => '$baseUrl/api/annual-subscribers/$id/pay';
  static String annualSubscriberHistoryUrl(int id) => '$baseUrl/api/annual-subscribers/$id/history';

  static String annualReportUrl(String zone, int year) => '$baseUrl/api/annual-report/$zone/$year';
  static String annualEntriesUrl(String zone) => '$baseUrl/api/annual-entries/$zone';
  static String annualEntryUrl(int id) => '$baseUrl/api/annual-entries/$id';

  static String get exchangeRateUrl => '$baseUrl/api/exchange-rate';

  static String get readingsUrl => '$baseUrl/api/readings';
  static String readingUrl(int id) => '$baseUrl/api/readings/$id';
  static String readingCorrectionsUrl(int id) => '$baseUrl/api/readings/corrections/$id';
}
