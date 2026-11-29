import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// CI lint: no app-local English string carries an em dash (U+2014).
///
/// Hillel's house style keeps the em dash out of user-facing copy (the same
/// rule the release notes follow, CLAUDE.md § Release Notes): a sentence
/// break is a period, a label is a colon, an aside is a comma or brackets.
/// The English in `assets/i18n/_app_pending.json` is what every translation
/// is made from, so it is the one file checked; a translation keeps whatever
/// punctuation its language needs (Russian writes "X — Y" for "X is Y").
///
/// Transifex's own strings (`en.json`) are not ours to restyle and are not
/// checked. An empty value rendered as `—` in a labelled slot is code, not a
/// string here, and is unaffected (`docs/row-actions-and-values.md`).
void main() {
  test('app-local English strings use no em dash', () {
    final file = File('assets/i18n/_app_pending.json');
    final strings = (jsonDecode(file.readAsStringSync()) as Map)
        .cast<String, Object?>();
    expect(strings, isNotEmpty);
    final offenders = [
      for (final MapEntry(:key, :value) in strings.entries)
        if (value is String && value.contains('—')) key,
    ];
    expect(
      offenders,
      isEmpty,
      reason:
          'these _app_pending.json strings contain an em dash: rewrite each '
          'with a period, colon, comma or brackets, and carry the same '
          'punctuation into its translations',
    );
  });
}
