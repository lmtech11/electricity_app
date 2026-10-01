import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Deleting an invoice and raising it again is destructive: the old one is thrown away and a new
/// bill is priced from the same reading at today's rates. There is no way back, so this pins the
/// parts that make it survivable — the button is behind a menu, it asks first and says what will
/// happen, and it does not appear at all once money has been taken, because the server refuses that
/// case and a button that always fails is worse than no button.
void main() {
  final invoices = File('lib/screens/invoices_screen.dart').readAsStringSync();
  final zoneInvoices = File('lib/screens/zone_invoices.dart').readAsStringSync();
  final api = File('lib/services/api_service.dart').readAsStringSync();

  group('regenerate an invoice', () {
    test('the API call points at the endpoint the server serves', () {
      expect(api, contains('/regenerate'));
      expect(api, contains('regenerateInvoice'));
      expect(api, contains('deleteInvoice'));
    });

    for (final (name, source) in [('invoices list', invoices), ('zone invoices list', zoneInvoices)]) {
      group(name, () {
        test('the action is offered', () {
          expect(source, contains('_invoiceMenu'));
          expect(source, contains('حذف الفاتورة وإعادة توليدها'));
        });

        test('it asks before deleting anything', () {
          expect(source, contains('showDialog<bool>'),
              reason: 'the delete happens without asking');
          expect(source, contains('لا يمكن التراجع عن هذه العملية'),
              reason: 'the dialog does not warn that it cannot be undone');
          expect(source, contains('إلغاء'),
              reason: 'there is no way to back out');
          expect(source, contains('if (confirmed != true) return'),
              reason: 'the code continues even when the admin says no');
        });

        test('the regenerate action is offered only on an unpaid invoice', () {
          expect(source, contains('if (!isPaid)'),
              reason: 'the action is not tied to whether the invoice is already paid');
          expect(source, contains('value: \'regenerate\''),
              reason: 'the reissue entry is missing from the menu');
        });

        test('it reloads so the new invoice is what is shown', () {
          final handler = source.substring(source.indexOf('regenerateInvoice'));
          expect(handler, contains('_load()'),
              reason: 'the list still shows the invoice that was just deleted');
        });

        test('a closed invoice can be returned to unpaid instead', () {
          expect(source, contains('إرجاع الفاتورة غير مدفوعة'));
          expect(source, contains('_showUncloseDialog'));
          expect(source, contains('ApiService.uncloseInvoice'),
              reason: 'the reason collected is never sent');
        });

        test('a wrong invoice can be deleted outright', () {
          expect(source, contains('deleteInvoice'),
              reason: 'the delete call is missing');
          expect(source, contains('_showDeleteDialog'),
              reason: 'the delete confirmation dialog is not implemented');
          expect(source, contains('حذف الفاتورة'),
              reason: 'no Arabic label for the delete action');
          expect(source, contains('نهائياً'),
              reason: 'the dialog does not warn that deletion is final');
        });

        test('returning a closed invoice asks why, and will not go through without it', () {
          expect(source, contains('سبب الإرجاع مطلوب'),
              reason: 'a receipt can be withdrawn with no explanation given');
          expect(source, contains("if (confirmed != true || reason.isEmpty) return"),
              reason: 'the code continues even when the admin backs out or leaves the reason blank');
        });
      });
    }
  });
}