import 'dart:math' as math;
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/quick_log.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/tasks/task_schedule.dart';

/// Quick entry in plain words: "2h acme homepage", "9-11:30 panel upgrade
/// yesterday" (docs/quick-entry.md). Deterministic: the same text and the
/// same names always read the same way, and nothing is saved before the
/// preview shows what was read.
///
/// [parseQuickEntry] reads the time words (a duration, a time range, a day,
/// not billable); [matchQuickEntry] reads the rest against the company's
/// clients, projects and tasks.

/// What a piece of the text was read as, for tinting it in the field.
enum QuickEntryPart {
  duration,
  range,
  day,
  notBillable,
  client,
  project,
  task,

  /// Left over: the description, or a new task's name.
  words,
}

/// One word of the text, where it is and what it was read as.
class QuickEntryToken {
  const QuickEntryToken(this.text, this.start, this.end, this.part);

  final String text;

  /// Offsets into the typed text.
  final int start;
  final int end;
  final QuickEntryPart part;

  QuickEntryToken as(QuickEntryPart p) => QuickEntryToken(text, start, end, p);
}

/// A time range on one day, in minutes from midnight.
typedef QuickEntryRange = ({int startMinute, int endMinute});

/// The time words of a quick entry.
class QuickEntryTime {
  const QuickEntryTime({
    required this.tokens,
    this.duration,
    this.range,
    this.day,
    this.billable = true,
  });

  final List<QuickEntryToken> tokens;
  final Duration? duration;
  final QuickEntryRange? range;

  /// Null: today.
  final Date? day;
  final bool billable;

  /// A quick entry logs time only when it says how much: otherwise the text
  /// is a search, which starts a timer.
  bool get logsTime => duration != null || range != null;

  /// The words left to match against names, in order.
  List<QuickEntryToken> get words => [
    for (final t in tokens)
      if (t.part == QuickEntryPart.words) t,
  ];
}

const _weekdays = {
  'monday': DateTime.monday,
  'mon': DateTime.monday,
  'tuesday': DateTime.tuesday,
  'tue': DateTime.tuesday,
  'tues': DateTime.tuesday,
  'wednesday': DateTime.wednesday,
  'wed': DateTime.wednesday,
  'thursday': DateTime.thursday,
  'thu': DateTime.thursday,
  'thur': DateTime.thursday,
  'thurs': DateTime.thursday,
  'friday': DateTime.friday,
  'fri': DateTime.friday,
  'saturday': DateTime.saturday,
  'sat': DateTime.saturday,
  'sunday': DateTime.sunday,
  'sun': DateTime.sunday,
};

const _notBillable = {'nb', 'nonbillable', 'non-billable', 'unbillable'};

final _hoursRe = RegExp(
  r'^(\d+(?:[.,]\d+)?)(h|hr|hrs|hour|hours)$',
  caseSensitive: false,
);
final _minutesRe = RegExp(r'^(\d+)(m|min|mins|minute|minutes)$');
final _hoursMinutesRe = RegExp(r'^(\d+)h(\d{1,2})(m|min|mins)?$');
final _colonRe = RegExp(r'^(\d{1,2}):(\d{2})$');
final _clockRe = r'(\d{1,2})(?::(\d{2}))?\s*(am|pm|a|p)?';
final _rangeRe = RegExp('^$_clockRe\\s*[-–]\\s*$_clockRe\$');
final _slashDateRe = RegExp(r'^(\d{1,2})/(\d{1,2})$');
final _plusDaysRe = RegExp(r'^([+-])(\d{1,3})$');

