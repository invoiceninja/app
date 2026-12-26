import 'dart:math' show max;

import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';
import 'package:admin/utils/number_label.dart';

/// Automatic timesheets' suggestion engine (docs/automatic-timesheets.md):
/// a day's activity record, plus the user's tasks, projects, clients, time
/// log, rules and learned choices, in; the day's drafts out. Pure and
/// deterministic: the same inputs give the same drafts, on the device, with
/// nothing sent anywhere.

/// Two spans going to the same place merge across a gap up to this long.
const kDraftMergeGap = Duration(minutes: 5);

/// A run of unmatched time shorter than this, between two spans going to the
/// same place, is part of that work (a glance at Mail mid-design).
const kDraftAbsorbMax = Duration(minutes: 5);

/// A draft shorter than this is not offered.
const kDraftMinLength = Duration(minutes: 5);

/// History counts a task only once it holds this much of a title's time.
const kHistoryMinOverlap = Duration(minutes: 5);

/// The app id learned choices about a meeting are kept under, keyed by the
/// meeting's series.
const kCalendarAppId = 'calendar';

/// How sure a draft is of where its time goes.
enum DraftConfidence {
  /// One destination, or one the user's rules or past choices name: a ✓
  /// approves it without opening it.
  sure,

  /// More than one destination fits: the user picks.
  check,

  /// Nothing matched.
  unassigned,
}

/// Which rule found a candidate, in the order they are tried.
enum MatchTier {
  /// One of the user's rules.
  rule,

  /// A choice the user made before, or a meeting of a series they logged to
  /// a task.
  learned,

  /// A task number, or a task, project or client name, in the title or the
  /// meeting.
  name,

  /// A client's email or web domain among the meeting's attendees or in the
  /// title.
  domain,

  /// The same document's time logged to a task before.
  history,
}

/// Why a candidate was suggested: the [tier], and what matched — the rule's
/// id, the learned title key or meeting series, the name or number, the
/// domain, or the title key history found.
class DraftReason {
  const DraftReason(this.tier, this.matched);

  final MatchTier tier;
  final String matched;

  @override
  bool operator ==(Object other) =>
      other is DraftReason && other.tier == tier && other.matched == matched;

  @override
  int get hashCode => Object.hash(tier, matched);

  @override
  String toString() => '${tier.name}($matched)';
}

/// One place a draft's time could go, and why.
class DraftCandidate {
  const DraftCandidate(this.destination, this.reason, {this.score = 0});

  final TimesheetDestination destination;
  final DraftReason reason;

  /// Within a tier, the higher first: attendees matched, seconds of history.
  final int score;

  @override
  String toString() => '$destination <- $reason';
}

/// What a draft is made of: one app with one title or meeting, and its time.
/// A draft's evidence always sums to the draft.
class DraftEvidence {
  const DraftEvidence({
    required this.appId,
    required this.appName,
    required this.title,
    required this.eventTitle,
    required this.length,
    this.eventKey = '',
  });

  final String appId;
  final String appName;
  final String title;
  final String eventTitle;

  /// The meeting's `ActivityEvent.key`, blank for an app.
  final String eventKey;
  final Duration length;
}

typedef TimeSpan = ({DateTime start, DateTime end});

/// A suggested time entry: its time, where it would go, how sure that is, and
/// what it is made of.
class TimesheetDraft {
  const TimesheetDraft({
    required this.spans,
    required this.candidates,
    required this.confidence,
    required this.evidence,
    this.destination,
    this.suggestedName = '',
    this.heldKey,
  });

  /// The worked time, earliest first; idle and away inside are left out.
  final List<TimeSpan> spans;

  /// Where Approve sends it; null when unassigned.
  final TimesheetDestination? destination;

  /// Every place it could go, the chosen one first.
  final List<DraftCandidate> candidates;
  final DraftConfidence confidence;
  final List<DraftEvidence> evidence;

  /// What a new task for it would be called: its longest document or meeting
  /// that matched, never a glance absorbed into it, since a name reaches the
  /// server. Blank when what matched has no title.
  final String suggestedName;

  /// The key it was held under (`draftTimesheet(held:)`), else null.
  final int? heldKey;

  DateTime get start => spans.first.start;
  DateTime get end => spans.last.end;

  Duration get length =>
      spans.fold(Duration.zero, (sum, s) => sum + s.end.difference(s.start));

  /// Why [destination] was chosen.
  DraftReason? get reason =>
      candidates.isEmpty ? null : candidates.first.reason;
}

/// Time the user was idle or away, ten minutes or more: shown collapsed,
/// never counted, offered to Add as… — with the meeting it overlapped, if any.
class AwaySpan {
  const AwaySpan({
    required this.start,
    required this.end,
    this.event,
    this.wholeEvent = false,
    this.destination,
  });

  final DateTime start;
  final DateTime end;
  final ActivityEvent? event;

  /// It is all of [event], so what it is logged as is the meeting: of one
  /// partly worked, that part says what the meeting was.
  final bool wholeEvent;

  /// Where [event] would go, to start Add as… from; null when it matches
  /// nothing.
  final TimesheetDestination? destination;

  Duration get length => end.difference(start);
}

/// A day's drafts for one company.
class TimesheetDay {
  const TimesheetDay({
    required this.drafts,
    required this.away,
    required this.notWork,
  });

  /// Earliest first.
  final List<TimesheetDraft> drafts;
  final List<AwaySpan> away;

  /// Time a rule marks as not work: never drafted, listed so it can be
  /// undone.
  final List<TimesheetDraft> notWork;
}

/// A client as the engine sees it: its names, and the email and web domains
/// that point to it.
class TimesheetClient {
  const TimesheetClient({
    required this.id,
    required this.name,
    this.domains = const {},
  });

  /// [c]'s name and its contacts' and website's domains, public email
  /// providers left out.
  factory TimesheetClient.of(Client c) => TimesheetClient(
    id: c.id,
    name: c.displayName.isNotEmpty ? c.displayName : c.name,
    domains: {
      for (final contact in c.contacts)
        if (emailDomain(contact.email) case final d?
            when !isPublicEmailDomain(d))
          d,
      if (websiteDomain(c.website) case final d?) d,
    },
  );

