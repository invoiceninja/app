import 'dart:convert';

import 'package:admin/domain/tasks/auto_timesheets_privacy.dart'
    show isExcludedApp;

/// Automatic timesheets: where a draft's time goes, and what the user has
/// taught the drafts — the rules they set and the choices they made
/// (docs/automatic-timesheets.md § Rules and learned choices are a device
/// preference, not the activity table).
///
/// Kept per company in one account-scoped device preference
/// (`DevicePrefKeys.autoTimesheetsLearning`), never in the activity table: a
/// choice has to outlive the 30-day record it was made from.

/// A learned choice unused this long expires: it names a title the user
/// worked on, and a choice nobody has needed in three months is a record
/// kept for nothing.
const kLearnedChoiceExpiry = Duration(days: 90);

/// Where a draft's time goes when it is approved.
sealed class TimesheetDestination {
  const TimesheetDestination();

  /// The same destination, whatever its name: what adjacent spans merge by.
  String get key;

  Map<String, Object> toJson();

  static TimesheetDestination? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final t = raw['t'];
    if (t is String && t.isNotEmpty) return ExistingTaskDestination(t);
    final c = raw['c'];
    final p = raw['p'];
    final n = raw['n'];
    if (c is String && (c.isNotEmpty || (p is String && p.isNotEmpty))) {
      return NewTaskDestination(
        clientId: c,
        projectId: p is String ? p : '',
        name: n is String ? n : '',
      );
    }
    return null;
  }
}

/// Appended to a task that exists.
class ExistingTaskDestination extends TimesheetDestination {
  const ExistingTaskDestination(this.taskId);

  final String taskId;

  @override
  String get key => 'task:$taskId';

  @override
  Map<String, Object> toJson() => {'t': taskId};

  @override
  bool operator ==(Object other) =>
      other is ExistingTaskDestination && other.taskId == taskId;

  @override
  int get hashCode => taskId.hashCode;

  @override
  String toString() => key;
}

/// A new task under a client and, optionally, one of its projects, named
/// from the draft ([name], editable before Approve).
class NewTaskDestination extends TimesheetDestination {
  const NewTaskDestination({
    required this.clientId,
    this.projectId = '',
    this.name = '',
  });

  final String clientId;
  final String projectId;
  final String name;

  /// One new task per client + project: the name does not split a draft.
  @override
  String get key => 'new:$clientId|$projectId';

  NewTaskDestination named(String name) =>
      NewTaskDestination(clientId: clientId, projectId: projectId, name: name);

  @override
  Map<String, Object> toJson() => {'c': clientId, 'p': projectId, 'n': name};

  @override
  bool operator ==(Object other) =>
      other is NewTaskDestination &&
      other.clientId == clientId &&
      other.projectId == projectId &&
      other.name == name;

  @override
  int get hashCode => Object.hash(clientId, projectId, name);

  @override
  String toString() => '$key:$name';
}

/// The part of a window title that names the work: the document, page or
/// subject, before the app's own decoration ("logo_v3.ai @ 66% (RGB/Preview)"
/// → "logo_v3.ai"; "Homepage redesign – Figma" → "homepage redesign").
/// Lowercased; `''` for no title. What learned choices and history key on.
String activityTitleKey(String? title) {
  if (title == null) return '';
  var t = title.trim().toLowerCase();
  t = t.replaceFirst(RegExp(r'^[●•*]\s*'), '');
  for (final sep in const [' — ', ' – ', ' - ', ' | ', ' · ', ' @ ']) {
    final i = t.indexOf(sep);
    if (i > 0) t = t.substring(0, i);
  }
  t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length > 80 ? t.substring(0, 80) : t;
}

/// A rule the user set ("Next time…" ticked): an app, a phrase in the title
/// or meeting, or both, always going to [destination] — or never drafted
/// when [notWork].
class TimesheetRule {
  const TimesheetRule({
    required this.id,
    this.appId = '',
    this.contains = '',
    this.destination,
    this.notWork = false,
  });

