import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/client_picker_field.dart';
import 'package:admin/ui/core/widgets/entity_picker_field.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/in_segmented.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart' show NotifyAction;
import 'package:admin/ui/features/projects/widgets/project_picker_field.dart';
import 'package:admin/ui/features/tasks/meetings/device_meetings_model.dart';
import 'package:admin/ui/features/tasks/meetings/log_meeting_view_model.dart';
import 'package:admin/ui/features/tasks/meetings/meetings_text.dart';
import 'package:admin/ui/features/tasks/widgets/quick_log_time_sheet.dart'
    show quickLogTaskLabel;
import 'package:admin/ui/features/tasks/widgets/time_log_problem_message.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart'
    show laneDurationLabel;
import 'package:admin/utils/formatting.dart';

/// The Log meeting form (docs/device-meetings.md): a bottom sheet on a
/// phone, a popover beside the lane on a wide window ([anchor]), else a
/// dialog. Completes when it closes, logged or not.
Future<void> showLogMeetingForm(
  BuildContext context, {
  required String companyId,
  required DeviceEvent event,
  required DeviceMeetingsModel meetings,
  required bool military,
  Rect? anchor,
}) {
  Widget body() => _LogMeetingForm(
    companyId: companyId,
    event: event,
    meetings: meetings,
    military: military,
    // The popover's way to hide: touch screens have no hover to reach it.
    offerHide: anchor != null,
    sheet: MediaQuery.sizeOf(context).width < 600,
  );
  final size = MediaQuery.sizeOf(context);
  if (size.width < 600) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: _sheetColor(context),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: body(),
      ),
    );
  }
  const width = 420.0;
  return showGeneralDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: anchor == null ? Colors.black54 : Colors.transparent,
    pageBuilder: (ctx, _, _) {
      final screen = MediaQuery.sizeOf(ctx);
      final double left, top;
      if (anchor == null) {
        left = (screen.width - width) / 2;
        top = math.max(12.0, screen.height * 0.12);
      } else {
        // Beside the suggestion, in the room the lane leaves on its right;
        // on its left when there is none.
        var l = anchor.right + 12;
        if (l + width > screen.width - 12) {
          l = math.max(12.0, anchor.left - width - 12);
        }
        left = l;
        // Moved up for an iPad's keyboard, the form's height kept clear.
        final keyboard = MediaQuery.viewInsetsOf(ctx).bottom;
        top = anchor.top
            .clamp(12.0, math.max(12.0, screen.height - keyboard - 560))
            .toDouble();
      }
      final tokens = ctx.inTheme;
      return Stack(
        children: [
          // rtl: physical — placed in global coordinates beside the block.
          Positioned(
            left: left,
            top: top,
            width: width,
            child: Material(
              elevation: 8,
              color: _sheetColor(ctx),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(InRadii.r3),
                side: tokens.brightness == Brightness.dark
                    ? BorderSide(color: tokens.borderStrong)
                    : BorderSide.none,
              ),
              child: ConstrainedBox(
                // Within the window below its top, and above an iPad's
                // keyboard.
                constraints: BoxConstraints(
                  maxHeight: math.max(
                    160.0,
                    screen.height -
                        top -
                        12 -
                        MediaQuery.viewInsetsOf(ctx).bottom,
                  ),
                ),
                child: body(),
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// surfaceAlt in dark mode, so the sheet stands off the page.
Color _sheetColor(BuildContext context) {
  final tokens = context.inTheme;
  return tokens.brightness == Brightness.dark
      ? tokens.surfaceAlt
      : tokens.surface;
}

class _LogMeetingForm extends StatefulWidget {
  const _LogMeetingForm({
    required this.companyId,
    required this.event,
    required this.meetings,
    required this.military,
    required this.offerHide,
    required this.sheet,
  });

  final String companyId;
  final DeviceEvent event;
  final DeviceMeetingsModel meetings;
  final bool military;
  final bool offerHide;

  /// Shown as the phone's bottom sheet.
  final bool sheet;

  @override
  State<_LogMeetingForm> createState() => _LogMeetingFormState();
}

class _LogMeetingFormState extends State<_LogMeetingForm> {
  late final Services _services = context.read<Services>();
  late final LogMeetingViewModel _vm = LogMeetingViewModel(
    services: _services,
    companyId: widget.companyId,
    event: widget.event,
    meetings: widget.meetings,
  );
  late final Stream<Company?> _company = _services.company.watchCompany(
    widget.companyId,
  );
  late final TextEditingController _description = TextEditingController(
    text: widget.event.title,
  );
  late Formatter? _formatter = _services.formatterIfReady(widget.companyId);
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_formatter == null) {
      // The date waits for the company's format, never a raw ISO day.
      unawaited(
        _services.formatterFor(widget.companyId).then((f) {
          if (mounted) setState(() => _formatter = f);
        }),
      );
    }
  }

  @override
  void dispose() {
    _vm.dispose();
    _description.dispose();
    super.dispose();
  }

  String get _subtitle {
    final e = widget.event;
    final l = e.start.toLocal();
    final date = _formatter?.dayWithWeekday(Date(l.year, l.month, l.day));
    return [
      ownDirection(context, e.title),
      if (date != null) ownDirection(context, date),
      ltrValue(context, meetingRange(e, military: widget.military)),
    ].join(' · ');
  }

  Future<void> _save() async {
    if (!_vm.canSave) return;
    setState(() => _error = null);
    final navigator = Navigator.of(context);
    final description = _description.text.trim().isEmpty
        ? widget.event.title
        : _description.text.trim();
    final LogMeetingResult? result;
    try {
      result = await _vm.save(description);
    } catch (_) {
      if (mounted) setState(() => _error = context.tr('timeline_not_saved'));
      return;
    }
    if (!mounted || result == null) return;
    switch (result) {
      case LogMeetingRefused(:final reason, :final problem):
        setState(() {
          _error = problem != null
              ? timeLogProblemMessage(context, problem, formatter: _formatter)
              : switch (reason) {
                  TimeLogReplaceResult.changedElsewhere => context.tr(
                    'timeline_changed_elsewhere',
                  ),
                  TimeLogReplaceResult.refused => context.tr(
                    'timeline_invoiced',
                  ),
                  _ => context.tr('timeline_not_saved'),
                };
        });
      case LogMeetingSaved():
        _confirm(result);
        navigator.pop();
    }
  }

  /// "Logged 1h on Homepage redesign", with Undo.
  void _confirm(LogMeetingSaved saved) {
    final l10n = Localization.of(context);
    String tr(String key, [Map<String, String>? p]) =>
        l10n?.lookup(key, p) ?? key;
    final services = _services;
    final companyId = widget.companyId;
    final meetings = widget.meetings;
    final event = widget.event;
    services.toasts.success(
      tr('timeline_logged', {
        'duration': laneDurationLabel(_vm.minutes),
        'task': saved.taskName,
      }),
      action: NotifyAction(tr('undo'), undo: true, () async {
        final ok = await LogMeetingViewModel.undo(
          services,
          companyId,
          meetings,
          event,
          saved,
        );
        ok
            ? services.toasts.info(tr('timeline_undone'))
            : services.toasts.info(tr('timeline_changed_elsewhere'));
      }),
    );
  }

  Future<void> _hide() async {
    final navigator = Navigator.of(context);
    await hideMeeting(context, widget.meetings, widget.event);
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final gap = SizedBox(height: InSpacing.md(context));
    return ListenableBuilder(
      listenable: _vm,
      builder: (context, _) => FormSaveScope(
        onSubmit: _save,
        enabled: _vm.canSave,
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
                  context.tr('meetings_log_meeting'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(Icons.event, size: 16, color: tokens.ink2),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _subtitle,
                      style: TextStyle(fontSize: 13, color: tokens.ink2),
                    ),
                  ),
                ],
              ),
              SizedBox(height: InSpacing.lg(context)),
              if (_vm.canCreate) ...[
                LabeledField(
                  label: context.tr('meetings_log_to'),
                  child: InSegmentedFill(
                    child: InSegmented<LogMeetingTarget>(
                      segments: [
                        InSegment(
                          value: LogMeetingTarget.task,
                          label: context.tr('meetings_a_task'),
                        ),
                        InSegment(
                          value: LogMeetingTarget.newTask,
                          label: context.tr('meetings_a_new_task'),
                        ),
                      ],
                      selected: _vm.target,
                      onChanged: _vm.busy ? null : _vm.setTarget,
                    ),
                  ),
                ),
                gap,
              ],
              if (_vm.target == LogMeetingTarget.task)
                _taskPicker(context)
              else ...[
                ClientPickerField(
                  companyId: widget.companyId,
                  selectedClientId: _vm.clientId,
                  onSelected: (c) => _vm.setClient(c?.id ?? ''),
                ),
                gap,
                ProjectPickerField(
                  companyId: widget.companyId,
                  clientId: _vm.clientId,
                  selectedId: _vm.projectId,
                  onChanged: (p) => _vm.setProject(
                    p?.id ?? '',
                    clientOfProject: p?.clientId ?? '',
                  ),
                ),
              ],
              if (_vm.match != null && _vm.matchName.isNotEmpty) ...[
                const SizedBox(height: InSpacing.sm),
                _Reason(match: _vm.match!, client: _vm.matchName),
              ],
              gap,
              LabeledField(
                label: context.tr('description'),
                child: TextField(
                  controller: _description,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) =>
                      FormSaveScope.maybeOf(context)?.trySubmit(),
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    labelText: context.tr('description'),
                  ),
                ),
              ),
              StreamBuilder<Company?>(
                stream: _company,
                builder: (context, snap) {
                  final allow =
                      snap.data?.settings.allowBillableTaskItems ?? true;
                  if (!allow) return const SizedBox.shrink();
                  final task = _vm.target == LogMeetingTarget.task
                      ? _vm.task
                      : null;
                  return SwitchListTile(
                    value: _vm.billable,
                    onChanged: _vm.busy ? null : _vm.setBillable,
                    title: Text(context.tr('billable')),
                    subtitle: task == null
                        ? null
                        : Text(
                            context.tr(
                              _vm.billable
                                  ? 'meetings_bills_by_default'
                                  : 'meetings_not_billed_by_default',
                              {'task': taskPrimaryLabel(task, max: 40)},
                            ),
                            style: TextStyle(fontSize: 12, color: tokens.ink2),
                          ),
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
              _actions(context),
            ],
          ),
        ),
      ),
    );
  }

  /// Cancel and Log 1h: equal halves on the phone's sheet, at the end on a
  /// popover, with Hide meeting at its start.
  Widget _actions(BuildContext context) {
    final cancel = OutlinedButton(
      style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44)),
      onPressed: _vm.busy ? null : () => Navigator.of(context).pop(),
      child: Text(context.tr('cancel')),
    );
    final log = PrimaryDialogAction(
      label: context.tr('timeline_log_duration', {
        'duration': laneDurationLabel(_vm.minutes),
      }),
      onPressed: _vm.canSave ? _save : null,
      busy: _vm.busy,
      autofocus: false,
      // Enter can't reach it on touch.
      showEnterHint: _vm.canSave && !Env.isTouchPrimary,
    );
    final gap = SizedBox(width: InSpacing.md(context));
    if (widget.sheet) {
      return Row(
        children: [
          Expanded(child: cancel),
          gap,
          Expanded(child: log),
        ],
      );
    }
    return Row(
      children: [
        if (widget.offerHide)
          TextButton.icon(
            onPressed: _vm.busy ? null : _hide,
            icon: const Icon(Icons.visibility_off_outlined, size: 18),
            label: Text(context.tr('meetings_hide_meeting')),
          ),
        const Spacer(),
        cancel,
        gap,
        log,
      ],
    );
  }

  Widget _taskPicker(BuildContext context) {
    final tokens = context.inTheme;
    final task = _vm.task;
    final caption = task == null ? '' : _taskCaption(context, task);
    return EntityPickerField<Task>(
      label: context.tr('task'),
      cacheKey: (widget.companyId, widget.event.logKey),
      selectedId: task?.id ?? '',
      itemsStream: _vm.candidates,
      watchById: (id) =>
          _services.tasks.watch(companyId: widget.companyId, id: id),
      displayString: quickLogTaskLabel,
      idOf: (t) => t.id,
      hintText: context.tr('task'),
      emptyHintKey: 'no_records_found',
      helper: caption.isEmpty
          ? null
          : Text(caption, style: TextStyle(fontSize: 12, color: tokens.ink2)),
      onChanged: _vm.pick,
    );
  }

  /// "Acme Corp · Website · Most recent".
  String _taskCaption(BuildContext context, Task task) {
    final parts = <String>[
      if (_vm.taskClientName.isNotEmpty) _vm.taskClientName,
      if (_vm.taskProjectName.isNotEmpty) _vm.taskProjectName,
      if (_vm.preselectedMostRecent) context.tr('meetings_most_recent'),
    ];
    return parts.join(' · ');
  }
}

