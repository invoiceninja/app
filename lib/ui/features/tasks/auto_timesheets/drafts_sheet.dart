import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/drafts_column.dart'
    show draftedForText;
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_drafts_model.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart'
    show laneDurationLabel;

/// Where the pane has no room for the Drafts column: a line above the day that
/// says what waits and opens the same list (docs/automatic-timesheets.md § In a
/// narrow window the column is a sheet).
class DraftsBar extends StatelessWidget {
  const DraftsBar({super.key, required this.model, required this.onOpen});

  final TimesheetDraftsModel model;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final t = context.inTheme;
      final style = Theme.of(context).textTheme.bodyMedium;
      final quiet = style?.copyWith(color: t.ink3);
      final waiting = model.loaded ? model.rows.length : 0;
      return MergeSemantics(
        child: Semantics(
          button: true,
          child: Material(
            color: t.surface,
            shape: BorderDirectional(bottom: BorderSide(color: t.border)),
            child: InkWell(
              key: const Key('drafts_bar'),
              onTap: onOpen,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.edit_note, size: 20, color: t.ink3),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          children: [
                            Text(context.tr('drafts'), style: style),
                            if (waiting > 0)
                              LtrText(
                                '$waiting · '
                                '${laneDurationLabel(model.total.inMinutes)}',
                                style: quiet,
                              )
                            else if (model.failed)
                              Text(context.tr('drafts_failed'), style: quiet)
                            else
                              for (final o in model.draftedElsewhere)
                                Text(draftedForText(context, o), style: quiet),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right, color: t.ink3),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// The Drafts column as a dialog. A route of its own, so the screen it was
/// opened from can take it away, or have it built again.
DialogRoute<void> draftsSheetRoute(BuildContext context, WidgetBuilder column) {
  final navigator = Navigator.of(context, rootNavigator: true);
  return DialogRoute<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    // As `showDialog` has it: Tab stays in the sheet, or it would reach the
    // entries under it, and Delete removes one.
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    builder: (context) => Dialog(
      backgroundColor: context.inTheme.surface,
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(24),
      // What is above a change stays under the pointer.
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: context.tr('drafts'),
          child: column(context),
        ),
      ),
    ),
  );
}
