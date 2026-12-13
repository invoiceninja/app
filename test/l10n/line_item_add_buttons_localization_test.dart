import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/l10n/localization.dart';
import 'package:admin/l10n/supported_locales.dart';

import '../_localization_helper.dart';

/// The buttons that add a row to an invoice, quote, credit, recurring invoice
/// or purchase order render in every shipped language.
///
/// Beta feedback (5.1.44, web): "Add Items" — the wide layout's
/// `BillingDocAddItemsButton`, the narrow FAB and the card list's button — read
/// English in every locale but German. The key was added to `en.json` by hand
/// rather than through Transifex, so no translator ever saw it and only the
/// German overlay carried it. A key Transifex doesn't have reaches a language
/// only through `_app_pending_<locale>.json`.
void main() {
  const keys = <String>[
    'add_items', // BillingDocAddItemsButton, the FAB, the picker's title
    'add_line', // the narrow card list's blank-row button
    'add_item', // MultiEntityPicker's default hint
    'add', // the Add Items picker's primary
  ];

  final en = enStrings();
  final nonEnglish = kSupportedLocales
      .where((l) => l.languageCode != 'en')
      .map(localeKey);

  Map<String, String> readStrings(String path) {
    final file = File(path);
    if (!file.existsSync()) return const {};
    return (jsonDecode(file.readAsStringSync()) as Map).map(
      (k, v) => MapEntry('$k', '$v'),
    );
  }

  for (final locale in nonEnglish) {
    test('$locale translates the add-row buttons', () {
      final l10n = Localization.forTesting(
        strings: readStrings('assets/i18n/$locale.json'),
        localePending: readStrings('assets/i18n/_app_pending_$locale.json'),
        fallback: en,
        pending: pendingStrings(),
      );
      final english = [
        for (final k in keys)
          if (l10n.lookup(k) == en[k]) k,
      ];
      expect(english, isEmpty, reason: '$locale renders these in English');
    });
  }
}
