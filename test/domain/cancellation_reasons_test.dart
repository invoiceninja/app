import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/cancellation_reasons.dart';

/// The Cancel Account reasons and the message the hosted server emails to
/// Invoice Ninja's staff (docs/signup-attribution.md § Cancel Account).
void main() {
  Map<String, dynamic> bundle(String name) =>
      jsonDecode(File('assets/i18n/$name').readAsStringSync())
          as Map<String, dynamic>;
  final en = bundle('en.json');
  final pending = bundle('_app_pending.json');
  String english(String key) => (en[key] ?? pending[key]) as String;

  test('every label and prompt has an English string', () {
    for (final r in kCancellationReasons) {
      expect(english(r.labelKey), isNotEmpty, reason: r.labelKey);
      if (r.detailKey != null) {
        expect(english(r.detailKey!), isNotEmpty, reason: r.detailKey);
      }
    }
  });

  test('the English labels are the ones asked for, in order, Other last', () {
    expect(kCancellationReasons.map((r) => english(r.labelKey)), [
      'Business closing or stopped freelancing',
      'Moving to full double-entry accounting',
      'Too expensive',
      'Missing features',
      'Too hard to set up or use',
      'Switching to another invoicing tool',
      'Payment or gateway issues',
      'Only needed it temporarily',
      'Other',
    ]);
  });

  test('the slugs are unique: the server stores them as sent', () {
    final slugs = kCancellationReasons.map((r) => r.slug).toList();
    expect(slugs.toSet(), hasLength(slugs.length));
  });

  test('only Missing features, Switching and Other ask for a detail', () {
    expect(
      kCancellationReasons.where((r) => r.detailKey != null).map((r) => r.slug),
      ['missing_features', 'switching_tools', 'other'],
    );
  });

  group('cancellationMessage', () {
    final missing = kCancellationReasons.firstWhere(
      (r) => r.slug == 'missing_features',
    );

    test('no reason, no message', () {
      expect(
        cancellationMessage(reason: null, detail: 'x', englishLabel: english),
        '',
      );
    });

    test('the English label, then the trimmed detail', () {
      expect(
        cancellationMessage(
          reason: missing,
          detail: '  Hebrew invoices ',
          englishLabel: english,
        ),
        'Missing features: Hebrew invoices',
      );
      expect(
        cancellationMessage(
          reason: missing,
          detail: ' ',
          englishLabel: english,
        ),
        'Missing features',
      );
    });
  });
}