  final String id;
  final String name;
  final Set<String> domains;
}

/// A project as the engine sees it.
class TimesheetProject {
  const TimesheetProject({
    required this.id,
    required this.name,
    required this.clientId,
    this.number = '',
  });

  factory TimesheetProject.of(Project p) => TimesheetProject(
    id: p.id,
    name: p.name,
    number: p.number,
    clientId: p.clientId,
  );

  final String id;
  final String name;
  final String number;
  final String clientId;
}

/// The host of [website] without `www.`, lowercased, or null.
String? websiteDomain(String website) {
  final w = website.trim().toLowerCase();
  if (w.isEmpty) return null;
  final uri = Uri.tryParse(w.contains('://') ? w : 'https://$w');
  final host = uri?.host ?? '';
  if (!host.contains('.')) return null;
  return host.startsWith('www.') ? host.substring(4) : host;
}

/// The drafts for [day] in company [companyId].
///
/// - [activity]: the recorded activity; only [day]'s, unclaimed or claimed by
///   [companyId], is drafted. [history]: the rest of the retained record, for
///   the history rule (today's own record is always looked at too).
/// - [tasks]: the user's own tasks in the company, with their time logs.
///   Time any entry covers (a running timer to [now]) is never drafted; nor
///   is [loggedElsewhere], another company's logged time.
/// - [draftedElsewhere]: time another company's drafts take. Left out of
///   this company's unassigned drafts only.
/// - [ownDomains]: the user's own email domains, which point to no client.
/// - [held]: the spans of drafts the user said something about, by a key of
///   the caller's. What is left to draft of each is one draft
///   ([TimesheetDraft.heldKey]), whatever its parts match by now, and nothing
///   else joins it.
/// - [rounded]: approved entries the server stores longer than approved.
TimesheetDay draftTimesheet({
  required Date day,
  required DateTime now,
  required String companyId,
  required List<ActivityRecord> activity,
  required List<Task> tasks,
  List<ActivityRecord> history = const [],
  List<TimesheetProject> projects = const [],
  List<TimesheetClient> clients = const [],
  TimesheetLearning learning = const TimesheetLearning(),
  Set<String> ownDomains = const {},
  List<TimeSpan> loggedElsewhere = const [],
  List<TimeSpan> draftedElsewhere = const [],
  Map<int, List<TimeSpan>> held = const {},
  RoundedUp rounded = const {},
}) {
  final records = [
    for (final r in activity)
      if (r.day == day &&
          (r.companyId.isEmpty || r.companyId == companyId) &&
          r.start.isBefore(now))
        r,
  ]..sort((a, b) => a.start.compareTo(b.start));

  // Only what can lie over the day's records: [tasks] go weeks back.
  final from = records.firstOrNull?.start;
  final covered = unionSpans([
    for (final s in [
      ...loggedSpansOf(tasks, now: now, rounded: rounded),
      ...loggedElsewhere,
    ])
      if (from != null && s.end.isAfter(from)) s,
  ]);

  final here = {for (final r in records) r.id};
  final matcher = _Matcher(
    tasks: tasks,
    projects: projects,
    clients: clients,
    learning: learning,
    ownDomains: ownDomains,
    // Today's records count once, whether or not [history] holds them too.
    history: _historyIndex(
      [
        for (final h in history)
          if (h.id == null || !here.contains(h.id)) h,
        ...records,
      ],
      tasks,
      now,
      rounded,
    ),
    now: now,
  );

  // The worked pieces of each record: less its idle and away, less covered
  // time, never past now — and each minute only once. Where records overlap
  // (a meeting over an app), the stronger match takes the minute
  // ([_strength]); the other keeps what is left.
  final matched = [
    for (final r in records) (record: r, match: matcher.match(r)),
  ]..sort((a, b) => _strength(a.record, a.match, b.record, b.match));
  final segments = <_Segment>[];
  var taken = <TimeSpan>[];
  for (final (:record, :match) in matched) {
    final end = record.end.isAfter(now) ? now : record.end;
    final pieces = subtractSpans(
      [(start: record.start, end: end)],
      [...workedGapsOf(record), ...covered, ...taken],
    );
    for (final piece in pieces) {
      segments.add(_Segment(record, piece.start, piece.end, match));
    }
    taken = unionSpans([...taken, ...pieces]);
  }

  // Unmatched time another company drafts is theirs.
  final elsewhere = unionSpans(draftedElsewhere);
  final kept = <_Segment>[];
  for (final s in segments) {
    if (s.match.candidates.isNotEmpty || s.match.notWork) {
      kept.add(s);
      continue;
    }
    for (final piece in subtractSpans([
      (start: s.start, end: s.end),
    ], elsewhere)) {
      kept.add(_Segment(s.record, piece.start, piece.end, s.match));
    }
  }
  kept.sort((a, b) => a.start.compareTo(b.start));

  final (blocks, free) = _holdBlocks(kept, held);
  final standing = [...covered, for (final spans in held.values) ...spans];
  bool apart(DateTime from, DateTime to) => _anyWithin(standing, from, to);
  _absorbShortUnmatched(free, apart);

  final drafts = <TimesheetDraft>[];
  final notWork = <TimesheetDraft>[];
  for (final group in _mergeRuns(free, apart)) {
    final draft = _draftOf(group);
    if (draft.length < kDraftMinLength) continue;
    (group.first.match.notWork ? notWork : drafts).add(draft);
  }
  for (final MapEntry(:key, value: group) in blocks.entries) {
    final draft = _draftOf(group, heldKey: key);
    if (draft.length >= kDraftMinLength) drafts.add(draft);
  }
  drafts.sort((a, b) => a.start.compareTo(b.start));

  return TimesheetDay(
    drafts: drafts,
    away: _awayOf(records, [...covered, ...taken], now, matcher),
    notWork: notWork,
  );
}

