import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/ui/features/help/open_help.dart';
import 'package:admin/domain/help/help_dialogs.dart';
import 'package:admin/utils/number_label.dart';

/// Asks which of [tasks] to keep, then runs [merge] on it. Completes with what
/// [merge] did, or null when the user cancelled.
Future<({String? problemKey})?> showMergeTasksDialog(
  BuildContext context, {
  required List<Task> tasks,
  required Future<String?> Function(String keepId) merge,
}) => showDialog<({String? problemKey})>(
  context: context,
  // A merge under way is not abandoned by a stray tap.
  barrierDismissible: false,
  anchorPoint: foldAnchorPoint(context),
  builder: helpScoped(
    HelpDialogs.mergeTasks,
    (_) => _MergeTasksDialog(tasks: tasks, merge: merge),
  ),
);

class _MergeTasksDialog extends StatefulWidget {
  const _MergeTasksDialog({required this.tasks, required this.merge});

  final List<Task> tasks;
  final Future<String?> Function(String keepId) merge;

  @override
  State<_MergeTasksDialog> createState() => _MergeTasksDialogState();
}

class _MergeTasksDialogState extends State<_MergeTasksDialog> {
  late String _keepId = widget.tasks.first.id;
  bool _busy = false;

  Future<void> _merge() async {
    setState(() => _busy = true);
    String? problem;
    try {
      problem = await widget.merge(_keepId);
    } catch (_) {
      problem = 'merge_tasks_failed';
    }
    if (mounted) Navigator.of(context).pop((problemKey: problem));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(context.tr('merge_into')),
        contentPadding: const EdgeInsets.symmetric(vertical: InSpacing.sm),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: RadioGroup<String>(
              groupValue: _keepId,
              onChanged: (id) {
                if (id != null && !_busy) setState(() => _keepId = id);
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final task in widget.tasks)
                    RadioListTile<String>(
                      value: task.id,
                      title: Text(
                        _label(task),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(formatDuration(task.loggedDuration())),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      InSpacing.xl,
                      InSpacing.sm,
                      InSpacing.xl,
                      0,
                    ),
                    child: Text(
                      context.tr('merge_tasks_help'),
                      style: TextStyle(color: tokens.ink2, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(context.tr('cancel')),
          ),
          PrimaryDialogAction(
            label: context.tr('merge'),
            busy: _busy,
            onPressed: _merge,
          ),
        ],
      ),
    );
  }

  static String _label(Task task) {
    final first = task.description.trim().split('\n').first;
    if (task.number.isEmpty) return first;
    return first.isEmpty
        ? numberLabel(task.number)
        : '${numberLabel(task.number)} · $first';
  }
}
