import 'dart:async';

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
  });

  final List<QuickEntryName> clients;
  final List<QuickEntryName> projects;
  final List<QuickEntryName> tasks;
  final Map<String, Task> taskById;

  static const empty = QuickEntryNames(
    clients: [],
    projects: [],
    tasks: [],
    taskById: {},
  );

  /// The company's active clients, projects and tasks (the tasks the user may
  /// log on: not invoiced), each with when it was last worked on.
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
  });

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
  bool get canLog => placed.log != null && entry != null;
}

/// Choices the user made on the preview's chips, over what the words said.
class QuickEntryChoices {
  const QuickEntryChoices({this.taskId, this.clientId, this.billable});

  final String? taskId;
  final String? clientId;
  final bool? billable;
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
  final projectId = task?.projectId ?? match.project?.name.id ?? '';
  final billable = choices.billable ?? time.billable;
  final leftover = match.leftover.trim();
  final timed = QuickEntryTime(
    tokens: time.tokens,
    duration: time.duration,
    range: time.range,
    day: time.day,
    billable: billable,
  );
  var placed = placeQuickEntry(
    time: timed,
    log: task == null ? const [] : task.timeLog,
    now: now,
    description: task == null ? '' : leftover,
  );
  if (placed.log == null && useLaterStart && placed.laterStart != null) {
    final later = placed.laterStart!;
    final length = Duration(
      minutes: time.range!.endMinute - time.range!.startMinute,
    );
    final entry = TimeEntry(
      start: later,
      stop: later.add(length),
      description: task == null ? '' : leftover,
      billable: billable,
    );
    final log = [...?task?.timeLog, entry];
    placed = (log: log, problem: timeLogProblem(log), laterStart: null);
    if (placed.problem != null) {
      placed = (log: null, problem: placed.problem, laterStart: null);
    }
  }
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
    projectId: task == null ? projectId : task.projectId,
    description: task == null ? '' : leftover,
    billable: billable,
    placed: placed,
    entry: entry,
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
  final entry = plan.entry;
  final log = plan.placed.log;
  if (entry == null || log == null) return false;
  final l10n = Localization.of(context);
  String tr(String key, [Map<String, String>? params]) =>
      l10n?.lookup(key, params) ?? key;
  final minutes = entry.stop!.difference(entry.start!).inMinutes;
  final task = plan.task;
  if (task == null) {
    final statuses = await services.taskStatuses
        .watchAll(companyId: companyId)
        .first;
    final name = plan.newTaskName.trim();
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
    services.toasts.success(
      tr('quick_entry_logged', {
        'duration': laneDurationLabel(minutes),
        'task': name.isEmpty ? tr('new_task') : name,
      }),
    );
    return true;
  }
  final before = task.timeLog;
  final result = await services.tasks.replaceTimeLog(
    companyId: companyId,
    taskId: task.id,
    expected: before,
    next: log,
  );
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
  services.toasts.success(
    tr('quick_entry_logged', {
      'duration': laneDurationLabel(minutes),
      'task': taskPrimaryLabel(task),
    }),
    action: NotifyAction(tr('undo'), () {
      unawaited(
        services.tasks.replaceTimeLog(
          companyId: companyId,
          taskId: task.id,
          expected: log,
          next: before,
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

  List<QuickEntryToken> tokens = const [];

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (tokens.isEmpty || value.composing.isValid) {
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
    required this.onLog,
  });

  final QuickEntryPlan plan;
  final QuickEntryNames names;
  final Formatter? formatter;
  final ValueChanged<QuickEntryChoices> onChoose;
  final VoidCallback onUseLater;
  final VoidCallback onLog;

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
        : (formatter?.date(day.toIso()) ?? day.toIso());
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
                more: task != null && task.isAmbiguous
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

/// The help the ? beside the field opens.
Future<void> showQuickEntryHelp(BuildContext context) => showDialog<void>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: (ctx) => AlertDialog(
    title: Text(ctx.tr('quick_entry_help_title')),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (example, key) in kQuickEntryExamples)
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