/// Reads the time words of [text]. [today] anchors "yesterday" and weekdays;
/// [dayFirst] reads `5/6` as 5 June (the company's date format puts the day
/// first), otherwise as May 6. Later words of a kind win over earlier ones.
QuickEntryTime parseQuickEntry(
  String text, {
  required Date today,
  bool dayFirst = false,
}) {
  final tokens = <QuickEntryToken>[];
  Duration? duration;
  QuickEntryRange? range;
  Date? day;
  var billable = true;

  for (final m in RegExp(r'\S+').allMatches(text)) {
    final raw = m[0]!;
    final w = raw.toLowerCase();
    QuickEntryPart part = QuickEntryPart.words;
    if (_readDuration(w) case final d?) {
      duration = d;
      part = QuickEntryPart.duration;
    } else if (_readRange(w) case final r?) {
      range = r;
      part = QuickEntryPart.range;
    } else if (_readDay(w, today, dayFirst) case final d?) {
      day = d;
      part = QuickEntryPart.day;
    } else if (_notBillable.contains(w)) {
      billable = false;
      part = QuickEntryPart.notBillable;
    }
    tokens.add(QuickEntryToken(raw, m.start, m.end, part));
  }
  // A range says how long, so a duration beside it is ignored: the range
  // is the more exact of the two.
  if (range != null) duration = null;
  return QuickEntryTime(
    tokens: tokens,
    duration: duration,
    range: range,
    day: day,
    billable: billable,
  );
}

Duration? _readDuration(String w) {
  if (_hoursRe.firstMatch(w) case final m?) {
    final hours = double.tryParse(m[1]!.replaceAll(',', '.'));
    if (hours == null || hours <= 0 || hours > 24) return null;
    return Duration(minutes: (hours * 60).round());
  }
  if (_minutesRe.firstMatch(w) case final m?) {
    final minutes = int.parse(m[1]!);
    if (minutes <= 0 || minutes > 24 * 60) return null;
    return Duration(minutes: minutes);
  }
  if (_hoursMinutesRe.firstMatch(w) case final m?) {
    final minutes = int.parse(m[2]!);
    if (minutes >= 60) return null;
    final d = Duration(hours: int.parse(m[1]!), minutes: minutes);
    return d > Duration.zero && d <= const Duration(hours: 24) ? d : null;
  }
  if (_colonRe.firstMatch(w) case final m?) {
    final minutes = int.parse(m[2]!);
    if (minutes >= 60) return null;
    final d = Duration(hours: int.parse(m[1]!), minutes: minutes);
    return d > Duration.zero && d <= const Duration(hours: 24) ? d : null;
  }
  return null;
}

/// `9-11:30`, `9am-11:30am`, `14:00-15:30`, `1-3pm`. Without am / pm, an end
/// at or before the start is read in the afternoon (`9-1` is 9 to 1 PM), and
/// a start without one takes the end's when that keeps it first (`1-3pm`).
QuickEntryRange? _readRange(String w) {
  final m = _rangeRe.firstMatch(w);
  if (m == null) return null;
  int? clock(String? h, String? min, String? half) {
    final hour = int.parse(h!);
    final minute = min == null ? 0 : int.parse(min);
    if (minute >= 60) return null;
    if (half == null) return hour <= 24 ? hour * 60 + minute : null;
    if (hour < 1 || hour > 12) return null;
    final pm = half.startsWith('p');
    return ((hour % 12) + (pm ? 12 : 0)) * 60 + minute;
  }

  final endHalf = m[6];
  var start = clock(m[1], m[2], m[3]);
  var end = clock(m[4], m[5], endHalf);
  if (start == null || end == null) return null;
  if (m[3] == null && endHalf != null) {
    final inherited = clock(m[1], m[2], endHalf);
    if (inherited != null && inherited < end) start = inherited;
  }
  if (endHalf == null && end <= start && end < 12 * 60) end += 12 * 60;
  if (end <= start || end > 24 * 60) return null;
  return (startMinute: start, endMinute: end);
}

