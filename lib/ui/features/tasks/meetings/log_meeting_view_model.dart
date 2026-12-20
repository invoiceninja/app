import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/domain/tasks/quick_log.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';
import 'package:admin/ui/features/tasks/meetings/device_meetings_model.dart';
import 'package:admin/ui/features/tasks/meetings/meetings_text.dart'
    show meetingMinutes;
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;
import 'package:admin/ui/features/tasks/widgets/timeline/new_entry_form.dart'
    show lastUsedTask;
import 'package:admin/utils/notes_html.dart';

/// Where a logged meeting goes.
enum LogMeetingTarget { task, newTask }

/// What a save did, for the toast and its Undo.
sealed class LogMeetingResult {
  const LogMeetingResult();
}

class LogMeetingSaved extends LogMeetingResult {
  const LogMeetingSaved({
    required this.taskId,
    required this.taskName,
    required this.created,
    required this.before,
    required this.after,
  });

  final String taskId;
  final String taskName;

  /// A new task was made for the meeting.
  final bool created;

  /// The task's log before and after: an Undo puts [before] back.
  final List<TimeEntry> before;
  final List<TimeEntry> after;
}

/// Nothing saved: the task changed meanwhile, is invoiced or gone, or the
/// entry overlaps another (`problem`).
class LogMeetingRefused extends LogMeetingResult {
  const LogMeetingRefused(this.reason, {this.problem});

  final TimeLogReplaceResult reason;
  final TimeLogProblem? problem;
}

/// The Log meeting form's state: the client the attendees point at, the task
/// preselected for it, and the save.
/// docs/device-meetings.md § A meeting is logged to a task or a new task Its own small view model: the
/// hosted calendar's `CalendarConnectionViewModel` is the server source's.
class LogMeetingViewModel extends ChangeNotifier {
  LogMeetingViewModel({
    required this.services,
    required this.companyId,
    required this.event,
    required this.meetings,
    DateTime Function() now = DateTime.now,
  }) : _now = now {
    unawaited(_seed());
  }

  final Services services;
  final String companyId;
  final DeviceEvent event;
  final DeviceMeetingsModel meetings;
  final DateTime Function() _now;

  bool _disposed = false;

  LogMeetingTarget target = LogMeetingTarget.task;

  /// The picked task, for [LogMeetingTarget.task].
  Task? task;

  /// The client and project, for [LogMeetingTarget.newTask].
  String clientId = '';
  String projectId = '';

  bool billable = true;
  bool busy = false;

  /// Why a client was preselected, once known; null when nothing matched.
  ClientMatch? match;

  /// The matched client's name, for the reason line.
  String matchName = '';

  /// The preselected task is the matched client's most recent.
  bool preselectedMostRecent = false;

  /// The picked task's client and project names, for its caption ("Acme
  /// Corp · Website · Most recent").
  String taskClientName = '';
  String taskProjectName = '';

  /// Whether the user may make a task.
  bool get canCreate =>
      services.auth.session.value?.currentCompany?.can('create_task') ?? false;

  bool canEdit(Task t) =>
      services.auth.session.value?.canEditRecord(
        'task',
        createdBy: t.userId,
        assignedTo: t.assignedUserId,
        recordId: t.id,
      ) ??
      false;

  /// The tasks a meeting may be logged to, those of the meeting's day first.
  Stream<List<Task>> candidates() => services.tasks
      .watchAllActive(companyId: companyId)
      .map(
        (tasks) => quickLogCandidates(
          tasks.where((t) => canEdit(t) && !t.isInvoiced),
          day: _day,
        ),
      );

  Date get _day {
    final l = event.start.toLocal();
    return Date(l.year, l.month, l.day);
  }

  int get minutes => meetingMinutes(event);

  bool get canSave =>
      !busy &&
      switch (target) {
        LogMeetingTarget.task => task != null && !task!.isInvoiced,
        LogMeetingTarget.newTask => canCreate,
      };

  /// The domain the attendees point at, the client whose contacts share it,
  /// and that client's last task.
  Future<void> _seed() async {
    try {
      final own = emailDomain(services.auth.session.value?.userEmail ?? '');
      // Only the domains that can point at a client are looked up: never a
      // public provider's, never the user's own.
      final domains = {
        for (final e in event.attendeeEmails)
          if (emailDomain(e) case final d?)
            if (!isPublicEmailDomain(d) && d != own) d,
      };
      final clientEmails = domains.isEmpty
          ? const <String, List<String>>{}
          : await services.clients.contactEmailsAtDomains(
              companyId: companyId,
              domains: domains,
            );
      final found = clientForAttendees(
        event.attendeeEmails,
        clientEmails: clientEmails,
        ownDomains: {if (own != null) own},
      );
      final tasks = await candidates().first;
      if (_disposed) return;
      if (found != null) {
        final client = (await services.clients.getByIds(
          companyId: companyId,
          ids: [found.clientId],
        )).firstOrNull;
        if (_disposed) return;
        match = found;
        matchName = client?.displayName ?? '';
        clientId = found.clientId;
        final last = lastUsedTask(
          tasks.where((t) => t.clientId == found.clientId),
          now: _now(),
        );
        if (last != null) {
          _pick(last);
          preselectedMostRecent = true;
          await _names(last);
        } else if (canCreate) {
          // The client has no task yet: a new one for it.
          target = LogMeetingTarget.newTask;
        }
      }
      if (!_disposed) notifyListeners();
    } catch (_) {
      // Nothing preselected: the user picks.
    }
  }

