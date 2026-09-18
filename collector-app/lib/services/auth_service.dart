import 'dart:convert';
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

  static Future<Map<String, dynamic>> login(String phone, String password) async {
    final response = await http.post(
      Uri.parse(ApiConfig.loginUrl),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'phone': phone, 'password': password}),
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      await _storage.write(key: _tokenKey, value: data['token']);
      await _storage.write(key: _userIdKey, value: data['user']['id'].toString());
      await _storage.write(key: _userNameKey, value: data['user']['name']);
      await _storage.write(key: _userRoleKey, value: data['user']['role']);
      await _storage.write(key: _userZoneKey, value: data['user']['zone'] ?? '');
      await _storage.write(key: _userNeighborhoodKey, value: data['user']['neighborhood'] ?? '');
      return data;
    }
    throw Exception(jsonDecode(response.body)['error'] ?? 'فشل تسجيل الدخول');
  }

  static Future<String?> getToken() => _storage.read(key: _tokenKey);
  static Future<String?> getUserId() => _storage.read(key: _userIdKey);
  static Future<String?> getUserName() => _storage.read(key: _userNameKey);
  static Future<String?> getUserRole() => _storage.read(key: _userRoleKey);
  static Future<String?> getUserZone() => _storage.read(key: _userZoneKey);
  static Future<String?> getUserNeighborhood() => _storage.read(key: _userNeighborhoodKey);

  static Future<bool> isLoggedIn() async => (await _storage.read(key: _tokenKey)) != null;

  static Future<Map<String, String>> getAuthHeaders() async {
    final token = await getToken();
    return {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'};
  }

  static Future<void> logout() async => await _storage.deleteAll();
}
