import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/domain/tasks/pinned_timers.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';

/// Pinned timers in the timer panel (docs/pinned-timers.md): a task and a
/// description, started in one tap. Kept on the device per company
/// (`DevicePrefKeys.pinnedTimers`); the rules are `PinnedTimers`.

/// Reads and writes the device's pins.
class PinnedTimersStore {
  PinnedTimersStore(this.pref);

  /// `Services.pinnedTimersPref`: written through it, so all who show pins
  /// hear the change.
  final DevicePref<String> pref;

  PinnedTimers read() => PinnedTimers.decode(pref.value);

  Future<void> write(PinnedTimers pins) => pref.set(pins.encode());

  /// Pins [task] with [description] and [billable]. What happened, for the
  /// toast: the company's first pin gets the one-time tip.
  Future<PinOutcome> pin(
    String companyId,
    Task task, {
    String description = '',
    bool billable = true,
  }) async {
    final pins = read();
    final first = pins.forCompany(companyId).isEmpty;
    final added = pins.pin(
      PinnedTimer(
        id: const Uuid().v4(),
        companyId: companyId,
        taskId: task.id,
        description: description.trim(),
        billable: billable,
      ),
    );
    if (!added) {
      return pins.isFull(companyId) ? PinOutcome.full : PinOutcome.already;
    }
    await write(pins);
    return first ? PinOutcome.firstPinned : PinOutcome.pinned;
  }
}

enum PinOutcome { pinned, firstPinned, already, full }

/// The toast's words for a [PinOutcome].
String pinOutcomeText(BuildContext context, PinOutcome outcome) =>
    switch (outcome) {
      PinOutcome.pinned => context.tr('timer_pinned'),
      PinOutcome.firstPinned => context.tr('timer_pinned_first'),
      PinOutcome.already => context.tr('timer_pinned_already'),
      PinOutcome.full => context.tr('timer_pinned_full', {
        'count': '${PinnedTimers.maxPerCompany}',
      }),
    };

/// One pin: its label or task, the description, client · project, and
/// Start (Switch while a timer runs).
class PinRow extends StatelessWidget {
  const PinRow({
    super.key,
    required this.pin,
    required this.task,
    required this.subtitle,
    required this.switching,
    required this.first,
    required this.onStart,
    required this.onOpen,
  });

  final PinnedTimer pin;
  final Task task;

  /// Client · project.
  final String subtitle;
  final bool switching;
  final bool first;
  final VoidCallback onStart;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final name = pin.label.trim().isNotEmpty
        ? pin.label.trim()
        : taskPrimaryLabel(task);
    final lines = [
      if (pin.description.trim().isNotEmpty) pin.description.trim(),
      if (subtitle.isNotEmpty) subtitle,
    ].join(' · ');
    return InkWell(
      onTap: onOpen,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 8, 6),
        decoration: BoxDecoration(
          border: first
              ? null
              : BorderDirectional(top: BorderSide(color: tokens.border)),
        ),
        child: Row(
          children: [
            Icon(Icons.push_pin_outlined, size: 18, color: tokens.accentInk),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: tokens.ink,
                    ),
                  ),
                  if (lines.isNotEmpty)
                    Text(
                      lines,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: tokens.ink3),
                    ),
                  if (!pin.billable)
                    Text(
                      context.tr('not_billable'),
                      style: TextStyle(fontSize: 12, color: tokens.ink3),
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: context.tr(
                switching ? 'timer_switch_named' : 'timer_start_named',
                {'name': name},
              ),
              icon: Icon(
                switching ? Icons.swap_horiz : Icons.play_circle_outlined,
                color: tokens.accentInk,
              ),
              onPressed: onStart,
            ),
          ],
        ),
      ),
    );
  }
}

/// Edit pinned timers: reorder (drag), each pin's label, description and
/// Billable, and remove (✕). A sheet on a phone, a dialog elsewhere.
Future<void> showEditPinnedTimers(
  BuildContext context, {
  required PinnedTimersStore store,
  required String companyId,
  required Map<String, Task> tasks,
}) {
  final body = _EditPins(store: store, companyId: companyId, tasks: tasks);
  if (MediaQuery.sizeOf(context).width < 600) {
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
  return showDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (_) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
        child: body,
      ),
    ),
  );
}

