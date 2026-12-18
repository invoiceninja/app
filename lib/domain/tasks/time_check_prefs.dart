import 'dart:convert';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/utils/date_ranges.dart';

/// Time check's settings and the entries the user marked as right
/// (docs/time-audit.md § The Time check settings are device preferences).

/// Time check's screens (the panel, the marks, the phone's list and its
/// settings card) stay hidden until all of them are built and reviewed; the
/// one switch to lift.
const bool kTimeCheckShipped = false;

/// The "Flag entries longer than" choices, in hours.
const kTimeCheckLongChoices = <int>[8, 10, 12, 16];

/// The most "Looks right" marks kept per company: the oldest go first.
const kTimeCheckDismissedMax = 500;

/// What Time check looks at: the panel's range menu.
enum TimeCheckRange {
  thisWeek,
  last14Days,
  thisMonth,
  lastMonth;

  /// Sentence case, as a menu item reads (the Transifex `this_month` is a
  /// Title Case filter label).
  String get labelKey => 'time_check_range_$name';

  static TimeCheckRange? parse(Object? name) {
    for (final r in values) {
      if (r.name == name) return r;
    }
    return null;
  }

  /// The inclusive local days [today] falls in for this range.
  ({Date from, Date to}) bounds(Date today, {int firstDayOfWeek = 0}) =>
      switch (this) {
        TimeCheckRange.thisWeek => (
          from: startOfWeek(today, firstDayOfWeek),
          to: today,
        ),
        TimeCheckRange.last14Days => (from: today.addDays(-13), to: today),
        TimeCheckRange.thisMonth => (
          from: Date(today.year, today.month, 1),
          to: today,
        ),
        TimeCheckRange.lastMonth => () {
          final last = Date(today.year, today.month, 1).addDays(-1);
          return (from: Date(last.year, last.month, 1), to: last);
        }(),
      };
}

/// Device Settings → Time Tracking → Time check, and the panel's range.
class TimeCheckPrefs {
  const TimeCheckPrefs({
    this.enabled = true,
    this.longHours = 10,
    this.range = TimeCheckRange.last14Days,
  });

  /// "Check my time": on until the user turns it off.
  final bool enabled;

  /// One of [kTimeCheckLongChoices].
  final int longHours;

  final TimeCheckRange range;

  Duration get longEntry => Duration(hours: longHours);

  /// Lenient: a missing or broken value is the defaults, and a choice the
  /// app no longer offers is its default.
  factory TimeCheckPrefs.decode(String? raw) {
    if (raw == null || raw.isEmpty) return const TimeCheckPrefs();
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return const TimeCheckPrefs();
      final hours = map['longHours'];
      return TimeCheckPrefs(
        enabled: map['enabled'] is bool ? map['enabled'] as bool : true,
        longHours: hours is num && kTimeCheckLongChoices.contains(hours.toInt())
            ? hours.toInt()
            : 10,
        range: TimeCheckRange.parse(map['range']) ?? TimeCheckRange.last14Days,
      );
    } on FormatException {
      return const TimeCheckPrefs();
    }
  }

  String encode() => jsonEncode({
    'enabled': enabled,
    'longHours': longHours,
    'range': range.name,
  });

  TimeCheckPrefs copyWith({
    bool? enabled,
    int? longHours,
    TimeCheckRange? range,
  }) => TimeCheckPrefs(
    enabled: enabled ?? this.enabled,
    longHours: longHours ?? this.longHours,
    range: range ?? this.range,
  );
}

/// The issues marked "Looks right", by company, each the
/// `TimeAuditIssue.key` it was given: an edit to one of its entries makes a
/// new key, so the issue comes back. Oldest first.
class TimeCheckDismissals {
  const TimeCheckDismissals(this.byCompany);

  static const empty = TimeCheckDismissals({});

  final Map<String, List<String>> byCompany;

  factory TimeCheckDismissals.decode(String? raw) {
    if (raw == null || raw.isEmpty) return empty;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return empty;
      return TimeCheckDismissals({
        for (final e in map.entries)
          if (e.key is String && e.value is List)
            e.key as String: [
              for (final k in e.value as List)
                if (k is String) k,
            ],
      });
    } on FormatException {
      return empty;
    }
  }

  String encode() => jsonEncode(byCompany);

  Set<String> of(String companyId) => {...?byCompany[companyId]};

  /// With [key] marked for [companyId], dropping the oldest past
  /// [kTimeCheckDismissedMax].
  TimeCheckDismissals add(String companyId, String key) {
    final list = [
      for (final k in byCompany[companyId] ?? const <String>[])
        if (k != key) k,
      key,
    ];
    final kept = list.length > kTimeCheckDismissedMax
        ? list.sublist(list.length - kTimeCheckDismissedMax)
        : list;
    return TimeCheckDismissals({...byCompany, companyId: kept});
  }

  TimeCheckDismissals remove(String companyId, String key) =>
      TimeCheckDismissals({
        ...byCompany,
        companyId: [
          for (final k in byCompany[companyId] ?? const <String>[])
            if (k != key) k,
        ],
      });

  /// "Show again": every mark of [companyId] gone.
  TimeCheckDismissals clear(String companyId) =>
      TimeCheckDismissals({...byCompany}..remove(companyId));
}
