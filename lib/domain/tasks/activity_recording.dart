import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';

/// Automatic timesheets' recorder, the part that is pure
/// (docs/automatic-timesheets.md § The Mac recorder): what is kept of a span
/// the runner hands over, and when a pause ends.

/// Apps whose window title is never kept: a browser's title is the page. The
/// same list as the Mac's `NinjaActivityCore.browserBundleIds`, which
/// `activity_recording_test` keeps equal to this one; an entry covers itself
/// and every id under it (`com.google.Chrome.app.…`, Safari's web apps).
const kBrowserBundleIds = <String>[
  'com.apple.Safari',
  'com.apple.SafariTechnologyPreview',
  'com.google.Chrome',
  'org.chromium.Chromium',
  'org.mozilla.firefox',
  'org.mozilla.firefoxdeveloperedition',
  'org.mozilla.nightly',
  'com.microsoft.edgemac',
  'com.brave.Browser',
  'com.operasoftware.Opera',
  'com.operasoftware.OperaGX',
  'com.operasoftware.OperaNext',
  'com.operasoftware.OperaDeveloper',
  'com.vivaldi.Vivaldi',
  'company.thebrowser.Browser',
  'company.thebrowser.dia',
  'app.zen-browser.zen',
  'org.torproject.torbrowser',
  'com.kagi.kagimacOS',
  'com.duckduckgo.macos.browser',
  'ru.yandex.desktop.yandex-browser',
  'net.waterfox.waterfox',
  'io.gitlab.librewolf-community',
  'com.openai.atlas',
  'ai.perplexity.comet',
  'com.sigmaos.sigmaos',
];

/// The same on Windows, where a program is its file's name. The runner reads no
/// title of these; it has the list from here (`recorderStart`), so there is one.
/// An app Windows offers for opening web links is a browser too, listed or not.
const kBrowserPrograms = <String>[
  'chrome.exe',
  'msedge.exe',
  'firefox.exe',
  'brave.exe',
  'opera.exe',
  'vivaldi.exe',
  'arc.exe',
  'dia.exe',
  'comet.exe',
  'duckduckgo.exe',
  'chromium.exe',
  'iexplore.exe',
  'librewolf.exe',
  'waterfox.exe',
  'floorp.exe',
  'zen.exe',
  'mullvadbrowser.exe',
  'thorium.exe',
  'palemoon.exe',
  'basilisk.exe',
  'seamonkey.exe',
  'maxthon.exe',
  'whale.exe',
  'browser.exe',
  'sidekick.exe',
  'epic.exe',
  'avastbrowser.exe',
  'avgbrowser.exe',
  'ccleanerbrowser.exe',
  'qqbrowser.exe',
  'ucbrowser.exe',
  '360chrome.exe',
  '360se.exe',
];

/// The same on Linux, where a program is its windows' class.
const kBrowserClasses = <String>[
  'google-chrome',
  'google-chrome-beta',
  'google-chrome-unstable',
  'chromium',
  'chromium-browser',
  'microsoft-edge',
  'microsoft-edge-beta',
  'microsoft-edge-dev',
  'firefox',
  'firefox_firefox',
  'firefox-esr',
  'firefox-developer-edition',
  'firefox-nightly',
  'firefox-aurora',
  'firefox-devedition',
  'firefox-beta',
  'org.mozilla.firefox',
  'navigator',
  'brave-browser',
  'opera',
  'vivaldi-stable',
  'vivaldi',
  'librewolf',
  'waterfox',
  'floorp',
  'zen',
  'zen-browser',
  'zen-alpha',
  'tor browser',
  'mullvad browser',
  'mullvadbrowser',
  'epiphany',
  'org.gnome.epiphany',
  'konqueror',
  'falkon',
  'org.kde.falkon',
  'midori',
  'qutebrowser',
  'org.qutebrowser.qutebrowser',
  'nyxt',
  'surf',
  'luakit',
  'badwolf',
  'min',
  'pale moon',
  'palemoon',
  'basilisk',
  'seamonkey',
  'thorium-browser',
  'yandex-browser',
  'ungoogled-chromium',
];

bool isBrowserApp(String appId) {
  final id = appId.toLowerCase();
  for (final entry in const [
    ...kBrowserBundleIds,
    ...kBrowserPrograms,
    ...kBrowserClasses,
  ]) {
    final e = entry.toLowerCase();
    if (id == e || id.startsWith('$e.')) return true;
  }
  return false;
}

/// A span the runner handed over as a record to store, or null when it is not
/// one: malformed, or empty. Read leniently, as anything from a channel is.
/// A browser's title is dropped here too, whatever the runner sent, and a span is
/// cut to [notBefore] / [notAfter] — recording's start and its pause — so
/// nothing from a paused stretch is ever stored.
ActivityRecord? recordFromSpan(
  Object? raw, {
  String device = 'mac',
  DateTime? notBefore,
  DateTime? notAfter,
}) {
  if (raw is! Map) return null;
  final appId = raw['appId'];
  final s = raw['start'];
  final e = raw['end'];
  if (appId is! String || s is! int || e is! int) return null;
  var start = DateTime.fromMillisecondsSinceEpoch(s, isUtc: true);
  var end = DateTime.fromMillisecondsSinceEpoch(e, isUtc: true);
  if (notBefore != null && start.isBefore(notBefore)) start = notBefore;
  if (notAfter != null && end.isAfter(notAfter)) end = notAfter;
  if (!end.isAfter(start)) return null;
  final name = raw['appName'];
  final title = raw['title'];
  final gaps = <ActivityGap>[
    if (raw['gaps'] case final List<Object?> list)
      for (final g in list)
        if (ActivityGap.fromJson(g) case final gap?)
          if (_clip(gap, start, end) case final clipped?) clipped,
  ];
  return ActivityRecord(
    appId: appId,
    appName: name is String && name.isNotEmpty ? name : appId,
    title: title is String && title.trim().isNotEmpty && !isBrowserApp(appId)
        ? title.trim()
        : null,
    start: start,
    end: end,
    gaps: gaps,
    device: device,
  );
}

