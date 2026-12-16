import 'dart:async';

import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/domain/tasks/quick_entry.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart' show NotifyAction;
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;
import 'package:admin/ui/features/tasks/widgets/time_log_problem_message.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart'
    show laneDurationLabel;
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/notes_html.dart';

/// Quick entry in the timer panel's field (docs/quick-entry.md): "2h acme
/// homepage" read as you type, previewed, logged on Enter. The parsing and
/// matching are `lib/domain/tasks/quick_entry.dart`; this loads the names it
/// matches against, works out what Enter would save, and saves it.

/// The names a quick entry is matched against, read from this device.
class QuickEntryNames {
  const QuickEntryNames({
    required this.clients,
    required this.projects,
    required this.tasks,
    required this.taskById,
    this.loaded = true,
  });

  /// False until the names have been read: no plan is made before, or "2h
  /// homepage" would offer a new task where the user has one.
  final bool loaded;

  final List<QuickEntryName> clients;
  final List<QuickEntryName> projects;
  final List<QuickEntryName> tasks;
  final Map<String, Task> taskById;

  static const empty = QuickEntryNames(
    clients: [],
    projects: [],
    tasks: [],
    taskById: {},
    loaded: false,
  );

  /// The company's active clients, projects and tasks — the tasks [canLog]
  /// lets through: the user's own (`isOwnTimer`), synced, not invoiced —
  /// each with when it was last worked on.
  static Future<QuickEntryNames> load(
    Services services,
    String companyId, {
    required bool Function(Task) canLog,
  }) async {
    final tasks = await services.tasks
        .watchAllActive(companyId: companyId)
        .first;
    final clientRows = await services.clients
        .watchPage(companyId: companyId, loadedPages: 40)
        .first;
    final projectRows = await services.projects
        .watchPage(companyId: companyId, loadedPages: 40)
        .first;
    final lastUsedByClient = <String, DateTime>{};
    final lastUsedByProject = <String, DateTime>{};
    final taskNames = <QuickEntryName>[];
    final byId = <String, Task>{};
    for (final t in tasks) {
      if (!canLog(t)) continue;
      DateTime? last;
      for (final e in t.timeLog) {
        final s = e.start;
        if (s != null && (last == null || s.isAfter(last))) last = s;
      }
      if (last != null) {
        if (t.clientId.isNotEmpty) {
          final c = lastUsedByClient[t.clientId];
          if (c == null || last.isAfter(c)) lastUsedByClient[t.clientId] = last;
        }
        if (t.projectId.isNotEmpty) {
          final p = lastUsedByProject[t.projectId];
          if (p == null || last.isAfter(p)) {
            lastUsedByProject[t.projectId] = last;
          }
        }
      }
      final name = taskNameOf(t);
      if (name.isEmpty) continue;
      byId[t.id] = t;
      taskNames.add(
        QuickEntryName(
          id: t.id,
          name: name,
          clientId: t.clientId,
          projectId: t.projectId,
          lastUsed: last,
        ),
      );
    }
    return QuickEntryNames(
      clients: [
        for (final c in clientRows)
          if (c.displayName.trim().isNotEmpty)
            QuickEntryName(
              id: c.id,
              name: c.displayName,
              lastUsed: lastUsedByClient[c.id],
            ),
      ],
      projects: [
        for (final p in projectRows)
          if (p.name.trim().isNotEmpty)
            QuickEntryName(
              id: p.id,
              name: p.name,
              clientId: p.clientId,
              lastUsed: lastUsedByProject[p.id],
            ),
      ],
      tasks: taskNames,
      taskById: byId,
    );
  }
}

/// Whether the company's date format puts the day first: `5/6` is then
/// 5 June.
bool quickEntryDayFirst(Formatter? formatter) {
  final pattern =
      formatter?.dateFormats[formatter.settings.dateFormatId]?.format ?? '';
  final d = pattern.indexOf('d'), m = pattern.indexOf('M');
  return d >= 0 && m >= 0 && d < m;
}

/// What Enter would save for a quick entry, as the preview shows it.
class QuickEntryPlan {
  const QuickEntryPlan({
    required this.time,
    required this.match,
    required this.task,
    required this.newTaskName,
    required this.clientId,
    required this.projectId,
    required this.description,
    required this.billable,
    required this.placed,
    required this.entry,
    this.usedLaterStart = false,
  });

  /// The later start an overlap offered was taken: the save places it there
  /// too.
  final bool usedLaterStart;

  final QuickEntryTime time;
  final QuickEntryMatch match;

