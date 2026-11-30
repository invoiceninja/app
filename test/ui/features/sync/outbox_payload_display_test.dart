import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/services/payments_api.dart';
import 'package:admin/ui/features/sync/views/outbox_screen.dart';

void main() {
  test('a payment\'s device-only projection record is not shown', () {
    final raw = jsonEncode({
      'amount': '100',
      '_send_email': true,
      kPaymentProjectionKey: {
        'invoices': {'i1': <String, dynamic>{}},
      },
    });

    final shown = outboxPayloadForDisplay(raw);

    expect(shown, isNot(contains(kPaymentProjectionKey)));
    expect(jsonDecode(shown), {'amount': '100', '_send_email': true});
  });

  test('a payload that is not JSON is shown as it is', () {
    expect(outboxPayloadForDisplay('not json'), 'not json');
  });
}
