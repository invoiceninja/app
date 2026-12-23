import 'package:admin/data/models/value/date.dart';

/// Automatic timesheets (docs/automatic-timesheets.md): what the desktop app
/// notes the user working in, and how long that record is kept. The record
/// never leaves the device. The drafts made from it are in
/// `timesheet_drafts.dart`; the user's rules and learned choices in
/// `timesheet_learning.dart`.

/// Nothing of automatic timesheets shows (the recorder, its settings, the
/// Drafts column) until the last slice is reviewed.
const bool kAutoTimesheetsShipped = false;

/// Windows waits for its recorder to have been tried on a real PC, however the
/// Mac stands.
const bool kAutoTimesheetsOnWindows = false;

/// Linux too, for its own: only on X11, and outside a Snap or Flatpak.
const bool kAutoTimesheetsOnLinux = false;

/// How long an unreviewed day's record is kept: the choices, and the default.
const kActivityRetentionChoices = <int>[7, 30, 90];
const kActivityRetentionDefault = 30;

/// A reviewed day's record goes this many days after the review, or at its
/// expiry when that is sooner.
const kActivityKeptAfterReview = 7;

/// A review no longer stands once this much was recorded after it: a day
/// reviewed at noon still has its afternoon to review.
const kReviewReopensAfter = Duration(minutes: 15);

/// An unreviewed day is reminded this many days before it is deleted.
const kActivityReminderLead = 3;

/// Recording pauses once this many work days wait for review.
const kUnreviewedDaysToPause = 7;

/// A day counts as a work day for the pause when at least this much of it was
/// recorded as active: a few minutes on a Sunday is not a day to review.
const kWorkDayMinActive = Duration(minutes: 30);

/// Idle or away shorter than this is dropped from the review entirely (not
/// counted, not shown); longer is the Away group.
const kAwayMinLength = Duration(minutes: 10);

/// Why the user was not working during a [ActivityGap].
enum ActivityGapKind {
  /// No input while an app was in front.
  idle,

  /// The screen locked, the display slept or the computer was asleep.
  away,
}

/// Part of a record when the user was not working: never counted.
class ActivityGap {
  const ActivityGap({
    required this.start,
    required this.end,
    required this.kind,
  });

  final DateTime start;
  final DateTime end;
  final ActivityGapKind kind;

  Duration get length => end.difference(start);

  Map<String, Object> toJson() => {
    's': start.millisecondsSinceEpoch,
    'e': end.millisecondsSinceEpoch,
    'k': kind.name,
  };

  static ActivityGap? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final s = raw['s'];
    final e = raw['e'];
    if (s is! int || e is! int || e <= s) return null;
    return ActivityGap(
      start: DateTime.fromMillisecondsSinceEpoch(s, isUtc: true),
      end: DateTime.fromMillisecondsSinceEpoch(e, isUtc: true),
      kind: raw['k'] == ActivityGapKind.away.name
          ? ActivityGapKind.away
          : ActivityGapKind.idle,
    );
  }
}

/// The calendar meeting a record overlapped: its occurrence key (the
/// meetings' `DeviceEvent.logKey`), its title, and the attendees' email
/// DOMAINS only. A full address is never stored, as it is never needed: the
/// client match reads domains.
class ActivityEvent {
  const ActivityEvent({
    required this.key,
    required this.title,
    this.attendeeDomains = const [],
    this.maybe = false,
  });

  final String key;
  final String title;
  final List<String> attendeeDomains;

  /// Answered Maybe: the user may not have been there. Known only from the
  /// calendar, never stored.
  final bool maybe;

  /// The event's id without the occurrence (`device:<externalId>`), shared by
  /// every occurrence of a recurring meeting.
  String get seriesKey {
    final at = key.lastIndexOf('@');
    return at > 0 ? key.substring(0, at) : key;
  }

  Map<String, Object> toJson() => {
    'key': key,
    'title': title,
    if (attendeeDomains.isNotEmpty) 'domains': attendeeDomains,
  };

  static ActivityEvent? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final key = raw['key'];
    if (key is! String || key.isEmpty) return null;
    final title = raw['title'];
    final domains = raw['domains'];
    return ActivityEvent(
      key: key,
      title: title is String ? title : '',
      attendeeDomains: [
        if (domains is List)
          for (final d in domains)
            if (d is String && d.isNotEmpty) d.toLowerCase(),
      ],
    );
  }
}

/// One stretch of the user's day on this device: an app in front, with its
/// window title when titles are recorded, the meeting it overlapped, and the
/// idle and away spans inside it. A record never crosses local midnight
/// ([splitAtMidnights]).
class ActivityRecord {
  const ActivityRecord({
    required this.appId,
    required this.appName,
    required this.start,
    required this.end,
    this.id,
    this.title,
    this.event,
    this.gaps = const [],
    this.device = '',
    this.companyId = '',
    Date? day,
  }) : _day = day;

