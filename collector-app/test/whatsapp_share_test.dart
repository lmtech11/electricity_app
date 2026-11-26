// A statement is only worth sending if it arrives readable, addressed to the right person, and with
// the caption that says what it is.
//
// The number handling is pinned hard because it is where this silently fails: a number typed into
// the office as '03 123 456' or '03123456' reaches nobody if it is sent as typed, and the collector
// has no way of seeing that happen - WhatsApp simply opens with nothing in the recipient box.
import 'package:flutter_test/flutter_test.dart';
import 'package:collector_app/services/whatsapp_share.dart';

void main() {
  group('turning the number the office recorded into one WhatsApp will accept', () {
    test('a local number typed with spaces and a trunk zero', () {
      // This is how the office actually saves them.
      expect(WhatsAppShare.normalisePhone('03 123 456'), '9613123456');
    });

    test('a local number typed with no spacing', () {
      expect(WhatsAppShare.normalisePhone('03123456'), '9613123456');
    });

    test('a local number typed with dashes', () {
      expect(WhatsAppShare.normalisePhone('03-123-456'), '9613123456');
    });

    test('a number already carrying the country code is left alone', () {
      // Not turned into 9619613123456, which reaches nobody.
      expect(WhatsAppShare.normalisePhone('+961 3 123 456'), '9613123456');
      expect(WhatsAppShare.normalisePhone('9613123456'), '9613123456');
    });

    test('the written-out international prefix stands in for the plus', () {
      expect(WhatsAppShare.normalisePhone('009613123456'), '9613123456');
    });

    test('a local number typed without the trunk zero still gets the country code', () {
      expect(WhatsAppShare.normalisePhone('7123456'), '9617123456');
    });

    test('a Lebanese mobile number', () {
      expect(WhatsAppShare.normalisePhone('70 688 789'), '96170688789');
      expect(WhatsAppShare.normalisePhone('81/484652'), '96181484652');
    });

    test('nothing is invented from an empty number', () {
      // Returning an empty string here would open WhatsApp with an empty recipient and look like the
      // app had sent to nobody.
      expect(WhatsAppShare.normalisePhone(''), isNull);
      expect(WhatsAppShare.normalisePhone('   '), isNull);
      expect(WhatsAppShare.normalisePhone('- - /'), isNull);
    });

    test('a fragment too short to be a number is refused', () {
      // Better to refuse than to send a statement to a wrong, valid-looking number.
      expect(WhatsAppShare.normalisePhone('123'), isNull);
      expect(WhatsAppShare.normalisePhone('0 12'), isNull);
    });

    test('letters and punctuation mixed in are ignored', () {
      expect(WhatsAppShare.normalisePhone('(+961) 3-123-456 ext'), '9613123456');
    });

    test('the same number in different shapes gives the same result', () {
      // The collector should not have to care which way the office typed it.
      final forms = ['03 123 456', '03123456', '+961 3 123 456', '009613123456', '(03) 123-456'];
      final results = forms.map(WhatsAppShare.normalisePhone).toSet();
      expect(results.length, 1, reason: 'these are one number written five ways: $results');
    });
  });
}
