import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import '../config/api_config.dart';
import '../models/unpaid_customer.dart';
import 'auth_service.dart';
import 'local_db.dart';

/// The server answered, and rejected the request. Retrying will not help.
class ApiException implements Exception {
  final int statusCode;
  final String message;
  ApiException(this.statusCode, this.message);
  bool get isAuthError => statusCode == 401;
  @override
  String toString() => message;
}

/// The request never reached the server (offline, DNS, timeout). Retryable.
class NetworkException implements Exception {
  final String message;
  NetworkException([this.message = 'لا يوجد اتصال بالإنترنت']);
  @override
  String toString() => message;
}

/// Wrap transport failures so callers can branch on NetworkException vs ApiException.
Future<T> _guard<T>(Future<T> Function() run) async {
  try {
    return await run();
  } on ApiException {
    rethrow;
  } on SocketException {
    throw NetworkException('تعذر الاتصال بالخادم - سيتم الحفظ محلياً');
  } on HttpException {
    throw NetworkException('انقطع الاتصال بالخادم');
  } on TimeoutException {
    throw NetworkException('انتهت مهلة الاتصال - سيتم الحفظ محلياً');
  } on http.ClientException {
    throw NetworkException('تعذر الاتصال والخادم - سيتم الحفظ محلياً');
  }
}

class ApiService {
  static Future<Map<String, String>> _headers() async => await AuthService.getAuthHeaders();