  final String id;

  /// Matches this app only; `''` for any app.
  final String appId;

  /// Matches a title or meeting holding this phrase (any case); `''` for any.
  final String contains;
  final TimesheetDestination? destination;
  final bool notWork;

  bool get isValid =>
      (appId.isNotEmpty || contains.isNotEmpty) &&
      (notWork || destination != null);

  /// Whether the rule covers the app [appId] showing [texts].
  bool matches(String appId, Iterable<String> texts) {
    if (!isValid) return false;
    if (this.appId.isNotEmpty && this.appId != appId) return false;
    if (contains.isEmpty) return true;
    final needle = contains.toLowerCase();
    return texts.any((t) => t.toLowerCase().contains(needle));
  }

  Map<String, Object> toJson() => {
    'id': id,
    if (appId.isNotEmpty) 'app': appId,
    if (contains.isNotEmpty) 'has': contains,
    if (notWork) 'not_work': true,
    if (destination case final d? when !notWork) 'to': d.toJson(),
  };

  static TimesheetRule? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    final app = raw['app'];
    final has = raw['has'];
    final rule = TimesheetRule(
      id: id,
      appId: app is String ? app : '',
      contains: has is String ? has : '',
      notWork: raw['not_work'] == true,
      destination: TimesheetDestination.fromJson(raw['to']),
    );
    return rule.isValid ? rule : null;
  }
}

/// A choice the user made in review: this app with this title key went to
/// [destination], [count] times, last at [lastUsed].
class LearnedChoice {
  const LearnedChoice({
    required this.appId,
    required this.titleKey,
    required this.destination,
    required this.count,
    required this.lastUsed,
  });

  final String appId;
  final String titleKey;
  final TimesheetDestination destination;
  final int count;
  final DateTime lastUsed;

  /// Unused for [kLearnedChoiceExpiry]: it no longer counts, and goes at the
  /// next write.
  bool isExpired(DateTime now) =>
      now.difference(lastUsed) >= kLearnedChoiceExpiry;

  Map<String, Object> toJson() => {
    'app': appId,
    'key': titleKey,
    'to': destination.toJson(),
    'n': count,
    'at': lastUsed.millisecondsSinceEpoch,
  };

  static LearnedChoice? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final app = raw['app'];
    final key = raw['key'];
    final to = TimesheetDestination.fromJson(raw['to']);
    final n = raw['n'];
    final at = raw['at'];
    if (app is! String || app.isEmpty || key is! String || to == null) {
      return null;
    }
    return LearnedChoice(
      appId: app,
      titleKey: key,
      destination: to,
      count: n is int && n > 0 ? n : 1,
      lastUsed: DateTime.fromMillisecondsSinceEpoch(
        at is int ? at : 0,
        isUtc: true,
      ),
    );
  }
}

/// One company's rules and learned choices.
class TimesheetLearning {
  const TimesheetLearning({this.rules = const [], this.learned = const []});

  /// The most learned choices kept per company: the least recently used go.
  static const maxLearned = 200;

  final List<TimesheetRule> rules;
  final List<LearnedChoice> learned;

  /// The learned choice for [appId] showing [titleKey], if any — and, given
  /// [now], only one used within [kLearnedChoiceExpiry].
  LearnedChoice? choiceFor(String appId, String titleKey, {DateTime? now}) {
    for (final c in learned) {
      if (c.appId == appId && c.titleKey == titleKey) {
        return now != null && c.isExpired(now) ? null : c;
      }
    }
    return null;
  }

  /// These choices less those unused since [kLearnedChoiceExpiry].
  TimesheetLearning withoutExpired(DateTime now) => TimesheetLearning(
    rules: rules,
    learned: [
      for (final c in learned)
        if (!c.isExpired(now)) c,
    ],
  );

