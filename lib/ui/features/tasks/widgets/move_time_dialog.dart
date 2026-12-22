import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/task_time_move.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/utils/show_seconds.dart';
import 'package:admin/ui/core/widgets/entity_picker_field.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/tasks/widgets/detail/task_detail_time_log.dart';
import 'package:admin/ui/features/tasks/widgets/quick_log_time_sheet.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/ui/features/help/open_help.dart';
import 'package:admin/domain/help/help_dialogs.dart';

/// Asks which of [task]'s time entries to move, and to which of [tasks], then
/// runs [move]. Completes with what [move] did, or null when the user
/// cancelled.
Future<({String? problemKey})?> showMoveTimeDialog(
  BuildContext context, {
  required Task task,
  required Formatter? formatter,
  required Stream<List<Task>> Function() tasks,
  required Stream<Task?> Function(String id) watchTask,
  required Future<String?> Function(String toId, List<TimeEntry> entries) move,
  List<TimeEntry> initialEntries = const [],
}) => showDialog<({String? problemKey})>(
  context: context,
  // A move under way is not abandoned by a stray tap.
  barrierDismissible: false,
  anchorPoint: foldAnchorPoint(context),
  builder: helpScoped(
    HelpDialogs.moveTime,
    (_) => _MoveTimeDialog(
      task: task,
      formatter: formatter,
      tasks: tasks,
      watchTask: watchTask,
      move: move,
      initialEntries: initialEntries,
    ),
  ),
);

class _MoveTimeDialog extends StatefulWidget {
  const _MoveTimeDialog({
    required this.task,
    required this.formatter,
    required this.tasks,
    required this.watchTask,
    required this.move,
    this.initialEntries = const [],
  });

  /// Entries ticked when it opens: the time log's choice.
  final List<TimeEntry> initialEntries;

  final Task task;
  final Formatter? formatter;
  final Stream<List<Task>> Function() tasks;
  final Stream<Task?> Function(String id) watchTask;
  final Future<String?> Function(String toId, List<TimeEntry> entries) move;

  @override
  State<_MoveTimeDialog> createState() => _MoveTimeDialogState();
}

class _MoveTimeDialogState extends State<_MoveTimeDialog> {
  /// Newest first: the entry on the wrong task is nearly always the last.
  late final List<TimeEntry> _entries = movableTimeEntries(
    widget.task,
  ).reversed.toList(growable: false);

  /// Indexes into [_entries]. A task's only entry needs no picking.
  late final Set<int> _picked = {
    if (_entries.length == 1) 0,
    for (var i = 0; i < _entries.length; i++)
      if (widget.initialEntries.contains(_entries[i])) i,
  };
  Task? _to;
  String _toId = '';
  bool _busy = false;

  /// The picked time goes to a task of another client, who will be billed
  /// for it (docs/entry-bulk-edit.md, Move to task).
  bool get _clientChanges {
    final to = _to;
    return to != null &&
        _picked.isNotEmpty &&
        to.clientId != widget.task.clientId &&
        to.clientId.isNotEmpty;
  }

  Duration get _pickedDuration => _picked.fold(
    Duration.zero,
    (sum, i) => sum + _entries[i].durationUpTo(DateTime.now()),
  );

  Future<void> _move() async {
    setState(() => _busy = true);
    String? problem;
    try {
      problem = await widget.move(_toId, [
        for (final i in _picked) _entries[i],
      ]);
    } catch (_) {
      problem = 'move_time_failed';
    }
    if (mounted) Navigator.of(context).pop((problemKey: problem));
  }

  @override
  Widget build(BuildContext context) {
    final seconds = watchShowSeconds(context);
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(context.tr('move_time')),
        contentPadding: const EdgeInsets.symmetric(vertical: InSpacing.sm),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  InSpacing.xl,
                  InSpacing.sm,
                  InSpacing.xl,
                  InSpacing.sm,
                ),
                child: EntityPickerField<Task>(
                  label: context.tr('move_to'),
                  hintText: context.tr('task'),
                  selectedId: _toId,
                  itemsStream: widget.tasks,
                  watchById: widget.watchTask,
                  displayString: quickLogTaskLabel,
                  idOf: (t) => t.id,
                  emptyHintKey: 'no_records_found',
                  onChanged: (t) {
                    if (_busy) return;
                    setState(() {
                      _toId = t?.id ?? '';
                      _to = t;
                    });
                  },
                ),
              ),
              if (_clientChanges)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    InSpacing.xl,
                    0,
                    InSpacing.xl,
                    InSpacing.sm,
                  ),
                  child: Text(
                    context.tr('move_time_client_changes', {
                      'duration': formatDuration(
                        _pickedDuration,
                        showSeconds: false,
                      ),
                    }),
                    style: TextStyle(
                      fontSize: 13,
                      color: context.inTheme.warning,
                    ),
                  ),
                ),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (var i = 0; i < _entries.length; i++)
                        _entryTile(context, i, seconds: seconds),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(context.tr('cancel')),
          ),
          PrimaryDialogAction(
            label: context.tr('move_time'),
            busy: _busy,
            autofocus: false,
            // Starts disabled: there is a task to pick.
            showEnterHint: false,
            onPressed: _toId.isEmpty || _picked.isEmpty ? null : _move,
          ),
        ],
      ),
    );
  }

  Widget _entryTile(BuildContext context, int i, {required bool seconds}) {
    final tokens = context.inTheme;
    final entry = _entries[i];
    final description = entry.description.trim();
    final when = timeEntryWhen(
      context,
      entry,
      formatter: widget.formatter,
      seconds: seconds,
    );
    return CheckboxListTile(
      value: _picked.contains(i),
      onChanged: _busy
          ? null
          : (on) => setState(() => on! ? _picked.add(i) : _picked.remove(i)),
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: const EdgeInsets.symmetric(horizontal: InSpacing.xl),
      title: Text(when, style: const TextStyle(fontSize: 14)),
      subtitle: description.isEmpty
          ? null
          : Text(description, maxLines: 2, overflow: TextOverflow.ellipsis),
      secondary: Text(
        formatDuration(
          entry.durationUpTo(DateTime.now()),
          compactDays: true,
          secondsPastDay: seconds,
        ),
        style: TextStyle(
          color: tokens.ink2,
          fontSize: 13,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
