/// Finds an invoice in a list by typing part of what is on it.
///
/// Names are written by hand in the database, so the same client can be "أحمد" on one bill and
/// "احمد" on another, and a phone number can be typed with or without spaces. Matching on a
/// normalized form means the search finds the client either way, instead of quietly returning
/// nothing.
class InvoiceSearch {
  /// Folds the spelling differences Arabic typing runs into: hamza forms, alef maqsura, ta
  /// marbuta, tatweel and the diacritics. Case is folded too.
  static String normalize(String? value) {
    if (value == null) return '';
    final buffer = StringBuffer();
    for (final rune in value.toLowerCase().runes) {
      switch (rune) {
        // أ إ آ ٱ -> ا
        case 0x0623:
        case 0x0625:
        case 0x0622:
        case 0x0671:
          buffer.writeCharCode(0x0627);
        // ى -> ي
        case 0x0649:
          buffer.writeCharCode(0x064A);
        // ة -> ه
        case 0x0629:
          buffer.writeCharCode(0x0647);
        // ؤ -> و
        case 0x0624:
          buffer.writeCharCode(0x0648);
        // ئ -> ي
        case 0x0626:
          buffer.writeCharCode(0x064A);
        // tatweel
        case 0x0640:
          break;
        default:
          // The harakat, sukun and shadda, which nobody types when searching.
          if (rune >= 0x064B && rune <= 0x065F) break;
          if (rune == 0x0670) break;
          buffer.writeCharCode(rune);
      }
    }
    return buffer.toString();
  }

  /// What a search looks through on an invoice row. Anything printed on the card belongs here, so
  /// the number on a bill is enough to find it.
  static List<String> searchableFields(dynamic invoice) {
    if (invoice is! Map) return const [];
    return <String>[
      _str(invoice['subscriber_name']),
      _str(invoice['meter_number']),
      _str(invoice['invoice_number']),
      _str(invoice['collector_name']),
      _str(invoice['subscriber_phone']),
      _str(invoice['neighborhood']),
      _str(invoice['zone']),
      _str(invoice['ampere']),
      invoice['id']?.toString() ?? '',
      _str(invoice['total']),
    ];
  }

  /// True when [invoice] answers to every word in [query].
  static bool matches(dynamic invoice, String query) {
    final needle = normalize(query);
    if (needle.isEmpty) return true;
    final haystack = searchableFields(invoice).map(normalize).join(' ');
    // Every word the admin typed has to be somewhere, so "احمد 12" finds Ahmed on meter 12.
    return needle.split(' ').where((w) => w.isNotEmpty).every(haystack.contains);
  }

  /// The invoices that answer to [query], in their original order.
  static List<dynamic> filter(List<dynamic> invoices, String query) {
    if (query.trim().isEmpty) return invoices;
    return invoices.where((inv) => matches(inv, query)).toList();
  }

  /// True when a search would leave nothing, so the page can say so rather than showing a blank.
  static bool isEmptyResult(List<dynamic> all, String query) =>
      query.trim().isNotEmpty && filter(all, query).isEmpty;

  static String _str(dynamic v) => v?.toString() ?? '';
}
