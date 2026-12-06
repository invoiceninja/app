import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/task_status.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/features/tasks/widgets/task_status_pill.dart';

/// Pick one of the company's task statuses, in the order its kanban columns
/// run, or null on cancel. [current] is marked. The task list's Change Status
/// (beta feedback, 2026-12-06): a status could only be changed by opening the
/// task's editor.
Future<String?> showTaskStatusDialog(
  BuildContext context, {
  required String companyId,
  required String current,
}) {
  // Made once: the dialog's builder runs again on every rebuild.
  final statuses = context.read<Services>().taskStatuses.watchAll(
    companyId: companyId,
  );
  return showDialog<String>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (context) => SimpleDialog(
      title: Text(context.tr('change_status')),
      children: [
        StreamBuilder<List<TaskStatus>>(
          stream: statuses,
          builder: (context, snapshot) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final s in snapshot.data ?? const <TaskStatus>[])
                SimpleDialogOption(
                  key: ValueKey('task_status_${s.id}'),
                  onPressed: () => Navigator.of(context).pop(s.id),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 32),
                    child: Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: TaskStatusPill(statusId: s.id),
                          ),
                        ),
                        if (s.id == current)
                          Icon(
                            Icons.check,
                            size: 20,
                            color: context.inTheme.accentInk,
                            semanticLabel: context.tr('selected'),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}