/// Which of two overlapping records takes the minutes they share, first
/// first: the user's own word (a rule, a learned choice, not work); then a
/// meeting that matched anything, because the meeting is what the time was
/// booked for and an app in front during it is usually the screen being
/// shared; then any other match, by tier; then an unmatched meeting; then
/// one answered Maybe; then the rest. Ties go to the earlier start, then the row id, so the result
/// never depends on input order.
int _strength(ActivityRecord a, _Match ma, ActivityRecord b, _Match mb) {
  int group(ActivityRecord r, _Match m) {
    // One answered Maybe takes time only from what matched nothing.
    if (r.event?.maybe ?? false) return 4;
    if (m.notWork) return 0;
    if (m.candidates.isNotEmpty) {
      final tier = m.candidates.first.reason.tier;
      if (!m.forceCheck &&
          (tier == MatchTier.rule || tier == MatchTier.learned)) {
        return 0;
      }
      return r.event != null ? 1 : 2;
    }
    return r.event != null ? 3 : 5;
  }

  int tier(_Match m) => m.candidates.isEmpty
      ? MatchTier.values.length
      : m.candidates.first.reason.tier.index;

  var c = group(a, ma).compareTo(group(b, mb));
  if (c != 0) return c;
  c = tier(ma).compareTo(tier(mb));
  if (c != 0) return c;
  c = a.start.compareTo(b.start);
  if (c != 0) return c;
  c = (a.id ?? 0).compareTo(b.id ?? 0);
  if (c != 0) return c;
  c = a.appId.compareTo(b.appId);
  return c != 0 ? c : (a.title ?? '').compareTo(b.title ?? '');
}

class _Segment {
  _Segment(this.record, this.start, this.end, this.match) : key = match.key;

  final ActivityRecord record;
  final DateTime start;
  final DateTime end;
  final _Match match;

  /// What it merges by: the top destination, `unassigned` or `not_work`;
  /// rewritten when a short unmatched run is absorbed.
  String key;

  Duration get length => end.difference(start);
}

void _absorbShortUnmatched(
  List<_Segment> segs,
  bool Function(DateTime from, DateTime to) apart,
) {
  var i = 0;
  while (i < segs.length) {
    if (segs[i].key != _kUnassigned) {
      i++;
      continue;
    }
    var j = i;
    var total = Duration.zero;
    while (j < segs.length && segs[j].key == _kUnassigned) {
      total += segs[j].length;
      j++;
    }
    if (i > 0 && j < segs.length && total < kDraftAbsorbMax) {
      final before = segs[i - 1];
      final after = segs[j];
      var close = true;
      for (var k = i; k <= j; k++) {
        if (segs[k].start.difference(segs[k - 1].end) > kDraftMergeGap ||
            apart(segs[k - 1].end, segs[k].start)) {
          close = false;
        }
      }
      if (before.key == after.key && !before.match.notWork && close) {
        for (var k = i; k < j; k++) {
          segs[k].key = before.key;
        }
      }
    }
    i = j;
  }
}

List<List<_Segment>> _mergeRuns(
  List<_Segment> segs,
  bool Function(DateTime from, DateTime to) apart,
) {
  final out = <List<_Segment>>[];
  for (final s in segs) {
    final last = out.isEmpty ? null : out.last;
    if (last != null &&
        last.first.key == s.key &&
        !s.start.isAfter(last.last.end.add(kDraftMergeGap)) &&
        !apart(last.last.end, s.start)) {
      last.add(s);
    } else {
      out.add([s]);
    }
  }
  return out;
}

/// [segs] parted into those inside each of [held], by its key, and the rest.
/// A block goes by the place most of its time matches.
(Map<int, List<_Segment>>, List<_Segment>) _holdBlocks(
  List<_Segment> segs,
  Map<int, List<TimeSpan>> held,
) {
  if (held.isEmpty) return ({}, segs);
  final edges = [
    for (final spans in held.values)
      for (final s in spans) ...[s.start, s.end],
  ];
  final blocks = <int, List<_Segment>>{};
  final free = <_Segment>[];
  for (final s in segs) {
    for (final piece in _cutAt((start: s.start, end: s.end), edges)) {
      final part = _Segment(s.record, piece.start, piece.end, s.match);
      final key = held.entries
          .where((h) => h.value.any((span) => spansOverlap(span, piece)))
          .firstOrNull
          ?.key;
      (key == null ? free : blocks.putIfAbsent(key, () => [])).add(part);
    }
  }
  for (final block in blocks.values) {
    final time = <String, Duration>{};
    for (final s in block) {
      if (s.match.candidates.isEmpty) continue;
      time[s.match.key] = (time[s.match.key] ?? Duration.zero) + s.length;
    }
    final most = time.keys.toList()
      ..sort((a, b) {
        final c = time[b]!.compareTo(time[a]!);
        return c != 0 ? c : a.compareTo(b);
      });
    for (final s in block) {
      s.key = most.firstOrNull ?? _kUnassigned;
    }
  }
  return (blocks, free);
}

/// What [e] was about: its meeting, or its document.
String _evidenceLabel(DraftEvidence e) =>
    e.eventTitle.isNotEmpty ? e.eventTitle : activityTitleLabel(e.title);

/// Whether held time has more in it than its match would take in by itself
/// ([_absorbShortUnmatched]): not work, or unmatched for [kDraftAbsorbMax].
bool _holdsMoreThanAGlance(List<_Segment> group) {
  var run = Duration.zero;
  for (final s in group) {
    if (s.match.notWork) return true;
    run = s.match.candidates.isEmpty ? run + s.length : Duration.zero;
    if (run >= kDraftAbsorbMax) return true;
  }
  return false;
}