ActivityGap? _clip(ActivityGap gap, DateTime start, DateTime end) {
  final s = gap.start.isBefore(start) ? start : gap.start;
  final e = gap.end.isAfter(end) ? end : gap.end;
  if (!e.isAfter(s)) return null;
  return ActivityGap(start: s, end: e, kind: gap.kind);
}

/// Whether a record is worth storing: some time worked, or idle or away long
/// enough to show in the day's Away group. Otherwise nothing is written.
bool worthStoring(ActivityRecord record) {
  if (record.active > Duration.zero) return true;
  return record.gaps.any((g) => g.length >= kAwayMinLength);
}

/// The pause choices, everywhere they are offered.
enum RecordingPause {
  minutes15,
  hour,
  tomorrow;

  /// The minutes the menu bar sends back for it (0: until tomorrow).
  int get minutes => switch (this) {
    minutes15 => 15,
    hour => 60,
    tomorrow => 0,
  };

  static RecordingPause? fromMinutes(Object? value) => switch (value) {
    15 => minutes15,
    60 => hour,
    0 => tomorrow,
    _ => null,
  };

  String get labelKey => switch (this) {
    minutes15 => 'pause_for_15_minutes',
    hour => 'pause_for_1_hour',
    tomorrow => 'pause_until_tomorrow',
  };

  /// When a pause chosen at [now] ends: tomorrow is the next local midnight.
  DateTime until(DateTime now) => switch (this) {
    minutes15 => now.add(const Duration(minutes: 15)),
    hour => now.add(const Duration(hours: 1)),
    tomorrow => DateTime(now.year, now.month, now.day + 1),
  };
}

/// What the recording indicator shows.
enum RecordingMode {
  /// Not turned on (or not this build, platform or session): no indicator.
  off,

  /// Recording everything it may.
  recording,

  /// Recording the apps in front, without window titles: Screen Recording
  /// is not granted. The dot stays red; the line says "titles off".
  titlesOff,

  /// Paused by the user, until [RecordingStatus.pausedUntil], or for review
  /// ([RecordingStatus.forReview]).
  paused,
}

class RecordingStatus {
  const RecordingStatus(
    this.mode, {
    this.since,
    this.pausedUntil,
    this.forReview = false,
  });

  static const off = RecordingStatus(RecordingMode.off);

  final RecordingMode mode;

  /// When this run of recording began.
  final DateTime? since;
  final DateTime? pausedUntil;

  /// Paused until one of too many unreviewed days is reviewed.
  final bool forReview;

  bool get isOn => mode != RecordingMode.off;
  bool get isRecording =>
      mode == RecordingMode.recording || mode == RecordingMode.titlesOff;

  @override
  bool operator ==(Object other) =>
      other is RecordingStatus &&
      other.mode == mode &&
      other.since == since &&
      other.pausedUntil == pausedUntil &&
      other.forReview == forReview;

  @override
  int get hashCode => Object.hash(mode, since, pausedUntil, forReview);
}

const _reviewPause = 'review:';

/// Whether the stored end of a pause ([RecordingStatus.pausedUntil]) says
/// instead that it lasts until days are reviewed.
bool isReviewPause(String pausedUntil) => pausedUntil.startsWith(_reviewPause);

/// [stored] without the pause for review: what the user chose under it, or
/// [stored] itself.
String chosenPause(String stored) => isReviewPause(stored)
    ? stored.substring(_reviewPause.length).split(':').first
    : stored;

/// What [stored], the end of the pause, becomes with [workDays] left to review
/// (`workDaysToReview`): the pause for review begins at
/// [kUnreviewedDaysToPause] of them, which it names, and ends below that once
/// one of those was dealt with. One whose record is gone from [recorded] was
/// not: ending with it, recording nobody looks at would go on, a day at a
/// time. A pause the user chose is kept in it, and goes on where it ends.
String pausedUntilAfter(
  String stored, {
  required List<Date> workDays,
  required Set<Date> recorded,
}) {
  if (workDays.length >= kUnreviewedDaysToPause) {
    return isReviewPause(stored)
        ? stored
        : '$_reviewPause$stored:${workDays.map((d) => d.toIso()).join(',')}';
  }
  if (!isReviewPause(stored)) return stored;
  final dealtWith = stored
      .split(':')
      .last
      .split(',')
      .map(Date.tryParse)
      .any((d) => d != null && recorded.contains(d) && !workDays.contains(d));
  return dealtWith ? chosenPause(stored) : stored;
}
