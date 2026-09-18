import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import '../config/api_config.dart';
import 'auth_service.dart';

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

  static Future<List<dynamic>> getZoneSubscribers(String zone) async {
    final url = ApiConfig.zoneSubscribersUrl(zone);
    print('GET: $url');
    final res = await http.get(Uri.parse(url), headers: await _headers());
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

  static Future<Map<String, dynamic>> getSubscriberDetail(int id) async {
    final url = ApiConfig.subscriberUrl(id);
    print('GET: $url');
    final res = await http.get(Uri.parse(url), headers: await _headers());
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

  static Future<Map<String, dynamic>> saveReading({
    required int subscriberId, required double oldReading, required double newReading,
    required int month, required int year, String? date, XFile? photo,
  }) async {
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
    if (photo != null) request.files.add(await http.MultipartFile.fromPath('photo', photo.path));
    final streamed = await request.send();
    final res = await http.Response.fromStream(streamed);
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

  static Future<Map<String, dynamic>> createInvoice(int readingId, int subscriberId, double total) async {
    final url = ApiConfig.invoicesUrl;
    print('POST: $url');
    final res = await http.post(Uri.parse(url),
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
    final res = await http.get(Uri.parse(url), headers: await _headers());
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
    final res = await http.get(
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
    final res = await http.get(Uri.parse(url), headers: await _headers());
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
    final res = await http.post(Uri.parse(url), headers: await _headers());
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

  static Future<double> getExchangeRate() async {
    if (_cachedRate != null && _lastFetch != null &&
        DateTime.now().difference(_lastFetch!).inHours < 24) {
      return _cachedRate!;
    }
    final url = ApiConfig.exchangeRateUrl;
    print('GET: $url');
    final res = await http.get(Uri.parse(url), headers: await _headers());
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      _cachedRate = (data['rate'] as num).toDouble();
      _lastFetch = DateTime.now();
      return _cachedRate!;
    }
    throw Exception(_extractError(res.body));
  }

  static Future<Map<String, dynamic>> recordPayment(int invoiceId, int subscriberId, double amount) async {
    final url = ApiConfig.paymentsUrl;
    print('POST: $url');
    final res = await http.post(Uri.parse(url),
      headers: await _headers(), body: jsonEncode({'invoice_id': invoiceId, 'subscriber_id': subscriberId, 'amount': amount}));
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

  static Future<Map<String, dynamic>> getInvoices({required String zone, required int month, required int year, String? neighborhood, String? status}) async {
    var url = '${ApiConfig.invoicesUrl}?zone=${Uri.encodeComponent(zone)}&month=$month&year=$year';
    if (neighborhood != null && neighborhood.isNotEmpty) url += '&neighborhood=${Uri.encodeComponent(neighborhood)}';
    if (status != null) url += '&status=$status';
    print('GET: $url');
    final res = await http.get(Uri.parse(url), headers: await _headers());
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
