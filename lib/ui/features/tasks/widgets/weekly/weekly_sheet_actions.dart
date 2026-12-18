import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/domain/tasks/weekly_copy.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/back_dismissible_menu_anchor.dart';
import 'package:admin/ui/core/widgets/entity_picker_field.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart';
import 'package:admin/ui/features/tasks/view_models/task_weekly_view_model.dart';
import 'package:admin/ui/features/tasks/widgets/quick_log_time_sheet.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/ui/features/help/open_help.dart';
import 'package:admin/domain/help/help_dialogs.dart';

/// The weekly timesheet's speed-ups: Copy last week, templates and Add row
/// (docs/tasks-views.md § The weekly sheet copies, adds rows and keeps
/// templates). The rules are `lib/domain/tasks/weekly_copy.dart`'s; this is
/// their menus and dialogs.

String _tasksText(BuildContext context, int count) => context.tr(
  count == 1 ? 'task_lines_one_task' : 'task_lines_n_tasks',
  {'count': '$count'},
);

/// The copy menu's two choices, each saying what it brings.
List<Widget> _copyItems(
  BuildContext context,
  TaskWeeklyViewModel vm, {
  required Formatter? formatter,
  required bool hoursMinutes,
}) {
  final tokens = context.inTheme;
  final rowsOnly = vm.planCopy(withHours: false);
  final last = rowsOnly.rows.fold(Duration.zero, (s, r) => s + r.lastWeek);
  final hours = weeklyTotalHoursText(
    last.inSeconds,
    formatter,
    hoursMinutes: hoursMinutes,
  );
  Widget item(String key, String title, String help, bool withHours) =>
      MenuItemButton(
        key: Key(key),
        onPressed: rowsOnly.isEmpty
            ? null
            : () => copyLastWeek(
                context,
                vm,
                withHours: withHours,
                formatter: formatter,
                hoursMinutes: hoursMinutes,
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title),
            Text(help, style: TextStyle(fontSize: 12, color: tokens.ink3)),
          ],
        ),
      );
  final tasks = _tasksText(context, rowsOnly.rows.length);
  return [
    item(
      'weekly_copy_rows',
      context.tr('copy_rows_only'),
      rowsOnly.isEmpty
          ? context.tr('copy_nothing_last_week')
          : context.tr('copy_rows_only_help', {'tasks': tasks}),
      false,
    ),
    item(
      'weekly_copy_hours',
      context.tr('copy_rows_and_hours'),
      rowsOnly.isEmpty
          ? context.tr('copy_nothing_last_week')
          : context.tr('copy_rows_and_hours_help', {
              'hours': hours,
              'tasks': tasks,
            }),
      true,
    ),
  ];
}

List<Widget> _templateItems(BuildContext context, TaskWeeklyViewModel vm) {
  final tokens = context.inTheme;
  return [
    Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 4),
      child: Text(
        context.tr('weekly_templates_on_device'),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: tokens.ink3,
        ),
      ),
    ),
    for (final t in vm.templates)
      MenuItemButton(
        key: Key('weekly_template_${t.id}'),
        leadingIcon: const Icon(Icons.bookmark_outline, size: 18),
        onPressed: () => applyWeeklyTemplate(context, vm, t),
        child: Text(t.name.isEmpty ? context.tr('template') : t.name),
      ),
    if (vm.templates.isNotEmpty) const Divider(height: 1),
    MenuItemButton(
      key: const Key('weekly_save_template'),
      leadingIcon: const Icon(Icons.add, size: 18),
      onPressed: vm.rows.isEmpty
          ? null
          : () => showSaveWeeklyTemplateDialog(context, vm),
      child: Text(context.tr('save_rows_as_template')),
    ),
    if (vm.templates.isNotEmpty)
      MenuItemButton(
        key: const Key('weekly_manage_templates'),
        leadingIcon: const Icon(Icons.edit_outlined, size: 18),
        onPressed: () => showManageWeeklyTemplatesDialog(context, vm),
        child: Text(context.tr('manage_templates')),
      ),
  ];
}