  /// The task it logs on; null for a new one, named [newTaskName].
  final Task? task;
  final String newTaskName;
  final String clientId;
  final String projectId;

  /// The entry's description (the leftover words, when a task matched).
  final String description;
  final bool billable;

  /// Where it lands: the task's new log, or why not and a later start.
  final ({List<TimeEntry>? log, TimeLogProblem? problem, DateTime? laterStart})
  placed;

  /// The entry itself, once placed.
  final TimeEntry? entry;

  bool get createsTask => task == null;

  /// A new task needs a name: "2h" alone names nothing.
  bool get needsName => task == null && newTaskName.trim().isEmpty;

  bool get canLog => placed.log != null && entry != null && !needsName;
}

/// Choices the user made on the preview's chips, over what the words said.
class QuickEntryChoices {
  const QuickEntryChoices({this.taskId, this.clientId, this.billable});

  final String? taskId;
  final String? clientId;
  final bool? billable;
}

/// Where [time] lands on [log] at [now]: `placeQuickEntry`, or with
/// [useLaterStart] the later start an overlap offered. The preview and the
/// save both place through this, so Enter saves what the preview showed.
({List<TimeEntry>? log, TimeLogProblem? problem, DateTime? laterStart})
placeQuickPlan({
  required QuickEntryTime time,
  required List<TimeEntry> log,
  required DateTime now,
  required String description,
  required bool useLaterStart,
}) {
  final placed = placeQuickEntry(
    time: time,
    log: log,
    now: now,
    description: description,
  );
  if (placed.log != null || !useLaterStart || placed.laterStart == null) {
    return placed;
  }
  final later = placed.laterStart!;
  final length = Duration(
    minutes: time.range!.endMinute - time.range!.startMinute,
  );
  final next = [
    ...log,
    TimeEntry(
      start: later,
      stop: later.add(length),
      description: description,
      billable: time.billable,
    ),
  ];
  final problem = timeLogProblem(next);
  return problem == null
      ? (log: next, problem: null, laterStart: null)
      : (log: null, problem: problem, laterStart: null);
}

/// Reads [text] into a plan, or null when it logs no time (then it is a
/// search). [useLaterStart] takes the later start an overlap offered.
QuickEntryPlan? planQuickEntry(
  String text,
  QuickEntryNames names, {
  required DateTime now,
  bool dayFirst = false,
  QuickEntryChoices choices = const QuickEntryChoices(),
  bool useLaterStart = false,
}) {
  if (!names.loaded) return null;
  final today = Date(now.year, now.month, now.day);
  final time = parseQuickEntry(text, today: today, dayFirst: dayFirst);
  if (!time.logsTime) return null;
  final match = matchQuickEntry(
    time,
    clients: names.clients,
    projects: names.projects,
    tasks: names.tasks,
  );
  final taskId = choices.taskId ?? match.task?.name.id;
  final task = taskId == null ? null : names.taskById[taskId];
  final clientId =
      choices.clientId ??
      task?.clientId ??
      match.client?.name.id ??
      match.project?.name.clientId ??
      '';
  final billable = choices.billable ?? time.billable;
  // A project belongs to one client: picked another, the project goes, or
  // the server would put the task back under the project's client.
  final matchedProject = match.project?.name;
  final projectId = task != null
      ? task.projectId
      : matchedProject != null &&
            (clientId.isEmpty || matchedProject.clientId == clientId)
      ? matchedProject.id
      : '';
  final leftover = match.leftover.trim();
  final timed = QuickEntryTime(
    tokens: time.tokens,
    duration: time.duration,
    range: time.range,
    day: time.day,
    billable: billable,
  );
  final placed = placeQuickPlan(
    time: timed,
    log: task == null ? const [] : task.timeLog,
    now: now,
    description: task == null ? '' : leftover,
    useLaterStart: useLaterStart,
  );
  TimeEntry? entry;
  final log = placed.log;
  if (log != null) {
    final before = task?.timeLog ?? const <TimeEntry>[];
    for (final e in log) {
      if (!before.contains(e)) entry = e;
    }
  }
  return QuickEntryPlan(
    time: timed,
    match: match,
    task: task,
    newTaskName: task == null ? leftover : '',
    clientId: clientId,
    projectId: projectId,
    description: task == null ? '' : leftover,
    billable: billable,
    placed: placed,
    entry: entry,
    usedLaterStart: useLaterStart,
  );
}

