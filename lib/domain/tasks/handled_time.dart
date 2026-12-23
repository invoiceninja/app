import 'dart:convert';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';

/// The longest a day's record can be kept, so the longest its [HandledTime]
/// can matter.
const int kHandledTimeKeptDays = 91;

/// An entry an approval made that the server stores longer than was approved
/// (`TaskRounding.stored`), its times in milliseconds.
typedef RoundedMark = ({
  String taskId,
  int start,
  int end,
  int stored,
  RoundedSeen seen,
});

/// What an approval saved on one task, so its time can come back where that
/// save never held: refused by the server and discarded, or deleted. The
/// [entries] as saved are not the [spans] approved: rounding joins, shortens
/// and moves them. Once [lost], the time is drafted again and asked about, as
/// the entry may only have been moved, to another time or task.
typedef ApprovedMark = ({
  String companyId,
  String taskId,
  List<TimeSpan> entries,
  List<TimeSpan> spans,
  bool lost,
});

/// How a drafting pass last saw a [RoundedMark]'s entry.
enum RoundedSeen {
  /// Not yet: the tasks it had can be from before the approval.
  not,

  /// As it was approved, on its way to the server.
  approved,

  /// As the server stored it. From then on an unsynced task that has it so is
  /// one the user changed something else of.
  stored,
}

/// The time this device has already dealt with, by day: approved into an
/// entry, or marked "Not work" for that day (docs/automatic-timesheets.md
/// § Time dealt with once is never drafted again). Times only, and the task
/// an approval saved them on: no app and no title.
///
/// Every company's drafts leave it out. The entries alone would not do: the
/// server may round one shorter, and another company's are not looked at.
class HandledTime {
  const HandledTime([
    this._byDay = const {},
    this._rounded = const {},
    this._approved = const {},
  ]);

  final Map<String, List<TimeSpan>> _byDay;

  /// By day.
  final Map<String, List<RoundedMark>> _rounded;

  /// By day.
  final Map<String, List<ApprovedMark>> _approved;

  List<ApprovedMark> approvedOn(Date day) => _approved[day.toIso()] ?? const [];

  /// Less the time of [spans], drafted [from] a mark whose entries [gone] are
  /// on its task, now [taskId], no more. They become one that is
  /// [ApprovedMark.lost].
  HandledTime released(
    Date day,
    ApprovedMark from, {
    required List<TimeSpan> gone,
    required List<TimeSpan> spans,
    String? taskId,
  }) {
    ApprovedMark part({required bool lost}) => (
      companyId: from.companyId,
      taskId: taskId ?? from.taskId,
      entries: [
        for (final e in from.entries)
          if (gone.contains(e) == lost) e,
      ],
      spans: [
        for (final s in from.spans)
          if (spans.contains(s) == lost) s,
      ],
      lost: lost,
    );
    final left = part(lost: false);
    return minus(day, spans, approved: [from]).plus(
      day,
      const [],
      approved: [
        if (left.entries.isNotEmpty && left.spans.isNotEmpty) left,
        part(lost: true),
      ],
    );
  }

  /// For [loggedSpansOf], so what the server rounded an approved entry up over
  /// is still there to review.
  RoundedUp get roundedUp => {
    for (final day in _rounded.values)
      for (final m in day)
        // Until the task made offline is known by its real id, any will do.
        (_unsynced(m.taskId) ? '' : m.taskId, m.start, m.stored): _at(m.end),
  };

  static bool _unsynced(String taskId) => taskId.startsWith('tmp_');

  /// The tasks made offline whose real ids [settled] asks for.
  Set<String> get unsyncedTasks => {
    for (final day in _rounded.values)
      for (final m in day)
        if (_unsynced(m.taskId)) m.taskId,
  };

