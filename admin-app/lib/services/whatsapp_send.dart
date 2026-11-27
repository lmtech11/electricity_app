import 'package:url_launcher/url_launcher.dart';

/// Opens WhatsApp on a customer's number with the invoice summary already typed in.
///
/// This deliberately does not send anything on its own: it hands the composed message to the
/// WhatsApp app, and the admin taps send. Automating the send from one device is what gets a number
/// restricted, so a one-click flow that stops at the compose screen keeps the account safe while
/// still saving the typing.
class WhatsAppSend {
  const WhatsAppSend._();

  static const String _invalidPhone =
      'رقم الهاتف غير صالح للإرسال. الرجاء تصحيح الرقم من شاشة المشترك.';

  /// Opens WhatsApp addressed to [phone] with [message] pre-filled.
  static Future<void> send({required String phone, required String message}) async {
    final to = normalisePhone(phone);
    if (to == null) throw Exception(_invalidPhone);

    final uri = Uri.parse('https://wa.me/$to?text=${Uri.encodeComponent(message)}');
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened) throw Exception('تعذر فتح واتساب على هذا الجهاز. تأكد من تثبيت التطبيق.');
  }

  /// Turns a number as the office recorded it into the digits `wa.me` expects.
  ///
  /// The office saves numbers in every shape a person might type: '03 123 456', '03123456',
  /// '+961 3 123 456'. Sent as typed, the local form reaches nobody and the spaced form is refused
  /// by WhatsApp, so the number is reduced to digits and given the country code. A number that
  /// already carries a country code is left alone.
  ///
  /// Returns null when there is no plausible number, so the caller can refuse before opening
  /// anything.
  static String? normalisePhone(String phone) {
    var digits = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (digits.startsWith('+')) digits = digits.substring(1);
    digits = digits.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return null;

    if (digits.startsWith('00')) {
      digits = digits.substring(2);
      return digits.length >= 8 ? digits : null;
    }

    if (digits.startsWith('961')) {
      return digits.length >= 10 ? digits : null;
    }

    if (digits.startsWith('0')) {
      final national = digits.substring(1);
      if (national.length < 6) return null;
      return '961$national';
    }

    if (digits.length >= 7) return '961$digits';

    return null;
  }
}
