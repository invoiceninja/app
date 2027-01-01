import 'package:go_router/go_router.dart';
import 'package:decimal/decimal.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/task_lines_choice.dart';
import 'package:admin/domain/tasks/task_merge.dart';
import 'package:admin/domain/tasks/task_merger.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/entity_picker_field.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/tasks/widgets/finished_project_offer.dart';
import 'package:admin/ui/features/tasks/widgets/quick_log_time_sheet.dart'
    show quickLogTaskLabel;
import 'package:admin/domain/tasks/task_time_move.dart';
import 'package:admin/ui/features/tasks/widgets/merge_tasks_dialog.dart';
import 'package:admin/ui/features/tasks/widgets/move_time_dialog.dart';
import 'package:admin/ui/core/list/entity_list_screen_scaffold.dart'
    show SelectionActionOutcome;
import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/task_lines_pref.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/domain/billing/invoice_line_grouping.dart';
import 'package:admin/data/models/domain/task_status.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/menu_bar/menu_bar_state.dart' show isOwnTimer;
import 'package:admin/domain/quick_create.dart';
import 'package:admin/domain/run_template.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/dialogs/booked_start_dialog.dart';
import 'package:admin/ui/core/dialogs/confirm_start_scheduled_dialog.dart';
import 'package:admin/ui/core/detail/activity_note_actions.dart';
import 'package:admin/ui/core/detail/copy_entity_link.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/core/detail/entity_quick_actions.dart';
import 'package:admin/ui/core/detail/standard_entity_action_items.dart';
import 'package:admin/ui/core/detail/standard_entity_actions.dart';
import 'package:admin/ui/core/sync/require_synced.dart';
import 'package:admin/ui/core/utils/task_status_colors.dart';
import 'package:admin/ui/core/utils/session_permissions.dart';
import 'package:admin/ui/core/widgets/add_to_invoice_dialog.dart';
import 'package:admin/ui/features/tasks/widgets/bill_time_dialog.dart';
import 'package:admin/domain/tasks/time_up_to.dart';
import 'package:admin/domain/tasks/task_rate.dart';
import 'package:admin/domain/tasks/task_rounding.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/invoice_append_context.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/task_service_dates.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/unbilled_line_items.dart';
import 'package:admin/ui/features/billing_shared/seed_billing_create_defaults.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';
import 'package:admin/ui/features/invoices/widgets/detail/run_template_dialog.dart';
import 'package:admin/ui/features/tasks/task_create_defaults.dart';
import 'package:admin/ui/features/tasks/task_round_up_lookup.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart';
import 'package:admin/ui/features/tasks/widgets/task_status_dialog.dart';
import 'package:admin/ui/features/tasks/widgets/timer_notification_offer.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/number_label.dart';

final _log = Logger('TaskActions');

/// Action set surfaced for a task. Mirrors `ProductAction` — only the
/// edit / archive / restore / delete / purge branches are wired through
/// the standard infrastructure; start/stop/resume mutate `time_log` on a
/// fresh edit-screen open, viewClient navigates, and the invoice-related
/// actions render disabled with a coming-soon tooltip (the entities
/// haven't been wired yet).
enum TaskAction {
  edit,
  start,
  stop,
  resume,
  changeStatus,
  moveTime,

  /// An invoiced task's timer starts nowhere: more of the same work goes
  /// on a new task like it.
  continueTask,
  newInvoice,
  addToInvoice,
  runTemplate,
  addComment,
  logCall,
  viewClient,
  clone,
  copyLink,
  archive,
  restore,
  delete,
}

class TaskActions {
  TaskActions._();

  /// Actions the old admin-portal hid on a brand-new (unsaved) record.
  /// Fed to `filterForEditScreen` so the create screen drops clone /
  /// archive / restore / delete.
  static bool isLifecycle(TaskAction action) {
    switch (action) {
      case TaskAction.clone:
      case TaskAction.archive:
      case TaskAction.restore:
      case TaskAction.delete:
      // Nothing to render until the server has the task.
      case TaskAction.runTemplate:
        return true;
      default:
        return false;
    }
  }

  /// After-save actions whose [dispatch] navigates unconditionally; the
  /// create-mode edit scaffold uses this to keep that navigation instead of
  /// redirecting to the detail screen. See `InvoiceActions.navigatesOnCreate`.
  /// `addToInvoice` (dismissable picker dialog) is excluded — it doesn't
  /// always navigate. `viewClient` never reaches an edit screen at all now
  /// (`isNavigationOnly`), so it can't be an after-save action either.
  static bool navigatesOnCreate(TaskAction action) {
    switch (action) {
      case TaskAction.newInvoice:
        return true;
      default:
        return false;
    }
  }

  /// Whether the server refuses any edit of [task]: it is invoiced and the
  /// company locks those. `isInvoiced` alone still
  /// means no timer and nothing to bill (docs/tasks-views.md § An invoiced
  /// task is locked only when the company says so).
  static bool isLocked(AuthSession? session, Task task) =>
      task.isInvoiced && (session?.currentCompany?.invoiceTaskLock ?? true);

  /// Whether an inline one-tap timer toggle should render for [task]:
  /// not invoiced (server-immutable), not soft-deleted, and already synced
  /// (a `tmp_` row has no server id the time-log PUT can target). Callers
  /// that lay out around the button read this; the shared
  /// `InlineTimerToggleButton` self-gates on it too.
  static bool canToggleTimer(Task task) =>
      !task.isInvoiced && !task.isDeleted && !task.id.startsWith('tmp_');

  /// Whether the signed-in user may change [task] — the server's rule for
  /// every task write (`AuthSession.canEditRecord`), a timer start or stop
  /// included.
  static bool canEditTask(AuthSession? session, Task task) =>
      session?.canEditRecord(
        'task',
        createdBy: task.userId,
        assignedTo: task.assignedUserId,
        recordId: task.id,
      ) ??
      false;

  /// [canToggleTimer] for this user: a start or stop is a `PUT /tasks/{id}`,
  /// which `UpdateTaskRequest` refuses — with a 401 — to anyone who may not
  /// edit the task, so no timer control is offered to them. That 401 used to
  /// sign them out (see `docs/sync.md` § A permission denial is a 401 too).
  static bool canTimeTask(BuildContext context, Task task) =>
      canToggleTimer(task) &&
      canEditTask(context.read<Services>().auth.session.value, task);

  /// One-tap start/stop of [task]'s timer through the outbox (repo
  /// primitives), guarded against unsynced `tmp_` rows, with a success
  /// toast. The single code path shared by every inline surface — the
  /// daily row, the list rows, the kanban card, and the detail KPI strip.
  /// "Not running" always starts (the repo seeds description/billable from
  /// the last entry); the explicit ⋮ Start/Stop/Resume menu is separate.
  static Future<void> toggleTimer(
    BuildContext context,
    Services services,
    String companyId,
    Task task,
  ) async {
    // No affordance exists for invoiced/deleted tasks (every visual button
    // self-gates via canToggleTimer). Guard here too so the keyboard path
    // can't mutate one or fire a lying toast. A `tmp_` task still falls
    // through to requireSynced below, keeping its "not synced yet" toast.
    if (task.isInvoiced || task.isDeleted) return;
    if (!canEditTask(services.auth.session.value, task)) return;
    if (!requireSynced(context, task.id)) return;
    if (!task.isRunning) {
      // Starting is never a bare `save` from here: it may need to claim a
      // booking, prompt, or refuse outright. [_beginTimer] owns the toast too,
      // because three of the five outcomes write nothing.
      await _beginTimer(context, services, companyId, task);
      return;
    }
    await services.tasks.stopRunningTimer(
      companyId: companyId,
      taskId: task.id,
    );
    if (!context.mounted) return;
    Notify.success(context, context.tr('stopped_task'));
  }