  /// The row id, once stored.
  final int? id;

  /// The bundle id (Mac) or process name (Windows, Linux); `''` when nothing
  /// was in front (a locked screen during a meeting).
  final String appId;
  final String appName;
  final String? title;
  final ActivityEvent? event;
  final DateTime start;
  final DateTime end;
  final List<ActivityGap> gaps;

  /// The recorder that wrote it: which platform source on this device.
  final String device;

  /// The company whose draft claimed it once approved; `''` until then, when
  /// it is offered in every company.
  final String companyId;

  final Date? _day;

  /// The day the record is on: as stored, which is the local day where and
  /// when it was recorded — never recomputed, so a time-zone change since
  /// leaves every row on the one day it was reviewed and kept by. A record
  /// not yet stored is on its start's local day.
  Date get day {
    if (_day case final d?) return d;
    final l = start.toLocal();
    return Date(l.year, l.month, l.day);
  }

  /// The time worked: the record less its idle and away spans.
  Duration get active {
    var ms = end.difference(start).inMilliseconds;
    for (final s in workedGapsOf(this)) {
      ms -= s.end.difference(s.start).inMilliseconds;
    }
    return Duration(milliseconds: ms < 0 ? 0 : ms);
  }

  ActivityRecord copyWith({
    DateTime? start,
    DateTime? end,
    List<ActivityGap>? gaps,
  }) => ActivityRecord(
    id: id,
    appId: appId,
    appName: appName,
    title: title,
    event: event,
    start: start ?? this.start,
    end: end ?? this.end,
    gaps: gaps ?? this.gaps,
    device: device,
    companyId: companyId,
  );
}

/// The wall time [records] were active, each minute once however many
/// records overlap it: the records less their own idle and away, united.
Duration activeWallTime(Iterable<ActivityRecord> records) {
  final spans = <({DateTime start, DateTime end})>[];
  for (final r in records) {
    var from = r.start;
    for (final g in workedGapsOf(r)) {
      if (g.start.isAfter(from)) spans.add((start: from, end: g.start));
      if (g.end.isAfter(from)) from = g.end;
    }
    if (r.end.isAfter(from)) spans.add((start: from, end: r.end));
  }
  spans.sort((a, b) => a.start.compareTo(b.start));
  var ms = 0;
  DateTime? openStart;
  DateTime? openEnd;
  for (final s in spans) {
    if (openEnd != null && !s.start.isAfter(openEnd)) {
      if (s.end.isAfter(openEnd)) openEnd = s.end;
      continue;
    }
    if (openStart != null) ms += openEnd!.difference(openStart).inMilliseconds;
    openStart = s.start;
    openEnd = s.end;
  }
  if (openStart != null) ms += openEnd!.difference(openStart).inMilliseconds;
  return Duration(milliseconds: ms);
}

/// Whether a review of a day made at [at] still stands over [records], all of
/// that day: less than [kReviewReopensAfter] of them is from after it. A row
/// a company claimed is dealt with, so it leaves nothing to review.
bool reviewStands(DateTime at, Iterable<ActivityRecord> records) =>
    timeToReview([
      for (final r in records)
        if (r.end.isAfter(at)) r.start.isBefore(at) ? _clip(r, at, r.end) : r,
    ]) <
    kReviewReopensAfter;

/// The time in [records] a user has something to say about: what was worked,
/// and time away long enough to be offered. Not time away nothing follows: the
/// night after the last review of a day is not more of it.
Duration timeToReview(List<ActivityRecord> records) {
  DateTime? worked;
  for (final r in records) {
    final gaps = workedGapsOf(r);
    final end = gaps.isNotEmpty && !gaps.last.end.isBefore(r.end)
        ? gaps.last.start
        : r.end;
    if (end.isAfter(r.start) && (worked == null || end.isAfter(worked))) {
      worked = end;
    }
  }
  if (worked == null) return Duration.zero;
  final last = worked;
  return activeWallTime([
    for (final r in records)
      if (r.companyId.isEmpty)
        r.copyWith(
          gaps: [
            for (final g in r.gaps)
              if (g.length < kAwayMinLength || g.end.isAfter(last)) g,
          ],
        ),
  ]);
}

/// When the unclaimed rows of a day count as reviewed: once every company in
/// [companyIds] has reviewed it ([reviews], by company), at the latest of
/// those reviews; never while one has not. An unclaimed row may still be
/// claimed by a company that has not looked, so one company's review never
/// shortens what another is offered.
DateTime? unclaimedReviewedAt(
  Map<String, DateTime> reviews,
  Set<String> companyIds,
) {
  if (companyIds.isEmpty) return null;
  DateTime? latest;
  for (final c in companyIds) {
    final at = reviews[c];
    if (at == null) return null;
    if (latest == null || at.isAfter(latest)) latest = at;
  }
  return latest;
}

