import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/sync/mutation.dart';

/// A held merged save loses what was predicted for its link, and keeps what
/// the user typed (docs/expense-review-inbox.md § Confirm, use bank amount).
void main() {
  test('a predicted field still holding the prediction goes; one the user '
      'changed stays', () {
    final raw = jsonEncode({
      'amount': '50.4',
      'payment_date': '2026-12-25',
      'transaction_reference': 'NOPA SAN FRANCISCO',
      kMergedSavePayloadKey: true,
      kLinkPredictionPayloadKey: {
        'payment_date': '2026-12-11',
        'transaction_reference': 'NOPA SAN FRANCISCO',
      },
    });
    final out = jsonDecode(withoutLinkPrediction(raw)) as Map;
    expect(out['payment_date'], '2026-12-25', reason: 'typed by the user');
    expect(out.containsKey('transaction_reference'), isFalse);
    expect(out.containsKey(kLinkPredictionPayloadKey), isFalse);
    expect(out['amount'], '50.4');
    expect(out[kMergedSavePayloadKey], isTrue);
  });
}
