import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Raised when a statement could not be handed to WhatsApp, carrying a message fit to show the
/// collector rather than a stack trace.
class WhatsAppShareException implements Exception {
  final String message;
  WhatsAppShareException(this.message);
  @override
  String toString() => message;
}

/// Sends a generated statement to one customer through WhatsApp, with the caption and the file in
/// the same message.
///
/// The native side is in MainActivity.kt. It is done natively because the share sheet cannot carry
/// the caption: Printing.sharePdf gives the file to whichever app the collector picks and the text
/// goes nowhere, so the customer receives a PDF with no heading and no idea what it is or which
/// month it covers.
class WhatsAppShare {
  const WhatsAppShare._();

  static const MethodChannel _channel = MethodChannel('collector_app/whatsapp');

  /// Whether WhatsApp is installed, so the button can be disabled with a reason rather than opening
  /// an intent that lands on an error screen.
  static Future<bool> isAvailable() async {
    try {
      final installed = await _channel.invokeMethod<bool>('isWhatsAppInstalled');
      return installed ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      // Nothing to send to: running somewhere without the native side, such as a test.
      return false;
    }
  }

  /// Writes [bytes] to a private cache file and hands it to WhatsApp addressed to [phone].
  ///
  /// The file goes in a `statements` folder under the cache, which is the only path the
  /// FileProvider in the manifest is allowed to share, and it is deleted again by the system when
  /// the app is closed. A statement left in a world-readable place would be readable by every app
  /// on the phone until a reboot.
  static Future<void> send({
    required Uint8List bytes,
    required String fileName,
    required String message,
    required String phone,
    String mimeType = 'application/pdf',
  }) async {
    final to = normalisePhone(phone);
    if (to == null) {
      throw WhatsAppShareException('رقم الهاتف غير صالح للإرسال. الرجاء تصحيح الرقم من شاشة المشترك.');
    }
    if (bytes.isEmpty) {
      throw WhatsAppShareException('تعذر إنشاء ملف الفاتورة. حاول مرة أخرى.');
    }

    final dir = Directory('${(await getTemporaryDirectory()).path}/statements');
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    // Reusing the subscriber's file name means the statement for one customer is overwritten by the
    // next, rather than the cache filling with a copy for every customer every month.
    final file = File('${dir.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);

    try {
      await _channel.invokeMethod<bool>('sharePdf', {
        'path': file.path,
        'text': message,
        'phone': to,
        'mimeType': mimeType,
      });
    } on PlatformException catch (e) {
      // WhatsApp is a separate app and can be absent, disabled or stopped by the user. Each of these
      // is a normal situation on a collector's phone, not a crash, and each needs its own words.
      switch (e.code) {
        case 'whatsapp_missing':
          throw WhatsAppShareException('تطبيق واتساب غير مثبت على هذا الجهاز.');
        case 'no_file':
          throw WhatsAppShareException('تعذر العثور على ملف الفاتورة. حاول مرة أخرى.');
        default:
          throw WhatsAppShareException('تعذر الإرسال عبر واتساب: ${e.message ?? 'خطأ غير معروف'}');
      }
    } on MissingPluginException {
      throw WhatsAppShareException('الإرسال عبر واتساب غير مدعوم على هذا الجهاز.');
    }
  }

  /// Turns a number as the office recorded it into the digits `wa.me` expects.
  ///
  /// The office saves numbers in every shape a person might type: '03 123 456', '03123456',
  /// '+961 3 123 456'. Sent as typed, the local form reaches nobody and the spaced form is refused
  /// by WhatsApp, so the number is reduced to digits and given the country code. A number that
  /// already carries a country code is left alone, which is what makes the customer who was entered
  /// internationally work.
  ///
  /// Returns null when there is no plausible number, so the caller can refuse before opening
  /// anything.
  static String? normalisePhone(String phone) {
    var digits = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (digits.startsWith('+')) digits = digits.substring(1);
    digits = digits.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return null;

    // 00 is the international prefix written out, so it stands for the plus.
    if (digits.startsWith('00')) {
      digits = digits.substring(2);
      return digits.length >= 8 ? digits : null;
    }

    // Already international. A national number here is 7 or 8 digits, so 3 for the country code
    // gives 10 or 11. Anything shorter is a fragment, not a number, and is refused rather than sent.
    if (digits.startsWith('961')) {
      return digits.length >= 10 ? digits : null;
    }

    // A local mobile or landline, typed with the trunk zero.
    if (digits.startsWith('0')) {
      final national = digits.substring(1);
      if (national.length < 6) return null;
      return '961$national';
    }

    // Typed without the trunk zero.
    if (digits.length >= 7) return '961$digits';

    return null;
  }
}