  /// Remember that the user sent [appId] with [titleKey] to [destination]. A
  /// different destination for the same key replaces the old one.
  TimesheetLearning learn({
    required String appId,
    required String titleKey,
    required TimesheetDestination destination,
    required DateTime at,
  }) {
    if (appId.isEmpty) return this;
    final old = choiceFor(appId, titleKey);
    final next = LearnedChoice(
      appId: appId,
      titleKey: titleKey,
      destination: destination,
      count: old != null && old.destination.key == destination.key
          ? old.count + 1
          : 1,
      lastUsed: at,
    );
    final rest = [
      for (final c in learned)
        if (!(c.appId == appId && c.titleKey == titleKey) && !c.isExpired(at))
          c,
    ]..sort((a, b) => b.lastUsed.compareTo(a.lastUsed));
    return TimesheetLearning(
      rules: rules,
      learned: [next, ...rest.take(maxLearned - 1)],
    );
  }

  TimesheetLearning withRule(TimesheetRule rule) => TimesheetLearning(
    rules: [
      for (final r in rules)
        if (r.id != rule.id) r,
      rule,
    ],
    learned: learned,
  );

  TimesheetLearning withoutRule(String id) => TimesheetLearning(
    rules: [
      for (final r in rules)
        if (r.id != id) r,
    ],
    learned: learned,
  );

  Map<String, Object> toJson() => {
    'rules': [for (final r in rules) r.toJson()],
    'learned': [for (final c in learned) c.toJson()],
  };

  static TimesheetLearning fromJson(Object? raw) {
    if (raw is! Map) return const TimesheetLearning();
    final rules = raw['rules'];
    final learned = raw['learned'];
    return TimesheetLearning(
      rules: [
        if (rules is List)
          for (final r in rules)
            if (TimesheetRule.fromJson(r) case final rule?) rule,
      ],
      learned: [
        if (learned is List)
          for (final c in learned)
            if (LearnedChoice.fromJson(c) case final choice?) choice,
      ],
    );
  }
}

/// Every company's [TimesheetLearning]: the preference's value.
class TimesheetLearningStore {
  const TimesheetLearningStore([this.byCompany = const {}]);

  final Map<String, TimesheetLearning> byCompany;

  TimesheetLearning of(String companyId) =>
      byCompany[companyId] ?? const TimesheetLearning();

  /// Every company's rules, and no learned choices: "Delete everything
  /// recorded" (`LocalDataDisposer.forgetRecordedActivity`).
  TimesheetLearningStore withoutLearned() => TimesheetLearningStore({
    for (final e in byCompany.entries)
      if (e.value.rules.isNotEmpty)
        e.key: TimesheetLearning(rules: e.value.rules),
  });

  /// Every company's learned choices less those made for the app [appId] (or
  /// an id under it): the user excluded it.
  TimesheetLearningStore withoutApp(String appId) => TimesheetLearningStore({
    for (final e in byCompany.entries)
      e.key: TimesheetLearning(
        rules: e.value.rules,
        learned: [
          for (final c in e.value.learned)
            if (!isExcludedApp(c.appId, [appId])) c,
        ],
      ),
  });

  /// Every company's learned choices less those unused since
  /// [kLearnedChoiceExpiry] before [now].
  TimesheetLearningStore withoutExpired(DateTime now) => TimesheetLearningStore(
    {for (final e in byCompany.entries) e.key: e.value.withoutExpired(now)},
  );

  TimesheetLearningStore withCompany(
    String companyId,
    TimesheetLearning learning,
  ) => TimesheetLearningStore({...byCompany, companyId: learning});

  String encode() =>
      jsonEncode({for (final e in byCompany.entries) e.key: e.value.toJson()});

  /// The store in [raw]; empty for none or anything unreadable.
  static TimesheetLearningStore decode(String? raw) {
    if (raw == null || raw.isEmpty) return const TimesheetLearningStore();
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return const TimesheetLearningStore();
      return TimesheetLearningStore({
        for (final e in json.entries)
          if (e.key is String)
            e.key as String: TimesheetLearning.fromJson(e.value),
      });
    } catch (_) {
      return const TimesheetLearningStore();
    }
  }
}