  /// The home-screen widgets' Start (`docs/home-screen-widgets.md` § The only
  /// write is a queued command): the app has just opened [taskId]'s record for
  /// the widget's tap, and starts it the way the record's own Start would —
  /// the booking question, the In-progress status and Undo included.
  ///
  /// Quietly nothing for a task that is running already, gone, unsynced, or
  /// one this user may not time: the record is on screen and says so itself.
  ///
  /// [announce] is a pinned timer's Android launcher shortcut
  /// (docs/pinned-timers.md): its start always says "Started (name)" with
  /// Undo, even on a phone, since it was made from outside the app; and, as
  /// a pin's ▶ in the timer panel, it switches from the one other timer of
  /// the user's running in the company, saying "Stopped (that one), started
  /// (name)". [label] is the pin's own name, else the task's is used.
  static Future<void> startFromWidget(
    BuildContext context, {
    required String companyId,
    required String taskId,
    String? description,
    bool? billable,
    bool announce = false,
    String? label,
  }) async {
    final services = context.read<Services>();
    if (services.auth.session.value?.currentCompanyId != companyId) return;
    // The server's copy first, as the widget's Stop does: started on another
    // device since, the local row would take a second running entry. Bounded,
    // and skipped offline — then the local copy is all there is.
    try {
      await services.tasks
          .refreshByIds(companyId: companyId, ids: [taskId])
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
    final task = await services.tasks
        .watch(companyId: companyId, id: taskId)
        .first;
    if (task == null || task.isRunning || !context.mounted) return;
    if (!canTimeTask(context, task)) return;
    final switchFrom = announce
        ? await shortcutSwitchFrom(services, companyId, task)
        : null;
    if (!context.mounted) return;
    final name = label?.trim() ?? '';
    // A pin's description and Billable (docs/pinned-timers.md).
    await _beginTimer(
      context,
      services,
      companyId,
      task,
      description: description,
      billable: billable,
      announceName: announce
          ? (name.isNotEmpty ? name : _confirmSubject(task))
          : null,
      switchFrom: switchFrom,
    );
  }

  /// The timer a launcher shortcut's start switches from: the one other
  /// running task of the user's own in [companyId] that they may stop — the
  /// panel's Switch rule — or null when there is none, or more than one.
  @visibleForTesting
  static Future<Task?> shortcutSwitchFrom(
    Services services,
    String companyId,
    Task starting,
  ) async {
    final session = services.auth.session.value;
    if (session == null) return null;
    final others =
        (await services.tasks
                // The list is the whole company's: enough of it that a team's
                // timers don't push the user's own out, as the panel reads.
                .watchRunningList(companyId: companyId, limit: 50)
                .first)
            .where(
              (t) =>
                  t.id != starting.id &&
                  t.isRunning &&
                  isOwnTimer(t, session.userId),
            )
            .toList();
    if (others.length != 1) return null;
    final only = others.single;
    return canToggleTimer(only) && canEditTask(session, only) ? only : null;
  }

  /// The menu bar's start (docs/menu-bar-timer.md): a plain start with nothing
  /// on screen, moving the task to In progress as every other start does.
  ///
  /// False, having written nothing, when it takes a person: a booking to claim
  /// or ask about, or a task this user can't start. The caller then opens the
  /// record and goes through [startFromWidget].
  ///
  /// [at] is the tap's time for a start made outside the app and applied
  /// later — a quick start from the Lock Screen or a Control
  /// (docs/timer-everywhere.md): the entry starts then, and the plan is made
  /// as of then.
  static Future<bool> startInBackground(
    Services services, {
    required String companyId,
    required String taskId,
    required String Function(String key) tr,
    DateTime? at,
    TaskClaimFrom? answer,
    DateTime? bookedStart,
    String? description,
    bool? billable,
  }) async {
    // [description] and [billable] are a pinned timer's (docs/pinned-timers.md),
    // on a new session only.
    // [answer] is a watch's answer to a booking (docs/watch-apps.md), offered
    // for the booking that began at [bookedStart]: it claims that booking as
    // of [at], or nothing.
    assert(answer == null || (bookedStart != null && at != null));
    // The server's copy first, as in [startFromWidget], but for less long:
    // the menu has closed and nothing says the click was heard.
    try {
      await services.tasks
          .refreshByIds(companyId: companyId, ids: [taskId])
          .timeout(const Duration(seconds: 2));
    } catch (_) {}
    final session = services.auth.session.value;
    if (session?.currentCompanyId != companyId) return false;
    final task = await services.tasks
        .watch(companyId: companyId, id: taskId)
        .first;
    if (task == null || task.isRunning) return false;
    if (!canToggleTimer(task) || !canEditTask(session, task)) return false;

    final roundUpSeconds = await lookupTaskRoundUpSeconds(
      services,
      companyId: companyId,
      clientId: task.clientId,
    );
    final now = DateTime.now();
    final plan = planTaskStart(
      task.timeLog,
      now: at == null || at.isAfter(now) ? now : at,
      dueDate: task.dueDate,
      estimatedSeconds: task.estimatedSeconds,
      roundUpSeconds: roundUpSeconds,
      claimFrom: answer ?? TaskClaimFrom.now,
    );
    final planned = answer == null
        ? plan.outcome == TaskStartOutcome.append ||
              plan.outcome == TaskStartOutcome.resume
        : plan.outcome == TaskStartOutcome.claim;
    if (!planned) return false;
    final statuses = await services.taskStatuses
        .watchAll(companyId: companyId)
        .first;
    final result = await services.tasks.startTimer(
      companyId: companyId,
      taskId: taskId,
      startStatusId: _inProgressIn(statuses, task, tr)?.id,
      roundUpSeconds: roundUpSeconds,
      startAt: at,
      claimFrom: answer ?? TaskClaimFrom.now,
      bookedStart: answer == null ? null : bookedStart,
      description: description,
      billable: billable,
    );
    return result == TaskStartResult.started ||
        result == TaskStartResult.resumed ||
        (answer != null && result == TaskStartResult.claimed);
  }

  /// The menu bar's New Task: one already running, In progress, and named
  /// [description] — or, left blank, the company's default, as the form starts
  /// with. Its id, or null when it could not be saved.
  static Future<String?> createInBackground(
    Services services, {
    required String companyId,
    required String description,
    required String Function(String key) tr,
  }) async {
    if (services.auth.session.value?.currentCompanyId != companyId) {
      return null;
    }
    try {
      // The clock starts when it was asked for.
      final now = DateTime.now();
      var words = description;
      if (words.isEmpty) {
        words = defaultTaskDescriptionSetting(
          await services.settings.resolved(companyId: companyId),
        );
      }
      var draft = emptyTask().copyWith(
        description: words,
        timeLog: planTaskStart(const [], now: now).entries,
        updatedAt: now.toUtc(),
      );
      final statuses = await services.taskStatuses
          .watchAll(companyId: companyId)
          .first;
      // Never blank where there is one: see `ProjectQuickAddTask`.
      final status = _inProgressIn(statuses, draft, tr) ?? statuses.firstOrNull;
      draft = draft.copyWith(statusId: status?.id ?? '');
      final made = await services.tasks.create(
        companyId: companyId,
        draft: draft,
      );
      return made.entity.id;
    } catch (e, st) {
      _log.warning('menu bar task not created', e, st);
      return null;
    }
  }

  /// Names a task [createInBackground] made. It may have reached the server,
  /// and so changed its id, since.
  static Future<void> renameInBackground(
    Services services, {
    required String companyId,
    required String taskId,
    required String description,
  }) async {
    if (services.auth.session.value?.currentCompanyId != companyId) return;
    final id = await services.db.idRemapDao.resolveAnyType(taskId) ?? taskId;
    final task = await services.tasks.watch(companyId: companyId, id: id).first;
    if (task == null) return;
    await services.tasks.save(
      companyId: companyId,
      task: task.copyWith(description: description),
    );
  }

  /// Display label for the "Are you sure?" prompt, so a confirm fired
  /// from a long list says which record it's about. Blank is fine — the
  /// dialog just omits the line.
  static String _confirmSubject(Task task) => task.description.trim().isNotEmpty
      ? task.description.trim()
      : (task.number.isEmpty ? '' : numberLabel(task.number));

  static List<EntityActionItem<TaskAction>> itemsFor(
    BuildContext context,
    Task task,
    void Function(TaskAction) onTap,
  ) {
    final me = context.read<Services>().auth.session.value?.currentCompany;
    // Archive, restore and delete all need `edit_task`: the server authorizes
    // each through `EntityPolicy::edit` (there is no `delete_*` permission).
    // Ungated, a view-only user was offered Restore — one tap from the
    // record's state banner — for a mutation the server refuses.
    // The server's rule, not just the permission: the record's creator or
    // assignee may change it too (`AuthSession.canEditRecord`).
    final canEditTask =
        context.read<Services>().auth.session.value?.canEditRecord(
          'task',
          createdBy: task.userId,
          assignedTo: task.assignedUserId,
          recordId: task.id,
        ) ??
        false;
    final canArchive =
        canEditTask && task.archivedAt == null && !task.isDeleted;
    final canRestore =
        canEditTask && (task.archivedAt != null || task.isDeleted);
    // The two invoicing actions need the invoices module AND the matching
    // invoice permission — the module alone used to decide, which offered New
    // Invoice to a user the server would then refuse.
    final invoicesOn = me?.moduleEnabled(EntityType.invoice) ?? false;
    final canCreateInvoice =
        invoicesOn &&
        (me?.can(createPermissionFor(EntityType.invoice)) ?? false);
    // Add To Invoice opens an invoice that already exists and saves it — an
    // edit of *that* invoice, which the server allows its creator as well as
    // a holder of `edit_invoice`. Which invoice is not known until it is
    // picked, so the action is offered to anyone who could own one.
    final canEditInvoice =
        invoicesOn &&
        ((me?.can('edit_invoice') ?? false) ||
            (me?.can(createPermissionFor(EntityType.invoice)) ?? false));
    // Permission gate, matching the linked name in the record's header.
    // Read lazily here (itemsFor runs per build) so it re-resolves on a
    // company switch.
    final canViewClient = me?.can('view_client') ?? false;

    // Start/Stop/Resume — only one renders at a time, gated by task state and,
    // like Archive, by the edit rule (see [canTimeTask]).
    EntityActionItem<TaskAction>? timerItem;
    if (canEditTask && !task.isInvoiced && !task.isDeleted) {
      if (task.isRunning) {
        timerItem = EntityActionItem(
          kind: TaskAction.stop,
          icon: Icons.stop_circle_outlined,
          label: context.tr('stop'),
          enabled: true,
          onTap: () => onTap(TaskAction.stop),
        );
      } else if (task.timeLog.isNotEmpty &&
          task.workedTime() > Duration.zero &&
          task.scheduleStateAt(DateTime.now()) != TaskScheduleState.late) {
        // "Resume" claims previously-worked time, so it may only appear when
        // there IS some. A task whose log is a booking has never been worked
        // — offering to resume it was invoiceninja/app#149's opening
        // complaint, and the word is the part that misleads.
        timerItem = EntityActionItem(
          kind: TaskAction.resume,
          icon: Icons.play_circle_outlined,
          label: context.tr('resume'),
          enabled: true,
          onTap: () => onTap(TaskAction.resume),
        );
      } else {
        timerItem = EntityActionItem(
          kind: TaskAction.start,
          icon: Icons.play_circle_outlined,
          label: context.tr('start'),
          enabled: true,
          onTap: () => onTap(TaskAction.start),
        );
      }
    }

    // A soft-deleted task is read-only: the server will not edit it, time it
    // or bill it, so what would do any of those is not offered — as on a
    // deleted client. Viewing its client, linking to it and restoring it are.
    final live = !task.isDeleted;
    final edit = editActionItem<TaskAction>(
      context: context,
      kind: TaskAction.edit,
      onTap: () => onTap(TaskAction.edit),
    );
    return [
      // Edit stays in the list for a deleted task, disabled: a disabled item
      // is hidden from every menu and bar, but the wide list row still finds
      // it (`isEdit`) and draws the greyed pencil — without it the row's
      // `⋮` would slide into the pencil's place, out of line with its
      // neighbours.
      if (live)
        edit
      else
        EntityActionItem(
          kind: edit.kind,
          icon: edit.icon,
          label: edit.label,
          // No handler: a disabled item is never tapped.
          enabled: false,
          isPrimary: true,
          isEdit: true,
        ),
      ?timerItem,
      if (live &&
          canEditTask &&
          !isLocked(context.read<Services>().auth.session.value, task))
        EntityActionItem(
          kind: TaskAction.changeStatus,
          icon: Icons.label_outline,
          label: context.tr('change_status'),
          enabled: !task.id.startsWith('tmp_'),
          onTap: () => onTap(TaskAction.changeStatus),
        ),
      if (canEditTask &&
          canMoveTimeOf(task) &&
          movableTimeEntries(task).isNotEmpty)
        EntityActionItem(
          kind: TaskAction.moveTime,
          icon: Icons.drive_file_move_outlined,
          label: context.tr('move_time'),
          enabled: !task.id.startsWith('tmp_'),
          menuOnly: true,
          // Not on the edit screen: it moves time the server has, not what
          // the form holds.
          isNavigationOnly: true,
          onTap: () => onTap(TaskAction.moveTime),
        ),
      if (live && canCreateInvoice)
        EntityActionItem(
          kind: TaskAction.newInvoice,
          icon: Icons.receipt_long_outlined,
          label: context.tr('new_invoice'),
          // Mirrors admin-portal/React: a running task would bill a live-timer
          // snapshot, and an invoiced task would double-bill + lock; gate both.
          // (No clientId requirement — the client is chosen on the new invoice.)
          enabled:
              !task.id.startsWith('tmp_') &&
              !task.isInvoiced &&
              !task.isRunning,
          onTap: () => onTap(TaskAction.newInvoice),
        ),
      // Appends to an invoice that already exists — an edit of that invoice.
      if (live && canEditInvoice)
        EntityActionItem(
          kind: TaskAction.addToInvoice,
          icon: Icons.playlist_add,
          // `action_add_to_invoice`, not `add_to_invoice` — the latter is
          // "Add to invoice :invoice" (invoiceninja/app#35).
          label: context.tr('action_add_to_invoice'),
          // Mirrors admin-portal: only an un-invoiced, non-running task
          // tied to a client can be appended to an existing invoice.
          enabled:
              !task.id.startsWith('tmp_') &&
              task.clientId.isNotEmpty &&
              !task.isInvoiced &&
              !task.isRunning,
          onTap: () => onTap(TaskAction.addToInvoice),
        ),
      if (live)
        EntityActionItem(
          kind: TaskAction.runTemplate,
          icon: Icons.article_outlined,
          label: context.tr('run_template'),
          enabled: !task.id.startsWith('tmp_'),
          menuOnly: true,
          onTap: () => onTap(TaskAction.runTemplate),
        ),
      // A note writes nothing on the task itself, so it is offered to anyone
      // who can see the record — the server asks only `can('view')`.
      if (live) ...[
        addCommentActionItem(
          context: context,
          kind: TaskAction.addComment,
          onTap: () => onTap(TaskAction.addComment),
        ),
        logCallActionItem(
          context: context,
          kind: TaskAction.logCall,
          onTap: () => onTap(TaskAction.logCall),
        ),
      ],
      if (task.clientId.isNotEmpty && canViewClient)
        EntityActionItem(
          kind: TaskAction.viewClient,
          icon: Icons.person_outline,
          label: context.tr('view_client'),
          enabled: true,
          // Navigation only — must not reach the edit screen, where
          // `EntityEditScaffold._onAction` would save the dirty form (or
          // create the record) before dispatching it.
          isNavigationOnly: true,
          onTap: () => onTap(TaskAction.viewClient),
        ),
      // Cloning opens a new task: a create.
      if (live && (me?.can(createPermissionFor(EntityType.task)) ?? false))
        EntityActionItem(
          kind: TaskAction.clone,
          icon: Icons.copy_outlined,
          label: context.tr('clone_task'),
          enabled: true,
          onTap: () => onTap(TaskAction.clone),
        ),
      ?copyLinkActionItem(
        context: context,
        kind: TaskAction.copyLink,
        entityId: task.id,
        onTap: () => onTap(TaskAction.copyLink),
      ),
      ?archiveActionItem(
        context: context,
        subject: _confirmSubject(task),
        kind: TaskAction.archive,
        canArchive: canArchive,
        onTap: () => onTap(TaskAction.archive),
      ),
      ?restoreActionItem(
        context: context,
        kind: TaskAction.restore,
        canRestore: canRestore,
        onTap: () => onTap(TaskAction.restore),
      ),
      ?deleteActionItem(
        context: context,
        subject: _confirmSubject(task),
        kind: TaskAction.delete,
        canDelete: canEditTask && !task.isDeleted,
        onTap: () => onTap(TaskAction.delete),
      ),
    ];
  }

  /// The three kinds that write the time log. One of them is on screen at a
  /// time, and a host that shows a tile for it marks that tile busy while the
  /// write is in flight — see [quickItemsFor].
  static bool isTimerAction(TaskAction action) =>
      action == TaskAction.start ||
      action == TaskAction.continueTask ||
      action == TaskAction.stop ||
      action == TaskAction.resume;

  /// The task screen's quick-action strip, most-used first. The strip shows
  /// the first few that apply (`pickQuickActions`); the rest stay one tap
  /// further away in the `⋮` menu, which still lists everything.
  ///
  /// Every tile is the *same item* [itemsFor] builds, looked up by kind, so
  /// its gates cannot drift from the menu's — in particular the timer tile is
  /// whichever of Start / Resume / Stop [itemsFor] decided on, and the word
  /// Resume appears here under exactly the rule that lets it appear there
  /// (`docs/task-scheduling.md`). It runs through the host's dispatcher, i.e.
  /// `planTaskStart`; nothing here opens a time entry.
  ///
  /// [timerBusy] is true while a timer write the host started is in flight.
  /// The tile then stays where it is, inert, rather than vanishing and
  /// shifting its neighbours — or taking a second tap that would stop the
  /// timer the first one is still starting.
  ///
  /// `applies` is about relevance, not ability: the two invoicing tiles are
  /// worth a slot only once there is something to bill — time worked, or an
  /// estimate, which is what a task invoiced ahead of the work is billed at
  /// (`taskBillableHours`).
  static List<EntityQuickAction<TaskAction>> quickItemsFor(
    BuildContext context,
    Task task,
    void Function(TaskAction) onTap, {
    ValueListenable<bool>? timerBusy,
  }) {
    // A deleted task is read-only, and an unsynced one would answer every
    // tile with "sync first" — the banner says that once instead.
    if (task.isDeleted || task.id.startsWith('tmp_')) return const [];
    final items = itemsFor(context, task, onTap);
    EntityQuickAction<TaskAction>? pick(
      TaskAction kind,
      String shortLabel, {
      bool applies = true,
      ValueListenable<bool>? busy,
    }) {
      final item = findActionItem<TaskAction>(items, kind);
      if (item == null) return null;
      return EntityQuickAction(
        item: item,
        shortLabel: shortLabel,
        applies: applies,
        busy: busy,
      );
    }

    final billable =
        task.billableDuration().inSeconds > 0 || task.estimatedSeconds > 0;
    final canContinue =
        task.isInvoiced && sessionMayCreate(context, EntityType.task);
    return [
      // At most one of the three exists.
      ?pick(TaskAction.stop, context.tr('stop'), busy: timerBusy),
      ?pick(TaskAction.resume, context.tr('resume'), busy: timerBusy),
      ?pick(TaskAction.start, context.tr('start'), busy: timerBusy),
      // Only here: in a menu, where a task's timer has never been, it would be
      // one more thing to read past.
      if (canContinue)
        EntityQuickAction(
          item: EntityActionItem(
            kind: TaskAction.continueTask,
            icon: Icons.play_circle_outlined,
            label: context.tr('start_timer_on_new_task'),
            enabled: true,
            onTap: () => onTap(TaskAction.continueTask),
          ),
          shortLabel: context.tr('start_timer_on_new_task'),
          busy: timerBusy,
        ),
      ?pick(TaskAction.newInvoice, context.tr('invoice'), applies: billable),
      ?pick(
        TaskAction.addToInvoice,
        context.tr('action_add_to_invoice'),
        applies: billable,
      ),
      ?pick(TaskAction.clone, context.tr('clone')),
    ];
  }

  static Future<void> dispatch(
    BuildContext context,
    Services services,
    String companyId,
    Task task,
    TaskAction action,
  ) async {
    switch (action) {
      case TaskAction.edit:
        goEntityEdit(context, '/tasks', task.id);
      case TaskAction.start:
        // tmp ids haven't synced yet — server can't accept a time-log
        // change for an entity it doesn't know exists.
        if (!requireSynced(context, task.id)) return;
        await _beginTimer(context, services, companyId, task);
      case TaskAction.stop:
        if (!requireSynced(context, task.id)) return;
        await _stopTimer(context, services, companyId, task);
      case TaskAction.resume:
        if (!requireSynced(context, task.id)) return;
        await _beginTimer(context, services, companyId, task);
      case TaskAction.changeStatus:
        if (!requireSynced(context, task.id)) return;
        final statusId = await showTaskStatusDialog(
          context,
          companyId: companyId,
          current: task.statusId,
        );
        if (statusId == null || !context.mounted) return;
        final changed = await services.tasks.setStatus(
          companyId: companyId,
          taskId: task.id,
          statusId: statusId,
        );
        if (changed && context.mounted) {
          Notify.success(context, context.tr('updated_task'));
          unawaited(
            offerToArchiveFinishedProject(
              context,
              companyId: companyId,
              task: task,
            ),
          );
        }
      case TaskAction.moveTime:
        if (!requireSynced(context, task.id)) return;
        await moveTime(context, services, companyId, task);
      case TaskAction.addComment:
        await promptAddCommentFor(
          context,
          entityId: task.id,
          submit: (text) => services.tasks.addComment(
            companyId: companyId,
            entityId: task.id,
            text: text,
          ),
        );
      case TaskAction.runTemplate:
        if (!requireSynced(context, task.id)) return;
        await runTemplate(
          context,
          entity: RunTemplateEntity.task,
          ids: [task.id],
          attachable: !task.isDeleted,
        );
      case TaskAction.logCall:
        await promptLogCallFor(
          context,
          companyId: companyId,
          entityId: task.id,
          subject: task.number.isEmpty ? '' : numberLabel(task.number),
          clientId: task.clientId,
          submit: (text) => services.tasks.addComment(
            companyId: companyId,
            entityId: task.id,
            text: text,
          ),
        );
      case TaskAction.viewClient:
        if (task.clientId.isEmpty) return;
        goEntityFullDetail(context, '/clients', task.clientId);
      case TaskAction.copyLink:
        await copyEntityLink(context, EntityType.task, task.id);
      case TaskAction.archive:
        await StandardEntityActions.archive(
          context: context,
          wireName: 'task',
          op: () => services.tasks.archive(companyId: companyId, id: task.id),
          undoOp: () =>
              services.tasks.restore(companyId: companyId, id: task.id),
        );
        if (!context.mounted) return;
        unawaited(
          offerToArchiveFinishedProject(
            context,
            companyId: companyId,
            task: task,
          ),
        );
      case TaskAction.restore:
        await StandardEntityActions.restore(
          context: context,
          wireName: 'task',
          op: () => services.tasks.restore(companyId: companyId, id: task.id),
        );
      case TaskAction.continueTask:
        await _continueOnNewTask(context, services, companyId, task);
      case TaskAction.clone:
        final draft = task.copyWith(
          id: '',
          archivedAt: null,
          isDeleted: false,
          isDirty: false,
          invoiceId: '',
          // A clone is a new task, not the same calendar event — drop the
          // calendar link so the server's dedupe guard doesn't 422 a save the
          // edit form has no field to fix.
          meta: null,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        );
        // A clone keeps its source's description, blank or not
        // (`seedTaskCreateDefaults` skips it).
        goEntityCreateFullWidth(context, '/tasks', extra: draft, isClone: true);
      case TaskAction.delete:
        if (!requireSynced(context, task.id)) return;
        await StandardEntityActions.delete(
          context: context,
          wireName: 'task',
          op: () => services.tasks.delete(companyId: companyId, id: task.id),
          undoOp: () =>
              services.tasks.restore(companyId: companyId, id: task.id),
        );
      case TaskAction.newInvoice:
        if (!requireSynced(context, task.id)) return;
        await invoiceTasks(context, services, companyId, [task]);
      case TaskAction.addToInvoice:
        if (!requireSynced(context, task.id)) return;
        await addTasksToInvoice(context, services, companyId, [task]);
    }
  }

  static TaskMerger _merger(Services services, String companyId) => TaskMerger(
    tasks: services.tasks,
    fetch: (id) async => Task.fromApi((await services.tasks.api.get(id)).data),
    awaitRow: (rowId) =>
        services.sync.awaitRow(rowId: rowId, companyId: companyId),
    // Only one that hasn't gone: not one on the wire.
    withdraw: (rowId) => services.sync.discardFailedSave(rowId, onlyIdle: true),
    isOnline: () => services.connectivity.isOnline,
    isCurrentCompany: () =>
        services.auth.session.value?.currentCompanyId == companyId,
  );

  /// Moves [sources]' chosen entries — from one task or several — to one
  /// task the user picks (the Day view's selection bar,
  /// docs/entry-bulk-edit.md). One source is the Move time dialog with them
  /// ticked; several ask only for the task, then move each source's entries
  /// as Move time does (offline: one batch for them all, the target first).
  static Future<void> moveEntries(
    BuildContext context,
    Services services,
    String companyId,
    Map<Task, List<TimeEntry>> sources,
  ) async {
    if (sources.isEmpty) return;
    if (sources.length == 1) {
      final MapEntry(key: task, value: entries) = sources.entries.single;
      return moveTime(
        context,
        services,
        companyId,
        task,
        initialEntries: entries,
      );
    }
    // Not a task still waiting for its create: Move time reads it from the
    // server.
    if (sources.keys.any((t) => t.id.startsWith('tmp_'))) {
      Notify.info(context, context.tr('sync_first_generic'));
      return;
    }
    final fromIds = {for (final t in sources.keys) t.id};
    final toId = await showDialog<String>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (ctx) => _MoveTargetDialog(
        tasks: () => services.tasks
            .watchAllActive(companyId: companyId)
            .map(
              (all) => [
                for (final t in all)
                  if (!fromIds.contains(t.id) &&
                      canMoveTimeOf(t) &&
                      !t.id.startsWith('tmp_') &&
                      canEditTask(services.auth.session.value, t))
                    t,
              ],
            ),
        watchTask: (id) => services.tasks.watch(companyId: companyId, id: id),
      ),
    );
    if (toId == null || !context.mounted) return;
    final target = await services.tasks
        .watch(companyId: companyId, id: toId)
        .first;
    if (!context.mounted || target == null) return;
    // Time going to another client is billed to them: say so first, as the
    // Move time dialog does.
    if (target.clientId.isNotEmpty &&
        sources.keys.any((t) => t.clientId != target.clientId)) {
      final ok = await showConfirmActionDialog(
        context,
        title: context.tr('move_time'),
        message: context.tr('move_time_client_changes_some'),
        confirmLabel: context.tr('move_time'),
      );
      if (!ok || !context.mounted) return;
    }
    final merger = _merger(services, companyId);
    var moved = 0;
    String? problem;
    var queued = false;
    final results = await merger.moveTimeFromMany(
      companyId: companyId,
      toId: toId,
      sources: {
        for (final MapEntry(key: from, value: entries) in sources.entries)
          from.id: entries,
      },
    );
    for (final result in results.values) {
      if (result == null) {
        moved++;
        continue;
      }
      if (kTaskMergeQueued.contains(result)) {
        queued = true;
        moved++;
      } else {
        problem ??= result;
      }
    }
    if (!context.mounted) return;
    if (problem != null) {
      Notify.error(
        context,
        context.tr(problem),
        detail: moved == 0
            ? null
            : context.tr('entries_moved_partly', {
                'done': '$moved',
                'count': '${sources.length}',
              }),
      );
    } else {
      Notify.success(
        context,
        context.tr(queued ? 'moved_time_queued' : 'moved_time'),
      );
    }
  }