/// [r]'s gaps clipped to the record and merged where they overlap.
List<({DateTime start, DateTime end})> workedGapsOf(ActivityRecord r) {
  final spans = <({DateTime start, DateTime end})>[
    for (final g in r.gaps)
      if (g.end.isAfter(r.start) && g.start.isBefore(r.end))
        (
          start: g.start.isBefore(r.start) ? r.start : g.start,
          end: g.end.isAfter(r.end) ? r.end : g.end,
        ),
  ]..sort((a, b) => a.start.compareTo(b.start));
  final out = <({DateTime start, DateTime end})>[];
  for (final s in spans) {
    if (out.isNotEmpty && !s.start.isAfter(out.last.end)) {
      final last = out.removeLast();
      out.add((
        start: last.start,
        end: s.end.isAfter(last.end) ? s.end : last.end,
      ));
    } else {
      out.add(s);
    }
  }
  return out;
}

/// [r] cut at each local midnight it crosses, so every piece is on one day
/// and each day's record can be reviewed and deleted on its own.
List<ActivityRecord> splitAtMidnights(ActivityRecord r) {
  final out = <ActivityRecord>[];
  var from = r.start;
  while (true) {
    final l = from.toLocal();
    final next = DateTime(l.year, l.month, l.day + 1).toUtc();
    if (!r.end.isAfter(next)) {
      out.add(_clip(r, from, r.end));
      return out;
    }
    out.add(_clip(r, from, next));
    from = next;
  }
}

/// What of [r] is from before [at].
ActivityRecord recordBefore(ActivityRecord r, DateTime at) =>
    r.end.isAfter(at) ? _clip(r, r.start, at) : r;

ActivityRecord _clip(ActivityRecord r, DateTime start, DateTime end) =>
    r.copyWith(
      start: start,
      end: end,
      gaps: [
        for (final g in r.gaps)
          if (g.end.isAfter(start) && g.start.isBefore(end))
            ActivityGap(
              start: g.start.isBefore(start) ? start : g.start,
              end: g.end.isAfter(end) ? end : g.end,
              kind: g.kind,
            ),
      ],
    );

/// What retention needs to know about one recorded day.
class ActivityDaySummary {
  const ActivityDaySummary({required this.day, this.reviewedAt});

  final Date day;

  /// When the day was last reviewed; null when it never was.
  final DateTime? reviewedAt;
}

/// A past day no company has reviewed, and how much of it is left to.
typedef UnreviewedDay = ({Date day, Duration left});

Date _localDay(DateTime t) {
  final l = t.toLocal();
  return Date(l.year, l.month, l.day);
}

/// The first day on which [d]'s record is gone: [retentionDays] after the
/// day, or [kActivityKeptAfterReview] days after its review when that is
/// sooner.
Date activityDeleteOn(
  ActivityDaySummary d, {
  int retentionDays = kActivityRetentionDefault,
}) {
  final expiry = d.day.addDays(retentionDays);
  final reviewed = d.reviewedAt;
  if (reviewed == null) return expiry;
  final afterReview = _localDay(reviewed).addDays(kActivityKeptAfterReview);
  return afterReview.compareTo(expiry) < 0 ? afterReview : expiry;
}

/// The days whose record is due for deletion on [today].
List<Date> activityDaysToDelete(
  Iterable<ActivityDaySummary> days, {
  required Date today,
  int retentionDays = kActivityRetentionDefault,
}) => [
  for (final d in days)
    if (activityDeleteOn(d, retentionDays: retentionDays).compareTo(today) <= 0)
      d.day,
];

/// Those of [days] to remind the user of on [today]: deleted within
/// [kActivityReminderLead] days. The first to go first.
List<UnreviewedDay> unreviewedDaysGoing(
  Iterable<UnreviewedDay> days, {
  required Date today,
  int retentionDays = kActivityRetentionDefault,
}) => [
  for (final d in days)
    if (activityDeleteOn(
          ActivityDaySummary(day: d.day),
          retentionDays: retentionDays,
        )
        case final on
        when today.compareTo(on) < 0 &&
            on.differenceInDays(today) <= kActivityReminderLead)
      d,
]..sort((a, b) => a.day.compareTo(b.day));

/// The work days among [days] before [today], oldest first: a day with less
/// than [kWorkDayMinActive] left is not one, nor is today. Recording pauses
/// at [kUnreviewedDaysToPause] of them.
List<Date> workDaysToReview(
  Iterable<UnreviewedDay> days, {
  required Date today,
}) => [
  for (final d in days)
    if (d.day.compareTo(today) < 0 && d.left >= kWorkDayMinActive) d.day,
]..sort((a, b) => a.compareTo(b));
