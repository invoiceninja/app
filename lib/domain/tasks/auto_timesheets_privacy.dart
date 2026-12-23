import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:admin/domain/tasks/auto_timesheets.dart';

/// Automatic timesheets' consent and privacy controls, the part that is pure
/// (docs/automatic-timesheets.md § Recording starts only after consent):
/// the consent record, the apps that are never recorded, and how long the
/// record is kept.

/// The version of the consent screen's promises. A consent given to an older
/// version is no consent: when what is recorded grows, the user is asked
/// again before anything new is recorded.
const kAutoTimesheetsConsentVersion = 1;

/// What the user agreed to, and when (`DevicePrefKeys.autoTimesheetsConsent`).
/// Written only by the consent screen's Turn on.
class AutoTimesheetsConsent {
  const AutoTimesheetsConsent({required this.version, required this.at});

  final int version;
  final DateTime at;

  /// Whether this consent covers what this build records.
  bool get isCurrent => version >= kAutoTimesheetsConsentVersion;

  String encode() =>
      jsonEncode({'v': version, 'at': at.toUtc().millisecondsSinceEpoch});

  /// The consent in [raw], or null when there is none (blank, junk).
  static AutoTimesheetsConsent? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      final v = json['v'];
      final at = json['at'];
      if (v is! int || at is! int) return null;
      return AutoTimesheetsConsent(
        version: v,
        at: DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
      );
    } catch (_) {
      return null;
    }
  }

  /// Whether [raw] holds a consent that covers this build.
  static bool given(String? raw) => decode(raw)?.isCurrent ?? false;
}

/// An app the user never wants recorded.
class ExcludedApp {
  const ExcludedApp(this.id, this.name);

  /// The bundle id (or process name); covers every id under it, as a browser
  /// entry does.
  final String id;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is ExcludedApp && other.id.toLowerCase() == id.toLowerCase();

  @override
  int get hashCode => id.toLowerCase().hashCode;
}

/// Excluded before the user excludes anything: password managers, whose
/// window titles name the accounts in them. An entry covers every id under it,
/// so a maker of nothing else is listed by its own prefix.
const kDefaultExcludedApps = <ExcludedApp>[
  ExcludedApp('com.1password.1password', '1Password'),
  ExcludedApp('com.agilebits.onepassword7', '1Password 7'),
  ExcludedApp('com.apple.keychainaccess', 'Keychain Access'),
  ExcludedApp('com.apple.Passwords', 'Passwords'),
  ExcludedApp('com.bitwarden.desktop', 'Bitwarden'),
  ExcludedApp('com.dashlane', 'Dashlane'),
  ExcludedApp('in.sinew', 'Enpass'),
  ExcludedApp('org.keepassxc', 'KeePassXC'),
  ExcludedApp('com.keepersecurity', 'Keeper'),
  ExcludedApp('com.lastpass', 'LastPass'),
  ExcludedApp('com.nordsec.nordpass', 'NordPass'),
  ExcludedApp('me.proton.pass', 'Proton Pass'),
  ExcludedApp('com.sibersystems', 'RoboForm'),
  ExcludedApp('com.markmcguill.strongbox', 'Strongbox'),
];

/// The same on Windows, where a program is its file's name.
const kDefaultExcludedPrograms = <ExcludedApp>[
  ExcludedApp('1password.exe', '1Password'),
  ExcludedApp('bitwarden.exe', 'Bitwarden'),
  ExcludedApp('dashlane.exe', 'Dashlane'),
  ExcludedApp('enpass.exe', 'Enpass'),
  ExcludedApp('icloudpasswords.exe', 'iCloud Passwords'),
  ExcludedApp('keepass.exe', 'KeePass'),
  ExcludedApp('keepassxc.exe', 'KeePassXC'),
  ExcludedApp('keeperpasswordmanager.exe', 'Keeper'),
  ExcludedApp('lastpass.exe', 'LastPass'),
  ExcludedApp('nordpass.exe', 'NordPass'),
  ExcludedApp('protonpass.exe', 'Proton Pass'),
  ExcludedApp('identities.exe', 'RoboForm'),
];