  /// Asks which of [task]'s time to move and to which task, and moves it
  /// (invoiceninja/invoiceninja#9205).
  static Future<void> moveTime(
    BuildContext context,
    Services services,
    String companyId,
    Task task, {
    List<TimeEntry> initialEntries = const [],
  }) async {
    final formatter = await services.formatterFor(companyId);
    if (!context.mounted) return;
    final merger = _merger(services, companyId);
    final result = await showMoveTimeDialog(
      context,
      task: task,
      initialEntries: initialEntries,
      formatter: formatter,
      tasks: () => services.tasks
          .watchAllActive(companyId: companyId)
          .map(
            (all) => moveTimeTargets(
              all.where((t) => canEditTask(services.auth.session.value, t)),
              from: task,
            ),
          ),
      watchTask: (id) => services.tasks.watch(companyId: companyId, id: id),
      move: (toId, entries) => merger.moveTime(
        companyId: companyId,
        fromId: task.id,
        toId: toId,
        entries: entries,
      ),
    );
    if (result == null || !context.mounted) return;
    if (result.problemKey case final key?) {
      if (kTaskMergeQueued.contains(key)) {
        Notify.success(context, context.tr(key));
      } else {
        Notify.error(context, context.tr(key));
      }
    } else {
      Notify.success(context, context.tr('moved_time'));
    }
  }

