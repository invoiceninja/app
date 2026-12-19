import 'dart:ui' show Locale;

import 'package:collection/collection.dart';

import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/language.dart';
import 'package:admin/l10n/supported_locales.dart';

/// The setup wizard's starting currency and invoice language, from the
/// device locale (docs/first-run-welcome.md). Pure, so the guesses are
/// testable without a widget. The historical Invoice Ninja defaults — US
/// Dollar and English, both id `'1'` — are the fallback.

/// Hard-coded country → currency for the common cases. Keeps the default
/// smart without dragging in a full ISO-3166 → ISO-4217 table.
const Map<String, String> kCountryCurrency = {
  'US': 'USD',
  'GB': 'GBP',
  'CA': 'CAD',
  'AU': 'AUD',
  'NZ': 'NZD',
  'JP': 'JPY',
  'CH': 'CHF',
  'SE': 'SEK',
  'NO': 'NOK',
  'DK': 'DKK',
  'PL': 'PLN',
  'IN': 'INR',
  'BR': 'BRL',
  'MX': 'MXN',
  'AR': 'ARS',
  'ZA': 'ZAR',
  'SG': 'SGD',
  'HK': 'HKD',
  'IL': 'ILS',
  'KR': 'KRW',
  // Eurozone (20 members as of 2026, by accession year).
  'DE': 'EUR', 'FR': 'EUR', 'ES': 'EUR', 'IT': 'EUR', 'NL': 'EUR',
  'BE': 'EUR', 'AT': 'EUR', 'IE': 'EUR', 'PT': 'EUR', 'GR': 'EUR',
  'FI': 'EUR', 'LU': 'EUR', 'CY': 'EUR', 'MT': 'EUR', 'SI': 'EUR',
  'SK': 'EUR', 'EE': 'EUR', 'LV': 'EUR', 'LT': 'EUR', 'HR': 'EUR',
};

const String kFallbackCurrencyId = '1';
const String kFallbackLanguageId = '1';

String defaultCurrencyId(Iterable<Currency> currencies, Locale? locale) {
  final country = locale?.countryCode;
  if (country == null || country.isEmpty) return kFallbackCurrencyId;
  final code = kCountryCurrency[country.toUpperCase()];
  if (code == null) return kFallbackCurrencyId;
  return currencies.firstWhereOrNull((c) => c.code.toUpperCase() == code)?.id ??
      kFallbackCurrencyId;
}

/// An exact `lang_country` match (`fr_ca`) first, then the first language
/// whose locale starts with the device's language code.
String defaultLanguageId(Iterable<Language> languages, Locale? locale) {
  final lang = locale?.languageCode.toLowerCase();
  if (lang == null || lang.isEmpty) return kFallbackLanguageId;
  final country = locale?.countryCode;
  final tag = country != null && country.isNotEmpty
      ? '${lang}_${country.toLowerCase()}'
      : lang;
  final exact = languages.firstWhereOrNull(
    (l) => l.locale.toLowerCase() == tag,
  );
  if (exact != null) return exact.id;
  return languages
          .firstWhereOrNull((l) => l.locale.toLowerCase().startsWith(lang))
          ?.id ??
      kFallbackLanguageId;
}

/// The invoice language a **new** company's `/setup` preselects in place of
/// the company's own, or null to keep the company's.
///
/// The server seeds most countries no language (`CountryDefaults`: only Spain
/// gets one), so a new company is English even on a Dutch phone — while the
/// login screen, following the device, was Dutch. When the device's language
/// ([deviceLocale], the platform's first) is one the app ships
/// ([kSupportedLocales], never an opt-in-only one) and the server has it,
/// and it is a different *language* from the company's (English (UK) is not
/// different from English), its id is returned. Only the wizard calls this:
/// it runs for an unnamed company alone, and shows the choice open.
String? deviceLanguageIdForNewCompany({
  required Iterable<Language> languages,
  required String companyLanguageId,
  required Locale? deviceLocale,
}) {
  // A company with no language is the wizard's own fallback's to fill.
  if (companyLanguageId.isEmpty) return null;
  final lang = deviceLocale?.languageCode.toLowerCase();
  if (lang == null || lang.isEmpty) return null;
  if (kOptInOnlyLanguages.contains(lang)) return null;
  if (!kSupportedLocales.any((l) => l.languageCode.toLowerCase() == lang)) {
    return null;
  }
  String code(String locale) =>
      locale.toLowerCase().split(RegExp('[_-]')).first;
  final current = languages.firstWhereOrNull((l) => l.id == companyLanguageId);
  if (current != null && code(current.locale) == lang) return null;
  if (!languages.any((l) => code(l.locale) == lang)) return null;
  final id = defaultLanguageId(languages, deviceLocale);
  return id == companyLanguageId ? null : id;
}

/// A company name the server seeds, or the resolver falls back to — what
/// "not named yet" looks like to the router's `/setup` gate
/// (`isCompanySetupRequired`). The wizard refuses it as a name, or the gate
/// would stay shut after the save and the wizard would never leave.
bool isPlaceholderCompanyName(String name) {
  final n = name.trim().toLowerCase();
  return n.isEmpty || n == 'untitled company' || n == 'untitled';
}