/// Saves [plan]: the entry on its task (over the log it was worked out from,
/// with Undo), or a new task holding it. Returns whether it was saved.
Future<bool> logQuickEntry(
  BuildContext context,
  Services services,
  String companyId,
  QuickEntryPlan plan,
) async {
  var entry = plan.entry;
  var log = plan.placed.log;
  if (entry == null || log == null || plan.needsName) return false;
  final l10n = Localization.of(context);
  String tr(String key, [Map<String, String>? params]) =>
      l10n?.lookup(key, params) ?? key;
  final task0 = plan.task;
  if (task0 == null) {
    final session = services.auth.session.value;
    if (!(session?.currentCompany?.can('create_task') ?? false)) {
      services.toasts.info(tr('quick_entry_cannot_create'));
      return false;
    }
    // Placed again now: the preview may have been up a while.
    final placed = placeQuickPlan(
      time: plan.time,
      log: const [],
      now: DateTime.now(),
      description: '',
      useLaterStart: plan.usedLaterStart,
    );
    entry = placed.log?.single ?? entry;
    final minutes = entry.stop!.difference(entry.start!).inMinutes;
    final name = plan.newTaskName.trim();
    try {
      final statuses = await services.taskStatuses
          .watchAll(companyId: companyId)
          .first;
      await services.tasks.create(
        companyId: companyId,
        draft: emptyTask().copyWith(
          description: htmlFromPlainText(name),
          clientId: plan.clientId,
          projectId: plan.clientId.isEmpty ? '' : plan.projectId,
          statusId: statuses.isEmpty ? '' : statuses.first.id,
          timeLog: [entry],
        ),
      );
    } catch (_) {
      services.toasts.error(tr('timeline_not_saved'));
      return false;
    }
    services.toasts.success(
      tr('quick_entry_logged', {
        'duration': laneDurationLabel(minutes),
        'task': name,
      }),
    );
    return true;
  }
  // The task as stored now, and the entry placed again on it at this moment:
  // a timer started or stopped since the preview was worked out, or minutes
  // gone by, are taken into account rather than written over.
  final fresh = (await services.tasks.getByIds(
    companyId: companyId,
    ids: [task0.id],
  )).firstOrNull;
  if (fresh == null || fresh.isDeleted || fresh.isInvoiced) {
    services.toasts.error(
      tr(
        fresh?.isInvoiced ?? false ? 'timeline_invoiced' : 'timeline_not_saved',
      ),
    );
    return false;
  }
  final task = fresh;
  final replaced = placeQuickPlan(
    time: plan.time,
    log: task.timeLog,
    now: DateTime.now(),
    description: plan.description,
    useLaterStart: plan.usedLaterStart,
  );
  if (replaced.log == null) {
    services.toasts.error(
      replaced.problem == null || !context.mounted
          ? tr('timeline_not_saved')
          : timeLogProblemMessage(context, replaced.problem!),
    );
    return false;
  }
  log = replaced.log!;
  final placedEntry = log.where((e) => !task.timeLog.contains(e)).lastOrNull;
  if (placedEntry != null) entry = placedEntry;
  final minutes = entry.stop!.difference(entry.start!).inMinutes;
  final before = task.timeLog;
  final TimeLogReplaceResult result;
  try {
    result = await services.tasks.replaceTimeLog(
      companyId: companyId,
      taskId: task.id,
      expected: before,
      next: log,
    );
  } catch (_) {
    services.toasts.error(tr('timeline_not_saved'));
    return false;
  }
  if (result != TimeLogReplaceResult.saved) {
    services.toasts.error(
      tr(
        result == TimeLogReplaceResult.refused
            ? 'timeline_invoiced'
            : 'timeline_changed_elsewhere',
      ),
    );
    return false;
  }
  // The log as stored now (UTC, whole seconds): Undo puts it back only while
  // the task still holds exactly that, so a timer started since is kept.
  final stored =
      (await services.tasks.getByIds(
        companyId: companyId,
        ids: [task.id],
      )).firstOrNull?.timeLog ??
      log;
  services.toasts.success(
    tr('quick_entry_logged', {
      'duration': laneDurationLabel(minutes),
      'task': taskPrimaryLabel(task),
    }),
    action: NotifyAction(tr('undo'), () async {
      final undone = await services.tasks.replaceTimeLog(
        companyId: companyId,
        taskId: task.id,
        expected: stored,
        next: before,
      );
      services.toasts.info(
        tr(
          undone == TimeLogReplaceResult.saved
              ? 'timeline_undone'
              : 'timeline_changed_elsewhere',
        ),
      );
    }),
  );
  return true;
}

/// The field's text, the words it read tinted: the time words in
/// `accentInk`, the names it matched underlined (docs/quick-entry.md).
class QuickEntryTextController extends TextEditingController {
  QuickEntryTextController();