Date? _readDay(String w, Date today, bool dayFirst) {
  if (w == 'today') return today;
  if (w == 'yesterday') return today.addDays(-1);
  if (_weekdays[w] case final weekday?) {
    // The last one: today, or the most recent before it.
    final back = (today.toDateTime().weekday - weekday) % 7;
    return today.addDays(-back);
  }
  if (_plusDaysRe.firstMatch(w) case final m?) {
    final n = int.parse(m[2]!);
    return today.addDays(m[1] == '-' ? -n : n);
  }
  if (_slashDateRe.firstMatch(w) case final m?) {
    final a = int.parse(m[1]!);
    final b = int.parse(m[2]!);
    final (month, dayOfMonth) = dayFirst ? (b, a) : (a, b);
    if (month < 1 || month > 12 || dayOfMonth < 1 || dayOfMonth > 31) {
      return null;
    }
    // This year, unless that is still to come: then last year's.
    var year = today.year;
    if (Date(year, month, dayOfMonth).differenceInDays(today) > 0) year--;
    // 31/4 is no day.
    if (DateTime(year, month, dayOfMonth).month != month) return null;
    return Date(year, month, dayOfMonth);
  }
  return null;
}

/// A client, project or task the words may name.
class QuickEntryName {
  const QuickEntryName({
    required this.id,
    required this.name,
    this.clientId = '',
    this.projectId = '',
    this.lastUsed,
  });

  final String id;
  final String name;

  /// A project's or a task's client; a task's project.
  final String clientId;
  final String projectId;

  /// When it was last worked on: a tie between equal matches goes to the
  /// most recent.
  final DateTime? lastUsed;
}

/// One name the words picked, and how many others matched as well.
class QuickEntryPick {
  const QuickEntryPick(this.name, {this.others = 0});

  final QuickEntryName name;

  /// Others that matched as well as [name]: the preview offers them.
  final int others;

  bool get isAmbiguous => others > 0;
}

/// What the words name.
class QuickEntryMatch {
  const QuickEntryMatch({
    required this.tokens,
    this.client,
    this.project,
    this.task,
    this.leftover = '',
  });

  /// Every token, the names' words marked with what they matched.
  final List<QuickEntryToken> tokens;
  final QuickEntryPick? client;
  final QuickEntryPick? project;
  final QuickEntryPick? task;

  /// The words no name took: the entry's description when a task matched,
  /// otherwise the new task's name.
  final String leftover;

  /// Whether saving creates a task.
  bool get createsTask => task == null;
}

/// Small words that join the others ("2h on acme"), never a description on
/// their own at either end.
const _joiners = {'on', 'for', 'at', 'in', 'to', 'with', 'of', '-', '@'};

