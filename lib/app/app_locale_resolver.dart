import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:admin/app/locale_controller.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/l10n/supported_locales.dart';

/// Resolves the locale the app UI actually renders in, and feeds
/// `MaterialApp.locale`.
///
/// Mirrors the React app's behaviour (`react/src/App.tsx`): the display
/// language is the signed-in user's `language_id` when set, else the active
/// company's `settings.language_id` (each mapped to a shipped locale via the
/// statics `languages` table), re-localizing **on save** — not on selection —
/// because it derives from the *persisted* rows.
///
/// Precedence:
///   1. The device-local override (`LocaleController`, set from Settings →
///      User Details → Preferences → App Language). This is a rebuild addition
///      React doesn't have; when it's unset the chain below is exactly React's.
///   2. The user's own `language_id` (User Details → Details → Language), read
///      from their row in `users` for the active company and watched, so a
///      save re-localizes. It used to be ignored here, and labelled "Document
///      language" though no document reads it.
///   3. The active company's `settings.language_id` → matched shipped locale.
///   4. English, when that language isn't one we ship UI strings for
///      (React falls back the same way via i18next).
///   5. `null` (follow the OS/device locale) only before any company is active
///      — i.e. on the login screen.
///
/// [inherited] is what 2–4 resolve to, with or without an override: the
/// App Language picker names it on its "Default" option.
class AppLocaleResolver extends ValueNotifier<Locale?> {
  AppLocaleResolver({
    required LocaleController override,
    required AuthRepository auth,
    required StaticsRepository statics,
    required AppDatabase db,
  }) : _override = override,
       _auth = auth,
       _statics = statics,
       _db = db,
       super(override.value) {
    _override.addListener(_recompute);
    _auth.session.addListener(_onSession);
    _onSession();
  }

  final LocaleController _override;
  final AuthRepository _auth;
  final StaticsRepository _statics;
  final AppDatabase _db;

  /// The language without the device override: the user's, else the
  /// company's (English when it isn't shipped). Null before a company is
  /// active.
  ValueListenable<Locale?> get inherited => _inherited;
  final ValueNotifier<Locale?> _inherited = ValueNotifier<Locale?>(null);

  /// `(companyId, userId)` whose `users` row [_userSub] watches.
  (String, String)? _watchedUser;
  StreamSubscription<UserRow?>? _userSub;
  String _userLanguageId = '';

  void _onSession() {
    _watchUser();
    _recompute();
  }

  /// Follows the signed-in user's row, so their Language saved in User
  /// Details (or changed in Web and fetched) re-localizes the app.
  void _watchUser() {
    final session = _auth.session.value;
    final key = (session?.currentCompanyId ?? '', session?.userId ?? '');
    if (key == _watchedUser) return;
    _watchedUser = key;
    unawaited(_userSub?.cancel());
    _userSub = null;
    _userLanguageId = '';
    if (key.$1.isEmpty || key.$2.isEmpty) return;
    _userSub = _db.userDao
        .watchByCompanyAndId(companyId: key.$1, id: key.$2)
        .listen((row) {
          final languageId = row?.languageId ?? '';
          if (languageId == _userLanguageId) return;
          _userLanguageId = languageId;
          _recompute();
        }, onError: (Object _) {});
  }

  /// Recompute after the active company's settings are persisted (a settings
  /// save). Wired into `CompanyRepository.onSettingsWritten` so changing
  /// Localization → Language re-localizes the running app on save.
  void onSettingsWritten() => _recompute();

  /// Bumped by each [_recompute]; only the latest one applies what it read,
  /// so a slower, older read (from before the user's row arrived) never
  /// lands over a newer one.
  int _generation = 0;

  Future<void> _recompute() async {
    final generation = ++_generation;
    // Device override always wins — the picker only offers shipped locales, so
    // it's safe to pass straight through. Set before the await, so a pick
    // re-localizes at once.
    final override = _override.value;
    if (override != null) value = override;
    final companyId = _auth.session.value?.currentCompanyId;
    if (companyId == null || companyId.isEmpty) {
      // No active company (login screen) — follow the OS/device locale.
      _inherited.value = null;
      if (override == null) value = null;
      return;
    }
    final resolved = await _companyLocale(companyId);
    if (generation != _generation) return;
    _inherited.value = resolved;
    // An override set (or cleared) meanwhile decides on its own.
    if (_override.value == null) value = resolved;
  }

  Future<Locale?> _companyLocale(String companyId) async {
    await _statics.ensureLoaded();
    // The user's own language first, as React does.
    final userCode = _userLanguageId.isEmpty
        ? ''
        : (_statics.languages[_userLanguageId]?.locale ?? '');
    if (userCode.isNotEmpty) return bestSupportedLocale(userCode);
    final row = await _db.companiesDao.byId(companyId);
    final settingsJson = row?.settings ?? '';
    final languageId = _languageIdFrom(settingsJson);
    final code = languageId.isEmpty
        ? ''
        : (_statics.languages[languageId]?.locale ?? '');
    // A company is active, so always render in *some* concrete language
    // (English when the company language isn't shipped), never the OS locale.
    return bestSupportedLocale(code);
  }

  String _languageIdFrom(String settingsJson) {
    if (settingsJson.isEmpty) return '';
    try {
      final map = jsonDecode(settingsJson) as Map<String, dynamic>;
      return map['language_id']?.toString() ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Map a statics locale code (`en`, `de`, `pt_BR`, `fr_CA`, …) to the closest
  /// locale we actually ship strings for, falling back to English.
  ///
  /// Crucially this resolves country variants to the shipped asset: `fr_BE`
  /// would pass the delegate's `isSupported` (it matches `fr`) but then
  /// `load('fr_BE')` finds no asset and falls back to *English* — so we map it
  /// to `fr` here instead. Every locale the server's languages table offers
  /// ships as itself today, so this guards a locale the server adds later.
  @visibleForTesting
  static Locale bestSupportedLocale(String code) {
    if (code.isEmpty) return const Locale('en');
    final parts = code.split('_');
    final lang = parts[0];
    final country = parts.length > 1 ? parts[1] : null;
    // Shipped, but only as an explicit App Language choice.
    if (kOptInOnlyLanguages.contains(lang)) return const Locale('en');

    // Exact language+country match (e.g. pt_BR, en_GB).
    for (final l in kSupportedLocales) {
      if (l.languageCode == lang && l.countryCode == country) return l;
    }
    // Same language: prefer the country-less shipped entry (fr_BE → fr),
    // otherwise any same-language entry (nb_SJ → nb_NO).
    Locale? countryless;
    Locale? sameLang;
    for (final l in kSupportedLocales) {
      if (l.languageCode == lang) {
        sameLang ??= l;
        if (l.countryCode == null || l.countryCode!.isEmpty) countryless = l;
      }
    }
    return countryless ?? sameLang ?? const Locale('en');
  }

  @override
  void dispose() {
    // A read still in flight then applies nothing.
    _generation++;
    _override.removeListener(_recompute);
    _auth.session.removeListener(_onSession);
    unawaited(_userSub?.cancel());
    _inherited.dispose();
    super.dispose();
  }
}
