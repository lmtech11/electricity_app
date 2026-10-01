import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';
import 'auth_service.dart';

class ApiService {
  static final _random = Random();

  /// An identifier for one intended money change, so the server can recognise a repeat.
  ///
  /// It is generated once when the office worker starts the job, not once per attempt. If the reply
  /// to a request is lost, the screen cannot tell whether the discount landed, and pressing the
  /// button again would otherwise charge the client for it twice. Handing the server the same id
  /// on the retry makes it answer with the first result instead of applying the change again.
  static String newOpId(String kind) {
    final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final salt = _random.nextInt(1 << 32).toRadixString(36);
    return '$kind-$stamp-$salt';
  }

  static Future<Map<String, String>> _h() async =>
      await AuthService.getAuthHeaders();

  static String _extractError(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded['error'] ?? 'حدث خطأ غير متوقع';
    } catch (_) {
      return body.length > 200 ? body.substring(0, 200) : body;
    }
  }

  static Future<dynamic> _get(String url, {Map<String, String>? params}) async {
    print('GET: $url');
    final res = await http.get(
      Uri.parse(url).replace(queryParameters: params),
      headers: await _h(),
    );
    if (res.statusCode == 200) {
      try {
        return jsonDecode(res.body);
      } catch (e) {
        print('خطأ في تحليل JSON: ${res.body}');
        throw Exception('فشل تحليل البيانات');
      }
    }
    print('خطأ ${res.statusCode}: ${res.body}');
    throw Exception(_extractError(res.body));
  }

  static Future<dynamic> _post(String url, {Map<String, dynamic>? body}) async {
    print('POST: $url');
    final res = await http.post(
      Uri.parse(url),
      headers: await _h(),
      body: body != null ? jsonEncode(body) : null,
    );
    if (res.statusCode == 200) {
      try {
        return jsonDecode(res.body);
      } catch (e) {
        print('خطأ في تحليل JSON: ${res.body}');
        throw Exception('فشل تحليل البيانات');
      }
    }
    print('خطأ ${res.statusCode}: ${res.body}');
    throw Exception(_extractError(res.body));
  }

  static Future<dynamic> _put(String url, {Map<String, dynamic>? body}) async {
    print('PUT: $url');
    final res = await http.put(
      Uri.parse(url),
      headers: await _h(),
      body: body != null ? jsonEncode(body) : null,
    );
    if (res.statusCode == 200) {
      try {
        return jsonDecode(res.body);
      } catch (e) {
        print('خطأ في تحليل JSON: ${res.body}');
        throw Exception('فشل تحليل البيانات');
      }
    }
    print('خطأ ${res.statusCode}: ${res.body}');
    throw Exception(_extractError(res.body));
  }

  static Future<dynamic> _delete(String url) async {
    print('DELETE: $url');
    final res = await http.delete(Uri.parse(url), headers: await _h());
    if (res.statusCode == 200) {
      try {
        return jsonDecode(res.body);
      } catch (e) {
        print('خطأ في تحليل JSON: ${res.body}');
        throw Exception('فشل تحليل البيانات');
      }
    }
    print('خطأ ${res.statusCode}: ${res.body}');
    throw Exception(_extractError(res.body));
  }

  static Future<Map<String, dynamic>> getDashboardStats({int? month, int? year}) async {
    final p = <String, String>{};
    if (month != null) p['month'] = month.toString();
    if (year != null) p['year'] = year.toString();
    return await _get(ApiConfig.dashboardStatsUrl, params: p.isNotEmpty ? p : null);
  }

  static Future<Map<String, dynamic>> getZonesSummary() async =>
      await _get(ApiConfig.zonesSummaryUrl);

  static Future<Map<String, dynamic>> getZoneStats(String zone, {int? month, int? year}) async {
    final p = <String, String>{'zone': zone};
    if (month != null) p['month'] = month.toString();
    if (year != null) p['year'] = year.toString();
    return await _get(ApiConfig.zoneStatsUrl, params: p);
  }

  static Future<Map<String, dynamic>> getZoneDashboardStats(String zone, {int? month, int? year}) async {
    final p = <String, String>{'zone': zone};
    if (month != null) p['month'] = month.toString();
    if (year != null) p['year'] = year.toString();
    return await _get(ApiConfig.zoneDashboardStatsUrl, params: p);
  }

  static Future<List<dynamic>> getCollectors({String? zone}) async {
    final p = <String, String>{};
    if (zone != null) p['zone'] = zone;
    return await _get(ApiConfig.collectorsUrl, params: p.isNotEmpty ? p : null);
  }

  static Future<List<String>> getNeighborhoods(String zone) async {
    final res = await _get('${ApiConfig.subscribersUrl}/hoods', params: {'zone': zone});
    return ((res as Map<String, dynamic>)['hoods'] as List<dynamic>? ?? []).cast<String>();
  }

  static Future<Map<String, dynamic>> getCollectorStats(int id, {int? month, int? year}) async {
    final p = <String, String>{};
    if (month != null) p['month'] = month.toString();
    if (year != null) p['year'] = year.toString();
    return await _get(ApiConfig.collectorStatsUrl(id), params: p.isNotEmpty ? p : null);
  }

  static Future<void> setCollectorOpeningBalance(int id, double amount) async {
    await _put(ApiConfig.collectorOpeningBalanceUrl(id), body: {'opening_balance': amount});
  }

  static Future<void> receiveFromCollector(int id, double amount, {String note = ''}) async {
    await _post(ApiConfig.collectorReceiveUrl(id), body: {'amount': amount, 'note': note});
  }

  static Future<List<dynamic>> getSubscribers({
    String? search,
    String? zone,
    String? status,
  }) async {
    final p = <String, String>{};
    if (search != null && search.isNotEmpty) p['search'] = search;
    if (zone != null) p['zone'] = zone;
    if (status != null) p['status'] = status;
    return await _get(
      ApiConfig.subscribersUrl,
      params: p.isNotEmpty ? p : null,
    );
  }

  static Future<Map<String, dynamic>> getSubscribersTotals({
    String? zone,
    int? month,
    int? year,
  }) async {
    final p = <String, String>{};
    if (zone != null) p['zone'] = zone;
    if (month != null) p['month'] = month.toString();
    if (year != null) p['year'] = year.toString();
    return await _get(ApiConfig.subscribersTotalsUrl, params: p.isNotEmpty ? p : null);
  }

  static Future<Map<String, dynamic>> getSubscriberDetail(int id) async =>
      await _get(ApiConfig.subscriberUrl(id));
  static Future<Map<String, dynamic>> createSubscriber(Map<String, dynamic> data) async {
    return await _post(ApiConfig.subscribersUrl, body: data);
  }

  static Future<void> updateSubscriber(
    int id,
    Map<String, dynamic> data,
  ) async {
    await _put(ApiConfig.subscriberUrl(id), body: data);
  }
  static Future<void> deleteSubscriber(int id) async {
    await _delete(ApiConfig.subscriberUrl(id));
  }
  static Future<void> deactivateSubscriber(int id) async {
    await _put('${ApiConfig.subscriberUrl(id)}/deactivate');
  }
  static Future<void> activateSubscriber(int id) async {
    await _put('${ApiConfig.subscriberUrl(id)}/activate');
  }
  static Future<void> bulkUpdateSubscribers(List<int> ids, bool isActive) async {
    await _put('${ApiConfig.subscribersUrl}/bulk-status', body: {'ids': ids, 'is_active': isActive});
  }
  // Admin-only counter correction. The server recomputes consumption/amount, refreshes the
  // linked invoice and debt, chains any later months, and writes an audit entry.
  static Future<Map<String, dynamic>> updateReading(
    int id,
    double newReading, {
    double? oldReading,
    String? reason,
  }) async {
    return await _put(ApiConfig.readingUrl(id), body: {
      'new_reading': newReading,
      if (oldReading != null) 'old_reading': oldReading,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    });
  }

  static Future<List<dynamic>> getReadingCorrections(int readingId) async {
    return await _get(ApiConfig.readingCorrectionsUrl(readingId));
  }

  static Future<Map<String, dynamic>> getInvoices({
    String? month,
    String? year,
    String? status,
    String? zone,
    String? collectorId,
    String? neighborhood,
  }) async {
    final p = <String, String>{};
    if (month != null) p['month'] = month;
    if (year != null) p['year'] = year;
    if (status != null) p['status'] = status;
    if (zone != null) p['zone'] = zone;
    if (collectorId != null) p['collector_id'] = collectorId;
    if (neighborhood != null) p['neighborhood'] = neighborhood;
    return await _get(ApiConfig.invoicesUrl, params: p.isNotEmpty ? p : null);
  }

  static Future<Map<String, dynamic>> getDebts({
    String? zone,
    int? month,
    int? year,
  }) async {
    final p = <String, String>{};
    if (zone != null) p['zone'] = zone;
    if (month != null) p['month'] = month.toString();
    if (year != null) p['year'] = year.toString();
    return await _get(ApiConfig.debtsUrl, params: p.isNotEmpty ? p : null);
  }

  static Future<void> settleDebt(int id) async {
    await _post(ApiConfig.settleDebtUrl(id));
  }

  static Future<void> partialSettleDebt(int id, double amount) async {
    await _post(ApiConfig.partialSettleDebtUrl(id), body: {'amount': amount});
  }

  static Future<Map<String, dynamic>> addDebt(int subscriberId, double amount, {String note = ''}) async {
    return await _post(ApiConfig.debtsUrl, body: {'subscriber_id': subscriberId, 'amount': amount, 'note': note}) as Map<String, dynamic>;
  }

  static Future<void> createUser(Map<String, dynamic> data) async {
    await _post(ApiConfig.usersUrl, body: data);
  }

  static Future<void> updateUser(int id, Map<String, dynamic> data) async {
    await _put(ApiConfig.userUrl(id), body: data);
  }

  static Future<void> deleteUser(int id) async {
    await _delete(ApiConfig.userUrl(id));
  }

  /// [clientOpId] should be the same for every attempt at one discount, so a request the server
  /// already applied is answered with its first result rather than applied a second time.
  static Future<Map<String, dynamic>> createDiscount(Map<String, dynamic> data, {String? clientOpId}) async =>
      await _post(ApiConfig.discountsUrl, body: {...data, if (clientOpId != null) 'client_op_id': clientOpId});

  static Future<List<dynamic>> getSubscriberDiscounts(int subscriberId) async =>
      await _get(ApiConfig.subscriberDiscountsUrl(subscriberId));

  /// Takes a discount back off an invoice. A discount applied by mistake is otherwise permanent:
  /// there was no way to undo one, so the correction meant editing the database by hand.
  static Future<Map<String, dynamic>> deleteDiscount(int discountId) async =>
      await _delete(ApiConfig.discountUrl(discountId));

  /// Throws an invoice away and raises a fresh one from the same reading.
  ///
  /// The invoice is priced again from the reading as it stands today, which is the point of asking
  /// for it: a bill raised against a rate that has since changed, or a period that should have been
  /// billed differently, comes out at the correct figure. Refused once any money has been taken
  /// against the invoice, so it cannot be used to erase a receipt.
  static Future<Map<String, dynamic>> regenerateInvoice(int invoiceId) async {
    return await _post('${ApiConfig.invoicesUrl}/$invoiceId/regenerate');
  }

  /// Puts an invoice back to unpaid after it was closed by mistake.
  ///
  /// Closing books money against the office account, so this takes it back out again: the receipt is
  /// removed, the invoice returns to unpaid and the period's debt is reopened. [reason] is required,
  /// since it is the only thing left explaining the reversal later. Refused when a collector took a
  /// receipt on the invoice, or when the office has already handed the money over in a تسوية.
  static Future<Map<String, dynamic>> uncloseInvoice(int invoiceId, String reason) async {
    return await _post('${ApiConfig.invoicesUrl}/$invoiceId/unclose', body: {'reason': reason});
  }

  /// Removes an invoice that should never have existed, with no replacement.
  ///
  /// The correction of last resort, for a special invoice typed against the wrong subscriber or a
  /// bill raised on a reading entered in error — neither of which regenerateInvoice can fix,
  /// because there is no reading to re-price. Discounts granted on the invoice are released, not
  /// deleted, so reissuing picks the same allowance up again. Refused once any money is on the
  /// invoice: return it to unpaid first.
  static Future<Map<String, dynamic>> deleteInvoice(int invoiceId) async {
    return await _delete('${ApiConfig.invoicesUrl}/$invoiceId');
  }

  static Future<List<dynamic>> getPricing(String zone) async =>
      await _get(ApiConfig.pricingUrl(zone));

  static Future<void> updatePricing(String zone, String ampere, double monthlyRate) async {
    await _put(ApiConfig.pricingAmpereUrl(zone, ampere), body: {'monthly_rate': monthlyRate});
  }

  static Future<Map<String, dynamic>> getKwhRate(String zone) async =>
      await _get(ApiConfig.pricingKwhUrl(zone));

  static Future<void> updateKwhRate(String zone, double kwhRate) async {
    await _put(ApiConfig.pricingKwhUrl(zone), body: {'kwh_rate': kwhRate});
  }

  static Future<Map<String, dynamic>> addFuelEntry(String zone, Map<String, dynamic> data) async =>
      await _post(ApiConfig.expensesFuelUrl(zone), body: data);
  static Future<List<dynamic>> getFuelEntries(String zone, {int? month, int? year}) async {
    final p = <String, String>{};
    if (month != null) p['month'] = month.toString();
    if (year != null) p['year'] = year.toString();
    return await _get(ApiConfig.expensesFuelUrl(zone), params: p.isNotEmpty ? p : null);
  }
  static Future<void> deleteFuelEntry(int id) async =>
      await _delete(ApiConfig.expensesFuelByIdUrl(id));

  static Future<Map<String, dynamic>> addOilChange(String zone, Map<String, dynamic> data) async =>
      await _post(ApiConfig.expensesOilUrl(zone), body: data);
  static Future<List<dynamic>> getOilChanges(String zone, {int? month, int? year}) async {
    final p = <String, String>{};
    if (month != null) p['month'] = month.toString();
    if (year != null) p['year'] = year.toString();
    return await _get(ApiConfig.expensesOilUrl(zone), params: p.isNotEmpty ? p : null);
  }
  static Future<void> deleteOilChange(int id) async =>
      await _delete(ApiConfig.expensesOilByIdUrl(id));

  static Future<Map<String, dynamic>> getExpenseSettings(String zone) async =>
      await _get(ApiConfig.expensesSettingsUrl(zone));
  static Future<void> updateFuelPrice(String zone, double price) async {
    await _put(ApiConfig.expensesSettingsUrl(zone), body: {'fuel_price_per_liter': price});
  }

  static Future<Map<String, dynamic>> getExpenseSummary(String zone, {required int month, required int year}) async {
    return await _get(ApiConfig.expensesSummaryUrl(zone), params: {'month': month.toString(), 'year': year.toString()});
  }

  static Future<List<dynamic>> getGenerators(String zone) async =>
      await _get(ApiConfig.generatorsUrl(zone));

  static Future<List<dynamic>> getGeneralExpenseCategories(String zone) async =>
      await _get(ApiConfig.generalExpenseCategoriesUrl(zone));
  static Future<Map<String, dynamic>> addGeneralExpenseCategory(String zone, String name) async =>
      await _post(ApiConfig.generalExpenseCategoryUrl(zone), body: {'name': name});
  static Future<void> deleteGeneralExpenseCategory(int id) async =>
      await _delete(ApiConfig.generalExpenseCategoryByIdUrl(id));

  static Future<List<dynamic>> getGeneralExpenses(String zone, {int? month, int? year, int? categoryId}) async {
    final p = <String, String>{};
    if (month != null) p['month'] = month.toString();
    if (year != null) p['year'] = year.toString();
    if (categoryId != null) p['category_id'] = categoryId.toString();
    return await _get(ApiConfig.generalExpensesUrl(zone), params: p.isNotEmpty ? p : null);
  }
  static Future<Map<String, dynamic>> addGeneralExpense(String zone, Map<String, dynamic> data) async =>
      await _post(ApiConfig.generalExpensesUrl(zone), body: data);
  static Future<void> updateGeneralExpense(int id, Map<String, dynamic> data) async =>
      await _put(ApiConfig.generalExpenseByIdUrl(id), body: data);
  static Future<void> deleteGeneralExpense(int id) async =>
      await _delete(ApiConfig.generalExpenseByIdUrl(id));

  static Future<Map<String, dynamic>> addMaintenanceCost(String zone, Map<String, dynamic> data) async =>
      await _post(ApiConfig.expensesMaintenanceUrl(zone), body: data);
  static Future<List<dynamic>> getMaintenanceCosts(String zone, {int? month, int? year}) async {
    final p = <String, String>{};
    if (month != null) p['month'] = month.toString();
    if (year != null) p['year'] = year.toString();
    return await _get(ApiConfig.expensesMaintenanceUrl(zone), params: p.isNotEmpty ? p : null);
  }
  static Future<void> deleteMaintenanceCost(int id) async =>
      await _delete(ApiConfig.expensesMaintenanceByIdUrl(id));

  static Future<List<dynamic>> getMotorNames(String zone) async =>
      await _get(ApiConfig.expensesMotorsUrl(zone));
  static Future<void> saveMotorName(int generatorId, int motorNumber, String name) async =>
      await _put(ApiConfig.expensesMotorUrl(generatorId, motorNumber), body: {'name': name});

  static Future<List<dynamic>> getAnnualSubscribers(String zone) async =>
      await _get(ApiConfig.annualSubscribersUrl(zone));
  static Future<Map<String, dynamic>> addAnnualSubscriber(String zone, Map<String, dynamic> data) async =>
      await _post(ApiConfig.annualSubscribersUrl(zone), body: data);
  static Future<void> updateAnnualSubscriber(int id, Map<String, dynamic> data) async =>
      await _put(ApiConfig.annualSubscriberUrl(id), body: data);
  static Future<void> deleteAnnualSubscriber(int id) async =>
      await _delete(ApiConfig.annualSubscriberUrl(id));
  static Future<Map<String, dynamic>> payAnnualSubscriber(int id, Map<String, dynamic> data) async =>
      await _post(ApiConfig.annualSubscriberPayUrl(id), body: data);
  static Future<List<dynamic>> getAnnualSubscriberHistory(int id) async =>
      await _get(ApiConfig.annualSubscriberHistoryUrl(id));

  static Future<List<dynamic>> getAnnualEntries(String zone, {int? month, int? year, String? kind}) async {
    final p = <String, String>{};
    if (month != null) p['month'] = month.toString();
    if (year != null) p['year'] = year.toString();
    if (kind != null) p['kind'] = kind;
    return await _get(ApiConfig.annualEntriesUrl(zone), params: p.isNotEmpty ? p : null);
  }

  static Future<Map<String, dynamic>> addAnnualEntry(String zone, Map<String, dynamic> data) async =>
      await _post(ApiConfig.annualEntriesUrl(zone), body: data);

  static Future<void> updateAnnualEntry(int id, Map<String, dynamic> data) async =>
      await _put(ApiConfig.annualEntryUrl(id), body: data);

  static Future<void> deleteAnnualEntry(int id) async =>
      await _delete(ApiConfig.annualEntryUrl(id));

  static Future<Map<String, dynamic>> getAnnualReport(String zone, int year, {int? month}) async {
    final p = <String, String>{};
    if (month != null) p['month'] = month.toString();
    return await _get(ApiConfig.annualReportUrl(zone, year), params: p.isNotEmpty ? p : null);
  }

  static Future<Map<String, dynamic>> importSubscribersFromExcel(String filePath, String ampere, String zone) async {
    final uri = Uri.parse(ApiConfig.importExcelUrl);
    final request = http.MultipartRequest('POST', uri);
    request.headers.addAll(await _h());
    request.fields['ampere'] = ampere;
    request.fields['zone'] = zone;
    request.files.add(await http.MultipartFile.fromPath('file', filePath));
    final streamed = await request.send();
    final res = await http.Response.fromStream(streamed);
    if (res.statusCode == 200) {
      try { return jsonDecode(res.body); } catch (_) { throw Exception('فشل تحليل البيانات'); }
    }
    throw Exception(_extractError(res.body));
  }

  static Future<Map<String, dynamic>> generateBatchInvoices(String zone, int month, int year) async {
    return await _post('${ApiConfig.invoicesUrl}/generate-batch', body: {
      'zone': zone,
      'month': month,
      'year': year,
    });
  }

  static Future<Map<String, dynamic>> issueBatchInvoices(String zone, int month, int year) async {
    return await _post('${ApiConfig.invoicesUrl}/issue-batch', body: {
      'zone': zone,
      'month': month,
      'year': year,
    });
  }

  /// Closes an invoice from the invoices screen. The money is booked to the office account.
  /// Omit [amount] to close it in full.
  static Future<Map<String, dynamic>> closeInvoice(int invoiceId, {double? amount, String note = ''}) async {
    return await _post('${ApiConfig.invoicesUrl}/$invoiceId/close', body: {
      if (amount != null) 'amount': amount,
      if (note.isNotEmpty) 'note': note,
    });
  }

  /// Creates a "فواتير خاصة" invoice whose prices are entered by the admin and ignore the
  /// pricing settings entirely.
  static Future<Map<String, dynamic>> createSpecialInvoice({
    required int subscriberId,
    required int month,
    required int year,
    required double newReading,
    double? oldReading,
    required double subscription,
    required double kwhRate,
    bool paid = false,
    String notes = '',
  }) async {
    return await _post('${ApiConfig.invoicesUrl}/special', body: {
      'subscriber_id': subscriberId,
      'month': month,
      'year': year,
      'new_reading': newReading,
      if (oldReading != null) 'old_reading': oldReading,
      'subscription': subscription,
      'kwh_rate': kwhRate,
      'paid': paid,
      if (notes.isNotEmpty) 'notes': notes,
    });
  }

  static Future<List<dynamic>> getSpecialInvoices({int? month, int? year, String? zone}) async {
    final p = <String, String>{};
    if (month != null) p['month'] = '$month';
    if (year != null) p['year'] = '$year';
    if (zone != null) p['zone'] = zone;
    return await _get('${ApiConfig.invoicesUrl}/special/list', params: p.isNotEmpty ? p : null);
  }

  /// Every reading ever taken for a subscriber, newest first. Used to fill the counter boxes of
  /// the "فاتورة خاصة" form from the subscriber's own page, so the admin does not retype a
  /// reading the collector has already taken.
  static Future<List<dynamic>> getSubscriberReadings(int subscriberId) async {
    final rows = await _get('${ApiConfig.readingsUrl}/subscriber/$subscriberId');
    return (rows as List).cast<dynamic>();
  }

  static Future<void> markInvoicePrinted(int invoiceId) async {
    await _post('${ApiConfig.invoicesUrl}/$invoiceId/mark-printed');
  }

  static Future<Map<String, dynamic>> addReading(Map<String, dynamic> data) async =>
      await _post(ApiConfig.readingsUrl, body: data);

  static Future<Map<String, dynamic>> getExchangeRate() async =>
      await _get(ApiConfig.exchangeRateUrl);

  static Future<void> updateExchangeRate(double rate) async {
    await _put(ApiConfig.exchangeRateUrl, body: {'rate': rate});
  }
}