/// A wide header's "Copy last week ▾" and "Templates ▾".
class WeeklyHeaderMenus extends StatelessWidget {
  const WeeklyHeaderMenus({
    super.key,
    required this.formatter,
    required this.hoursMinutes,
    this.showTemplates = true,
  });

  final Formatter? formatter;
  final bool hoursMinutes;

  /// False in an empty week with no templates: nothing to apply, and no rows
  /// to save.
  final bool showTemplates;

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TaskWeeklyViewModel>();
    Widget button(
      Key key,
      IconData icon,
      String label,
      MenuController controller,
    ) => OutlinedButton.icon(
      key: key,
      style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
      onPressed: () =>
          controller.isOpen ? controller.close() : controller.open(),
      icon: Icon(icon, size: 18),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [Text(label), const Icon(Icons.arrow_drop_down, size: 20)],
      ),
    );
    // A Wrap: on a phone's empty week the two don't fit side by side.
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: InSpacing.md(context),
      runSpacing: InSpacing.sm,
      children: [
        BackDismissibleMenuAnchor(
          consumeOutsideTap: true,
          menuChildren: _copyItems(
            context,
            vm,
            formatter: formatter,
            hoursMinutes: hoursMinutes,
          ),
          builder: (context, controller, _) => button(
            const Key('weekly_copy_menu'),
            Icons.content_copy_outlined,
            context.tr('copy_last_week'),
            controller,
          ),
        ),
        if (showTemplates)
          BackDismissibleMenuAnchor(
            consumeOutsideTap: true,
            menuChildren: _templateItems(context, vm),
            builder: (context, controller, _) => button(
              const Key('weekly_templates_menu'),
              Icons.bookmark_outline,
              context.tr('templates'),
              controller,
            ),
          ),
      ],
    );
  }
}

/// A narrow header's ⋮, carrying the same items.
class WeeklyOverflowMenu extends StatelessWidget {
  const WeeklyOverflowMenu({
    super.key,
    required this.formatter,
    required this.hoursMinutes,
  });

  final Formatter? formatter;
  final bool hoursMinutes;

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TaskWeeklyViewModel>();
    final tokens = context.inTheme;
    Widget heading(String text) => Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: tokens.ink3,
        ),
      ),
    );
    return BackDismissibleMenuAnchor(
      consumeOutsideTap: true,
      menuChildren: [
        heading(context.tr('copy_last_week')),
        ..._copyItems(
          context,
          vm,
          formatter: formatter,
          hoursMinutes: hoursMinutes,
        ),
        const Divider(height: 1),
        ..._templateItems(context, vm),
      ],
      builder: (context, controller, _) => IconButton(
        key: const Key('weekly_overflow'),
        tooltip: context.tr('more_actions'),
        icon: const Icon(Icons.more_vert),
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }
}

/// Copies last week into the visible one: rows at once, hours after the
/// confirm dialog has listed what will be copied.
Future<void> copyLastWeek(
  BuildContext context,
  TaskWeeklyViewModel vm, {
  required bool withHours,
  required Formatter? formatter,
  required bool hoursMinutes,
}) async {
  final plan = vm.planCopy(withHours: withHours);
  if (plan.copiedTasks.isEmpty) {
    Notify.info(context, context.tr('copy_nothing_last_week'));
    return;
  }
  if (withHours) {
    final ok = await showDialog<bool>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (_) => _CopyHoursDialog(
        plan: plan,
        formatter: formatter,
        hoursMinutes: hoursMinutes,
      ),
    );
    if (ok != true || !context.mounted) return;
  }
  final tasks = _tasksText(context, plan.copiedTasks.length);
  final hours = weeklyTotalHoursText(
    plan.copiedTotal.inSeconds,
    formatter,
    hoursMinutes: hoursMinutes,
  );
  final done = withHours && plan.copiedTotal > Duration.zero
      ? context.tr('copied_hours', {'hours': hours, 'tasks': tasks})
      : context.tr('copied_rows', {'tasks': tasks});
  final failedText = context.tr('copy_some_failed');
  final failed = await vm.applyCopy(plan);
  if (!context.mounted) return;
  if (failed > 0) {
    Notify.warning(context, failedText);
  } else {
    Notify.success(context, done);
  }
}