  /// What the current text reads as, worked out as it is drawn — so the tints
  /// never trail the typing. Empty for text that logs no time (a search).
  List<QuickEntryToken> Function(String text) tokensFor = _none;

  static List<QuickEntryToken> _none(String _) => const [];

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final tokens = value.composing.isValid
        ? const <QuickEntryToken>[]
        : tokensFor(text);
    if (tokens.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final tokensTheme = context.inTheme;
    final spans = <TextSpan>[];
    var at = 0;
    for (final t in tokens) {
      if (t.start < at || t.end > text.length) continue;
      if (t.start > at) spans.add(TextSpan(text: text.substring(at, t.start)));
      final piece = text.substring(t.start, t.end);
      final TextStyle? tint = switch (t.part) {
        QuickEntryPart.duration ||
        QuickEntryPart.range ||
        QuickEntryPart.day ||
        QuickEntryPart.notBillable => TextStyle(
          color: tokensTheme.accentInk,
          fontWeight: FontWeight.w600,
        ),
        QuickEntryPart.client ||
        QuickEntryPart.project ||
        QuickEntryPart.task => const TextStyle(
          decoration: TextDecoration.underline,
        ),
        QuickEntryPart.words => null,
      };
      spans.add(TextSpan(text: piece, style: tint));
      at = t.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: spans);
  }
}

/// The preview above the field while its text logs time: "Log 2h · Today
/// 10:30 AM – 12:30 PM", then a chip each for the task, the client, the
/// description and Billable, and an overlap with the later time offered.
class QuickEntryCard extends StatelessWidget {
  const QuickEntryCard({
    super.key,
    required this.plan,
    required this.names,
    required this.formatter,
    required this.onChoose,
    required this.onUseLater,
    this.chosenTask = false,
  });

  /// The Task chip's pick replaced what the words matched.
  final bool chosenTask;

  final QuickEntryPlan plan;
  final QuickEntryNames names;
  final Formatter? formatter;
  final ValueChanged<QuickEntryChoices> onChoose;
  final VoidCallback onUseLater;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final military = formatter?.settings.enableMilitaryTime ?? false;
    String clock(DateTime t) {
      final l = t.toLocal();
      return formatTimeOfDay(l.hour, l.minute, military: military);
    }

    final entry = plan.entry;
    final problem = plan.placed.problem;
    final minutes =
        plan.time.duration?.inMinutes ??
        (plan.time.range!.endMinute - plan.time.range!.startMinute);
    final now = DateTime.now();
    final day = plan.time.day ?? Date(now.year, now.month, now.day);
    final dayText = day == Date(now.year, now.month, now.day)
        ? context.tr('today')
        : (formatter?.date(day.toIso()) ??
              DateFormat.MMMEd().format(day.toDateTime()));
    final when = entry == null
        ? dayText
        : '$dayText ${clock(entry.start!)} – ${clock(entry.stop!)}';
    final task = plan.match.task;
    final client = plan.match.client;