  /// Makes one task of [selected] (invoiceninja/invoiceninja#4926). Completes
  /// with [SelectionActionOutcome.cancelled] when nothing was merged, which
  /// keeps the selection.
  static Future<Object?> mergeTasks(
    BuildContext context,
    Services services,
    List<Task> selected,
  ) async {
    if (selected.length < 2) {
      Notify.info(context, context.tr('merge_tasks_select'));
      return SelectionActionOutcome.cancelled;
    }
    // Said before anything is asked; the merge checks again, on the server's
    // copies.
    final problem = taskMergeProblem(selected);
    if (problem != null) {
      Notify.warning(context, context.tr(problem.messageKey));
      return SelectionActionOutcome.cancelled;
    }
    final companyId = services.auth.session.value!.currentCompanyId;
    final merger = _merger(services, companyId);
    final result = await showMergeTasksDialog(
      context,
      tasks: selected,
      merge: (keepId) => merger.merge(
        companyId: companyId,
        keepId: keepId,
        otherIds: [
          for (final t in selected)
            if (t.id != keepId) t.id,
        ],
      ),
    );
    if (result == null || !context.mounted) {
      return SelectionActionOutcome.cancelled;
    }
    if (result.problemKey case final key?) {
      if (kTaskMergeQueued.contains(key)) {
        Notify.success(context, context.tr(key));
        return null;
      }
      Notify.error(context, context.tr(key));
      return SelectionActionOutcome.cancelled;
    }
    Notify.success(context, context.tr('merged_tasks'));
    return null;
  }

