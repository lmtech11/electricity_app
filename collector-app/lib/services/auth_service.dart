import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';

class AuthService {
  static const _storage = FlutterSecureStorage();
  static const _tokenKey = 'jwt_token';
  static const _userIdKey = 'user_id';
  static const _userNameKey = 'user_name';
  static const _userRoleKey = 'user_role';
  static const _userZoneKey = 'user_zone';
  static const _userNeighborhoodKey = 'user_neighborhood';

  /// Flips to true when the server stops accepting our token (it expired, or was never valid).
  /// The app listens to this and sends the collector back to the login screen. Only the token is
  /// dropped: the identity of who was signed in is kept, and so is the outbox, so field data
  /// recorded before or after the expiry is sent once the same collector signs in again.
  static final ValueNotifier<bool> sessionExpired = ValueNotifier(false);

  /// Check the phone and password with the server. Nothing is stored yet: the caller decides
  /// whether to accept this account (right role, same collector as the queued data) and only
  /// then calls [saveSession].
  static Future<Map<String, dynamic>> authenticate(String phone, String password) async {
    final response = await http.post(
      Uri.parse(ApiConfig.loginUrl),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'phone': phone, 'password': password}),
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    String? error;
    try {
      error = jsonDecode(response.body)['error'] as String?;
    } catch (_) {}
    throw Exception(error ?? 'فشل تسجيل الدخول');
  }

  static Future<void> saveSession(Map<String, dynamic> data) async {
    await _storage.write(key: _tokenKey, value: data['token']);
    await _storage.write(key: _userIdKey, value: data['user']['id'].toString());
    await _storage.write(key: _userNameKey, value: data['user']['name']);
    await _storage.write(key: _userRoleKey, value: data['user']['role']);
    await _storage.write(key: _userZoneKey, value: data['user']['zone'] ?? '');
    await _storage.write(key: _userNeighborhoodKey, value: data['user']['neighborhood'] ?? '');
    sessionExpired.value = false;
  }

  static Future<String?> getToken() => _storage.read(key: _tokenKey);
  static Future<String?> getUserId() => _storage.read(key: _userIdKey);
  static Future<String?> getUserName() => _storage.read(key: _userNameKey);
  static Future<String?> getUserRole() => _storage.read(key: _userRoleKey);
  static Future<String?> getUserZone() => _storage.read(key: _userZoneKey);
  static Future<String?> getUserNeighborhood() => _storage.read(key: _userNeighborhoodKey);

  static Future<bool> isLoggedIn() async => (await _storage.read(key: _tokenKey)) != null;

  /// True when the stored token's own expiry time has passed. Lets the app go straight to the
  /// login screen on start instead of opening the dashboard and failing on the first request.
  /// A token we cannot read is left for the server to judge.
  static Future<bool> isTokenExpired() async {
    final token = await getToken();
    if (token == null) return false;
    try {
      final parts = token.split('.');
      if (parts.length != 3) return false;
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      final exp = payload['exp'];
      if (exp is! num) return false;
      final expiresAt = DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000);
      return DateTime.now().isAfter(expiresAt);
    } catch (_) {
      return false;
    }
  }

  /// The server rejected our token. Forget the token only and tell the app to ask for a login.
  static Future<void> expireSession() async {
    await _storage.delete(key: _tokenKey);
    if (!sessionExpired.value) sessionExpired.value = true;
  }

  static Future<Map<String, String>> getAuthHeaders() async {
    final token = await getToken();
    return {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'};
  }

  static Future<void> logout() async {
    await _storage.deleteAll();
    sessionExpired.value = false;
  }
}

/// HTTP client for every authenticated call. Any 401 from the server means our token is no
/// longer accepted (the login endpoint does not go through here), so the session is expired
/// in one place instead of each screen having to notice.
class AuthAwareClient extends http.BaseClient {
  final http.Client _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    if (response.statusCode == 401) {
      await AuthService.expireSession();
    }
    return response;
  }
}

final authHttp = AuthAwareClient();
