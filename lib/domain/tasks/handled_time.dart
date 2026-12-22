import 'dart:convert';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';

/// The longest a day's record can be kept, so the longest its [HandledTime]
/// can matter.
const int kHandledTimeKeptDays = 91;

/// The time this device has already dealt with, by day: approved into an
/// entry, or marked "Not work" for that day (docs/automatic-timesheets.md
/// § Time dealt with once is never drafted again). Times only: no app, title,
/// task or company.
///
/// Every company's drafts leave it out. The entries alone would not do: the
/// server may round one shorter, and another company's are not looked at.
class HandledTime {
  const HandledTime([this._byDay = const {}, this._rounded = const {}]);

  final Map<String, List<TimeSpan>> _byDay;

  /// The entries approvals made that the server stores longer than was
  /// approved, by day: start, approved end, stored end, in milliseconds.
  final Map<String, List<(int, int, int)>> _rounded;

  /// For [loggedSpansOf], so what the server rounded an approved entry up over
  /// is still there to review.
  RoundedUp get roundedUp => {
    for (final day in _rounded.values)
      for (final (start, end, stored) in day) (start, stored): _at(end),
  };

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
    Iterable<(int, int, int)> rounded = const [],
  }) => _with(
    day,
    [...on(day), for (final s in spans) handledSpan(s)],
    [...?_rounded[day.toIso()], ...rounded],
  );

  /// Less exactly [spans] and [rounded], as [plus] added them.
  HandledTime minus(
    Date day,
    Iterable<TimeSpan> spans, {
    Iterable<(int, int, int)> rounded = const [],
  }) {
    final left = [...on(day)];
    for (final s in spans) {
      left.remove(handledSpan(s));
    }
    final up = [...?_rounded[day.toIso()]];
    rounded.forEach(up.remove);
    return _with(day, left, up);
  }

  HandledTime _with(
    Date day,
    List<TimeSpan> spans,
    List<(int, int, int)> rounded,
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
  );

  /// A day's pairs are time dealt with, its threes entries rounded up.
  String encode() => _byDay.isEmpty && _rounded.isEmpty
      ? ''
      : jsonEncode({
          for (final day in {..._byDay.keys, ..._rounded.keys})
            day: [
              for (final s in _byDay[day] ?? const <TimeSpan>[])
                [s.start.millisecondsSinceEpoch, s.end.millisecondsSinceEpoch],
              for (final (start, end, stored)
                  in _rounded[day] ?? const <(int, int, int)>[])
                [start, end, stored],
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
            if (spans.any((s) => s is List && s.length == 3))
              day: [
                for (final s in spans)
                  if (s case [
                    final int a,
                    final int b,
                    final int c,
                  ] when a < b && b < c)
                    (a, b, c),
              ],
        },
      );
    } on FormatException {
      return const HandledTime();
    }
  }

  static DateTime _at(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
}

/// [s] as [HandledTime] stores it, so what was added is found again.
TimeSpan handledSpan(TimeSpan s) => (
  start: HandledTime._at(s.start.millisecondsSinceEpoch),
  end: HandledTime._at(s.end.millisecondsSinceEpoch),
);