  /// With each [RoundedMark] as [tasks] show its entry now, and dropped once
  /// that is gone or the user gave it another end: from then on it is as long
  /// as it says. Seen by the user's own unsynced change to exactly the stored
  /// end too, before the server had it. [ids]: real ids by [unsyncedTasks].
  HandledTime settled(
    Iterable<Task> tasks, {
    Map<String, String> ids = const {},
  }) {
    if (_rounded.isEmpty) return this;
    final byId = {for (final t in tasks) t.id: t};
    RoundedMark? now(RoundedMark m) {
      final id = ids[m.taskId] ?? m.taskId;
      RoundedMark as(RoundedSeen seen) => (
        taskId: id,
        start: m.start,
        end: m.end,
        stored: m.stored,
        seen: seen,
      );
      final task = byId[id];
      // Another company's, or not here yet.
      if (task == null) return as(m.seen);
      final stops = [
        for (final e in task.timeLog)
          if (e.start?.millisecondsSinceEpoch == m.start)
            e.stop?.millisecondsSinceEpoch,
      ];
      if (stops.contains(m.stored)) {
        return task.isDirty && m.seen != RoundedSeen.stored
            ? null
            : as(RoundedSeen.stored);
      }
      if (stops.contains(m.end)) {
        return as(m.seen == RoundedSeen.not ? RoundedSeen.approved : m.seen);
      }
      return stops.isEmpty && m.seen == RoundedSeen.not ? as(m.seen) : null;
    }

    final kept = {
      for (final MapEntry(key: day, value: marks) in _rounded.entries)
        day: [for (final m in marks) ?now(m)],
    }..removeWhere((_, marks) => marks.isEmpty);
    return HandledTime(_byDay, kept, _approved);
  }

  List<TimeSpan> on(Date day) => _byDay[day.toIso()] ?? const [];

  /// What can touch [day]: a span may run past midnight.
  List<TimeSpan> near(Date day) => [
    for (final d in [day.addDays(-1), day, day.addDays(1)]) ...on(d),
  ];

  /// All of it on [day] and after.
  List<TimeSpan> from(Date day) => [
    for (final MapEntry(:key, :value) in _byDay.entries)
      if (key.compareTo(day.toIso()) >= 0) ...value,
  ];

  HandledTime plus(
    Date day,
    Iterable<TimeSpan> spans, {
    Iterable<RoundedMark> rounded = const [],
    Iterable<ApprovedMark> approved = const [],
  }) => _with(
    day,
    [...on(day), for (final s in spans) handledSpan(s)],
    [...?_rounded[day.toIso()], ...rounded],
    [
      ...approvedOn(day),
      for (final m in approved)
        (
          companyId: m.companyId,
          taskId: m.taskId,
          entries: [...m.entries.map(handledSpan)],
          spans: [...m.spans.map(handledSpan)],
          lost: m.lost,
        ),
    ],
  );

  /// Less exactly [spans], [rounded] and [approved], as [plus] added them.
  HandledTime minus(
    Date day,
    Iterable<TimeSpan> spans, {
    Iterable<RoundedMark> rounded = const [],
    Iterable<ApprovedMark> approved = const [],
  }) {
    final left = [...on(day)];
    final marks = [...approvedOn(day)];
    for (final s in spans) {
      left.remove(handledSpan(s));
    }
    for (final a in approved) {
      // By its time: its task may have synced since, and part of it be lost.
      final i = marks.indexWhere(
        (m) =>
            m.companyId == a.companyId &&
            m.lost == a.lost &&
            {...a.spans.map(handledSpan)}.containsAll(m.spans),
      );
      if (i >= 0) marks.removeAt(i);
    }
    final up = [...?_rounded[day.toIso()]];
    for (final r in rounded) {
      // Its task may have synced since, and it may have been seen.
      final i = up.indexWhere(
        (m) =>
            m.start == r.start &&
            m.end == r.end &&
            m.stored == r.stored &&
            (m.taskId == r.taskId || _unsynced(r.taskId)),
      );
      if (i >= 0) up.removeAt(i);
    }
    return _with(day, left, up, marks);
  }

  HandledTime _with(
    Date day,
    List<TimeSpan> spans,
    List<RoundedMark> rounded,
    List<ApprovedMark> approved,
  ) => HandledTime(
    {
      for (final e in _byDay.entries)
        if (e.key != day.toIso()) e.key: e.value,
      if (spans.isNotEmpty) day.toIso(): spans,
    },
    {
      for (final e in _rounded.entries)
        if (e.key != day.toIso()) e.key: e.value,
      if (rounded.isNotEmpty) day.toIso(): rounded,
    },
    {
      for (final e in _approved.entries)
        if (e.key != day.toIso()) e.key: e.value,
      if (approved.isNotEmpty) day.toIso(): approved,
    },
  );