/// Reads [time]'s words against [clients], [projects] and [tasks]: a client
/// first, then a project (of that client, if one matched), then a task (of
/// those). A name matches a run of consecutive words: the whole name, then
/// the name starting with the run, then a word of the name starting with it.
/// Equal matches go to the most recently used, and the others are counted.
/// A task's client and project fill in when they weren't named.
QuickEntryMatch matchQuickEntry(
  QuickEntryTime time, {
  required List<QuickEntryName> clients,
  required List<QuickEntryName> projects,
  required List<QuickEntryName> tasks,
}) {
  // Each name folded once: the field reads on every keystroke, over up to
  // thousands of clients.
  final folded = Map<QuickEntryName, String>.identity();
  String foldedName(QuickEntryName n) => folded[n] ??= _fold(n.name);

  QuickEntryPick? pick(
    List<QuickEntryToken> tokens,
    List<QuickEntryName> names,
    QuickEntryPart part,
    bool Function(QuickEntryName) allowed,
    void Function(int score) scored,
  ) {
    final words = [
      for (var i = 0; i < tokens.length; i++)
        if (tokens[i].part == QuickEntryPart.words) i,
    ];
    final candidates = [
      for (final n in names)
        if (allowed(n)) (name: n, folded: foldedName(n)),
    ];
    if (candidates.isEmpty) return null;
    // No run longer than the longest name can match one.
    var longest = 1;
    for (final c in candidates) {
      final n = ' '.allMatches(c.folded).length + 1;
      if (n > longest) longest = n;
    }
    final foldedWord = {for (final k in words) k: _fold(tokens[k].text)};
    ({int score, List<int> at, List<QuickEntryName> names})? best;
    // Consecutive free words, longest runs first.
    for (var length = math.min(words.length, longest); length >= 1; length--) {
      for (var i = 0; i + length <= words.length; i++) {
        final at = words.sublist(i, i + length);
        if (!_consecutive(at) ||
            at.any((k) => tokens[k].part != QuickEntryPart.words)) {
          continue;
        }
        final run = at.map((k) => foldedWord[k]!).join(' ');
        if (_joiners.contains(run)) continue;
        var score = 0;
        final matched = <QuickEntryName>[];
        for (final c in candidates) {
          final s = _score(c.folded, run) * 10 + length;
          if (s <= length) continue;
          if (s > score) {
            score = s;
            matched
              ..clear()
              ..add(c.name);
          } else if (s == score) {
            matched.add(c.name);
          }
        }
        if (matched.isEmpty) continue;
        if (best == null || score > best.score) {
          best = (score: score, at: at, names: matched);
        }
      }
    }
    if (best == null) return null;
    final ranked = [...best.names]
      ..sort((a, b) {
        final x = a.lastUsed, y = b.lastUsed;
        if (x == null && y == null) return a.name.compareTo(b.name);
        if (x == null) return 1;
        if (y == null) return -1;
        return y.compareTo(x);
      });
    for (final k in best.at) {
      tokens[k] = tokens[k].as(part);
    }
    scored(best.score);
    return QuickEntryPick(ranked.first, others: ranked.length - 1);
  }

  // Two readings, the better kept: the client first (then its project,
  // then its task), or the task first (then its own client and project in
  // the words left). A prefix of a client's name ("design" for Design
  // Studio) must not beat a task named in full ("design review"), and
  // "acme homepage" must find Acme Corp's Homepage redesign even when Acme
  // Labs was worked on later. Ties go to the client first.
  ({
    List<QuickEntryToken> tokens,
    QuickEntryPick? client,
    QuickEntryPick? project,
    QuickEntryPick? task,
    int score,
  })
  reading({required bool taskFirst}) {
    final tokens = [...time.tokens];
    var score = 0;
    void add(int s) => score += s;
    if (taskFirst) {
      final task = pick(tokens, tasks, QuickEntryPart.task, (_) => true, add);
      final t = task?.isAmbiguous == false ? task!.name : null;
      final client = t == null || t.clientId.isEmpty
          ? null
          : pick(
              tokens,
              clients,
              QuickEntryPart.client,
              (c) => c.id == t.clientId,
              add,
            );
      final project = t == null || t.projectId.isEmpty
          ? null
          : pick(
              tokens,
              projects,
              QuickEntryPart.project,
              (p) => p.id == t.projectId,
              add,
            );
      // A client named in the words left is one the user typed: this
      // reading drops it, so the client-first one stands ("2h acme design
      // review" is Acme's, not Design Studio's Design review).
      var named = false;
      pick([...tokens], clients, QuickEntryPart.client, (_) => true, (_) {
        named = true;
      });
      return (
        tokens: tokens,
        client: client,
        project: project,
        task: task,
        score: named ? -1 : score,
      );
    }
    final client = pick(
      tokens,
      clients,
      QuickEntryPart.client,
      (_) => true,
      add,
    );
    final clientId = client?.name.id;
    final project = pick(
      tokens,
      projects,
      QuickEntryPart.project,
      (p) => clientId == null || p.clientId == clientId,
      add,
    );
    final projectId = project?.name.id;
    final task = pick(
      tokens,
      tasks,
      QuickEntryPart.task,
      (t) =>
          (clientId == null || t.clientId == clientId) &&
          (projectId == null || t.projectId == projectId),
      add,
    );
    return (
      tokens: tokens,
      client: client,
      project: project,
      task: task,
      score: score,
    );
  }

  final first = reading(taskFirst: false);
  final second = reading(taskFirst: true);
  final read = second.score > first.score ? second : first;
  final tokens = read.tokens;
  final client = read.client;
  final project = read.project;
  final task = read.task;

  // A task named alone brings its project and client.
  var filledClient = client;
  var filledProject = project;
  if (task != null && !task.isAmbiguous) {
    if (filledProject == null && task.name.projectId.isNotEmpty) {
      final p = projects.where((p) => p.id == task.name.projectId).firstOrNull;
      if (p != null) filledProject = QuickEntryPick(p);
    }
    if (filledClient == null && task.name.clientId.isNotEmpty) {
      final c = clients.where((c) => c.id == task.name.clientId).firstOrNull;
      if (c != null) filledClient = QuickEntryPick(c);
    }
  }
  if (filledClient == null && filledProject != null) {
    final id = filledProject.name.clientId;
    final c = clients.where((c) => c.id == id).firstOrNull;
    if (c != null) filledClient = QuickEntryPick(c);
  }

  final left = [
    for (final t in tokens)
      if (t.part == QuickEntryPart.words) t.text,
  ];
  while (left.isNotEmpty && _joiners.contains(left.first.toLowerCase())) {
    left.removeAt(0);
  }
  while (left.isNotEmpty && _joiners.contains(left.last.toLowerCase())) {
    left.removeLast();
  }
  return QuickEntryMatch(
    tokens: tokens,
    client: filledClient,
    project: filledProject,
    task: task,
    leftover: left.join(' '),
  );
}