TimesheetDraft _draftOf(List<_Segment> group, {int? heldKey}) {
  final spans = unionSpans([
    for (final s in group) (start: s.start, end: s.end),
  ]);

  // Evidence: per app + title + meeting, longest first.
  final byKey = <String, ({_Segment first, int ms})>{};
  for (final s in group) {
    final r = s.record;
    final k = '${r.appId}\u0000${r.title ?? ''}\u0000${r.event?.key ?? ''}';
    final prev = byKey[k];
    byKey[k] = (
      first: prev?.first ?? s,
      ms: (prev?.ms ?? 0) + s.length.inMilliseconds,
    );
  }
  final evidence =
      [
        for (final e in byKey.values)
          DraftEvidence(
            appId: e.first.record.appId,
            appName: e.first.record.appName,
            title: e.first.record.title ?? '',
            eventTitle: e.first.record.event?.title ?? '',
            eventKey: e.first.record.event?.key ?? '',
            length: Duration(milliseconds: e.ms),
          ),
      ]..sort((a, b) {
        final c = b.length.compareTo(a.length);
        return c != 0 ? c : a.appId.compareTo(b.appId);
      });

  final matched = [
    for (final s in group)
      if (s.match.candidates.isNotEmpty) s.match,
  ];
  if (matched.isEmpty) {
    return TimesheetDraft(
      spans: spans,
      candidates: const [],
      confidence: DraftConfidence.unassigned,
      evidence: evidence,
      heldKey: heldKey,
      suggestedName: _evidenceLabel(evidence.first),
    );
  }

  // Candidates: the merge key's first, at its best tier; then the others.
  final key = group.first.key;
  final all = <DraftCandidate>[for (final m in matched) ...m.candidates]
    ..sort(_byTier);
  final chosen = all.firstWhere((c) => c.destination.key == key);
  final rest = <String, DraftCandidate>{};
  for (final c in all) {
    if (c.destination.key == key) continue;
    rest.putIfAbsent(c.destination.key, () => c);
  }
  final fits = {
    for (final s in group)
      if (s.match.candidates.isNotEmpty && s.match.key == key)
        (s.record.appId, s.record.title ?? '', s.record.event?.key ?? ''),
  };
  final name = [
    for (final e in evidence)
      if (fits.contains((e.appId, e.title, e.eventKey))) _evidenceLabel(e),
  ].firstWhere((n) => n.isNotEmpty, orElse: () => '');
  var destination = chosen.destination;
  if (destination is NewTaskDestination && destination.name.isEmpty) {
    destination = destination.named(name);
  }
  // Sure when every matched part is: one destination, or the user's own rule
  // or choice, which outranks any alternative.
  // Time held together can match two places, or be mostly what matches
  // nothing, which is for the user to check.
  final sure =
      matched.every((m) => m.confidence == DraftConfidence.sure) &&
      {for (final m in matched) m.key}.length == 1 &&
      (heldKey == null || !_holdsMoreThanAGlance(group));
  return TimesheetDraft(
    spans: spans,
    destination: destination,
    candidates: [
      DraftCandidate(destination, chosen.reason, score: chosen.score),
      ...rest.values,
    ],
    confidence: sure ? DraftConfidence.sure : DraftConfidence.check,
    evidence: evidence,
    heldKey: heldKey,
    suggestedName: name,
  );
}

/// [activityTitleKey]'s part of [title], in its own case: a new task's name.
String activityTitleLabel(String title) {
  final key = activityTitleKey(title);
  if (key.isEmpty) return '';
  final i = title.toLowerCase().indexOf(key);
  return i < 0 ? key : title.substring(i, i + key.length);
}

int _byTier(DraftCandidate a, DraftCandidate b) {
  final t = a.reason.tier.index.compareTo(b.reason.tier.index);
  if (t != 0) return t;
  final s = b.score.compareTo(a.score);
  if (s != 0) return s;
  return a.destination.key.compareTo(b.destination.key);
}

const _kUnassigned = 'unassigned';
const _kNotWork = 'not_work';

class _Match {
  _Match(this.candidates, {this.notWork = false, this.forceCheck = false});

  final List<DraftCandidate> candidates;
  final bool notWork;

  /// A rule or learned choice named a task that is gone, archived or
  /// invoiced: its client or project still counts, but the user checks.
  final bool forceCheck;

  String get key => notWork
      ? _kNotWork
      : candidates.isEmpty
      ? _kUnassigned
      : candidates.first.destination.key;

  DraftConfidence get confidence {
    if (notWork) return DraftConfidence.sure;
    if (candidates.isEmpty) return DraftConfidence.unassigned;
    if (forceCheck) return DraftConfidence.check;
    final top = candidates.first.reason.tier;
    if (top == MatchTier.rule || top == MatchTier.learned) {
      return DraftConfidence.sure;
    }
    final keys = {for (final c in candidates) c.destination.key};
    return keys.length == 1 ? DraftConfidence.sure : DraftConfidence.check;
  }
}

/// History: for each app + title key, the seconds of work in it each task's
/// entries covered. Not the breaks in it: lunch logged from Add as… says
/// nothing about the document left open, nor does a timer left running, nor
/// what the server rounded an entry up over.
Map<String, Map<String, int>> _historyIndex(
  List<ActivityRecord> records,
  List<Task> tasks,
  DateTime now,
  RoundedUp rounded,
) {
  final out = <String, Map<String, int>>{};
  final entries = <({String taskId, TimeSpan span})>[
    for (final t in tasks)
      for (final e in t.timeLog)
        if (e.start case final start?
            when !isTimeEntryBooking(e, now: now, dueDate: t.dueDate))
          (
            taskId: t.id,
            span: (start: start, end: approvedStopOf(t.id, e, rounded) ?? now),
          ),
  ];
  if (entries.isEmpty) return out;
  // By the days they touch: a month of records against a month of entries is
  // too many pairs to try for every pass.
  int dayOf(DateTime t) => t.millisecondsSinceEpoch ~/ (24 * 3600 * 1000);
  final byDay = <int, List<int>>{};
  final long = <int>[];
  for (final (i, e) in entries.indexed) {
    final from = dayOf(e.span.start), to = dayOf(e.span.end);
    if (to - from > 3) {
      long.add(i);
      continue;
    }
    for (var d = from; d <= to; d++) {
      (byDay[d] ??= []).add(i);
    }
  }
  final starts = [for (final e in entries) e.span.start.microsecondsSinceEpoch];
  final ends = [for (final e in entries) e.span.end.microsecondsSinceEpoch];
  final titleKeys = <String?, String>{};
  for (final r in records) {
    final titleKey = titleKeys[r.title] ??= activityTitleKey(r.title);
    if (titleKey.isEmpty || r.appId.isEmpty) continue;
    final k = '${r.appId}\u0000$titleKey';
    List<TimeSpan>? worked;
    final from = r.start.microsecondsSinceEpoch;
    final to = r.end.microsecondsSinceEpoch;
    final near = <int>{
      for (final at in [
        long,
        for (var d = dayOf(r.start); d <= dayOf(r.end); d++) ?byDay[d],
      ])
        for (final i in at)
          if (starts[i] < to && ends[i] > from) i,
    };
    for (final i in near) {
      final e = entries[i];
      worked ??= subtractSpans([(start: r.start, end: r.end)], workedGapsOf(r));
      for (final w in worked) {
        final from = e.span.start.isAfter(w.start) ? e.span.start : w.start;
        final to = e.span.end.isBefore(w.end) ? e.span.end : w.end;
        if (!to.isAfter(from)) continue;
        final byTask = out.putIfAbsent(k, () => {});
        byTask[e.taskId] =
            (byTask[e.taskId] ?? 0) + to.difference(from).inSeconds;
      }
    }
  }
  return out;
}