  static String _extractError(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded['error'] ?? 'حدث خطأ غير متوقع';
    } catch (_) {
      return body.length > 200 ? body.substring(0, 200) : body;
    }
  }

  /// Everyone who owes something, newest bill plus arrears, with the phone number the office holds.
  ///
  /// Deliberately not cached on the device: the whole point of this list is who still owes, and a
  /// stale copy would have the collector chasing someone who paid ten minutes ago. Offline, the
  /// caller is told so and shows an explanation instead of yesterday's list.
  static Future<UnpaidList> getUnpaidCustomers({
    String? zone,
    String? neighborhoods,
    String? search,
  }) async {
    final url = ApiConfig.unpaidCustomersUrl(
      zone: zone,
      neighborhoods: neighborhoods,
      search: search,
    );
    print('GET: $url');
    final res = await authHttp.get(Uri.parse(url), headers: await _headers()).timeout(const Duration(seconds: 30));
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      return UnpaidList(
        customers: (data['customers'] as List<dynamic>? ?? const [])
            .map((e) => UnpaidCustomer.fromJson(e as Map<String, dynamic>))
            .toList(),
        total: (data['total'] as num?)?.toDouble() ?? 0,
        withoutPhone: (data['without_phone'] as num?)?.toInt() ?? 0,
        withoutInvoice: (data['without_invoice'] as num?)?.toInt() ?? 0,
      );
    }
    if (res.statusCode >= 500 || res.statusCode == 0) {
      throw NetworkException('تعذر تحميل قائمة غير المسددين. تأكد من الاتصال ثم أعد المحاولة.');
    }
    throw ApiException(res.statusCode, _extractError(res.body));
  }

  static Future<List<dynamic>> getZoneSubscribers(String zone) => _guard(() async {
        final url = ApiConfig.zoneSubscribersUrl(zone);
        print('GET: $url');
        final res = await authHttp.get(Uri.parse(url), headers: await _headers());
        if (res.statusCode == 200) {
          try {
            return jsonDecode(res.body) as List<dynamic>;
          } catch (e) {
            print('خطأ في تحليل JSON: ${res.body}');
            throw ApiException(200, 'فشل تحليل البيانات');
          }
        }
        print('خطأ ${res.statusCode}: ${res.body}');
        throw ApiException(res.statusCode, _extractError(res.body));
      });

  /// Zone subscribers with an offline fallback: a successful fetch refreshes the on-device
  /// cache, and a network failure transparently serves the last good snapshot.
  /// The [fromCache] result tells the UI whether the data is stale.
  static Future<({List<dynamic> data, bool fromCache, DateTime? cachedAt})> getZoneSubscribersCached(String zone) async {
    try {
      final data = await getZoneSubscribers(zone);
      await LocalDb.instance.cacheZoneSubscribers(zone, data);
      return (data: data, fromCache: false, cachedAt: DateTime.now());
    } on NetworkException {
      final cached = await LocalDb.instance.cachedZoneSubscribers(zone);
      final ts = await LocalDb.instance.lastSyncAt();
      return (
        data: cached,
        fromCache: true,
        cachedAt: ts == null ? null : DateTime.fromMillisecondsSinceEpoch(ts)
      );
    }
  }

  static Future<Map<String, dynamic>> getSubscriberDetail(int id) async {
    final url = ApiConfig.subscriberUrl(id);
    print('GET: $url');
    final res = await authHttp.get(Uri.parse(url), headers: await _headers());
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

  static Future<Map<String, dynamic>> updateSubscriberPhone(int subscriberId, String phone) => _guard(() async {
    final url = ApiConfig.subscriberPhoneUrl(subscriberId);
    print('PUT: $url');
    final res = await authHttp.put(
      Uri.parse(url),
      headers: await _headers(),
      body: jsonEncode({'phone': phone.trim()}),
    );
    if (res.statusCode == 200) {
      try {
        return jsonDecode(res.body) as Map<String, dynamic>;
      } catch (e) {
        print('خطأ في تحليل JSON: ${res.body}');
        throw ApiException(200, 'فشل تحليل البيانات');
      }
    }
    print('خطأ ${res.statusCode}: ${res.body}');
    throw ApiException(res.statusCode, _extractError(res.body));
  });

  static Future<Map<String, dynamic>> saveReading({
    required int subscriberId, required double oldReading, required double newReading,
    required int month, required int year, String? date, XFile? photo,
    String? clientOpId,
  }) => _guard(() async {
    final url = ApiConfig.readingsUrl;
    print('POST: $url');
    final token = await AuthService.getToken();
    final request = http.MultipartRequest('POST', Uri.parse(url));
    request.headers['Authorization'] = 'Bearer $token';
    request.fields['subscriber_id'] = subscriberId.toString();
    request.fields['old_reading'] = oldReading.toString();
    request.fields['new_reading'] = newReading.toString();
    request.fields['month'] = month.toString();
    request.fields['year'] = year.toString();
    if (date != null) request.fields['date'] = date;
    if (clientOpId != null) request.fields['client_op_id'] = clientOpId;
    if (photo != null) request.files.add(await http.MultipartFile.fromPath('photo', photo.path));
    final streamed = await authHttp.send(request);
    final res = await http.Response.fromStream(streamed);
    if (res.statusCode == 200) {
      try {
        return jsonDecode(res.body) as Map<String, dynamic>;
      } catch (e) {
        print('خطأ في تحليل JSON: ${res.body}');
        throw ApiException(200, 'فشل تحليل البيانات');
      }
    }
    print('خطأ ${res.statusCode}: ${res.body}');
    throw ApiException(res.statusCode, _extractError(res.body));
  });

  static Future<Map<String, dynamic>> createInvoice(int readingId, int subscriberId, double total) async {
    final url = ApiConfig.invoicesUrl;
    print('POST: $url');
    final res = await authHttp.post(Uri.parse(url),
      headers: await _headers(), body: jsonEncode({'reading_id': readingId, 'subscriber_id': subscriberId, 'total': total}));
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

  static Future<Map<String, dynamic>> getInvoice(int invoiceId) async {
    final url = ApiConfig.invoiceUrl(invoiceId);
    print('GET: $url');
    final res = await authHttp.get(Uri.parse(url), headers: await _headers());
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

  static Future<Map<String, dynamic>> getInvoiceForSubscriber(int subscriberId, int month, int year) async {
    final url = ApiConfig.invoiceCheckUrl(subscriberId);
    print('GET: $url?month=$month&year=$year');
    final res = await authHttp.get(
      Uri.parse(url).replace(queryParameters: {'month': month.toString(), 'year': year.toString()}),
      headers: await _headers(),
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

  static Future<List<dynamic>> getPricing(String zone) async {
    final url = ApiConfig.pricingUrl(zone);
    print('GET: $url');
    final res = await authHttp.get(Uri.parse(url), headers: await _headers());
    print('Pricing API status code: ${res.statusCode}');
    print('Pricing API raw response: ${res.body}');
    if (res.statusCode == 200) {
      try {
        return jsonDecode(res.body);
      } catch (e) {
        print('Parse error: $e');
        throw Exception('فشل تحليل البيانات');
      }
    }
    print('خطأ ${res.statusCode}: ${res.body}');
    throw Exception(_extractError(res.body));
  }

  static Future<Map<String, dynamic>> markPrinted(int invoiceId) async {
    final url = ApiConfig.markPrintedUrl(invoiceId);
    print('POST: $url');
    final res = await authHttp.post(Uri.parse(url), headers: await _headers());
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

  static double? _cachedRate;
  static DateTime? _lastFetch;

  static Future<Map<String, dynamic>> getSubscriberDebts(int subscriberId) async {
    final url = ApiConfig.subscriberDebtsUrl(subscriberId);
    print('GET: $url');
    final res = await authHttp.get(Uri.parse(url), headers: await _headers());
    if (res.statusCode == 200) {
      try {
        return jsonDecode(res.body) as Map<String, dynamic>;
      } catch (e) {
        print('خطأ في تحليل JSON: ${res.body}');
        throw Exception('فشل تحليل البيانات');
      }
    }
    print('خطأ ${res.statusCode}: ${res.body}');
    throw Exception(_extractError(res.body));
  }

  static Future<void> settleDebt(int debtId) async {
    final url = ApiConfig.settleDebtUrl(debtId);
    print('POST: $url');
    final res = await authHttp.post(Uri.parse(url), headers: await _headers());
    if (res.statusCode != 200) {
      print('خطأ ${res.statusCode}: ${res.body}');
      throw Exception(_extractError(res.body));
    }
  }

  static Future<Map<String, dynamic>> settleSubscriberDebts(int subscriberId, double amount, {String? clientOpId}) => _guard(() async {
    final url = '${ApiConfig.baseUrl}/api/debts/subscriber/$subscriberId/settle';
    print('POST: $url amount=$amount');
    final res = await authHttp.post(
      Uri.parse(url),
      headers: await _headers(),
      body: jsonEncode({'amount': amount, if (clientOpId != null) 'client_op_id': clientOpId}),
    );
    if (res.statusCode == 200) {
      try {
        return jsonDecode(res.body) as Map<String, dynamic>;
      } catch (e) {
        throw ApiException(200, 'فشل تحليل البيانات');
      }
    }
    print('خطأ ${res.statusCode}: ${res.body}');
    throw ApiException(res.statusCode, _extractError(res.body));
  });

  static Future<double> getExchangeRate() async {
    if (_cachedRate != null && _lastFetch != null &&
        DateTime.now().difference(_lastFetch!).inHours < 24) {
      return _cachedRate!;
    }
    final url = ApiConfig.exchangeRateUrl;
    print('GET: $url');
    final res = await authHttp.get(Uri.parse(url), headers: await _headers());
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      _cachedRate = (data['rate'] as num).toDouble();
      _lastFetch = DateTime.now();
      return _cachedRate!;
    }
    throw Exception(_extractError(res.body));
  }

  static Future<Map<String, dynamic>> recordPayment(int invoiceId, int subscriberId, double amount, {String? clientOpId}) => _guard(() async {
    final url = ApiConfig.paymentsUrl;
    print('POST: $url');
    final res = await authHttp.post(Uri.parse(url),
      headers: await _headers(),
      body: jsonEncode({
        'invoice_id': invoiceId,
        'subscriber_id': subscriberId,
        'amount': amount,
        if (clientOpId != null) 'client_op_id': clientOpId,
      }));
    if (res.statusCode == 200) {
      try {
        return jsonDecode(res.body) as Map<String, dynamic>;
      } catch (e) {
        print('خطأ في تحليل JSON: ${res.body}');
        throw ApiException(200, 'فشل تحليل البيانات');
      }
    }
    print('خطأ ${res.statusCode}: ${res.body}');
    throw ApiException(res.statusCode, _extractError(res.body));
  });

  /// Combined invoice + debt + installation collection.
  /// The server requires `invoice_id`, so it must always be supplied by the caller.
  static Future<Map<String, dynamic>> collectPayment(int subscriberId, int invoiceId, double amount, {String? clientOpId}) => _guard(() async {
    final url = ApiConfig.collectPaymentUrl;
    print('POST: $url subscriberId=$subscriberId invoiceId=$invoiceId amount=$amount');
    final res = await authHttp.post(
      Uri.parse(url),
      headers: await _headers(),
      body: jsonEncode({
        'subscriber_id': subscriberId,
        'invoice_id': invoiceId,
        'amount': amount,
        if (clientOpId != null) 'client_op_id': clientOpId,
      }),
    );
    if (res.statusCode == 200) {
      try {
        return jsonDecode(res.body) as Map<String, dynamic>;
      } catch (e) {
        print('خطأ في تحليل JSON: ${res.body}');
        throw ApiException(200, 'فشل تحليل البيانات');
      }
    }
    print('خطأ ${res.statusCode}: ${res.body}');
    throw ApiException(res.statusCode, _extractError(res.body));
  });

  static Future<Map<String, dynamic>> getInvoices({required String zone, required int month, required int year, String? neighborhood, String? status, bool? debtors, bool? frozen}) async {
    var url = '${ApiConfig.invoicesUrl}?zone=${Uri.encodeComponent(zone)}&month=$month&year=$year';
    if (neighborhood != null && neighborhood.isNotEmpty) url += '&neighborhood=${Uri.encodeComponent(neighborhood)}';
    if (status != null) url += '&status=$status';
    if (debtors != null && debtors) url += '&debtors=true';
    // The frozen list is the same set of accounts; the flag is what tells the server the caller
    // wants the مجمد section, so the two tabs cannot drift apart.
    if (frozen != null && frozen) url += '&frozen=true';
    print('GET: $url');
    final res = await authHttp.get(Uri.parse(url), headers: await _headers());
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

  static Future<List<dynamic>> getAnnualSubscribers(String zone, {String? neighborhood}) async {
    var url = ApiConfig.annualSubscribersUrl(zone);
    if (neighborhood != null && neighborhood.isNotEmpty) {
      url += '?neighborhood=${Uri.encodeComponent(neighborhood)}';
    }
    print('GET: $url');
    final res = await authHttp.get(Uri.parse(url), headers: await _headers());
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

  static Future<Map<String, dynamic>> submitAnnualReading(int id, Map<String, dynamic> data) => _guard(() async {
    final url = ApiConfig.annualSubscriberReadUrl(id);
    print('POST: $url');
    final res = await authHttp.post(
      Uri.parse(url),
      headers: await _headers(),
      body: jsonEncode(data),
    );
    if (res.statusCode == 200) {
      try {
        return jsonDecode(res.body) as Map<String, dynamic>;
      } catch (e) {
        print('خطأ في تحليل JSON: ${res.body}');
        throw ApiException(200, 'فشل تحليل البيانات');
      }
    }
    print('خطأ ${res.statusCode}: ${res.body}');
    throw ApiException(res.statusCode, _extractError(res.body));
  });

  static Future<List<dynamic>> getAnnualReadings(int id) async {
    final url = ApiConfig.annualSubscriberReadingsUrl(id);
    print('GET: $url');
    final res = await authHttp.get(Uri.parse(url), headers: await _headers());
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

  static Future<Map<String, dynamic>> collectAnnualPayment(int id, Map<String, dynamic> data) => _guard(() async {
    final url = ApiConfig.annualSubscriberCollectUrl(id);
    print('POST: $url');
    final res = await authHttp.post(
      Uri.parse(url),
      headers: await _headers(),
      body: jsonEncode(data),
    );
    if (res.statusCode == 200) {
      try {
        return jsonDecode(res.body) as Map<String, dynamic>;
      } catch (e) {
        print('خطأ في تحليل JSON: ${res.body}');
        throw ApiException(200, 'فشل تحليل البيانات');
      }
    }
    print('خطأ ${res.statusCode}: ${res.body}');
    throw ApiException(res.statusCode, _extractError(res.body));
  });

  static Future<List<dynamic>> getAnnualSubscriberHistory(int id) async {
    final url = ApiConfig.annualSubscriberHistoryUrl(id);
    print('GET: $url');
    final res = await authHttp.get(Uri.parse(url), headers: await _headers());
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
}
