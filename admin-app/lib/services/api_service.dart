import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';
import 'auth_service.dart';

class ApiService {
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

  static Future<Map<String, dynamic>> getInvoices({
    String? month,
    String? year,
    String? status,
    String? zone,
    String? collectorId,
  }) async {
    final p = <String, String>{};
    if (month != null) p['month'] = month;
    if (year != null) p['year'] = year;
    if (status != null) p['status'] = status;
    if (zone != null) p['zone'] = zone;
    if (collectorId != null) p['collector_id'] = collectorId;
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

  static Future<void> createUser(Map<String, dynamic> data) async {
    await _post(ApiConfig.usersUrl, body: data);
  }

  static Future<void> updateUser(int id, Map<String, dynamic> data) async {
    await _put(ApiConfig.userUrl(id), body: data);
  }

  static Future<void> deleteUser(int id) async {
    await _delete(ApiConfig.userUrl(id));
  }

  static Future<Map<String, dynamic>> createDiscount(Map<String, dynamic> data) async =>
      await _post(ApiConfig.discountsUrl, body: data);

  static Future<List<dynamic>> getSubscriberDiscounts(int subscriberId) async =>
      await _get(ApiConfig.subscriberDiscountsUrl(subscriberId));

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
  static Future<void> deleteGeneralExpense(int id) async =>
      await _delete(ApiConfig.generalExpenseByIdUrl(id));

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

  static Future<Map<String, dynamic>> getAnnualReport(String zone, int year) async =>
      await _get(ApiConfig.annualReportUrl(zone, year));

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

  static Future<Map<String, dynamic>> addReading(Map<String, dynamic> data) async =>
      await _post(ApiConfig.readingsUrl, body: data);

  static Future<Map<String, dynamic>> getExchangeRate() async =>
      await _get(ApiConfig.exchangeRateUrl);

  static Future<void> updateExchangeRate(double rate) async {
    await _put(ApiConfig.exchangeRateUrl, body: {'rate': rate});
  }
}