class _Matcher {
  _Matcher({
    required List<Task> tasks,
    required List<TimesheetProject> projects,
    required List<TimesheetClient> clients,
    required this.learning,
    required this.ownDomains,
    required this.history,
    required this.now,
  }) : _tasks = {for (final t in tasks) t.id: t},
       _projects = {for (final p in projects) p.id: p},
       _projectList = projects,
       _clients = clients;

  final Map<String, Task> _tasks;
  final Map<String, TimesheetProject> _projects;
  final List<TimesheetProject> _projectList;
  final List<TimesheetClient> _clients;
  final TimesheetLearning learning;
  final Set<String> ownDomains;
  final Map<String, Map<String, int>> history;
  final DateTime now;
  final _cache = <String, _Match>{};

  /// What tasks, projects and clients are called, looked up by the words of a
  /// title rather than tried one by one: an account can have thousands.
  late final _WordIndex<({Task task, String number, bool plain, String name})>
  _taskWords = _WordIndex([
    for (final t in _tasks.values)
      if (_open(t))
        if ((
              task: t,
              number: t.number.trim(),
              // Letters in it, so it needs no # before it.
              plain: t.number.contains(RegExp('[A-Za-z]')),
              name: _nameOf(t),
            )
            case final e)
          (
            e,
            [
              if (e.number.isNotEmpty) '#${e.number}',
              if (e.plain) e.number,
              if (e.name.length >= 4) e.name,
            ],
          ),
  ]);
  // Kept with the list they are of, which the caller replaces and never
  // changes: drafting runs again on every change to the day.
  _WordIndex<TimesheetProject> get _projectWords =>
      _projectIndex[_projectList] ??= _WordIndex([
        for (final p in _projectList)
          (
            p,
            [
              if (p.name.trim().length >= 3) p.name.trim(),
              if (p.number.contains(RegExp('[A-Za-z]'))) p.number.trim(),
            ],
          ),
      ]);
  static final Expando<_WordIndex<TimesheetProject>> _projectIndex = Expando();

  _WordIndex<TimesheetClient> get _clientWords =>
      _clientIndex[_clients] ??= _WordIndex([
        for (final c in _clients)
          (c, [if (c.name.trim().length >= 3) c.name.trim()]),
      ]);
  static final Expando<_WordIndex<TimesheetClient>> _clientIndex = Expando();

  Map<String, List<int>> get _clientsByDomain => _domainIndex[_clients] ??= () {
    final out = <String, List<int>>{};
    for (final (i, c) in _clients.indexed) {
      for (final d in c.domains) {
        (out[d] ??= []).add(i);
      }
    }
    return out;
  }();
  static final Expando<Map<String, List<int>>> _domainIndex = Expando();

  /// [taskNameOf], once per task: it reads HTML.
  static final Expando<String> _names = Expando();
  static String _nameOf(Task t) => _names[t] ??= taskNameOf(t);

  static bool _open(Task t) => !t.isDeleted && t.archivedAt == null;

  _Match match(ActivityRecord r) {
    final k = '${r.appId}\u0000${r.title ?? ''}\u0000${r.event?.key ?? ''}';
    return _cache[k] ??= _match(r);
  }

