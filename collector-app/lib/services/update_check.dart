import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../config/api_config.dart';
import '../utils/app_build.dart';

/// The newest collector app published on the server.
class PublishedVersion {
  final int build;
  final String version;
  final String url;
  const PublishedVersion(this.build, this.version, this.url);

  /// Reads `downloads/app-versions.json`. Returns null for anything unreadable, so a bad or missing
  /// file never blocks the app.
  static PublishedVersion? parse(String body, String baseUrl) {
    try {
      final c = (jsonDecode(body) as Map<String, dynamic>)['collector'] as Map<String, dynamic>?;
      if (c == null) return null;
      final build = (c['build'] as num?)?.toInt();
      if (build == null) return null;
      final raw = (c['url'] as String?) ?? '/downloads/collector-app.apk';
      final url = raw.startsWith('http') ? raw : '$baseUrl${raw.startsWith('/') ? '' : '/'}$raw';
      return PublishedVersion(build, (c['version'] as String?) ?? '', url);
    } catch (_) {
      return null;
    }
  }

  bool isNewerThan(int build) => this.build > build;
}

/// Tells the collector when a newer version of the app is published. An old copy kept sending
/// invoices with a heading and phone numbers that had already been corrected; this makes sure every
/// phone hears about each fix.
class UpdateCheck {
  const UpdateCheck._();

  static bool _shownThisRun = false;

  static Future<PublishedVersion?> latest() async {
    try {
      final res = await http
          .get(Uri.parse('${ApiConfig.baseUrl}/downloads/app-versions.json'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      return PublishedVersion.parse(utf8.decode(res.bodyBytes), ApiConfig.baseUrl);
    } catch (_) {
      return null; // offline or the server is busy: try again next start
    }
  }

  /// Checks once per app start and, when this copy is out of date, asks the collector to update.
  static Future<void> promptIfOutdated(BuildContext context) async {
    if (_shownThisRun) return;
    final v = await latest();
    if (v == null || !v.isNewerThan(kAppBuild) || !context.mounted) return;
    _shownThisRun = true;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('يتوفر تحديث للتطبيق'),
          content: Text(
            'يوجد إصدار أحدث (${v.version}) وأنت تستخدم $kAppVersion.\n'
            'يرجى تثبيت التحديث للحصول على آخر التصحيحات.\n\n'
            'ثبّت النسخة الجديدة فوق القديمة، ولا تحذف التطبيق، حتى لا تضيع العمليات غير المرسلة.',
            style: const TextStyle(height: 1.5),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('لاحقاً')),
            ElevatedButton.icon(
              icon: const Icon(Icons.download),
              label: const Text('تحميل التحديث'),
              onPressed: () async {
                Navigator.pop(ctx);
                await launchUrl(Uri.parse(v.url), mode: LaunchMode.externalApplication);
              },
            ),
          ],
        ),
      ),
    );
  }
}