class _CopyHoursDialog extends StatelessWidget {
  const _CopyHoursDialog({
    required this.plan,
    required this.formatter,
    required this.hoursMinutes,
  });

  final WeekCopyPlan plan;
  final Formatter? formatter;
  final bool hoursMinutes;

  String _hours(Duration d) =>
      weeklyTotalHoursText(d.inSeconds, formatter, hoursMinutes: hoursMinutes);

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final title = context.tr('copy_hours_title', {
      'hours': _hours(plan.copiedTotal),
      'tasks': _tasksText(context, plan.newLogs.length),
    });
    String skipLabel(WeekCopySkip skip) => context.tr(switch (skip) {
      WeekCopySkip.invoiced => 'invoiced',
      WeekCopySkip.inactive => 'archived',
      WeekCopySkip.running => 'running',
      WeekCopySkip.conflict => 'copy_skipped_conflict',
    });
    return AlertDialog(
      title: Text(title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.tr('copy_hours_body'),
              style: TextStyle(color: tokens.ink2, fontSize: 13),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final row in plan.rows)
                      _CopyRow(
                        name: quickLogTaskLabel(row.task),
                        hours: row.skip == null
                            ? _hours(row.copied)
                            : _hours(row.lastWeek),
                        skipped: row.skip == null ? null : skipLabel(row.skip!),
                      ),
                  ],
                ),
              ),
            ),
            if (plan.skippedCount > 0) ...[
              const SizedBox(height: 8),
              Text(
                context.tr('copy_skipped_note'),
                style: TextStyle(color: tokens.ink3, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.tr('cancel')),
        ),
        PrimaryDialogAction(
          label: context.tr('copy'),
          enabled: plan.newLogs.isNotEmpty || plan.copiedTasks.isNotEmpty,
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    );
  }
}

class _CopyRow extends StatelessWidget {
  const _CopyRow({required this.name, required this.hours, this.skipped});