/// "Suggested because 3 attendees are from acme.com, one of Acme Corp's
/// contact domains."
class _Reason extends StatelessWidget {
  const _Reason({required this.match, required this.client});

  final ClientMatch match;
  final String client;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Container(
      padding: const EdgeInsets.all(InSpacing.sm),
      decoration: BoxDecoration(
        color: tokens.accentSoft,
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.people_outline, size: 18, color: tokens.accentInk),
          const SizedBox(width: InSpacing.sm),
          Expanded(child: Text.rich(_spans(context, tokens))),
        ],
      ),
    );
  }
}

extension on _Reason {
  /// The reason, the client's name in the accent ink: the `:client` token
  /// itself, found by a marker no name can hold (never the first match of
  /// the name, which "acme" would find inside "acme.com").
  TextSpan _spans(BuildContext context, InTheme tokens) {
    const marker = '\u0000';
    final text = context.tr(
      match.attendees == 1
          ? 'meetings_suggested_because_one'
          : 'meetings_suggested_because',
      {'count': '${match.attendees}', 'domain': match.domain, 'client': marker},
    );
    final style = TextStyle(fontSize: 13, color: tokens.ink);
    final parts = text.split(marker);
    return TextSpan(
      style: style,
      children: [
        for (var i = 0; i < parts.length; i++) ...[
          if (i > 0)
            TextSpan(
              text: client,
              style: TextStyle(
                color: tokens.accentInk,
                fontWeight: FontWeight.w600,
              ),
            ),
          TextSpan(text: parts[i]),
        ],
      ],
    );
  }
}

/// Hides [event] for this user, with Undo in the toast ("Hid Globex supplier
/// check-in").
Future<void> hideMeeting(
  BuildContext context,
  DeviceMeetingsModel meetings,
  DeviceEvent event,
) async {
  final services = context.read<Services>();
  final l10n = Localization.of(context);
  String tr(String key, [Map<String, String>? p]) =>
      l10n?.lookup(key, p) ?? key;
  await meetings.hide(event.logKey);
  services.toasts.success(
    tr('meetings_hid', {'title': event.title}),
    action: NotifyAction(
      tr('undo'),
      undo: true,
      () => unawaited(meetings.unhide(event.logKey)),
    ),
  );
}