/// The same on Linux, where a program is its windows' class.
const kDefaultExcludedClasses = <ExcludedApp>[
  ExcludedApp('1password', '1Password'),
  ExcludedApp('bitwarden', 'Bitwarden'),
  ExcludedApp('com.bitwarden.desktop', 'Bitwarden'),
  ExcludedApp('enpass', 'Enpass'),
  ExcludedApp('org.gnome.world.secrets', 'GNOME Secrets'),
  ExcludedApp('org.gnome.passwordsafe', 'GNOME Password Safe'),
  ExcludedApp('keepass2', 'KeePass'),
  ExcludedApp('keepassxc', 'KeePassXC'),
  ExcludedApp('org.keepassxc', 'KeePassXC'),
  ExcludedApp('keeper password manager', 'Keeper'),
  ExcludedApp('org.kde.kwalletmanager', 'KWalletManager'),
  ExcludedApp('kwalletmanager', 'KWalletManager'),
  ExcludedApp('org.kde.kwalletmanager5', 'KWalletManager'),
  ExcludedApp('kwalletmanager5', 'KWalletManager'),
  ExcludedApp('nordpass', 'NordPass'),
  ExcludedApp('seahorse', 'Passwords and Keys'),
  ExcludedApp('org.gnome.seahorse', 'Passwords and Keys'),
  ExcludedApp('proton pass', 'Proton Pass'),
];

/// This platform's.
List<ExcludedApp> get defaultExcludedApps => switch (defaultTargetPlatform) {
  TargetPlatform.windows => kDefaultExcludedPrograms,
  TargetPlatform.linux => kDefaultExcludedClasses,
  _ => kDefaultExcludedApps,
};

/// What the runner hands over in place of an excluded app: its stretch ends the
/// span before it, and carries neither its id, its name nor its title. Never
/// stored.
const kExcludedAppMarker = 'excluded';

/// The apps never recorded (`DevicePrefKeys.autoTimesheetsExcludedApps`):
/// blank is [defaultExcludedApps], so the defaults hold until the user
/// changes the list, and removing one of them is kept.
List<ExcludedApp> decodeExcludedApps(String? raw) {
  if (raw == null || raw.isEmpty) return defaultExcludedApps;
  try {
    final json = jsonDecode(raw);
    if (json is! List) return defaultExcludedApps;
    final out = <ExcludedApp>[];
    for (final e in json) {
      if (e is! Map) continue;
      final id = e['id'];
      final name = e['name'];
      if (id is! String || id.trim().isEmpty) continue;
      final app = ExcludedApp(
        id.trim(),
        name is String && name.trim().isNotEmpty ? name.trim() : id.trim(),
      );
      if (!out.contains(app)) out.add(app);
    }
    return out;
  } catch (_) {
    return defaultExcludedApps;
  }
}

String encodeExcludedApps(List<ExcludedApp> apps) => jsonEncode([
  for (final a in apps) {'id': a.id, 'name': a.name},
]);

/// Whether [appId] is one of [excluded]: the id itself or one under it,
/// ignoring case, and always the runner's [kExcludedAppMarker].
bool isExcludedApp(String appId, Iterable<String> excluded) {
  if (appId == kExcludedAppMarker) return true;
  final id = appId.toLowerCase();
  for (final entry in excluded) {
    final e = entry.toLowerCase();
    if (e.isEmpty) continue;
    if (id == e || id.startsWith('$e.')) return true;
  }
  return false;
}

/// The retention choice in `DevicePrefKeys.autoTimesheetsRetentionDays`, or
/// the default when it is blank or not one of the choices.
int retentionDaysOf(String raw) {
  final n = int.tryParse(raw);
  return n != null && kActivityRetentionChoices.contains(n)
      ? n
      : kActivityRetentionDefault;
}

/// Whether the Day view's "Draft your timesheet automatically" card is hidden
/// at [now] (`DevicePrefKeys.autoTimesheetsDiscoveryHidden`): × hides it for
/// good, Not now for [kDiscoverySnooze].
bool discoveryCardHidden(String raw, DateTime now) {
  if (raw == kDiscoveryDismissed) return true;
  final ms = int.tryParse(raw);
  if (ms == null) return false;
  return now.isBefore(DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true));
}

const kDiscoveryDismissed = 'dismissed';
const kDiscoverySnooze = Duration(days: 14);