  /// More of an invoiced task's work: a new task like it, its timer running.
  static Future<void> _continueOnNewTask(
    BuildContext context,
    Services services,
    String companyId,
    Task task,
  ) async {
    final toasts = Notify.capture(context);
    final router = GoRouter.of(context);
    final started = context.tr('timer_started_on_new_task');
    final open = context.tr('open');
    // No status yet, so In progress where there is one: the old task's own
    // may be Done.
    final blank = taskLike(task).copyWith(statusId: '');
    final status = await _inProgressStatus(context, services, companyId, blank);
    final fallback = status == null
        ? (await services.taskStatuses.watchAll(companyId: companyId).first)
              .firstOrNull
        : null;
    final now = DateTime.now();
    final made = await services.tasks.create(
      companyId: companyId,
      draft: blank.copyWith(
        statusId: (status ?? fallback)?.id ?? '',
        timeLog: planTaskStart(const [], now: now).entries,
        updatedAt: now.toUtc(),
      ),
    );
    toasts?.success(
      started,
      action: NotifyAction(open, () => router.go('/tasks/${made.entity.id}')),
    );
  }

  /// What of [billable] goes on the invoice: asks, when some of its time is
  /// from before the end of last month and some after
  /// (docs/invoice-task-lines.md § Billing a task up to the month's end).
  /// Null when called off.
  static Future<List<Task>?> _askUpTo(
    BuildContext context,
    Services services,
    String companyId,
    List<Task> billable,
    _TaskInvoiceContext ctx, {
    required String actionLabel,
  }) async {
    final now = DateTime.now();
    final upTo = timeUpTo(billable, now: now);
    if (upTo == null) return billable;
    if (upTo.parts.isNotEmpty) {
      final session = services.auth.session.value;
      // What the split writes: a new task, and a change to each old one.
      if (!sessionMayCreate(context, EntityType.task) ||
          billable.any(
            (t) => upTo.parts.containsKey(t.id) && !canEditTask(session, t),
          )) {
        return billable;
      }
      // The server rounds a task's time again on each save, and rounding
      // down takes some each time: no longer what was invoiced.
      final rounding = taskRounding(
        client: ctx.client,
        group: ctx.group,
        company: ctx.company,
      );
      // Offline, a change refused later could leave the time on both tasks
      // with the invoice already made.
      if (rounding.on || !await services.connectivity.isOnline) return billable;
      if (!context.mounted) return null;
    }
    final currencyId = ctx.formatter.currencyIdFor(
      clientCurrencyId: ctx.client?.currencyId,
      groupCurrencyId: ctx.group?.currencyId,
    );
    final precision = ctx.formatter.currencies[currencyId]?.precision ?? 2;
    final merger = _merger(services, companyId);
    // Said even once this screen has gone: the time may be on both tasks.
    final toasts = Notify.capture(context);
    final words = Localization.of(context);
    List<Task>? failed(String key) {
      toasts?.error(words?.lookup(key) ?? key);
      return null;
    }

    return showBillTimeDialog(
      context,
      all: billable,
      upTo: upTo,
      amountOf: (tasks) => tasks.fold(
        Decimal.zero,
        (sum, t) =>
            sum +
            (taskBillableHours(t, now: now) *
                    resolveTaskRate(
                      task: t,
                      project: ctx.projectsById[t.projectId],
                      client: ctx.client,
                      group: ctx.group,
                      company: ctx.company,
                    ))
                .round(scale: precision),
      ),
      formatter: ctx.formatter,
      currencyId: currencyId,
      actionLabel: actionLabel,
      now: now,
      split: () async {
        final out = <Task>[];
        var moved = false;
        try {
          for (final task in upTo.tasks) {
            final entries = upTo.parts[task.id];
            if (entries == null) {
              out.add(task);
              continue;
            }
            final r = await merger.splitOff(
              companyId: companyId,
              fromId: task.id,
              entries: entries,
            );
            if (r.made == null) {
              return failed(
                moved && r.problemKey != 'move_time_partly'
                    ? 'bill_time_some_moved'
                    : r.problemKey!,
              );
            }
            moved = true;
            out.add(r.made!);
          }
        } catch (_) {
          return failed('move_time_partly');
        }
        return out;
      },
    );
  }