  _Match _match(ActivityRecord r) {
    final texts = [
      if (r.title case final t? when t.trim().isNotEmpty) t,
      if (r.event case final e? when e.title.trim().isNotEmpty) e.title,
    ];

    final found = <DraftCandidate>[];
    var forceCheck = false;

    /// [d] if it can take time now; else, for a task that is gone,
    /// archived or invoiced, a new task under its client or project, marked
    /// stale; else null (a task this device does not hold).
    ({TimesheetDestination? to, bool stale}) usable(TimesheetDestination d) {
      if (d is! ExistingTaskDestination) return (to: d, stale: false);
      final t = _tasks[d.taskId];
      if (t == null) return (to: null, stale: true);
      if (_open(t) && !t.isInvoiced) return (to: d, stale: false);
      final next = _newTaskFor(t);
      return (
        to: next.clientId.isEmpty && next.projectId.isEmpty ? null : next,
        stale: true,
      );
    }

    // 1. The user's rules: the first that fits decides alone — unless the
    // task it names can no longer take time.
    for (final rule in learning.rules) {
      if (!rule.matches(r.appId, texts)) continue;
      if (rule.notWork) return _Match(const [], notWork: true);
      final (:to, :stale) = usable(rule.destination!);
      final reason = DraftReason(MatchTier.rule, rule.id);
      if (!stale) return _Match([DraftCandidate(to!, reason)]);
      if (to != null) {
        found.add(DraftCandidate(to, reason));
        forceCheck = true;
      }
      break;
    }

    DraftCandidate? learnedFrom(LearnedChoice c, String matched) {
      final (:to, :stale) = usable(c.destination);
      if (to == null) return null;
      if (stale) forceCheck = true;
      return DraftCandidate(
        to,
        DraftReason(MatchTier.learned, matched),
        score: c.count,
      );
    }

    // 2. Learned: the user's past choice for this document, and a meeting of
    // a series they logged to a task.
    final titleKey = activityTitleKey(r.title);
    DraftCandidate? forTitle;
    if (r.appId.isNotEmpty) {
      if (learning.choiceFor(r.appId, titleKey, now: now) case final c?) {
        forTitle = learnedFrom(c, titleKey);
      }
    }
    if (r.event case final e?) {
      DraftCandidate? picked;
      if (learning.choiceFor(kCalendarAppId, e.seriesKey, now: now)
          case final c?) {
        picked = learnedFrom(c, e.seriesKey);
      }
      if (picked != null) found.add(picked);
      final series = <Task>[];
      final scopes = <(String, String)>{};
      for (final t in _tasks.values) {
        final meta = unscopedEventId(t.meta?.calendarEventId ?? '');
        if (meta.isEmpty) continue;
        final at = meta.lastIndexOf('@');
        if ((at > 0 ? meta.substring(0, at) : meta) != e.seriesKey) continue;
        // One that can take no more time still says who it was for.
        scopes.add((_clientOfTask(t), t.projectId));
        if (_open(t) && !t.isInvoiced) series.add(t);
      }
      // The latest logged first; below the one the user picked.
      series.sort((a, b) {
        final c = _lastStart(b).compareTo(_lastStart(a));
        return c != 0 ? c : a.id.compareTo(b.id);
      });
      for (final (i, t) in series.indexed) {
        found.add(
          DraftCandidate(
            ExistingTaskDestination(t.id),
            DraftReason(MatchTier.learned, e.seriesKey),
            score: -i,
          ),
        );
      }
      // Logged for two clients or projects, and none of them picked for it.
      if (picked == null && scopes.length > 1) forceCheck = true;
    }

    // 3. Numbers and names in the title or the meeting.
    if (texts.isNotEmpty) {
      final hay = texts.map((t) => t.toLowerCase()).toList();
      final words = {for (final h in hay) ..._wordsOf(h)};
      for (final (:task, :number, :plain, :name) in _taskWords.near(words)) {
        final t = task;
        String? hit;
        if (number.isNotEmpty &&
            (hay.any((h) => _hasWord(h, '#${number.toLowerCase()}')) ||
                (plain && hay.any((h) => _hasWord(h, number.toLowerCase()))))) {
          hit = numberLabel(number);
        } else if (name.length >= 4 &&
            hay.any((h) => _hasWord(h, name.toLowerCase()))) {
          hit = name;
        }
        if (hit == null) continue;
        found.add(
          DraftCandidate(
            t.isInvoiced ? _newTaskFor(t) : ExistingTaskDestination(t.id),
            DraftReason(MatchTier.name, hit),
            score: hit.length,
          ),
        );
      }
      for (final p in _projectWords.near(words)) {
        final number = p.number.trim();
        String? hit;
        if (p.name.trim().length >= 3 &&
            hay.any((h) => _hasWord(h, p.name.trim().toLowerCase()))) {
          hit = p.name.trim();
        } else if (number.contains(RegExp('[A-Za-z]')) &&
            hay.any((h) => _hasWord(h, number.toLowerCase()))) {
          hit = number;
        }
        if (hit == null) continue;
        found.add(
          DraftCandidate(
            NewTaskDestination(clientId: p.clientId, projectId: p.id),
            DraftReason(MatchTier.name, hit),
            score: hit.length,
          ),
        );
      }
      for (final c in _clientWords.near(words)) {
        final name = c.name.trim();
        if (name.length < 3 ||
            !hay.any((h) => _hasWord(h, name.toLowerCase()))) {
          continue;
        }
        found.add(
          DraftCandidate(
            NewTaskDestination(clientId: c.id),
            DraftReason(MatchTier.name, name),
            score: name.length,
          ),
        );
      }
    }

    // 4. Client domains: the meeting's attendees, and any domain or address
    // in the title.
    final domains = <String, int>{};
    for (final d in r.event?.attendeeDomains ?? const <String>[]) {
      domains[d] = (domains[d] ?? 0) + 1;
    }
    for (final t in texts) {
      for (final m in _domainRe.allMatches(t.toLowerCase())) {
        final d = m.group(1)!;
        domains.putIfAbsent(d, () => 1);
      }
    }
    domains.removeWhere(
      (d, _) => isPublicEmailDomain(d) || ownDomains.contains(d),
    );
    if (domains.isNotEmpty) {
      // Those of the domain, or of one it is under.
      final near = <int>{
        for (final d in domains.keys)
          for (var at = 0; at >= 0; at = _nextLabel(d, at))
            ...?_clientsByDomain[d.substring(at)],
      }.toList()..sort();
      for (final c in near.map((i) => _clients[i])) {
        String? best;
        var n = 0;
        for (final MapEntry(key: d, value: count) in domains.entries) {
          if (!c.domains.any((cd) => d == cd || d.endsWith('.$cd'))) continue;
          if (count > n ||
              (count == n && best != null && d.compareTo(best) < 0)) {
            best = d;
            n = count;
          }
        }
        if (best == null) continue;
        found.add(
          DraftCandidate(
            NewTaskDestination(clientId: c.id),
            DraftReason(MatchTier.domain, best),
            score: n,
          ),
        );
      }
    }

    // What was picked for the title stands for the part of it that is kept
    // ([activityTitleKey]). Where the rest names another client ("index.html —
    // Initech"), that comes first, and the choice is one more place to pick.
    if (forTitle case final c?) {
      final client = _scope(c.destination).client;
      final elsewhere = found.any(
        (o) =>
            (o.reason.tier == MatchTier.name ||
                o.reason.tier == MatchTier.domain) &&
            _scope(o.destination).client != client &&
            !_hasWord(titleKey, o.reason.matched.toLowerCase()),
      );
      found.add(
        elsewhere
            ? DraftCandidate(
                c.destination,
                DraftReason(MatchTier.history, titleKey),
                score: c.score,
              )
            : c,
      );
    }

    // 5. History: this document's time logged to a task before.
    if (titleKey.isNotEmpty && r.appId.isNotEmpty) {
      final byTask = history['${r.appId}\u0000$titleKey'] ?? const {};
      final ranked =
          byTask.entries
              .where((e) => e.value >= kHistoryMinOverlap.inSeconds)
              .toList()
            ..sort((a, b) {
              final c = b.value.compareTo(a.value);
              return c != 0 ? c : a.key.compareTo(b.key);
            });
      for (final e in ranked.take(3)) {
        final t = _tasks[e.key];
        if (t == null || t.isDeleted) continue;
        found.add(
          DraftCandidate(
            t.isInvoiced || t.archivedAt != null
                ? _newTaskFor(t)
                : ExistingTaskDestination(t.id),
            DraftReason(MatchTier.history, titleKey),
            score: e.value,
          ),
        );
      }
    }

    return _Match(
      _collapse(found),
      forceCheck: forceCheck || (r.event?.maybe ?? false),
    );
  }

