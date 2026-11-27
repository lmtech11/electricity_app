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

  /// [zone] scopes the month's figures to one zone. It only matters for the office account, whose
  /// receipts span every zone; without it the office's whole month is reported under each zone in
  /// turn and the same money is counted twice across the two screens.
  static Future<Map<String, dynamic>> getCollectorStats(int id, {int? month, int? year, String? zone}) async {
    final p = <String, String>{};
    if (month != null) p['month'] = month.toString();
    if (year != null) p['year'] = year.toString();
    if (zone != null && zone.isNotEmpty) p['zone'] = zone;
    return await _get(ApiConfig.collectorStatsUrl(id), params: p.isNotEmpty ? p : null);
  }

  static Future<void> setCollectorOpeningBalance(int id, double amount) async {
    await _put(ApiConfig.collectorOpeningBalanceUrl(id), body: {'opening_balance': amount});
  }

  /// Returns the new settlement's id so the caller can offer تراجع on it immediately.
  static Future<int?> receiveFromCollector(int id, double amount, {String note = ''}) async {
    final res = await _post(ApiConfig.collectorReceiveUrl(id), body: {'amount': amount, 'note': note});
    return (res is Map ? (res['id'] as num?)?.toInt() : null);
  }

  /// Every تسوية recorded against this account, newest first.
  static Future<List<dynamic>> getCollectorSettlements(int id) async {
    return await _get(ApiConfig.collectorSettlementsUrl(id)) as List<dynamic>;
  }

  /// Reverses one تسوية. The balance is a running sum over this table, so dropping the row puts
  /// the collector's balance back exactly where it was before the mistake.
  static Future<void> undoCollectorSettlement(int id, int settlementId) async {
    await _delete(ApiConfig.collectorSettlementUrl(id, settlementId));
  }

  static Future<List<dynamic>> getSubscribers({
    String? search,
    String? zone,
    String? status,
    int? month,
    int? year,
  }) async {
    final p = <String, String>{};
    if (search != null && search.isNotEmpty) p['search'] = search;
    if (zone != null) p['zone'] = zone;
    if (status != null) p['status'] = status;
    if (month != null) p['month'] = month.toString();
    if (year != null) p['year'] = year.toString();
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

  /// Admin-only: resets the running meter counter to zero so the next reading starts from 0.
  /// Billed amounts are left untouched.
  static Future<Map<String, dynamic>> resetSubscriberCounter(int id) async {
    return await _put('${ApiConfig.subscriberUrl(id)}/reset-counter');
  }
  /// Freezes/unfreezes for [month]/[year]. The server defaults to the period being collected
  /// right now, so a caller that does not know about periods behaves exactly as before.
  static Future<void> bulkUpdateSubscribers(
    List<int> ids,
    bool isActive, {
    int? month,
    int? year,
  }) async {
    await _put(
      '${ApiConfig.subscribersUrl}/bulk-status',
      body: {
        'ids': ids,
        'is_active': isActive,
        if (month != null) 'month': month,
        if (year != null) 'year': year,
      },
    );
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
    String? collectedBy,
    String? neighborhood,
  }) async {
    final p = <String, String>{};
    if (month != null) p['month'] = month;
    if (year != null) p['year'] = year;
    if (status != null) p['status'] = status;
    if (zone != null) p['zone'] = zone;
    if (collectorId != null) p['collector_id'] = collectorId;
    // Filters on who took the money, not who read the meter.
    if (collectedBy != null) p['collected_by'] = collectedBy;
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

  /// Admin-only: corrects a standalone debt's amount. Creates no settlement, receipt or balance
  /// entry; a debt tied to a bill is refused by the server and must be corrected via the invoice.
  static Future<Map<String, dynamic>> updateDebt(int id, double amount) async {
    return await _put(ApiConfig.debtUrl(id), body: {'amount': amount}) as Map<String, dynamic>;
  }

  /// Collects against an invoice, letting the server split the money: the arrears oldest first,
  /// then this month's bill, then an unpaid installation value. The server refuses an
  /// amount above the whole outstanding, so the office cannot take more than is owed.
  static Future<Map<String, dynamic>> collectPayment({
    required int invoiceId,
    required int subscriberId,
    required double amount,
    String? clientOpId,
  }) async {
    return await _post(ApiConfig.collectPaymentUrl, body: {
      'invoice_id': invoiceId,
      'subscriber_id': subscriberId,
      'amount': amount,
      if (clientOpId != null) 'client_op_id': clientOpId,
    }) as Map<String, dynamic>;
  }

  /// Collects arrears only, for a customer who has already paid this month's invoice or has no
  /// invoice at all. The money goes straight against the debts, oldest first.
  static Future<Map<String, dynamic>> settleSubscriberDebts(int subscriberId, double amount) async {
    return await _post(ApiConfig.subscriberDebtsSettleUrl(subscriberId), body: {'amount': amount}) as Map<String, dynamic>;
  }

  /// Undo a debt payment collected by mistake: the customer owes it again and the collector who
  /// closed [receiptId] is no longer credited with it.
  static Future<Map<String, dynamic>> undoDebtPayment(int receiptId, {String reason = ''}) async {
    return await _post(ApiConfig.debtPaymentUndoUrl(receiptId), body: {'reason': reason}) as Map<String, dynamic>;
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

  /// Wipes every invoice of one month in one zone, along with the debts those bills raised, so the
  /// month no longer counts anywhere. Readings stay, so it can be billed again. With [dryRun] nothing
  /// changes and the reply says what would go, including any invoice with money on it, which blocks
  /// the wipe until it has been returned to unpaid.
  static Future<Map<String, dynamic>> wipeInvoicesPeriod(String zone, int month, int year, {bool dryRun = false}) async {
    return await _post('${ApiConfig.invoicesUrl}/wipe-period',
        body: {'zone': zone, 'month': month, 'year': year, 'dry_run': dryRun});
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

  /// Generates the period's bills for a zone. Passing [subscriberId] narrows it to a single client,
  /// which is how a bill is raised for someone the batch missed.
  static Future<Map<String, dynamic>> generateBatchInvoices(String zone, int month, int year, {int? subscriberId}) async {
    return await _post('${ApiConfig.invoicesUrl}/generate-batch', body: {
      'zone': zone,
      'month': month,
      'year': year,
      if (subscriberId != null) 'subscriber_id': subscriberId,
    });
  }

  /// Clients in a zone who have a reading but no invoice, so the admin can bill one. Leave
  /// [month]/[year] out to get every period that is still waiting for a bill (each row carries its
  /// own month and year), which is what lets the admin find a client read late in any month.
  static Future<List<dynamic>> getMissingInvoices(String zone, [int? month, int? year]) async {
    return await _get('${ApiConfig.invoicesUrl}/missing', params: {
      'zone': zone,
      if (month != null && year != null) 'month': month.toString(),
      if (month != null && year != null) 'year': year.toString(),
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