  /// "Invoice Task": one pre-filled invoice from [tasks], which may span
  /// several projects — the tasks are clustered by project and the first line
  /// of each run carries a project header, since an invoice has one
  /// `project_id` and a line item has none.
  static Future<void> invoiceTasks(
    BuildContext context,
    Services services,
    String companyId,
    List<Task> tasks,
  ) async {
    final selected = _billableSelection(context, tasks);
    if (selected == null) return;
    final labels = TaskNoteLabels.of(context);
    final ctx = await _TaskInvoiceContext.load(services, companyId, selected);
    if (!context.mounted) return;
    final billable = await _askUpTo(
      context,
      services,
      companyId,
      selected,
      ctx,
      actionLabel: context.tr('new_invoice'),
    );
    if (billable == null) return;
    // The client's inclusive-tax mode, staged on the draft: the edit screen
    // seeds it only on a document with no priced line, and this one arrives
    // with its lines. Tasks carry no tax of their own, so the lines don't
    // change with it — but the document's taxes and totals do.
    final inclusive = await resolveCreateInclusiveTaxes(
      services.settings,
      companyId: companyId,
      clientId: ctx.clientId,
    );
    final grouping = TaskLinesPref.read(services);
    final personNames = grouping == TaskLineGrouping.byPerson
        ? await loadPersonNames(services, companyId)
        : const <String, String>{};
    if (!context.mounted) return;
    final noProject = context.tr('no_project');
    final unassigned = context.tr('unassigned');
    final unknownPerson = context.tr('task_lines_unknown_person');
    List<LineItem> build(TaskLineGrouping g, Map<String, String> names) =>
        tasksToLineItems(
          billable,
          grouping: g,
          personNames: names,
          noProjectLabel: noProject,
          unassignedLabel: unassigned,
          unknownPersonLabel: unknownPerson,
          projectsById: ctx.projectsById,
          company: ctx.company,
          formatter: ctx.formatter,
          client: ctx.client,
          group: ctx.group,
          hourLabel: labels.hour,
          hoursLabel: labels.hours,
          projectFieldLabel: labels.project,
        );
    final lineItems = build(grouping, personNames);
    if (lineItems.isEmpty) {
      Notify.info(context, context.tr('no_billable_tasks'));
      return;
    }
    final eInvoice = await eInvoiceForAddedTasks(
      services,
      companyId: companyId,
      eInvoice: null,
      before: const [],
      added: lineItems,
    );
    if (!context.mounted) return;
    final projectIds = billable.map((t) => t.projectId).toSet();
    // Before the navigation — see the note in [addTasksToInvoice].
    _reportSkipped(context, selected.length, tasks.length);
    goEntityCreateFullWidth(
      context,
      '/invoices',
      extra: emptyInvoice().copyWith(
        clientId: ctx.clientId,
        usesInclusiveTaxes: inclusive,
        // One `project_id` per invoice: link it only when every task agrees,
        // else the document would be labelled with one project while carrying
        // another's lines. Matches the server, which leaves it null for a
        // multi-project bulk invoice (`ProjectRepository::invoice`).
        projectId: projectIds.length == 1 ? projectIds.first : '',
        lineItems: lineItems,
        eInvoice: eInvoice,
      ),
    );
    // The invoice says how its task lines were made, and Change makes them
    // again another way, in the same unsaved invoice
    // (docs/invoice-task-lines.md).
    services.stageCreateEditorHook('/invoices', (editor, editorContext) {
      if (editor is! InvoiceEditViewModel) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!editorContext.mounted || editor.isDisposed) return;
        Notify.success(
          editorContext,
          editorContext.tr(taskLinesAddedKey(grouping)),
          action: NotifyAction(
            editorContext.tr('change'),
            () => unawaited(
              regroupInvoiceTaskLines(
                editorContext,
                editor: editor,
                staged: lineItems,
                current: grouping,
                personNames: () => loadPersonNames(services, companyId),
                build: build,
                remember: (g) => TaskLinesPref.write(services, g),
              ),
            ),
          ),
        );
      });
    });
  }

  /// The toast after One-click Invoice task: how its lines were made.
  @visibleForTesting
  static String taskLinesAddedKey(TaskLineGrouping g) => switch (g) {
    TaskLineGrouping.perTask => 'task_lines_added_per_task',
    TaskLineGrouping.perDay => 'task_lines_added_per_day',
    TaskLineGrouping.byProject => 'task_lines_added_by_project',
    TaskLineGrouping.byPerson => 'task_lines_added_by_person',
  };

  /// The toast's Change: the Task lines sheet, then [staged] (the lines the
  /// action added) made again the picked way, where they stand among the
  /// invoice's lines. Lines edited since are left as they are: making them
  /// again would bill the same time twice.
  @visibleForTesting
  static Future<void> regroupInvoiceTaskLines(
    BuildContext context, {
    required InvoiceEditViewModel editor,
    required List<LineItem> staged,
    required TaskLineGrouping current,
    required Future<Map<String, String>> Function() personNames,
    required List<LineItem> Function(TaskLineGrouping, Map<String, String>)
    build,
    required Future<void> Function(TaskLineGrouping) remember,
  }) async {
    final names = await personNames();
    if (!context.mounted || editor.isDisposed) return;
    final picked = await showTaskLinesSheet(
      context,
      grouping: current,
      lineCountFor: (g) => build(g, names).length,
    );
    if (picked == null || picked == current) return;
    if (!context.mounted || editor.isDisposed) return;
    final lines = editor.lineItemsOf(editor.draft);
    if (!staged.every(lines.contains)) {
      Notify.info(context, context.tr('task_lines_edited_kept'));
      return;
    }
    final before = lines.indexWhere(staged.contains);
    final others = [
      for (final l in lines)
        if (!staged.contains(l)) l,
    ];
    final at = before < 0
        ? others.length
        : lines.take(before).where((l) => !staged.contains(l)).length;
    editor.replaceLineItems([
      ...others.take(at),
      ...build(picked, names),
      ...others.skip(at),
    ]);
    await remember(picked);
  }

  /// "Add to invoice": append [tasks] to one of the client's existing
  /// invoices, so a period's work across several projects lands on a single
  /// document (forum #23511).
  static Future<void> addTasksToInvoice(
    BuildContext context,
    Services services,
    String companyId,
    List<Task> tasks,
  ) async {
    final billable = _billableSelection(context, tasks);
    if (billable == null) return;
    final clientId = billable
        .map((t) => t.clientId)
        .firstWhere((c) => c.isNotEmpty, orElse: () => '');
    if (clientId.isEmpty) {
      Notify.error(context, context.tr('please_select_a_client'));
      return;
    }
    final labels = TaskNoteLabels.of(context);
    final formatter = await services.formatterFor(companyId);
    if (!context.mounted) return;
    final target = await showAddToInvoiceDialog(
      context,
      services: services,
      companyId: companyId,
      clientId: clientId,
      formatter: formatter,
      tasks: billable,
    );
    if (target == null || !context.mounted) return;
    final existing = await InvoiceAppendContext.of(services, companyId, target);
    final ctx = await _TaskInvoiceContext.load(services, companyId, billable);
    // Chosen in the dialog just now.
    final grouping = TaskLinesPref.read(services);
    final personNames = grouping == TaskLineGrouping.byPerson
        ? await loadPersonNames(services, companyId)
        : const <String, String>{};
    if (!context.mounted) return;
    final fresh = await _askUpTo(
      context,
      services,
      companyId,
      billable.where((t) => !existing.taskIds.contains(t.id)).toList(),
      ctx,
      actionLabel: context.tr('action_add_to_invoice'),
    );
    if (fresh == null || !context.mounted) return;
    final lineItems = tasksToLineItems(
      fresh,
      grouping: grouping,
      personNames: personNames,
      noProjectLabel: context.tr('no_project'),
      unassignedLabel: context.tr('unassigned'),
      unknownPersonLabel: context.tr('task_lines_unknown_person'),
      projectsById: ctx.projectsById,
      company: ctx.company,
      formatter: ctx.formatter,
      client: ctx.client,
      group: ctx.group,
      alreadyHeadedProjectIds: existing.projectIds,
      hourLabel: labels.hour,
      hoursLabel: labels.hours,
      projectFieldLabel: labels.project,
    );
    if (lineItems.isEmpty) {
      Notify.info(context, context.tr('no_billable_tasks'));
      return;
    }
    final eInvoice = await eInvoiceForAddedTasks(
      services,
      companyId: companyId,
      eInvoice: target.eInvoice,
      before: target.lineItems,
      added: lineItems,
    );
    if (!context.mounted) return;
    // The toast is `announce`, run just BEFORE the navigation: `Notify`
    // resolves the toast host through this context, and `go` deactivates the
    // element it belongs to — the lookup then fails and is swallowed, so a
    // toast queued afterwards silently never appears. The host itself is
    // global and outlives the route, so queueing first is both safe and
    // visible on the destination screen. Not earlier than that: the user may
    // still keep an open editor's unsaved edits, and then nothing was added.
    //
    // Worth saying at all because the lines land on a *draft*: without it the
    // user arrives at an edit screen with no sign anything happened and no
    // hint that a Save is still required.
    await goEntityEditWithDraft(
      context,
      '/invoices',
      target.id,
      target.copyWith(
        lineItems: [...target.lineItems, ...lineItems],
        eInvoice: eInvoice,
      ),
      announce: () => Notify.success(
        context,
        fresh.length == tasks.length
            ? context.tr('added_invoice_items', {
                'count': '${lineItems.length}',
              })
            : context.tr('added_invoice_items_partial', {
                'count': '${lineItems.length}',
                'total': '${tasks.length}',
              }),
      ),
    );
  }

  /// Tasks that can actually be billed, or null when the selection is
  /// unusable (the caller has already been toasted). Mirrors admin-portal:
  /// multiple clients abort, multiple *projects* are fine — that's the whole
  /// point of the project headers.
  static List<Task>? _billableSelection(
    BuildContext context,
    List<Task> tasks,
  ) {
    final clientIds = tasks
        .map((t) => t.clientId)
        .where((c) => c.isNotEmpty)
        .toSet();
    if (clientIds.length > 1) {
      Notify.error(context, context.tr('multiple_client_error'));
      return null;
    }
    // A running task would bill a live-timer snapshot; an invoiced one would
    // double-bill and is server-immutable; a `tmp_` row has no server id for
    // the line to reference.
    final billable = tasks
        .where(
          (t) =>
              !t.id.startsWith('tmp_') &&
              !t.isDeleted &&
              !t.isRunning &&
              !t.isInvoiced,
        )
        .toList();
    if (billable.isEmpty) {
      Notify.info(context, context.tr('no_billable_tasks'));
      return null;
    }
    return billable;
  }

  /// Silently dropping rows from a bulk selection reads as a bug — say how
  /// many made it when the counts differ.
  static void _reportSkipped(BuildContext context, int used, int selected) {
    if (used >= selected) return;
    Notify.info(
      context,
      context.tr('added_invoice_items_partial', {
        'count': '$used',
        'total': '$selected',
      }),
    );
  }

  /// Begin work on [task] — the single write shared by the ⋮ menu's Start and
  /// Resume items, every inline one-tap toggle, and the home-screen widget's
  /// Start. Never the bulk toolbar, which goes straight to the repository.
  ///
  /// The decision belongs to `planTaskStart`, which the repository applies;
  /// this owns the three things only a widget can do: ask before overwriting a
  /// booking the user isn't looking at, resolve the In-progress status (the
  /// repository can't — `builtInTaskStatusKey` is a `lib/ui` symbol and
  /// `layering_test` forbids reaching it from `lib/data`), and offer Undo.
  static Future<TaskStartResult?> _beginTimer(
    BuildContext context,
    Services services,
    String companyId,
    Task task, {
    String? description,
    bool? billable,
    String? announceName,
    Task? switchFrom,
  }) async {
    // Everything the feedback needs is resolved BEFORE the first await.
    //
    // Claiming makes the task running, which removes its row from the Upcoming
    // tab's own query and swaps the shell pill's "Due now" body out — so on
    // both of this feature's surfaces the widget that started the timer is
    // unmounted *by its own write*. Reading `context` afterwards would drop
    // the toast and, with it, the only Undo. `Notify.capture` exists for
    // exactly this: the toast host is global and outlives any context.
    final toasts = Notify.capture(context);
    // On a phone the timer is seen starting to count where it was started
    // (the row, the shell's timer pill), so a plain start says nothing more
    // in a toast; one that moved a booking or continued an entry still does
    // (beta feedback, 2026-12-10).
    // A start made from outside the app ([announceName], a launcher
    // shortcut) always says so: nothing on screen was tapped.
    final quietStart = announceName == null && Breakpoints.isPhone(context);
    final announcedMsg = announceName == null
        ? null
        : context.tr('hotkey_started', {'task': announceName});
    final switchedMsg = announceName == null || switchFrom == null
        ? null
        : context.tr('timer_switched_named', {
            'stopped': _confirmSubject(switchFrom),
            'name': announceName,
          });
    // Outlives this widget, for the first start's notification offer.
    final rootNavigator = Navigator.maybeOf(context, rootNavigator: true);
    final startedMsg = context.tr('started_task');
    final claimedDetail = context.tr('booking_moved_to_now');
    final blockedMsg = context.tr('task_time_log_blocks_start');
    final military =
        services.formatterIfReady(companyId)?.settings.enableMilitaryTime ??
        false;
    String resumedDetail(DateTime start) {
      final local = start.toLocal();
      return context.tr('continued_time_entry', {
        'time': formatTimeOfDay(local.hour, local.minute, military: military),
      });
    }

    // The entry the rounding tail would continue, named in the toast. Read
    // before the write, like everything else here.
    final lastEntry = sortTimeLog(task.timeLog).lastOrNull;
    final resumedMsg = lastEntry?.start == null
        ? null
        : resumedDetail(lastEntry!.start!);
    // Read now, used after the booking question's await.
    final l10n = Localization.of(context);
    String clock(DateTime t) {
      final local = t.toLocal();
      return formatTimeOfDay(local.hour, local.minute, military: military);
    }

    final undoLabel = context.tr('undo');
    final formatter = services.formatterIfReady(companyId);

    // Captured before the write so Undo can put the log — and the status —
    // back. Restored through a targeted primitive, not a whole-record save:
    // re-saving this snapshot would also revert any field a sync landed in the
    // meantime.
    final beforeLog = task.timeLog;
    final beforeStatusId = task.statusId;

    // Starting work on a task that has not been started — Backlog, Ready to
    // do, or no status yet — moves it to In progress, on every start this
    // path makes (it used to be a claimed booking only, so a plain Start left
    // a ticking card in Backlog). Null whenever the status is anything else or
    // one this app can't recognise; see [inProgressStatusId].
    final inProgress = await _inProgressStatus(
      context,
      services,
      companyId,
      task,
    );
    final startStatusId = inProgress?.id;
    final movedDetail = inProgress == null || !context.mounted
        ? null
        : context.tr('task_moved_to_status', {
            'status': inProgress.name.trim().isEmpty
                ? context.tr('no_name_fallback')
                : inProgress.name,
          });

    // The server's round-up interval for this client: a Start inside the
    // rounded tail of the entry just stopped continues it (#220).
    final roundUpSeconds = await lookupTaskRoundUpSeconds(
      services,
      companyId: companyId,
      clientId: task.clientId,
    );

    // A booking under way asks where its time starts: from the booking, or
    // from now — the same two answers the watch offers. A booking later
    // today has only "now" and starts in one tap, as before.
    var claimFrom = TaskClaimFrom.now;
    final choice = bookedStartChoice(
      task.timeLog,
      now: DateTime.now(),
      dueDate: task.dueDate,
      estimatedSeconds: task.estimatedSeconds,
      roundUpSeconds: roundUpSeconds,
    );
    if (choice != null && choice.answers.length > 1) {
      if (!context.mounted) return null;
      final picked = await showBookedStartDialog(
        context,
        bookedAt: clock(choice.booking.start!),
        bookedUntil: clock(choice.booking.stop!),
        nowAt: clock(DateTime.now()),
        subject: _confirmSubject(task),
      );
      if (picked == null) return null;
      claimFrom = picked;
    }
    final fromBookingDetail = claimFrom == TaskClaimFrom.booking
        ? l10n?.lookup('booking_started_from_its_start', {
            'time': clock(choice!.booking.start!),
          })
        : null;

    Future<TaskStartResult> start({bool confirmed = false}) =>
        services.tasks.startTimer(
          companyId: companyId,
          taskId: task.id,
          confirmClaim: confirmed,
          startStatusId: startStatusId,
          roundUpSeconds: roundUpSeconds,
          claimFrom: claimFrom,
          description: description,
          billable: billable,
        );

    var result = await start();

    if (result == TaskStartResult.needsConfirmation) {
      // The only branch that genuinely needs a live context — a dialog has to
      // be pushed on a navigator. Nothing has been written yet, so bailing
      // here loses nothing.
      if (!context.mounted) return null;
      final confirmed = await showConfirmStartScheduledDialog(
        context,
        message: _claimPrompt(context, task, formatter),
        subject: _confirmSubject(task),
      );
      if (!confirmed) return null;
      result = await start(confirmed: true);
    }

    final ran = switch (result) {
      TaskStartResult.started ||
      TaskStartResult.claimed ||
      TaskStartResult.resumed => true,
      _ => false,
    };
    // A switch stops the other timer only once the start worked, so a
    // failed one loses no time (the panel's rule); Undo puts both back.
    var stopped = false;
    if (ran && switchFrom != null) {
      final since = switchFrom.timeLog.lastOrNull?.start;
      stopped =
          await services.tasks.stopRunningTimer(
            companyId: companyId,
            taskId: switchFrom.id,
            runningSince: since,
            only: (t) => canEditTask(services.auth.session.value, t),
          ) ==
          TimerStopResult.stopped;
    }
    void undo() {
      unawaited(
        services.tasks.restoreTimeLog(
          companyId: companyId,
          taskId: task.id,
          timeLog: beforeLog,
          statusId: beforeStatusId,
        ),
      );
      if (stopped) {
        unawaited(
          services.tasks.restoreTimeLog(
            companyId: companyId,
            taskId: switchFrom!.id,
            timeLog: switchFrom.timeLog,
            statusId: switchFrom.statusId,
          ),
        );
      }
    }

    switch (result) {
      case TaskStartResult.blocked:
        toasts?.warning(blockedMsg);
      case TaskStartResult.noop:
      case TaskStartResult.needsConfirmation:
        // Nothing was written and nothing changed. `noop` is reachable when
        // this widget's copy is a beat stale (the task is already running, or
        // has just been invoiced), and silence there is the honest answer —
        // the surface it came from is about to rebuild with the truth.
        break;
      case TaskStartResult.started ||
              TaskStartResult.claimed ||
              TaskStartResult.resumed
          when announcedMsg != null:
        toasts?.success(
          stopped ? switchedMsg! : announcedMsg,
          detail: switch (result) {
            TaskStartResult.claimed => fromBookingDetail ?? claimedDetail,
            TaskStartResult.resumed => resumedMsg,
            _ => null,
          },
          action: NotifyAction(undoLabel, undo),
        );
      case TaskStartResult.started when quietStart:
        break;
      case TaskStartResult.started when startStatusId == null:
        toasts?.success(startedMsg);
      case TaskStartResult.started:
      case TaskStartResult.claimed:
      case TaskStartResult.resumed:
        // The same Undo every way: it puts back the log and the status, so a
        // start that moved a card can be taken back as a whole.
        toasts?.success(
          startedMsg,
          detail: switch (result) {
            TaskStartResult.claimed => fromBookingDetail ?? claimedDetail,
            // Both, when a resume also moved the card's status.
            TaskStartResult.resumed => [
              resumedMsg,
              movedDetail,
            ].nonNulls.join(' · ').ifNotEmpty,
            _ => movedDetail,
          },
          action: NotifyAction(undoLabel, undo),
        );
    }
    // The first timer on an Android phone that hasn't allowed notifications:
    // what the timer notification is, and the system's prompt (once).
    if (ran && rootNavigator != null && rootNavigator.mounted) {
      unawaited(
        offerTimerNotification(
          rootNavigator.context,
          bridge: services.timerNotifications,
          prefs: services.devicePrefs,
          enabled: services.timerEverywhere.value,
        ),
      );
    }
    return result;
  }

  /// The timer panel's Start (docs/mobile-timer-panel.md): the same start a
  /// list row's makes — the booking question, the In-progress status, Undo on
  /// a claim — and true once the timer runs, so a Switch stops the one it
  /// switched from only then.
  static Future<bool> startFromPanel(
    BuildContext context,
    Services services,
    String companyId,
    Task task, {
    String? description,
    bool? billable,
  }) async {
    if (task.isRunning || !canToggleTimer(task)) return false;
    if (!canEditTask(services.auth.session.value, task)) return false;
    if (!requireSynced(context, task.id)) return false;
    final result = await _beginTimer(
      context,
      services,
      companyId,
      task,
      description: description,
      billable: billable,
    );
    return result == TaskStartResult.started ||
        result == TaskStartResult.claimed ||
        result == TaskStartResult.resumed;
  }

  /// The body of the claim prompt, phrased for whichever case triggered it.
  static String _claimPrompt(
    BuildContext context,
    Task task,
    Formatter? formatter,
  ) {
    final now = DateTime.now();
    final state = task.scheduleStateAt(now);
    final sorted = sortTimeLog(task.timeLog);
    if (state == TaskScheduleState.late && sorted.isNotEmpty) {
      final entry = sorted.first;
      final start = entry.start!.toLocal();
      // Name the duration, not just the time. `late` is *inferred* — one entry,
      // on the task's due date, matching its estimate — and confirming replaces
      // that entry outright. If the inference is wrong the user is about to
      // discard real logged work, so the prompt has to say how much.
      return context.tr('start_booked_late', {
        'time': formatTimeOfDay(
          start.hour,
          start.minute,
          military: formatter?.settings.enableMilitaryTime ?? false,
        ),
        'duration': formatDuration(
          entry.durationUpTo(now),
          compactDays: true,
          showSeconds: false,
        ),
      });
    }
    // `firstWhere`-with-fallback, not `.first`: the repository re-reads the
    // row before deciding, so this widget's copy can be a beat stale — and a
    // throw out of an `onPressed` is the worst possible way to learn that.
    // The generic prompt is honest in that case; only the date is lost.
    Date? day;
    for (final e in sortTimeLog(task.timeLog)) {
      if (!e.isRunning && e.stop!.isAfter(now)) {
        day = timeEntryLocalDate(e);
        break;
      }
    }
    if (day == null) return context.tr('start_booked_time');
    return context.tr('start_booked_other_day', {
      'date': formatter?.date(day.toIso()) ?? day.toIso(),
    });
  }

  /// The company's "In progress" status, when moving [task] onto it is the
  /// app's call to make rather than the user's — i.e. the task is still
  /// sitting in a status that means "not started".
  ///
  /// Null (leave the status alone) whenever the current status is anything
  /// else, including any status this app can't recognise: `builtInTaskStatusKey`
  /// matches the server's seeded names against English and the active locale
  /// only, so a company created in a third language falls through here by
  /// design. Null also for the bulk toolbar, which passes no context at all.
  ///
  /// Public for the project's quick-add Start (`ProjectQuickAddTask`), which
  /// hands it a task with no status yet — the "not started" case.
  static Future<String?> inProgressStatusId(
    BuildContext context,
    Services services,
    String companyId,
    Task task,
  ) async => (await _inProgressStatus(context, services, companyId, task))?.id;

  /// [inProgressStatusId]'s status itself, for the start toast that names it.
  static Future<TaskStatus?> _inProgressStatus(
    BuildContext context,
    Services services,
    String companyId,
    Task task,
  ) async {
    final statuses = await services.taskStatuses
        .watchAll(companyId: companyId)
        .first;
    if (!context.mounted) return null;
    return _inProgressIn(statuses, task, context.trBundled);
  }

  static TaskStatus? _inProgressIn(
    List<TaskStatus> statuses,
    Task task,
    String Function(String key) tr,
  ) {
    String? keyOf(String name) => builtInTaskStatusKey(name, tr: tr);

    if (task.statusId.isNotEmpty) {
      TaskStatus? current;
      for (final s in statuses) {
        if (s.id == task.statusId) current = s;
      }
      if (current == null) return null;
      final key = keyOf(current.name);
      if (key != 'backlog' && key != 'ready_to_do') return null;
    }
    for (final s in statuses) {
      if (keyOf(s.name) == 'in_progress') return s;
    }
    return null;
  }

  /// Stop the running entry, leaving everything else untouched.
  static Future<void> _stopTimer(
    BuildContext context,
    Services services,
    String companyId,
    Task task,
  ) async {
    if (task.timeLog.isEmpty || !task.timeLog.last.isRunning) return;
    final now = DateTime.now();
    final entries = <TimeEntry>[...task.timeLog];
    entries[entries.length - 1] = entries.last.copyWith(stop: now);
    final next = task.copyWith(timeLog: entries);
    await services.tasks.save(companyId: companyId, task: next);
  }
}