  /// When [t] was last worked on.
  static int _lastStart(Task t) => [
    for (final e in t.timeLog) e.start?.millisecondsSinceEpoch ?? 0,
  ].fold(0, max);

  NewTaskDestination _newTaskFor(Task t) =>
      NewTaskDestination(clientId: _clientOfTask(t), projectId: t.projectId);

  String _clientOfTask(Task t) => t.clientId.isNotEmpty
      ? t.clientId
      : _projects[t.projectId]?.clientId ?? '';

  ({String client, String project, String task}) _scope(
    TimesheetDestination d,
  ) => switch (d) {
    ExistingTaskDestination(:final taskId) => (
      client: _tasks[taskId] == null ? '' : _clientOfTask(_tasks[taskId]!),
      project: _tasks[taskId]?.projectId ?? '',
      task: taskId,
    ),
    NewTaskDestination(:final clientId, :final projectId) => (
      client: clientId.isNotEmpty
          ? clientId
          : _projects[projectId]?.clientId ?? '',
      project: projectId,
      task: '',
    ),
  };

  /// Ordered by tier, each destination once at its best tier, and a broad
  /// candidate dropped where a more specific one agrees with it: a client
  /// under one of its projects or tasks, a project under one of its tasks.
  /// The specific one keeps the better tier of the two.
  List<DraftCandidate> _collapse(List<DraftCandidate> found) {
    found.sort(_byTier);
    final byKey = <String, DraftCandidate>{};
    for (final c in found) {
      byKey.putIfAbsent(c.destination.key, () => c);
    }
    final list = byKey.values.toList();
    bool covers(TimesheetDestination broad, TimesheetDestination narrow) {
      if (broad.key == narrow.key) return false;
      final b = _scope(broad);
      final n = _scope(narrow);
      if (b.task.isNotEmpty || b.client.isEmpty || b.client != n.client) {
        return false;
      }
      if (b.project.isEmpty) return n.project.isNotEmpty || n.task.isNotEmpty;
      return b.project == n.project && n.task.isNotEmpty;
    }

    final out = <DraftCandidate>[];
    for (final c in list) {
      final narrower = list
          .where((o) => covers(c.destination, o.destination))
          .toList();
      if (narrower.isNotEmpty) continue;
      // The best tier among this one and every broader one it stands for.
      var best = c;
      for (final o in list) {
        if (covers(o.destination, c.destination) &&
            o.reason.tier.index < best.reason.tier.index) {
          best = DraftCandidate(c.destination, o.reason, score: c.score);
        }
      }
      out.add(best);
    }
    return out..sort(_byTier);
  }
}

final _domainRe = RegExp(
  r'(?:^|[\s@(<"/])((?:[a-z0-9-]+\.)+[a-z]{2,})(?=$|[\s>)",:;/])',
);

/// Where the part of [domain] after its next dot starts, or -1.
int _nextLabel(String domain, int from) {
  final dot = domain.indexOf('.', from);
  return dot < 0 ? -1 : dot + 1;
}

/// The runs of word characters in [text], as [_hasWord] sees them.
Iterable<String> _wordsOf(String text) sync* {
  var from = -1;
  for (var i = 0; i <= text.length; i++) {
    final word = i < text.length && _isWordChar(text.codeUnitAt(i));
    if (word && from < 0) from = i;
    if (!word && from >= 0) {
      yield text.substring(from, i);
      from = -1;
    }
  }
}

/// Things by the rarest word of each of their names: a text that holds a name
/// ([_hasWord]) has every word of it, and a word all of them share ("Project
/// 12", "Project 13") would tell nothing apart. Only which to try; the caller
/// still asks.
class _WordIndex<T> {
  _WordIndex(Iterable<(T, List<String>)> named) {
    final words = [
      for (final (item, names) in named)
        if (names.isNotEmpty)
          (item, [for (final n in names) _wordsOf(n.toLowerCase()).toSet()]),
    ];
    final uses = <String, int>{};
    for (final (_, names) in words) {
      for (final w in names.expand((n) => n)) {
        uses[w] = (uses[w] ?? 0) + 1;
      }
    }
    for (final (i, (item, names)) in words.indexed) {
      _items.add(item);
      for (final name in names) {
        if (name.isEmpty) {
          _always.add(i);
          continue;
        }
        final rarest = name.reduce((a, b) => uses[b]! < uses[a]! ? b : a);
        (_byWord[rarest] ??= []).add(i);
      }
    }
  }

  final _items = <T>[];
  final _byWord = <String, List<int>>{};

  /// Named without a word character.
  final _always = <int>[];

  /// Those that may be named in a text of [words], in their own order.
  Iterable<T> near(Set<String> words) => ({
    ..._always,
    for (final w in words) ...?_byWord[w],
  }.toList()..sort()).map((i) => _items[i]);
}

