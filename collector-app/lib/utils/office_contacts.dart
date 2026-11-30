/// The office details printed on everything a customer is sent, kept in one place so the receipt,
/// the unpaid notice and the invoice never disagree.
class OfficeContacts {
  const OfficeContacts._();

  /// The heading customers receive invoices under, as the office asked for it.
  static const invoiceHeading = 'فاتورة اشتراك الكهرباء';

  /// The maintenance and collection numbers for [zone], in that order.
  static List<String> phonesFor(String zone) {
    if (zone == 'طرابلس') return const ['81/484652', '71/328022 / 03/719130'];
    return const ['76/864270', '70/688789'];
  }
}
