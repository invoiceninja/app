import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_record_in_view.dart';

void main() {
  test('a record page, and its tabs, name the record', () {
    expect(assistantRecordInView('/invoices/Wpmbk5ezJn'), (
      type: 'invoice',
      id: 'Wpmbk5ezJn',
    ));
    expect(assistantRecordInView('/clients/Xrtq1oa8Aq/invoices'), (
      type: 'client',
      id: 'Xrtq1oa8Aq',
    ));
    expect(assistantRecordInView('/recurring_invoices/Wpmbk5ezJn'), (
      type: 'recurring_invoice',
      id: 'Wpmbk5ezJn',
    ));
    expect(assistantRecordInView('/quotes/Wpmbk5ezJn/pdf'), (
      type: 'quote',
      id: 'Wpmbk5ezJn',
    ));
  });

  test('lists, new records, unsynced records and other entities are none', () {
    for (final path in [
      '/invoices',
      '/invoices/new',
      '/invoices/tmp_0c7d',
      '/quotes/new',
      '/recurring_invoices/new',
      '/credits/Wpmbk5ezJn',
      '/dashboard',
      '/settings/account_management',
    ]) {
      expect(assistantRecordInView(path), isNull, reason: path);
    }
  });
}