/// The related entities a batch of tasks needs to become invoice lines: the
/// company (Task Settings + the tail of the rate cascade), a [Formatter] for
/// the time-detail block, the single client + its group tier, and the projects
/// the tasks belong to (for the headers and `project.taskRate`).
///
/// Loaded once per action rather than per task — the old per-task
/// `_resolveRate` re-read the company, client and group for every row.
class _TaskInvoiceContext {
  const _TaskInvoiceContext({
    required this.company,
    required this.formatter,
    required this.clientId,
    required this.client,
    required this.group,
    required this.projectsById,
  });

  final Company? company;
  final Formatter formatter;
  final String clientId;
  final Client? client;
  final GroupSetting? group;
  final Map<String, Project> projectsById;

  static Future<_TaskInvoiceContext> load(
    Services services,
    String companyId,
    List<Task> tasks,
  ) async {
    final company = await services.company.get(companyId);
    final formatter = await services.formatterFor(companyId);
    // Callers enforce the single-client rule, so one load covers the batch.
    final clientId = tasks
        .map((t) => t.clientId)
        .firstWhere((c) => c.isNotEmpty, orElse: () => '');
    final client = clientId.isEmpty
        ? null
        : await services.clients
              .watchByRealId(companyId: companyId, id: clientId)
              .first;
    // The rate cascade is task → project → client → GROUP → company.
    final group = (client == null || client.groupSettingsId.isEmpty)
        ? null
        : await services.groupSettings
              .watchByRealId(companyId: companyId, id: client.groupSettingsId)
              .first;
    // Fetched when not cached: the project's name is printed on the lines.
    final projectsById = await services.projects.loadByIds(
      companyId: companyId,
      ids: tasks.map((t) => t.projectId),
    );
    return _TaskInvoiceContext(
      company: company,
      formatter: formatter,
      clientId: clientId,
      client: client,
      group: group,
      projectsById: projectsById,
    );
  }
}