    Widget chip({
      required String label,
      required String value,
      bool strong = false,
      String? more,
      List<PopupMenuEntry<QuickEntryChoices>>? menu,
      VoidCallback? onTap,
    }) {
      final face = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: tokens.surface,
          border: Border.all(color: tokens.border),
          borderRadius: BorderRadius.circular(InRadii.r1),
        ),
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '$label ',
                style: TextStyle(color: tokens.ink3),
              ),
              TextSpan(
                text: value,
                style: TextStyle(
                  color: tokens.ink,
                  fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
              if (more != null)
                TextSpan(
                  text: '  ▾ $more',
                  style: TextStyle(color: tokens.accentInk),
                ),
            ],
          ),
          style: const TextStyle(fontSize: 12),
        ),
      );
      if (menu != null && menu.isNotEmpty) {
        return PopupMenuButton<QuickEntryChoices>(
          tooltip: label,
          onSelected: onChoose,
          itemBuilder: (_) => menu,
          child: face,
        );
      }
      if (onTap != null) {
        return InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(InRadii.r1),
          child: face,
        );
      }
      return face;
    }

    // The other tasks the words matched as well, or every task of the
    // client: what the Task chip offers.
    final taskOptions =
        [
          for (final n in names.tasks)
            if (plan.clientId.isEmpty || n.clientId == plan.clientId) n,
        ]..sort(
          (a, b) =>
              (b.lastUsed ?? DateTime(0)).compareTo(a.lastUsed ?? DateTime(0)),
        );
    final clientOptions = [...names.clients]
      ..sort(
        (a, b) =>
            (b.lastUsed ?? DateTime(0)).compareTo(a.lastUsed ?? DateTime(0)),
      );

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.accentSoft,
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${context.tr('timeline_log_duration', {'duration': laneDurationLabel(minutes)})} · $when',
            style: TextStyle(fontWeight: FontWeight.w600, color: tokens.ink),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              chip(
                label: context.tr('task'),
                value: plan.createsTask
                    ? context.tr('quick_entry_new_task', {
                        'name': plan.newTaskName.isEmpty
                            ? '—'
                            : plan.newTaskName,
                      })
                    : taskPrimaryLabel(plan.task!),
                strong: true,
                more: !chosenTask && task != null && task.isAmbiguous
                    ? context.tr('quick_entry_matches', {
                        'count': '${task.others + 1}',
                      })
                    : null,
                menu: [
                  for (final n in taskOptions.take(12))
                    PopupMenuItem(
                      value: QuickEntryChoices(taskId: n.id),
                      child: Text(n.name),
                    ),
                ],
              ),
              chip(
                label: context.tr('client'),
                value: plan.clientId.isEmpty
                    ? '—'
                    : names.clients
                              .where((c) => c.id == plan.clientId)
                              .firstOrNull
                              ?.name ??
                          '—',
                more: client != null && client.isAmbiguous && plan.task == null
                    ? context.tr('quick_entry_matches', {
                        'count': '${client.others + 1}',
                      })
                    : null,
                menu: plan.task != null
                    ? null
                    : [
                        for (final n in clientOptions.take(12))
                          PopupMenuItem(
                            value: QuickEntryChoices(clientId: n.id),
                            child: Text(n.name),
                          ),
                      ],
              ),
              chip(
                label: context.tr('description'),
                value: plan.description.isEmpty ? '—' : '“${plan.description}”',
              ),
              chip(
                label: context.tr('billable'),
                value: plan.billable ? '✓' : '✕',
                onTap: () =>
                    onChoose(QuickEntryChoices(billable: !plan.billable)),
              ),
            ],
          ),
          if (plan.needsName) ...[
            const SizedBox(height: 6),
            Text(
              context.tr('quick_entry_name_task'),
              style: TextStyle(fontSize: 12, color: tokens.overdue),
            ),
          ],
          if (plan.createsTask && plan.clientId.isEmpty) ...[
            const SizedBox(height: 6),
            Text(
              context.tr('quick_entry_no_client'),
              style: TextStyle(fontSize: 12, color: tokens.ink3),
            ),
          ],
          if (problem != null) ...[
            const SizedBox(height: 8),
            Text(
              timeLogProblemMessage(context, problem, formatter: formatter),
              style: TextStyle(fontSize: 12, color: tokens.overdue),
            ),
            if (plan.placed.laterStart != null)
              TextButton(
                onPressed: onUseLater,
                child: Text(
                  context.tr('quick_entry_log_at', {
                    'time': clock(plan.placed.laterStart!),
                  }),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// The six examples behind the field's ?.
const List<(String, String)> kQuickEntryExamples = [
  ('2h acme homepage', 'quick_entry_example_duration'),
  ('9-11:30 panel upgrade yesterday', 'quick_entry_example_range'),
  ('1:30 logo variations monday', 'quick_entry_example_weekday'),
  ('45m weekly sync nb', 'quick_entry_example_nb'),
  ('3h globex 5/14', 'quick_entry_example_date'),
  ('90m new idea for initech', 'quick_entry_example_new'),
];

/// The examples as the company writes dates: day first, "5/14" is no date.
List<(String, String)> quickEntryExamples({required bool dayFirst}) => [
  for (final (example, key) in kQuickEntryExamples)
    (
      dayFirst && key == 'quick_entry_example_date'
          ? example.replaceAll('5/14', '14/5')
          : example,
      key,
    ),
];

/// The help the ? beside the field opens.
Future<void> showQuickEntryHelp(
  BuildContext context, {
  bool dayFirst = false,
}) => showDialog<void>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: (ctx) => AlertDialog(
    scrollable: true,
    title: Text(ctx.tr('quick_entry_help_title')),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (example, key) in quickEntryExamples(dayFirst: dayFirst))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    example,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: ctx.inTheme.accentInk,
                    ),
                  ),
                  Text(
                    ctx.tr(key),
                    style: TextStyle(fontSize: 12, color: ctx.inTheme.ink3),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(ctx).pop(),
        child: Text(ctx.tr('close')),
      ),
    ],
  ),
);