bool _consecutive(List<int> at) {
  for (var i = 1; i < at.length; i++) {
    if (at[i] != at[i - 1] + 1) return false;
  }
  return true;
}

String _fold(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

/// 3 the whole name, 2 the name starts with [run], 1 a word of the name
/// starts with it, 0 none. A run of one or two letters matches only whole.
int _score(String name, String run) {
  if (name.isEmpty || run.isEmpty) return 0;
  if (name == run) return 3;
  if (run.length < 3) return 0;
  if (name.startsWith('$run ') || name.startsWith(run)) return 2;
  final i = name.indexOf(' $run');
  return i >= 0 ? 1 : 0;
}

/// Where a quick entry lands in a task's [log] (empty for a new task).
///
/// A time range is placed as given, on [time]'s day (today when none). A
/// duration follows the Log time rules (`appendQuickLogEntry`): ending now
/// today, from 9:00 on another day, after the day's last entry when that
/// slot is taken. A range that overlaps the task's own time is refused with
/// [laterStart]: the same length after the day's last entry, which the
/// preview offers instead.
({List<TimeEntry>? log, TimeLogProblem? problem, DateTime? laterStart})
placeQuickEntry({
  required QuickEntryTime time,
  required List<TimeEntry> log,
  required DateTime now,
  String description = '',
}) {
  final today = Date(now.year, now.month, now.day);
  final day = time.day ?? today;
  final range = time.range;
  if (range == null) {
    final placed = appendQuickLogEntry(
      log: log,
      day: day,
      duration: time.duration!,
      now: now,
      billable: time.billable,
      description: description,
    );
    return (log: placed.log, problem: placed.problem, laterStart: null);
  }
  final midnight = DateTime(day.year, day.month, day.day);
  DateTime at(int minute) =>
      DateTime(day.year, day.month, day.day, minute ~/ 60, minute % 60);
  final start = at(range.startMinute);
  final length = at(range.endMinute).difference(start);
  TimeEntry entry(DateTime from) => TimeEntry(
    start: from,
    stop: from.add(length),
    description: description,
    billable: time.billable,
  );
  final candidate = [...log, entry(start)];
  final problem = timeLogProblem(candidate);
  if (problem == null) return (log: candidate, problem: null, laterStart: null);

  DateTime? lastStop;
  for (final e in log) {
    if (timeEntryLocalDate(e) != day) continue;
    final stop = e.stop?.toLocal();
    if (stop != null && (lastStop == null || stop.isAfter(lastStop))) {
      lastStop = stop;
    }
  }
  final later = lastStop;
  final fits =
      later != null &&
      later.add(length).isBefore(midnight.add(const Duration(days: 1))) &&
      timeLogProblem([...log, entry(later)]) == null;
  return (log: null, problem: problem, laterStart: fits ? later : null);
}
