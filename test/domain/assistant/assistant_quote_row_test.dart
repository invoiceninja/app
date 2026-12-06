import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_quote_row.dart';

void main() {
  const today = Date(2026, 12, 6);
  AssistantQuoteRow row(
    String status, {
    String until = '',
    String invoiceId = '',
  }) => AssistantQuoteRow({
    'status': status,
    'valid_until': until,
    'invoice_id': invoiceId,
  });

  test('the pill reads as the app\'s own quote list does', () {
    String? pill(String status, {String until = '', String invoiceId = ''}) =>
        row(status, until: until, invoiceId: invoiceId).pillStatus(today);

    expect(pill('draft'), '1');
    expect(pill('sent', until: '2026-12-06'), '2');
    expect(pill('approved', until: '2026-01-01'), '3');
    expect(pill('converted'), '4');
    expect(pill('rejected', until: '2026-01-01'), '5');
    expect(pill('cancelled', until: '2026-01-01'), '6');
    // The server's word, this device's day, and a draft past it.
    expect(pill('expired'), '-1');
    expect(pill('sent', until: '2026-12-05'), '-1');
    expect(pill('draft', until: '2026-12-05'), '-1');
    // One with an invoice is converted, whatever it says.
    expect(pill('approved', invoiceId: 'inv1'), '4');
    // A status this app doesn't know has no pill.
    expect(pill(''), isNull);
  });

  test('open is sent, and not past its last day', () {
    expect(row('sent').isOpen(today), isTrue);
    expect(row('sent', until: '2026-12-06').isOpen(today), isTrue);
    expect(row('sent', until: '2026-12-05').isOpen(today), isFalse);
    expect(row('draft').isOpen(today), isFalse);
    expect(row('approved').isOpen(today), isFalse);
  });
}
