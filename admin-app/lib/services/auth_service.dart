import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io' show Platform;
import '../config/api_config.dart';

class AuthService {
  static final FlutterSecureStorage? _storage = _canUseSecureStorage ? FlutterSecureStorage() : null;

  static bool get _canUseSecureStorage {
    if (kIsWeb) return false;
    if (Platform.isWindows) return false;
    return true;
  }

  static const _tokenKey = 'jwt_token';
  static const _userIdKey = 'user_id';
  static const _userNameKey = 'user_name';
  static const _userRoleKey = 'user_role';

  static Future<void> _write(String key, String value) async {
    if (_storage != null) {
      try {
        await _storage!.write(key: key, value: value);
        return;
      } catch (_) {}
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value);
  }

  static Future<String?> _read(String key) async {
    if (_storage != null) {
      try {
        return await _storage!.read(key: key);
      } catch (_) {}
    }
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(key);
  }

  static Future<void> _deleteAll() async {
    if (_storage != null) {
      try {
        await _storage!.deleteAll();
      } catch (_) {}
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
    await prefs.remove(_userIdKey);
    await prefs.remove(_userNameKey);
    await prefs.remove(_userRoleKey);
  }

  static Future<Map<String, dynamic>> login(String phone, String password) async {
    final response = await http.post(
      Uri.parse(ApiConfig.loginUrl),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'phone': phone, 'password': password}),
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      await _write(_tokenKey, data['token']);
      await _write(_userIdKey, data['user']['id'].toString());
      await _write(_userNameKey, data['user']['name']);
      await _write(_userRoleKey, data['user']['role']);
      return data;
    }
    throw Exception(jsonDecode(response.body)['error'] ?? 'فشل تسجيل الدخول');
  }

  static Future<String?> getToken() => _read(_tokenKey);
  static Future<bool> isLoggedIn() async => (await _read(_tokenKey)) != null;
  static Future<Map<String, String>> getAuthHeaders() async {
    final token = await getToken();
    return {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'};
  }
  static Future<void> logout() async => await _deleteAll();
}
