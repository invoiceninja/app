import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/quick_log.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/entity_picker_field.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;
import 'package:admin/ui/features/tasks/widgets/quick_log_time_sheet.dart'
    show quickLogTaskLabel;
import 'package:admin/ui/features/tasks/widgets/time_log_problem_message.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_edits.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/notes_html.dart';

/// The task a drawn block most likely belongs to: the one with the latest
/// entry already started, among [candidates] (docs/timeline-lane.md § New
/// entry preselects the last-used task).
Task? lastUsedTask(Iterable<Task> candidates, {required DateTime now}) {
  Task? best;
  DateTime? bestAt;
  for (final t in candidates) {
    for (final e in t.timeLog) {
      final s = e.start;
      if (s == null || s.isAfter(now)) continue;
      if (bestAt == null || s.isAfter(bestAt)) {
        best = t;
        bestAt = s;
      }
    }
  }
  return best;
}

/// The New entry form for a range drawn on the timeline: a popover beside
/// the block on a wide window, a bottom sheet on a narrow one. Completes
/// when it closes, saved or not.
Future<void> showNewEntryForm(
  BuildContext context, {
  required String companyId,
  required Date day,
  required int startMinute,
  required int stopMinute,
  required Rect anchor,
  required TimelineEdits edits,
  required bool military,
}) {
  final body = _NewEntryForm(
    companyId: companyId,
    day: day,
    startMinute: startMinute,
    stopMinute: stopMinute,
    edits: edits,
    military: military,
    hostContext: context,
  );
  final size = MediaQuery.sizeOf(context);
  if (size.width < 600) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: body,
      ),
    );
  }
  const width = 400.0;
  return showGeneralDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    pageBuilder: (ctx, _, _) {
      // Beside the block, in the room the lane leaves on its right; on its
      // left when there is none.
      final screen = MediaQuery.sizeOf(ctx);
      var left = anchor.right + 12;
      if (left + width > screen.width - 12) {
        left = math.max(12.0, anchor.left - width - 12);
      }
      final top = anchor.top
          .clamp(12.0, math.max(12.0, screen.height - 520))
          .toDouble();
      return Stack(
        children: [
          // rtl: physical — placed in global coordinates beside the block.
          Positioned(
            left: left,
            top: top,
            width: width,
            child: Material(
              elevation: 8,
              color: ctx.inTheme.surface,
              borderRadius: BorderRadius.circular(InRadii.r3),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: screen.height - 24),
                child: body,
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _NewEntryForm extends StatefulWidget {
  const _NewEntryForm({
    required this.companyId,
    required this.day,
    required this.startMinute,
    required this.stopMinute,
    required this.edits,
    required this.military,
    required this.hostContext,
  });

  final String companyId;
  final Date day;
  final int startMinute;
  final int stopMinute;
  final TimelineEdits edits;
  final bool military;
  final BuildContext hostContext;

  @override
  State<_NewEntryForm> createState() => _NewEntryFormState();
}

class _NewEntryFormState extends State<_NewEntryForm> {
  late final Services _services = context.read<Services>();
  late final Formatter? _formatter = _services.formatterIfReady(
    widget.companyId,
  );
  late final Stream<Company?> _company = _services.company.watchCompany(
    widget.companyId,
  );
  final TextEditingController _description = TextEditingController();
  String _taskId = '';
  Task? _task;
  bool _billable = true;
  bool _busy = false;
  bool _seeded = false;
  String? _error;
  String _statusId = '';

  int get _minutes => widget.stopMinute - widget.startMinute;

  bool get _canCreate =>
      _services.auth.session.value?.currentCompany?.can('create_task') ?? false;

  bool get _isNew => _taskId.isEmpty;

  bool get _canSave =>
      !_busy &&
      (_isNew
          ? _canCreate && _description.text.trim().isNotEmpty
          : !(_task?.isInvoiced ?? true));

  bool _canEdit(Task t) =>
      _services.auth.session.value?.canEditRecord(
        'task',
        createdBy: t.userId,
        assignedTo: t.assignedUserId,
        recordId: t.id,
      ) ??
      false;

  Stream<List<Task>> _candidates() => _services.tasks
      .watchAllActive(companyId: widget.companyId)
      .map(
        (tasks) => quickLogCandidates(tasks.where(_canEdit), day: widget.day),
      );

  @override
  void initState() {
    super.initState();
    _description.addListener(() => setState(() => _error = null));
    unawaited(_seed());
  }

  /// Preselects the last-used task, so Enter logs at once and typing
  /// searches; and the first status, for a new task.
  Future<void> _seed() async {
    try {
      final statuses = await _services.taskStatuses
          .watchAll(companyId: widget.companyId)
          .first;
      if (statuses.isNotEmpty) _statusId = statuses.first.id;
      final tasks = await _candidates().first;
      if (!mounted || _seeded) return;
      final last = lastUsedTask(tasks, now: DateTime.now());
      if (last != null) _pick(last);
    } catch (_) {
      // Nothing preselected: the user picks.
    }
  }

  void _pick(Task? t) {
    setState(() {
      _seeded = true;
      _error = null;
      _taskId = t?.id ?? '';
      _task = t;
      if (t != null) {
        final log = laneLog(t);
        _billable = log.isEmpty ? true : log.last.billable;
      }
    });
  }

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  String get _rangeText {
    String clock(int m) =>
        formatTimeOfDay((m ~/ 60) % 24, m % 60, military: widget.military);
    final date = _formatter?.date(widget.day.toIso()) ?? widget.day.toIso();
    return dayAndTimes(context, date, [
      '${clock(widget.startMinute)} – ${clock(widget.stopMinute)}',
      laneDurationLabel(_minutes),
    ]);
  }

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final navigator = Navigator.of(context);
    final description = _description.text.trim();
    if (_isNew) {
      final draft = emptyTask().copyWith(
        description: htmlFromPlainText(description),
        statusId: _statusId,
        timeLog: [
          TimeEntry(
            start: laneInstant(widget.day, widget.startMinute),
            stop: laneInstant(widget.day, widget.stopMinute),
            billable: _billable,
          ),
        ],
      );
      final String id;
      try {
        id = (await _services.tasks.create(
          companyId: widget.companyId,
          draft: draft,
        )).entity.id;
      } catch (error) {
        if (!mounted) return;
        setState(() => _busy = false);
        Notify.error(context, context.tr('error'), error: error);
        return;
      }
      if (!mounted) return;
      final host = widget.hostContext;
      Notify.success(
        context,
        context.tr('created_task'),
        detail: laneDurationLabel(_minutes),
        action: NotifyAction(context.tr('open'), () {
          if (host.mounted) goEntityFullDetail(host, '/tasks', id);
        }),
      );
      navigator.pop();
      return;
    }
    final fresh = await _services.tasks
        .watch(companyId: widget.companyId, id: _taskId)
        .first
        .timeout(const Duration(seconds: 5), onTimeout: () => _task);
    if (!mounted) return;
    if (fresh == null || fresh.isInvoiced) {
      setState(() {
        _busy = false;
        _error = context.tr('timeline_invoiced');
      });
      return;
    }
    final edit = addLaneEntry(
      fresh,
      day: widget.day,
      startMinute: widget.startMinute,
      stopMinute: widget.stopMinute,
      description: description,
      billable: _billable,
    );
    if (edit == null || edit.problem != null) {
      setState(() {
        _busy = false;
        _error = edit?.problem == null
            ? context.tr('please_enter_a_valid_duration')
            : timeLogProblemMessage(
                context,
                edit!.problem!,
                formatter: _formatter,
              );
      });
      return;
    }
    final saved = await widget.edits.logOn(
      context,
      taskId: fresh.id,
      taskName: taskPrimaryLabel(fresh),
      before: laneLog(fresh),
      due: fresh.dueDate,
      edit: edit,
      minutes: _minutes,
    );
    if (!mounted) return;
    if (saved) {
      navigator.pop();
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final gap = SizedBox(height: InSpacing.md(context));
    return FormSaveScope(
      onSubmit: _save,
      enabled: _canSave,
      child: SingleChildScrollView(
        padding: EdgeInsets.all(InSpacing.lg(context)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              headingLevel: 1,
              child: Text(
                context.tr('timeline_new_entry'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              _rangeText,
              style: TextStyle(fontSize: 13, color: tokens.ink3),
            ),
            SizedBox(height: InSpacing.lg(context)),
            EntityPickerField<Task>(
              label: context.tr('task'),
              cacheKey: (widget.companyId, widget.day),
              selectedId: _taskId,
              itemsStream: _candidates,
              watchById: (id) =>
                  _services.tasks.watch(companyId: widget.companyId, id: id),
              displayString: quickLogTaskLabel,
              idOf: (t) => t.id,
              hintText: _canCreate
                  ? context.tr('new_task')
                  : context.tr('task'),
              emptyHintKey: 'no_records_found',
              onChanged: _pick,
            ),
            gap,
            LabeledField(
              label: context.tr('description'),
              // One line, focused: Enter logs at once (the last-used task is
              // already picked) and Esc closes.
              child: TextField(
                controller: _description,
                autofocus: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _save(),
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: context.tr('description'),
                  hintText: _isNew
                      ? context.tr('timeline_new_task_name')
                      : context.tr('timeline_what_did_you_do'),
                ),
              ),
            ),
            StreamBuilder<Company?>(
              stream: _company,
              builder: (context, snap) {
                final allow =
                    snap.data?.settings.allowBillableTaskItems ?? true;
                if (!allow) return const SizedBox.shrink();
                return SwitchListTile(
                  value: _billable,
                  onChanged: (v) => setState(() => _billable = v),
                  title: Text(context.tr('billable')),
                  contentPadding: EdgeInsets.zero,
                );
              },
            ),
            if (_error != null) ...[
              const SizedBox(height: InSpacing.sm),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            SizedBox(height: InSpacing.lg(context)),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 40),
                  ),
                  onPressed: _busy ? null : () => Navigator.of(context).pop(),
                  child: Text(context.tr('cancel')),
                ),
                SizedBox(width: InSpacing.md(context)),
                PrimaryDialogAction(
                  label: context.tr('timeline_log_duration', {
                    'duration': laneDurationLabel(_minutes),
                  }),
                  onPressed: _canSave ? _save : null,
                  busy: _busy,
                  autofocus: false,
                  showEnterHint: _canSave,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