extension on String {
  /// Null for an empty string, so a toast gets no blank detail line.
  String? get ifNotEmpty => isEmpty ? null : this;
}

/// Asks for the task the Day view's chosen entries go to.
class _MoveTargetDialog extends StatefulWidget {
  const _MoveTargetDialog({required this.tasks, required this.watchTask});

  final Stream<List<Task>> Function() tasks;
  final Stream<Task?> Function(String id) watchTask;

  @override
  State<_MoveTargetDialog> createState() => _MoveTargetDialogState();
}

class _MoveTargetDialogState extends State<_MoveTargetDialog> {
  String _toId = '';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr('entries_move_choose_task')),
    content: SizedBox(
      width: 420,
      child: EntityPickerField<Task>(
        label: context.tr('move_to'),
        hintText: context.tr('task'),
        selectedId: _toId,
        itemsStream: widget.tasks,
        watchById: widget.watchTask,
        displayString: quickLogTaskLabel,
        idOf: (t) => t.id,
        emptyHintKey: 'no_records_found',
        onChanged: (t) => setState(() => _toId = t?.id ?? ''),
      ),
    ),
    actions: [
      OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.tr('cancel')),
      ),
      PrimaryDialogAction(
        label: context.tr('move_time'),
        autofocus: false,
        showEnterHint: false,
        onPressed: _toId.isEmpty
            ? null
            : () => Navigator.of(context).pop(_toId),
      ),
    ],
  );
}
