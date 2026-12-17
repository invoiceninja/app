import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/l10n/localization.dart';
import 'package:admin/l10n/supported_locales.dart';

/// Settings → Phone Numbers' help names the contact row's SMS button, so it
/// must use the name the button shows (`send_sms`, in
/// `client_detail_contacts_card.dart` and `vendor_detail_contacts_card.dart`)
/// in every language — it said "Message" while the button read "Send SMS".
void main() {
  Map<String, String> read(String path) {
    final file = File(path);
    if (!file.existsSync()) return const {};
    return (jsonDecode(file.readAsStringSync()) as Map).map(
      (k, v) => MapEntry(k as String, v is String ? v : ''),
    );
  }

  final en = read('assets/i18n/en.json');
  final pending = read('assets/i18n/_app_pending.json');

  for (final locale in kSupportedLocales) {
    final key = localeKey(locale);
    test('$key: the phone numbers help names the Send SMS button as shown', () {
      final english = locale.languageCode == 'en';
      final loc = Localization.forTesting(
        strings: read('assets/i18n/$key.json'),
        localePending: english
            ? null
            : read('assets/i18n/_app_pending_$key.json'),
        fallback: en,
        pending: pending,
      );
      expect(
        loc.lookup('phone_numbers_help'),
        contains(loc.lookup('send_sms')),
      );
    });
  }
}