class _EditPins extends StatefulWidget {
  const _EditPins({
    required this.store,
    required this.companyId,
    required this.tasks,
  });

  final PinnedTimersStore store;
  final String companyId;
  final Map<String, Task> tasks;

  @override
  State<_EditPins> createState() => _EditPinsState();
}

class _EditPinsState extends State<_EditPins> {
  late final PinnedTimers _pins = widget.store.read();
  final ScrollController _scroll = ScrollController();
  final Map<String, TextEditingController> _labels = {};
  final Map<String, TextEditingController> _descriptions = {};

  List<PinnedTimer> get _mine => _pins.forCompany(widget.companyId);

  TextEditingController _controller(
    Map<String, TextEditingController> map,
    String id,
    String text,
  ) => map.putIfAbsent(id, () => TextEditingController(text: text));

  @override
  void dispose() {
    _scroll.dispose();
    for (final c in [..._labels.values, ..._descriptions.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    for (final p in _mine) {
      _pins.update(
        p.copyWith(
          label: _labels[p.id]?.text.trim() ?? p.label,
          description: _descriptions[p.id]?.text.trim() ?? p.description,
        ),
      );
    }
    await widget.store.write(_pins);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final mine = _mine;
    return FormSaveScope(
      onSubmit: _save,
      child: Padding(
        padding: EdgeInsets.all(InSpacing.lg(context)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              headingLevel: 1,
              child: Text(
                context.tr('timer_edit_pins'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            SizedBox(height: InSpacing.md(context)),
            if (mine.isEmpty)
              Text(
                context.tr('timer_pins_empty'),
                style: TextStyle(color: tokens.ink3),
              )
            else
              Flexible(
                // Its own scroll view, not inside another: a drag to the edge
                // scrolls it without ReorderEdgeAutoScroll.
                child: ReorderableListView.builder(
                  scrollController: _scroll,
                  shrinkWrap: true,
                  buildDefaultDragHandles: false,
                  itemCount: mine.length,
                  onReorderItem: (from, to) =>
                      setState(() => _pins.reorder(widget.companyId, from, to)),
                  itemBuilder: (context, i) {
                    final p = mine[i];
                    final task = widget.tasks[p.taskId];
                    return Padding(
                      key: ValueKey(p.id),
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ReorderableDragStartListener(
                            index: i,
                            child: Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Icon(
                                Icons.drag_indicator,
                                color: tokens.ink4,
                                semanticLabel: context.tr('reorder'),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                LabeledField(
                                  label: context.tr('timer_pin_label'),
                                  child: TextField(
                                    controller: _controller(
                                      _labels,
                                      p.id,
                                      p.label,
                                    ),
                                    textCapitalization:
                                        TextCapitalization.sentences,
                                    textInputAction: TextInputAction.done,
                                    onSubmitted: (_) => _save(),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      hintText: task == null
                                          ? context.tr('timer_pin_unavailable')
                                          : taskPrimaryLabel(task),
                                      labelText: context.tr('timer_pin_label'),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                LabeledField(
                                  label: context.tr('description'),
                                  child: TextField(
                                    controller: _controller(
                                      _descriptions,
                                      p.id,
                                      p.description,
                                    ),
                                    textCapitalization:
                                        TextCapitalization.sentences,
                                    textInputAction: TextInputAction.done,
                                    onSubmitted: (_) => _save(),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      labelText: context.tr('description'),
                                    ),
                                  ),
                                ),
                                SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  dense: true,
                                  value: p.billable,
                                  title: Text(context.tr('billable')),
                                  onChanged: (v) => setState(
                                    () => _pins.update(p.copyWith(billable: v)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: context.tr('remove'),
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() => _pins.remove(p.id)),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            SizedBox(height: InSpacing.md(context)),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 40),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(context.tr('cancel')),
                ),
                SizedBox(width: InSpacing.md(context)),
                PrimaryDialogAction(
                  label: context.tr('save'),
                  onPressed: _save,
                  autofocus: false,
                  showEnterHint: false,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