  void _pick(Task? t) {
    task = t;
    if (t != null) {
      final log = laneLog(t);
      billable = log.isEmpty ? true : log.last.billable;
    }
  }

  void pick(Task? t) {
    _pick(t);
    preselectedMostRecent = false;
    taskClientName = '';
    taskProjectName = '';
    notifyListeners();
    if (t != null) unawaited(_names(t).then((_) => _notify()));
  }

  /// The client and project names of [t], for its caption.
  Future<void> _names(Task t) async {
    try {
      final client = t.clientId.isEmpty
          ? null
          : (await services.clients.getByIds(
              companyId: companyId,
              ids: [t.clientId],
            )).firstOrNull;
      final project = t.projectId.isEmpty
          ? null
          : (await services.projects.getByIds(
              companyId: companyId,
              ids: [t.projectId],
            )).firstOrNull;
      if (_disposed || task?.id != t.id) return;
      taskClientName = client?.displayName ?? '';
      taskProjectName = project?.name ?? '';
    } catch (_) {
      // No caption: the picker still names the task.
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void setTarget(LogMeetingTarget next) {
    target = next;
    notifyListeners();
  }

  void setClient(String id) {
    if (id != clientId) projectId = '';
    clientId = id;
    notifyListeners();
  }

  void setProject(String id, {String clientOfProject = ''}) {
    projectId = id;
    if (clientOfProject.isNotEmpty) clientId = clientOfProject;
    notifyListeners();
  }

  void setBillable(bool v) {
    billable = v;
    notifyListeners();
  }

  /// The meeting's times to the whole second, as the server keeps them, so
  /// an Undo's expected log and the lane's "Meeting logged" match the entry
  /// after a sync.
  static DateTime _second(DateTime t) => DateTime.fromMillisecondsSinceEpoch(
    t.millisecondsSinceEpoch ~/ 1000 * 1000,
    isUtc: true,
  );

  TimeEntry _entry(String description) => TimeEntry(
    start: _second(event.start),
    stop: _second(event.end),
    description: description,
    billable: billable,
  );

  /// Logs the meeting, through the outbox, and records it as logged on this
  /// device. A new task carries `meta.calendar_event_id`; an entry added to
  /// an existing task carries none (the device's record de-duplicates it).
  Future<LogMeetingResult?> save(String description) async {
    if (!canSave) return null;
    busy = true;
    notifyListeners();
    try {
      final result = target == LogMeetingTarget.newTask
          ? await _create(description)
          : await _append(description);
      if (result is LogMeetingSaved) {
        await meetings.markLogged(companyId, event.logKey, result.taskId);
      }
      return result;
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<LogMeetingResult> _create(String description) async {
    final statuses = await services.taskStatuses
        .watchAll(companyId: companyId)
        .first;
    final entry = _entry('');
    final draft = emptyTask().copyWith(
      description: htmlFromPlainText(description),
      clientId: clientId,
      projectId: projectId,
      statusId: statuses.isEmpty ? '' : statuses.first.id,
      timeLog: [entry],
      meta: TaskMeta(calendarEventId: event.logKey),
    );
    final saved = await services.tasks.create(
      companyId: companyId,
      draft: draft,
    );
    return LogMeetingSaved(
      taskId: saved.entity.id,
      taskName: description,
      created: true,
      before: const [],
      after: [entry],
    );
  }

  Future<LogMeetingResult> _append(String description) async {
    final picked = task!;
    final fresh =
        (await services.tasks.getByIds(
          companyId: companyId,
          ids: [picked.id],
        )).firstOrNull ??
        picked;
    if (fresh.isInvoiced) {
      return const LogMeetingRefused(TimeLogReplaceResult.refused);
    }
    final before = laneLog(fresh);
    final next = sortTimeLog([...before, _entry(description)]);
    final problem = timeLogProblem(next);
    if (problem != null) {
      return LogMeetingRefused(TimeLogReplaceResult.invalid, problem: problem);
    }
    final result = await services.tasks.replaceTimeLog(
      companyId: companyId,
      taskId: fresh.id,
      expected: before,
      next: next,
    );
    if (result != TimeLogReplaceResult.saved) return LogMeetingRefused(result);
    return LogMeetingSaved(
      taskId: fresh.id,
      taskName: taskPrimaryLabel(fresh),
      created: false,
      before: before,
      after: next,
    );
  }

  /// Puts back what [saved] did: the entry comes off the task (a task made
  /// for the meeting is archived too), and the meeting is offered again.
  static Future<bool> undo(
    Services services,
    String companyId,
    DeviceMeetingsModel meetings,
    DeviceEvent event,
    LogMeetingSaved saved,
  ) async {
    // A task made offline may have synced since: its real id.
    final id = await services.tasks.resolveId(saved.taskId);
    final result = await services.tasks.replaceTimeLog(
      companyId: companyId,
      taskId: id,
      expected: saved.after,
      next: saved.before,
    );
    if (result != TimeLogReplaceResult.saved) return false;
    if (saved.created) {
      // Archived, so the server's duplicate guard (which skips archived
      // tasks) lets the meeting be logged again.
      await services.tasks.archive(companyId: companyId, id: id);
    }
    await meetings.unmarkLogged(companyId, event.logKey);
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