bool _hasWord(String hay, String needle) {
  if (needle.isEmpty) return false;
  var from = 0;
  while (true) {
    final i = hay.indexOf(needle, from);
    if (i < 0) return false;
    final end = i + needle.length;
    final beforeOk = i == 0 || !_isWordChar(hay.codeUnitAt(i - 1));
    final afterOk = end == hay.length || !_isWordChar(hay.codeUnitAt(end));
    if (beforeOk && afterOk) return true;
    from = i + 1;
  }
}

bool _isWordChar(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5a) ||
    (c >= 0x61 && c <= 0x7a) ||
    c == 0x5f ||
    c > 0x7f;

/// Idle and away of ten minutes or more, across records, less covered time.
List<AwaySpan> _awayOf(
  List<ActivityRecord> records,
  List<TimeSpan> covered,
  DateTime now,
  _Matcher matcher,
) {
  AwaySpan awayOf(TimeSpan span, ActivityEvent? event) => AwaySpan(
    start: span.start,
    end: span.end,
    event: event,
    wholeEvent:
        event != null &&
        records.any(
          (r) =>
              r.event?.key == event.key &&
              !span.start.isAfter(r.start) &&
              !span.end.isBefore(r.end),
        ),
    destination: event == null
        ? null
        : matcher
              .match(
                ActivityRecord(
                  appId: kCalendarAppId,
                  appName: '',
                  event: event,
                  start: span.start,
                  end: span.end,
                ),
              )
              .candidates
              .firstOrNull
              ?.destination,
  );
  final gaps = <({TimeSpan span, ActivityEvent? event})>[];
  for (final r in records) {
    for (final g in workedGapsOf(r)) {
      final end = g.end.isAfter(now) ? now : g.end;
      if (end.isAfter(g.start)) {
        gaps.add((span: (start: g.start, end: end), event: r.event));
      }
    }
  }
  final merged = <({TimeSpan span, ActivityEvent? event})>[];
  for (final g in gaps..sort((a, b) => a.span.start.compareTo(b.span.start))) {
    if (merged.isNotEmpty && !g.span.start.isAfter(merged.last.span.end)) {
      final last = merged.removeLast();
      merged.add((
        span: (
          start: last.span.start,
          end: g.span.end.isAfter(last.span.end) ? g.span.end : last.span.end,
        ),
        event: last.event ?? g.event,
      ));
    } else {
      merged.add(g);
    }
  }
  return [
    for (final g in merged)
      for (final piece in subtractSpans([g.span], covered))
        if (piece.end.difference(piece.start) >= kAwayMinLength)
          awayOf(piece, g.event ?? _eventDuring(records, piece)),
  ];
}

ActivityEvent? _eventDuring(List<ActivityRecord> records, TimeSpan span) {
  for (final r in records) {
    if (r.event != null &&
        r.start.isBefore(span.end) &&
        r.end.isAfter(span.start)) {
      return r.event;
    }
  }
  return null;
}

/// [spans] sorted and merged where they overlap or touch.
List<TimeSpan> unionSpans(List<TimeSpan> spans) {
  final sorted = [
    for (final s in spans)
      if (s.end.isAfter(s.start)) s,
  ]..sort((a, b) => a.start.compareTo(b.start));
  final out = <TimeSpan>[];
  for (final s in sorted) {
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

/// [from] less every span in [cut].
List<TimeSpan> subtractSpans(List<TimeSpan> from, List<TimeSpan> cut) {
  var out = from;
  for (final c in cut) {
    final next = <TimeSpan>[];
    for (final s in out) {
      if (!c.end.isAfter(s.start) || !c.start.isBefore(s.end)) {
        next.add(s);
        continue;
      }
      if (c.start.isAfter(s.start)) next.add((start: s.start, end: c.start));
      if (c.end.isBefore(s.end)) next.add((start: c.end, end: s.end));
    }
    out = next;
  }
  return out;
}

/// [span] in parts, none crossing one of [cuts].
List<TimeSpan> _cutAt(TimeSpan span, List<DateTime> cuts) {
  final inside = [
    for (final c in cuts)
      if (c.isAfter(span.start) && c.isBefore(span.end)) c,
  ]..sort();
  var from = span.start;
  return [
    for (final c in inside) (start: from, end: from = c),
    (start: from, end: span.end),
  ];
}

/// Approved entries the server's rounding made longer: by task (blank: any),
/// start and stored end, in milliseconds, the end that was approved.
typedef RoundedUp = Map<(String, int, int), DateTime>;

/// Where [taskId]'s [e] ends, less what the server rounded it up over
/// ([RoundedUp]).
DateTime? approvedStopOf(String taskId, TimeEntry e, RoundedUp rounded) {
  final start = e.start, stop = e.stop;
  if (start == null || stop == null || rounded.isEmpty) return stop;
  final from = start.millisecondsSinceEpoch, to = stop.millisecondsSinceEpoch;
  return rounded[(taskId, from, to)] ?? rounded[('', from, to)] ?? stop;
}

/// The time [tasks] hold, a running timer to [now]; bookings left out. An
/// entry among [rounded] is as long as was approved: the rest may be another's.
List<TimeSpan> loggedSpansOf(
  Iterable<Task> tasks, {
  required DateTime now,
  RoundedUp rounded = const {},
}) => [
  for (final t in tasks)
    for (final e in t.timeLog)
      if (e.start case final start?
          when !isTimeEntryBooking(e, now: now, dueDate: t.dueDate))
        (
          start: start,
          end:
              approvedStopOf(t.id, e, rounded) ??
              (now.isAfter(start) ? now : start),
        ),
];

/// Whether [a] and [b] share a second or more: times are kept to the second,
/// so less is rounding.
bool spansOverlap(TimeSpan a, TimeSpan b) {
  final from = a.start.isAfter(b.start) ? a.start : b.start;
  final to = a.end.isBefore(b.end) ? a.end : b.end;
  return to.difference(from) >= const Duration(seconds: 1);
}

/// Whether any of [spans] lies between [from] and [to].
bool _anyWithin(List<TimeSpan> spans, DateTime from, DateTime to) =>
    spans.any((s) => s.start.isBefore(to) && s.end.isAfter(from));