  final String name;
  final String hours;
  final String? skipped;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final muted = skipped != null;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: muted ? tokens.ink3 : tokens.ink,
              ),
            ),
          ),
          if (skipped != null) ...[
            Text(skipped!, style: TextStyle(fontSize: 12, color: tokens.ink3)),
            const SizedBox(width: 8),
          ],
          Text(
            hours,
            style: TextStyle(
              fontSize: 13,
              color: muted ? tokens.ink3 : tokens.ink,
              decoration: muted ? TextDecoration.lineThrough : null,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Adds a template's tasks to the week, leaving out those already on it.
Future<void> applyWeeklyTemplate(
  BuildContext context,
  TaskWeeklyViewModel vm,
  WeeklyTemplate template,
) async {
  final name = template.name;
  final noneText = context.tr('template_nothing_new', {'name': name});
  final added = await vm.applyTemplate(template);
  if (!context.mounted) return;
  Notify.success(
    context,
    added == 0
        ? noneText
        : context.tr('template_applied', {
            'tasks': _tasksText(context, added),
            'name': name,
          }),
  );
}

/// "Save rows as template": a name and which of the week's rows to keep.
Future<void> showSaveWeeklyTemplateDialog(
  BuildContext context,
  TaskWeeklyViewModel vm,
) => showDialog<void>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: helpScoped(
    HelpDialogs.weeklyTemplates,
    (_) => _SaveTemplateDialog(vm: vm, rows: vm.rows),
  ),
);

class _SaveTemplateDialog extends StatefulWidget {
  const _SaveTemplateDialog({required this.vm, required this.rows});

  final TaskWeeklyViewModel vm;
  final List<Task> rows;

  @override
  State<_SaveTemplateDialog> createState() => _SaveTemplateDialogState();
}

class _SaveTemplateDialogState extends State<_SaveTemplateDialog> {
  final _name = TextEditingController();
  late final Set<String> _picked = {for (final t in widget.rows) t.id};

  bool get _canSave => _name.text.trim().isNotEmpty && _picked.isNotEmpty;

  /// A second Enter or click while the first save writes saves nothing.
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_canSave || _saving) return;
    _saving = true;
    final saved = context.tr('template_saved');
    await widget.vm.saveTemplate(_name.text, [
      for (final t in widget.rows)
        if (_picked.contains(t.id)) t.id,
    ]);
    if (!mounted) return;
    Navigator.of(context).pop();
    Notify.success(context, saved);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return AlertDialog(
      title: Text(context.tr('save_rows_as_template_title')),
      content: FormSaveScope(
        onSubmit: _save,
        enabled: _canSave,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440, maxHeight: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr('save_rows_as_template_help'),
                style: TextStyle(color: tokens.ink2, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Builder(
                builder: (context) => LabeledField(
                  label: context.tr('name'),
                  child: TextField(
                    key: const Key('weekly_template_name'),
                    controller: _name,
                    autofocus: true,
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) =>
                        FormSaveScope.maybeOf(context)?.trySubmit(),
                    decoration: InputDecoration(labelText: context.tr('name')),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final t in widget.rows)
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          dense: true,
                          value: _picked.contains(t.id),
                          onChanged: (on) => setState(
                            () => on == true
                                ? _picked.add(t.id)
                                : _picked.remove(t.id),
                          ),
                          title: Text(
                            quickLogTaskLabel(t),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('cancel')),
        ),
        PrimaryDialogAction(
          label: context.tr('save'),
          enabled: _canSave,
          showEnterHint: false,
          onPressed: _save,
        ),
      ],
    );
  }
}

/// "Manage templates…": rename or delete each.
Future<void> showManageWeeklyTemplatesDialog(
  BuildContext context,
  TaskWeeklyViewModel vm,
) => showDialog<void>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: helpScoped(
    HelpDialogs.weeklyTemplates,
    (dialog) => ListenableBuilder(
      listenable: vm,
      builder: (dialog, _) => AlertDialog(
        title: Text(dialog.tr('weekly_templates_on_device')),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440, maxHeight: 420),
          child: vm.templates.isEmpty
              ? Text(dialog.tr('no_records_found'))
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final t in vm.templates)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(t.name),
                          subtitle: Text(_tasksText(dialog, t.taskIds.length)),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: dialog.tr('rename'),
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () async {
                                  final name = await _askName(dialog, t.name);
                                  if (name != null && name.trim().isNotEmpty) {
                                    await vm.renameTemplate(t.id, name);
                                  }
                                },
                              ),
                              IconButton(
                                tooltip: dialog.tr('delete'),
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => vm.deleteTemplate(t.id),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
        ),
        actions: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: () => Navigator.of(dialog).pop(),
            child: Text(dialog.tr('close')),
          ),
        ],
      ),
    ),
  ),
);

Future<String?> _askName(BuildContext context, String current) {
  final controller = TextEditingController(text: current);
  return showDialog<String>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (dialog) => AlertDialog(
      title: Text(dialog.tr('rename')),
      content: FormSaveScope(
        onSubmit: () => Navigator.of(dialog).pop(controller.text),
        child: Builder(
          builder: (context) => LabeledField(
            label: dialog.tr('name'),
            child: TextField(
              controller: controller,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => FormSaveScope.maybeOf(context)?.trySubmit(),
              decoration: InputDecoration(labelText: dialog.tr('name')),
            ),
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.of(dialog).pop(),
          child: Text(dialog.tr('cancel')),
        ),
        PrimaryDialogAction(
          label: dialog.tr('save'),
          onPressed: () => Navigator.of(dialog).pop(controller.text),
        ),
      ],
    ),
  ).whenComplete(controller.dispose);
}