  HandledTime since(Date oldest) => HandledTime(
    {
      for (final e in _byDay.entries)
        if (e.key.compareTo(oldest.toIso()) >= 0) e.key: e.value,
    },
    {
      for (final e in _rounded.entries)
        if (e.key.compareTo(oldest.toIso()) >= 0) e.key: e.value,
    },
    {
      for (final e in _approved.entries)
        if (e.key.compareTo(oldest.toIso()) >= 0) e.key: e.value,
    },
  );

  /// A day's pairs are time dealt with, its fives entries rounded up, and its
  /// maps what an approval saved.
  String encode() => _byDay.isEmpty && _rounded.isEmpty && _approved.isEmpty
      ? ''
      : jsonEncode({
          for (final day in {
            for (final e in _byDay.entries)
              if (e.value.isNotEmpty) e.key,
            ..._rounded.keys,
            ..._approved.keys,
          })
            day: [
              for (final s in _byDay[day] ?? const <TimeSpan>[])
                [s.start.millisecondsSinceEpoch, s.end.millisecondsSinceEpoch],
              for (final m in _rounded[day] ?? const <RoundedMark>[])
                [m.start, m.end, m.stored, m.taskId, m.seen.index],
              for (final m in _approved[day] ?? const <ApprovedMark>[])
                {
                  'c': m.companyId,
                  't': m.taskId,
                  'e': _times(m.entries),
                  's': _times(m.spans),
                  if (m.lost) 'l': 1,
                },
            ],
        });

  static HandledTime decode(String raw) {
    if (raw.isEmpty) return const HandledTime();
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return const HandledTime();
      final days = {
        for (final e in json.entries)
          if (e.key case final String day when Date.tryParse(day) != null)
            if (e.value case final List<Object?> spans) day: spans,
      };
      return HandledTime(
        {
          for (final MapEntry(key: day, value: spans) in days.entries)
            day: [
              for (final s in spans)
                if (s case [final int a, final int b] when a < b)
                  (start: _at(a), end: _at(b)),
            ],
        },
        {
          for (final MapEntry(key: day, value: spans) in days.entries)
            if (spans.any((s) => s is List && s.length == 5))
              day: [
                for (final s in spans)
                  if (s case [
                    final int a,
                    final int b,
                    final int c,
                    final String task,
                    final int seen,
                  ] when a < b && b < c)
                    (
                      taskId: task,
                      start: a,
                      end: b,
                      stored: c,
                      seen:
                          RoundedSeen.values.elementAtOrNull(seen) ??
                          RoundedSeen.not,
                    ),
              ],
        },
        {
          for (final MapEntry(key: day, value: spans) in days.entries)
            if (spans.any((s) => s is Map))
              day: [
                for (final s in spans)
                  if (s case {
                    'c': final String company,
                    't': final String task,
                    'e': final List<Object?> entries,
                    's': final List<Object?> approved,
                  })
                    (
                      companyId: company,
                      taskId: task,
                      entries: _spans(entries),
                      spans: _spans(approved),
                      lost: s['l'] == 1,
                    ),
              ],
        },
      );
    } on FormatException {
      return const HandledTime();
    }
  }

  static List<List<int>> _times(List<TimeSpan> spans) => [
    for (final s in spans)
      [s.start.millisecondsSinceEpoch, s.end.millisecondsSinceEpoch],
  ];

  static List<TimeSpan> _spans(List<Object?> json) => [
    for (final s in json)
      if (s case [final int a, final int b]) (start: _at(a), end: _at(b)),
  ];

  static DateTime _at(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
}

/// [s] as [HandledTime] stores it, so what was added is found again.
TimeSpan handledSpan(TimeSpan s) => (
  start: HandledTime._at(s.start.millisecondsSinceEpoch),
  end: HandledTime._at(s.end.millisecondsSinceEpoch),
);
