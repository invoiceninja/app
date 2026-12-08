import 'package:flutter/foundation.dart';

import 'package:admin/data/repositories/auth/auth_helpers.dart';

/// Who the first-run experience is for (docs/first-run-welcome.md).
///
/// All three get the Welcome; [newAccount] first gets the setup wizard, and
/// the dashboard checklist under it.
enum WelcomeKind {
  /// Just signed up: after the wizard, the Welcome opens on Get started.
  newAccount('new_account'),

  /// An account that existed before this app, with no sign of the previous
  /// app: the Welcome opens on Get started.
  existingAccount('existing_account'),

  /// An account whose settings carry a key only the previous Flutter app
  /// writes: the Welcome opens on What's changed.
  fromOldApp('from_old_app');

  const WelcomeKind(this.wireName);

  final String wireName;

  static WelcomeKind? fromWire(Object? raw) {
    for (final k in values) {
      if (k.wireName == raw) return k;
    }
    return null;
  }
}

/// This app's dashboard namespace in `company_user.settings` — its cards,
/// chart choices and panel arrangement sync under it
/// (`docs/user-settings-storage.md`). Its presence means the user has run this
/// app somewhere.
const String kOwnSettingsKey = 'flutter_dashboard';

/// Written to `company_user.settings` by the Welcome when it is closed, so a
/// second device or a browser with cleared storage does not greet the user
/// again.
const String kWelcomeSettingsKey = 'flutter_welcome';

/// `company_user.settings` keys written **only** by the previous Flutter app
/// (admin-portal's `UserSettingsEntity`). React's user-create screen also
/// writes `report_settings`, `number_years_active` and
/// `include_deleted_clients` for every user it creates, so those are no
/// evidence and are deliberately absent. Present only when the user changed
/// the dashboard layout there; most previous-app users leave no trace, which
/// is why the guess only picks the Welcome's first list.
const Set<String> kOldAppSettingsKeys = {
  'dashboard_fields_per_row_mobile',
  'dashboard_fields_per_row_desktop',
};

/// The identity a Welcome record is filed under: the server and the user id,
/// since a hashed id is only unique within one server.
String welcomeUserKey(String baseUrl, String userId) =>
    '${canonicalBaseUrl(baseUrl)}#$userId';

/// What an interactive sign-in told us, read from the response while it is in
/// hand. Nothing here is persisted; only the decision is.
@immutable
class SignInFacts {
  const SignInFacts({
    required this.userKey,
    required this.isSignup,
    this.companyUserSettings = const [],
    this.reactSettings = const [],
    this.flutterSettings = const [],
    this.companyCount = 0,
  });

  final String userKey;

  /// The sign-in created the account (`/signup`, or an OAuth `create`).
  final bool isSignup;

  /// Every company's `company_user.settings`.
  final List<Map<String, dynamic>> companyUserSettings;

  /// Every company's `company_user.react_settings`; null where the response
  /// did not carry it. Read only for the two keys above, which builds before
  /// the move to `company_user.settings` wrote there.
  final List<Map<String, dynamic>?> reactSettings;

  /// Every company's `company_user.flutter_settings`, whose keys have no
  /// `flutter_` in front; null where the server has none.
  final List<Map<String, dynamic>?> flutterSettings;

  final int companyCount;

  bool get hasOldAppFingerprint =>
      companyUserSettings.any((s) => s.keys.any(kOldAppSettingsKeys.contains));

  /// The server remembers this user seeing the Welcome, or running this app.
  bool get serverSaysWelcomed =>
      companyUserSettings.any(_holdsOwnKey) ||
      reactSettings.any((s) => s != null && _holdsOwnKey(s)) ||
      flutterSettings.any(
        (s) =>
            s != null &&
            _holdsOwnKey({for (final k in s.keys) 'flutter_$k': true}),
      );

  static bool _holdsOwnKey(Map<String, dynamic> s) =>
      s.containsKey(kWelcomeSettingsKey) || s.containsKey(kOwnSettingsKey);
}

/// What a sign-in decides for a user the record does not know yet: null when
/// there is nothing to show (the server says they were welcomed already).
WelcomeKind? decideWelcome(SignInFacts facts) {
  if (facts.isSignup) return WelcomeKind.newAccount;
  if (facts.serverSaysWelcomed) return null;
  if (facts.hasOldAppFingerprint) return WelcomeKind.fromOldApp;
  return WelcomeKind.existingAccount;
}