/// "+ Add row" under the sheet's rows: a find-or-create task field that adds
/// an empty row for the task picked or made.
class WeeklyAddRow extends StatefulWidget {
  const WeeklyAddRow({super.key, required this.width, this.inline = false});

  /// The task column's width, which the field takes.
  final double width;

  /// Sized to itself, for a row of buttons (the empty week), rather than
  /// starting a line of its own under the grid's rows.
  final bool inline;

  @override
  State<WeeklyAddRow> createState() => _WeeklyAddRowState();
}

class _WeeklyAddRowState extends State<WeeklyAddRow> {
  bool _open = false;

  bool _canEdit(Services services, Task t) =>
      services.auth.session.value?.canEditRecord(
        'task',
        createdBy: t.userId,
        assignedTo: t.assignedUserId,
        recordId: t.id,
      ) ??
      false;

  bool _canCreate(Services services) =>
      services.auth.session.value?.currentCompany?.can('create_task') ?? false;

  @override
  Widget build(BuildContext context) {
    final vm = context.read<TaskWeeklyViewModel>();
    if (!_open) {
      if (widget.inline) {
        return OutlinedButton.icon(
          key: const Key('weekly_add_row'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => setState(() => _open = true),
          icon: const Icon(Icons.add, size: 18),
          label: Text(context.tr('add_row')),
        );
      }
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(
            start: 4,
            top: 4,
            bottom: 4,
          ),
          child: TextButton.icon(
            key: const Key('weekly_add_row'),
            onPressed: () => setState(() => _open = true),
            icon: const Icon(Icons.add, size: 18),
            label: Text(context.tr('add_row')),
          ),
        ),
      );
    }
    // Read only once open: the closed button needs nothing app-wide.
    final services = context.read<Services>();
    final onSheet = {for (final t in vm.rows) t.id};
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: SizedBox(
          width: widget.width + 120,
          // A close button, not a tap outside: the options popover is itself
          // outside this subtree, so picking one would read as leaving.
          child: Row(
            children: [
              Expanded(
                child: EntityPickerField<Task>(
                  key: const Key('weekly_add_row_field'),
                  autofocus: true,
                  label: context.tr('task'),
                  cacheKey: (vm.companyId, vm.weekStart),
                  selectedId: '',
                  itemsStream: () => services.tasks
                      .watchAllActive(companyId: vm.companyId)
                      .map(
                        (tasks) => [
                          for (final t in tasks)
                            if (!onSheet.contains(t.id) &&
                                !t.isInvoiced &&
                                _canEdit(services, t))
                              t,
                        ],
                      ),
                  watchById: (id) =>
                      services.tasks.watch(companyId: vm.companyId, id: id),
                  displayString: quickLogTaskLabel,
                  idOf: (t) => t.id,
                  emptyHintKey: 'no_records_found',
                  onCreateRequested: _canCreate(services)
                      ? (context, query) async {
                          final text = query.trim();
                          if (text.isEmpty) return null;
                          final created = await services.tasks.create(
                            companyId: vm.companyId,
                            draft: emptyTask().copyWith(
                              description: text,
                              updatedAt: DateTime.now().toUtc(),
                            ),
                          );
                          return created.entity;
                        }
                      : null,
                  onChanged: (t) async {
                    if (t == null) return;
                    await vm.addRow(t);
                    if (mounted) setState(() => _open = false);
                  },
                ),
              ),
              IconButton(
                key: const Key('weekly_add_row_close'),
                tooltip: context.tr('close'),
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => _open = false),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
