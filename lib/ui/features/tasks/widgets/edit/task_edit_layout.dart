import 'dart:math' as math;

import 'package:decimal/decimal.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/domain/tasks/task_rate.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/widgets/form_field_pair.dart';
import 'package:admin/ui/core/widgets/form_group_heading.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/in_date_field.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/edit/create_autofocus.dart';
import 'package:admin/ui/core/edit/entity_custom_fields_section.dart';
import 'package:admin/ui/core/widgets/assigned_user_picker_field.dart';
import 'package:admin/ui/core/widgets/entity_tags_field.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/locked_entity_field_row.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/features/clients/widgets/client_picker_field_with_create.dart';
import 'package:admin/ui/features/dashboard/widgets/card_shell.dart';
import 'package:admin/ui/features/projects/widgets/project_picker_field.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart';
import 'package:admin/ui/features/tasks/widgets/detail/task_rate_context.dart';
import 'package:admin/ui/features/tasks/widgets/edit/copy_from_task.dart';
import 'package:admin/ui/features/tasks/widgets/edit/task_edit_timer_card.dart';
import 'package:admin/ui/features/tasks/widgets/edit/task_edit_times_section.dart';
import 'package:admin/ui/features/tasks/widgets/task_status_picker_field.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/ui/core/edit/create_form_documents.dart';
import 'package:admin/ui/core/widgets/example_hint.dart';

/// Form body for the Task edit / create screen. Composes the timer card
/// (`TaskEditTimer`), the identity fields, the time log
/// (`TaskEditTimesSection`) and the custom fields panel. Renders the
/// invoiced-lockout banner at the top when `vm.isLocked`.
///
/// Layout:
/// - **≥1100 px**: two columns. Left (`Expanded`) carries the lockout
///   banner, the timer card and the time log — the time log is the dominant
///   content and earns the wider column. Right (`_sidebarWidth` 360 px) holds
///   the identity fields. Mirror of the task detail layout split.
/// - **<1100 px**: single 820 px-capped centered column, the timer card
///   first, under the lockout banner and above the identity fields, so Start
///   / Stop is on screen when the form opens (invoiceninja/app#253). Don't
///   widen — the time-entry table's columns are fixed and would look hollow
///   in a wider container.
///
/// In both, once the timer card has scrolled out of view a compact copy of
/// it (`TaskEditPinnedTimerBar`) stays pinned at the top of the scroll area,
/// over the card's own column (invoiceninja/app#252) — see [_TimerPinScroll].
class TaskEditLayout extends StatefulWidget {
  const TaskEditLayout({super.key, required this.vm, this.formatter});

  final TaskEditViewModel vm;

  /// Threaded down to `TaskEditTimesSection` → `TimeEntryRow` /
  /// `TimeEntryEditorSheet` so the date portions of time-log entries
  /// honor `company.settings.date_format_id`. Null in tests; widgets
  /// fall back to ISO `YYYY-MM-DD`.
  final Formatter? formatter;

  static const double _twoColumnBreakpoint = 1100;
  static const double _sidebarWidth = 360;

  @override
  State<TaskEditLayout> createState() => _TaskEditLayoutState();
}

class _TaskEditLayoutState extends State<TaskEditLayout> {
  /// On the timer card in whichever layout is showing, so the pin can find
  /// it; a [GlobalKey], so a resize across the breakpoint moves the card (and
  /// its ticker and budget load) rather than rebuilding it.
  final GlobalKey _timerCardKey = GlobalKey(debugLabel: 'task_edit_timer');

  TaskEditViewModel get vm => widget.vm;
  Formatter? get formatter => widget.formatter;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final locked = vm.isLocked;
        return LayoutBuilder(
          builder: (context, constraints) {
            final twoCol =
                constraints.maxWidth >= TaskEditLayout._twoColumnBreakpoint;
            return _TimerPinScroll(
              vm: vm,
              cardKey: _timerCardKey,
              // An invoiced task's card has no button, so there is nothing
              // to pin.
              enabled: !vm.draft.isInvoiced,
              padding: EdgeInsets.all(InSpacing.lg(context)),
              child: twoCol ? _wide(context, locked) : _narrow(context, locked),
            );
          },
        );
      },
    );
  }

  /// No button on an invoiced task, locked or not: as in React, its timer
  /// starts nowhere.
  Widget _timer() => TaskEditTimer(
    vm: vm,
    locked: vm.draft.isInvoiced,
    cardKey: _timerCardKey,
  );

  Widget _wide(BuildContext context, bool locked) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (locked) ...[
                _LockoutBanner(),
                SizedBox(height: InSpacing.lg(context)),
              ],
              _timer(),
              SizedBox(height: InSpacing.lg(context)),
              TaskEditTimesSection(
                vm: vm,
                locked: locked,
                formatter: formatter,
              ),
            ],
          ),
        ),
        SizedBox(width: InSpacing.md(context)),
        SizedBox(
          width: TaskEditLayout._sidebarWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _IdentitySection(vm: vm, locked: locked, formatter: formatter),
              SizedBox(height: InSpacing.lg(context)),
              _CustomFieldsSection(
                vm: vm,
                formatter: formatter,
                locked: locked,
              ),
              if (vm.showsDocuments) FormDocumentsCard(vm: vm),
            ],
          ),
        ),
      ],
    );
  }

  Widget _narrow(BuildContext context, bool locked) {
    return Center(
      child: ConstrainedBox(
        // 820 (not 800) so the time-log table — which renders at ≥800px and
        // needs ~792 — has margin instead of butting against the cap.
        constraints: const BoxConstraints(maxWidth: 820),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (locked) ...[
              _LockoutBanner(),
              SizedBox(height: InSpacing.lg(context)),
            ],
            // The timer before the fields: starting or stopping it is what
            // the form is opened for in a hurry, and below the description
            // and custom fields it took a scroll to reach
            // (invoiceninja/app#253).
            _timer(),
            SizedBox(height: InSpacing.lg(context)),
            _IdentitySection(vm: vm, locked: locked, formatter: formatter),
            SizedBox(height: InSpacing.lg(context)),
            _CustomFieldsSection(vm: vm, formatter: formatter, locked: locked),
            TaskEditTimesSection(vm: vm, locked: locked, formatter: formatter),
            if (vm.showsDocuments) ...[
              SizedBox(height: InSpacing.lg(context)),
              FormDocumentsCard(vm: vm),
            ],
          ],
        ),
      ),
    );
  }
}

/// The form's scroll view, with the timer pinned at its top while the card
/// is out of view (invoiceninja/app#252).
///
/// * **When:** the card's top edge has gone above the viewport's — so the bar
///   appears as the card starts to leave, and goes the moment the whole card
///   is back. Measured after each frame that scrolled or rebuilt the form,
///   from the card's real position ([cardKey]), so it holds in both layouts
///   and whatever sits above the card. Not on a viewport under
///   [_minViewportHeight] (a landscape phone with the keyboard up), where the
///   bar would take the room the field being typed in needs.
/// * **Where:** over the card's own column — the left column of the wide
///   layout, the centred one of the narrow — not across the Details sidebar.
/// * **How:** the bar is the first sliver, [_PinnedOverlaySliver], which
///   paints over the content without taking scroll space (so nothing moves
///   when it appears) and reports itself as an obstruction, so a field that
///   focus or the caret scrolls to is revealed below the bar, not under it.
///   Inside the scroll view, so a wheel or drag over it still scrolls the
///   form.
class _TimerPinScroll extends StatefulWidget {
  const _TimerPinScroll({
    required this.vm,
    required this.cardKey,
    required this.enabled,
    required this.padding,
    required this.child,
  });

  final TaskEditViewModel vm;
  final GlobalKey cardKey;
  final bool enabled;
  final EdgeInsets padding;
  final Widget child;

  /// Below this the bar is not pinned: at about 60 px it would take more than
  /// a quarter of the scroll area.
  static const double _minViewportHeight = 240;

  @override
  State<_TimerPinScroll> createState() => _TimerPinScrollState();
}

class _TimerPinScrollState extends State<_TimerPinScroll> {
  bool _pinned = false;

  /// The card's left and right insets from the viewport's edges. Physical:
  /// they are measured, so a right-to-left layout is already in them.
  double _left = 0;
  double _right = 0;

  bool _measureScheduled = false;

  void _scheduleMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      _measure();
    });
  }

  void _measure() {
    if (!mounted) return;
    final viewport = context.findRenderObject();
    final card = widget.cardKey.currentContext?.findRenderObject();
    var pinned = false;
    var left = _left;
    var right = _right;
    if (widget.enabled &&
        viewport is RenderBox &&
        viewport.hasSize &&
        viewport.size.height >= _TimerPinScroll._minViewportHeight &&
        card is RenderBox &&
        card.attached &&
        card.hasSize) {
      final rect =
          card.localToGlobal(Offset.zero, ancestor: viewport) & card.size;
      pinned = rect.top < -0.5;
      left = rect.left;
      right = viewport.size.width - rect.right;
    }
    if (pinned == _pinned && left == _left && right == _right) return;
    setState(() {
      _pinned = pinned;
      _left = left;
      _right = right;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Every rebuild of the form can move or resize the card (a timer started,
    // a banner, the breakpoint).
    _scheduleMeasure();
    final motion = InMotion.of(context);
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _scheduleMeasure();
        return false;
      },
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) {
          if (n.depth == 0) _scheduleMeasure();
          return false;
        },
        child: CustomScrollView(
          slivers: [
            _PinnedOverlaySliver(
              child: AnimatedSwitcher(
                duration: motion(InMotion.fast),
                switchInCurve: InMotion.out,
                switchOutCurve: InMotion.in_,
                child: _pinned
                    ? Padding(
                        key: const ValueKey('pinned'),
                        // Measured from the card's rect, which a right-to-left
                        // layout has already mirrored, so:
                        // rtl: physical — the card's own edges.
                        padding: EdgeInsets.only(left: _left, right: _right),
                        child: Stack(
                          children: [
                            // The page's own background behind the gap above
                            // the bar and its rounded top, so the form does
                            // not show through over the bar as it scrolls.
                            Positioned(
                              left: 0,
                              right: 0,
                              top: 0,
                              height: InSpacing.sm + InRadii.r3,
                              child: ColoredBox(color: context.inTheme.bg),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(top: InSpacing.sm),
                              child: TaskEditPinnedTimerBar(
                                key: const Key('task_edit_pinned_timer'),
                                vm: widget.vm,
                              ),
                            ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(key: ValueKey('unpinned')),
              ),
            ),
            SliverPadding(
              padding: widget.padding,
              sliver: SliverToBoxAdapter(child: widget.child),
            ),
          ],
        ),
      ),
    );
  }
}

/// A sliver that paints its child at the top of the viewport over whatever
/// scrolls beneath, taking no scroll or layout space — a pinned header that
/// never pushes the content down, so the timer bar appearing or going moves
/// nothing. It reports the child's height as `maxScrollObstructionExtent`,
/// which `RenderViewport.getOffsetToReveal` subtracts, so Tab, the caret and
/// the keyboard reveal a field below the bar rather than under it.
class _PinnedOverlaySliver extends SingleChildRenderObjectWidget {
  const _PinnedOverlaySliver({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPinnedOverlaySliver();
}

class _RenderPinnedOverlaySliver extends RenderSliverSingleBoxAdapter {
  @override
  void performLayout() {
    final box = child;
    if (box == null) {
      geometry = SliverGeometry.zero;
      return;
    }
    box.layout(constraints.asBoxConstraints(), parentUsesSize: true);
    final extent = switch (constraints.axis) {
      Axis.vertical => box.size.height,
      Axis.horizontal => box.size.width,
    };
    final paintExtent = math.min(extent, constraints.remainingPaintExtent);
    geometry = SliverGeometry(
      paintExtent: paintExtent,
      layoutExtent: 0,
      maxPaintExtent: extent,
      maxScrollObstructionExtent: extent,
      hasVisualOverflow: extent > paintExtent,
    );
    // Always at the viewport's leading edge, however far the content under
    // it has scrolled.
    (box.parentData! as SliverPhysicalParentData).paintOffset = Offset.zero;
  }

  @override
  double childMainAxisPosition(RenderBox child) => 0;
}

/// Task custom fields (`task1..4`) — type-aware, gated by the company's
/// configured labels (self-collapses when none). Disabled when the task is
/// invoice-locked, matching the rest of the form.
class _CustomFieldsSection extends StatelessWidget {
  const _CustomFieldsSection({
    required this.vm,
    required this.formatter,
    required this.locked,
  });

  final TaskEditViewModel vm;
  final Formatter? formatter;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final section = EntityCustomFieldsSection(
      keyPrefix: 'task',
      companyId: vm.companyId,
      formatter: formatter,
      cardTitle: context.tr('custom_fields'),
      gapBelow: InSpacing.lg(context),
      values: [
        vm.draft.customValue1,
        vm.draft.customValue2,
        vm.draft.customValue3,
        vm.draft.customValue4,
      ],
      onChanged: [
        vm.setCustomValue1,
        vm.setCustomValue2,
        vm.setCustomValue3,
        vm.setCustomValue4,
      ],
    );
    return _Lockable(locked: locked, child: section);
  }
}

/// The task's description. Controller-backed rather than `initialValue`, so
/// a value the view model sets after the first frame reaches the box: the
/// cascade's `default_task_description` arrives once Drift answers, and again
/// when the client changes (`seedTaskCreateDefaults`). The user's own typing
/// round-trips through [onChanged] and so never reads as such a change.
class _DescriptionField extends StatefulWidget {
  const _DescriptionField({
    required this.value,
    required this.enabled,
    required this.onChanged,
    this.autofocus = false,
  });

  final String value;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final bool autofocus;

  @override
  State<_DescriptionField> createState() => _DescriptionFieldState();
}

class _DescriptionFieldState extends State<_DescriptionField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.value,
  );

  @override
  void didUpdateWidget(_DescriptionField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LabeledField(
    label: context.tr('description'),
    child: TextFormField(
      textCapitalization: TextCapitalization.sentences,
      controller: _controller,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      maxLines: 3,
      minLines: 1,
      textInputAction: TextInputAction.newline,
      decoration: InputDecoration(labelText: context.tr('description')),
      onChanged: widget.onChanged,
    ),
  );
}

/// The task's own rate. Controller-backed for the reason [_DescriptionField]
/// is: a project picked, or a task copied from, sets the rate after the first
/// frame. Compared by value, so half-typed text (`12.`) is left alone.
class _RateField extends StatefulWidget {
  const _RateField({
    required this.value,
    required this.useCommaAsDecimalPlace,
    required this.enabled,
    required this.decoration,
    required this.onChanged,
    required this.onSubmitted,
  });

  final Decimal value;
  final bool useCommaAsDecimalPlace;
  final bool enabled;
  final InputDecoration decoration;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;

  @override
  State<_RateField> createState() => _RateFieldState();
}

class _RateFieldState extends State<_RateField> {
  late final TextEditingController _controller = TextEditingController(
    text: decimalInputText(widget.value),
  );

  @override
  void didUpdateWidget(_RateField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value == oldWidget.value) return;
    final shown =
        parseDecimal(
          _controller.text,
          useCommaAsDecimalPlace: widget.useCommaAsDecimalPlace,
        ) ??
        Decimal.zero;
    if (shown == widget.value) return;
    final text = decimalInputText(widget.value);
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: _controller,
    enabled: widget.enabled,
    textInputAction: TextInputAction.done,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: widget.decoration,
    onChanged: widget.onChanged,
    onFieldSubmitted: widget.onSubmitted,
  );
}

class _LockoutBanner extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Container(
      padding: EdgeInsets.all(InSpacing.md(context)),
      decoration: BoxDecoration(
        color: tokens.accentSoft,
        border: Border.all(color: tokens.border),
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      child: Row(
        children: [
          Icon(Icons.lock_outline, size: 18, color: tokens.ink),
          const SizedBox(width: InSpacing.sm),
          Expanded(
            child: Text(
              context.tr('task_invoiced_locked'),
              style: TextStyle(color: tokens.ink),
            ),
          ),
        ],
      ),
    );
  }
}

class _IdentitySection extends StatelessWidget {
  const _IdentitySection({
    required this.vm,
    required this.locked,
    this.formatter,
  });
  final TaskEditViewModel vm;
  final bool locked;
  final Formatter? formatter;

  @override
  Widget build(BuildContext context) {
    // EntityEditScaffold wraps the body in a FormSaveScope already; we
    // pull it off the inherited widget and have each single-line field
    // submit through it on Enter. Multi-line fields (description) leave
    // Enter alone so it inserts a newline.
    final scope = FormSaveScope.maybeOf(context);
    void submit(String _) => scope?.trySubmit();
    // Read by each field once, as it mounts.
    final focusOnOpen = createAutofocus(vm.isCreate) && !locked;
    final openedBlank = vm.draft.clientId.isEmpty && vm.draft.projectId.isEmpty;
    // A titled card like every other edit form's, so the sidebar reads as the
    // task's details rather than a loose stack of fields.
    return DashboardCardShell(
      title: context.tr('details'),
      trailing: vm.isCreate ? CopyFromTaskButton(vm: vm) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Who the work is for, then what it is: Client → Project →
          // Description, the old app's and React's lead and the order a task
          // is created in (beta feedback). Client first also lets its
          // `default_task_description` land before the user types.
          // A new task puts the caret in the Client, or — opened on a
          // client or project — in the Description (invoiceninja/app#250).
          _ClientPicker(
            vm: vm,
            locked: locked || vm.clientIsInvoiced,
            autofocus: focusOnOpen && openedBlank,
          ),
          SizedBox(height: InSpacing.md(context)),
          _ProjectPicker(vm: vm, locked: locked),
          SizedBox(height: InSpacing.md(context)),
          _DescriptionField(
            value: vm.draft.description,
            enabled: !locked,
            onChanged: vm.setDescription,
            autofocus:
                focusOnOpen && !openedBlank && vm.draft.description.isEmpty,
          ),
          SizedBox(height: InSpacing.md(context)),
          _Lockable(
            locked: locked,
            child: AssignedUserPickerField(
              companyId: vm.companyId,
              selectedId: vm.draft.assignedUserId,
              onChanged: vm.setAssignedUserId,
            ),
          ),
          SizedBox(height: InSpacing.md(context)),
          // The task's state beside its id where the card is wide enough
          // (the narrow single-column form); stacked in the 360 px sidebar,
          // where a status name beside the number was cut to a word.
          _NumberAndStatus(
            number: LabeledField(
              label: context.tr('number'),
              child: TextFormField(
                // Server auto-assigns when left blank on create; editable to
                // match admin-portal / React.
                initialValue: vm.draft.number,
                enabled: !locked,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: context.tr('number'),
                  errorText: vm.fieldErrorFor('number'),
                ),
                onChanged: vm.setNumber,
                onFieldSubmitted: submit,
                autocorrect: false,
              ),
            ),
            status: _Lockable(
              locked: locked,
              child: TaskStatusPickerField(
                companyId: vm.companyId,
                selectedId: vm.draft.statusId,
                onChanged: vm.setStatusId,
              ),
            ),
          ),
          SizedBox(height: InSpacing.md(context)),
          EntityTagsField(
            entityType: 'task',
            selectedIds: vm.draft.tagIds,
            onChanged: vm.setTagIds,
            enabled: !locked,
          ),
          // What the work bills at, and when it is promised for.
          FormGroupHeading(context.tr('billing_and_schedule')),
          // A blank rate bills at the cascade's answer — the project, the
          // client, its group, then the company (React ui#3427) — so the
          // empty field says what that is and which level sets it, the way a
          // client's blank cascade settings do ("Default (€75.00)", "From
          // project"; docs/form-fields.md).
          TaskRateContextBuilder(
            companyId: vm.companyId,
            clientId: vm.draft.clientId,
            projectId: vm.draft.projectId,
            builder: (context, rates) {
              final inherited = resolveTaskRateWithSource(
                task: vm.draft.copyWith(rate: Decimal.zero),
                project: rates.project,
                client: rates.client,
                group: rates.group,
                company: rates.company,
              );
              final showInherited =
                  vm.draft.rate == Decimal.zero &&
                  inherited.source != TaskRateSource.none;
              final currencyId = rates.client?.currencyId;
              final f = formatter;
              final symbol = f?.currencySymbolFor(currencyId: currencyId) ?? '';
              return LabeledField(
                label: context.tr('rate'),
                child: _RateField(
                  value: vm.draft.rate,
                  useCommaAsDecimalPlace: vm.useCommaAsDecimalPlace,
                  enabled: !locked,
                  decoration: InputDecoration(
                    labelText: context.tr('rate'),
                    // The client's currency, from the Formatter — never a
                    // hard-coded `$`. Only once the task has a rate of its
                    // own: a blank field's hint already names the currency
                    // ("Default ($75.00)"), and the prefix would say it twice.
                    prefixText: symbol.isEmpty || vm.draft.rate == Decimal.zero
                        ? null
                        : '$symbol ',
                    suffixText: context.tr('rate_per_hour_suffix'),
                    hintText: showInherited
                        ? context.tr('default_with_value', {
                            'value':
                                f?.money(
                                  inherited.rate,
                                  clientCurrencyId: currencyId,
                                ) ??
                                '${inherited.rate}',
                          })
                        : null,
                    helperText: showInherited
                        ? _rateSourceText(context, inherited.source, rates)
                        : null,
                  ),
                  onChanged: vm.setRate,
                  onSubmitted: submit,
                ),
              );
            },
          ),
          SizedBox(height: InSpacing.md(context)),
          // The plan, beside the rate that prices it. `due_date` is the day
          // the work is promised for and `estimated_duration` the time
          // allocated to it (both 2026-08-31 server fields); together they are
          // what survives a booking being claimed, since claiming rewrites the
          // booked block's start to now. See `task_schedule.dart`.
          Row(
            children: [
              Expanded(
                child: InDateField(
                  value: vm.draft.dueDate?.toDateTime(),
                  onChanged: vm.setDueDate,
                  formatter: formatter,
                  enabled: !locked,
                  // Clearable, like every other optional date in the app — and
                  // more than usually load-bearing here: this field is the only
                  // input to the booking anchor, so a date set by accident must
                  // be removable from the form that set it.
                  clearable: true,
                  labelText: context.tr('due_date'),
                ),
              ),
              const SizedBox(width: InSpacing.sm),
              Expanded(
                child: LabeledField(
                  label: context.tr('estimated_duration'),
                  child: TextFormField(
                    initialValue: vm.draft.estimatedSeconds <= 0
                        ? ''
                        : formatDuration(
                            Duration(seconds: vm.draft.estimatedSeconds),
                            compactDays: true,
                            showSeconds: false,
                          ),
                    enabled: !locked,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: context.tr('estimated_duration'),
                      hintText: exampleHint(context, kDurationExample),
                    ),
                    onChanged: vm.setEstimatedDuration,
                    onFieldSubmitted: submit,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Number and Status: one row where the card has room for both, as
/// [FormFieldPair] decides it, and stacked with the form's usual gap where it
/// does not — [FormFieldPair]'s own stack puts its two fields closer together
/// than every other pair of fields on this card.
class _NumberAndStatus extends StatelessWidget {
  const _NumberAndStatus({required this.number, required this.status});

  final Widget number;
  final Widget status;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= Breakpoints.wide) {
          return FormFieldPair(left: number, right: status);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            number,
            SizedBox(height: InSpacing.md(context)),
            status,
          ],
        );
      },
    );
  }
}

/// Which level of the task-rate cascade a blank Rate field inherits from.
String? _rateSourceText(
  BuildContext context,
  TaskRateSource source,
  TaskRateContext rates,
) => switch (source) {
  TaskRateSource.project => context.tr('inherited_from_project'),
  TaskRateSource.client => context.tr('inherited_from_client'),
  TaskRateSource.group => context.tr('inherited_from_group', {
    'name': (rates.group?.name.isNotEmpty ?? false)
        ? rates.group!.name
        : (rates.group?.id ?? ''),
  }),
  TaskRateSource.company => context.tr('inherited_from_company'),
  TaskRateSource.task || TaskRateSource.none => null,
};

/// Searchable client picker. Pulls the first 5000 active clients from
/// Drift; type to filter. Mirrors the React app's "Client" combobox on
/// Task edit.
///
/// Two locked-out states:
///   * [locked] true (a locked task, or an invoiced one, whose client is the
///     invoice's) — keep the dropdown but disable it via IgnorePointer +
///     Opacity.
///   * Project selected (`vm.draft.projectId.isNotEmpty`) — picking a
///     project derives the client; render a clearly-locked read-only
///     row with a lock icon + helper text instead of a dropdown so the
///     user understands WHY they can't edit the client.
class _ClientPicker extends StatelessWidget {
  const _ClientPicker({
    required this.vm,
    required this.locked,
    this.autofocus = false,
  });

  final TaskEditViewModel vm;
  final bool locked;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    // The view model's company, not the session's: it is the company this form
    // is bound to, and all four pickers here read the same field. Locality
    // rather than a bug fix — no divergence between the two has been observed.
    final companyId = vm.companyId;
    final lockedByProject = vm.draft.projectId.isNotEmpty;

    if (lockedByProject) {
      // `tappable: false` — unlike the billing-doc and project locks, this one
      // is not a server freeze and the client is not a destination the user
      // should be sent to. They unlock it by clearing the Project, which is
      // what the helper text says. (The branch also sits deliberately OUTSIDE
      // `_Lockable`, so making it navigable would hand an invoiced task a live
      // tap target it does not have today.)
      return LockedClientFieldRow(
        clientId: vm.draft.clientId,
        helperText: context.tr('project_drives_client'),
        tappable: false,
      );
    }

    return _Lockable(
      locked: locked,
      // `ClientPickerField`: it searches the server before offering
      // "Create «x»", so a client outside this device's cache is found rather
      // than duplicated.
      child: ClientPickerFieldWithCreate(
        companyId: companyId,
        selectedClientId: vm.draft.clientId,
        label: context.tr('client'),
        enabled: !locked,
        autofocus: autofocus,
        onSelected: (c) => vm.setClientId(c?.id ?? ''),
      ),
    );
  }
}

/// Searchable project picker. Offers every active project until a client is
/// picked, then only that client's; picking a project sets the client (which
/// then locks — `project_drives_client`) and auto-fills the rate when it is
/// zero, via [TaskEditViewModel.selectProject].
///
/// Usable without a client, the way the old app's was (beta feedback): this
/// used to stay disabled behind "Select a client first", and
/// a client with no projects said "Loading" forever, because the empty list
/// fell through to [SearchableDropdownField]'s default hint. The shared
/// [ProjectPickerField], so "Create «x»" opens the quick New Project dialog
/// (the old app's "+"); a new project goes through `selectProject` too, so it
/// sets the client and fills a zero rate like a picked one. Inside
/// [_Lockable], so a locked task offers no create either.
class _ProjectPicker extends StatelessWidget {
  const _ProjectPicker({required this.vm, required this.locked});

  final TaskEditViewModel vm;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    return _Lockable(
      locked: locked,
      child: ProjectPickerField(
        companyId: vm.companyId,
        clientId: vm.draft.clientId,
        selectedId: vm.draft.projectId,
        onChanged: vm.selectProject,
      ),
    );
  }
}

/// Greys out and disables a field on a locked (or not-yet-applicable) task.
///
/// `IgnorePointer` alone isn't enough: it only overrides hit testing, so Tab
/// still reaches the widget, and a picker that has focus can be driven entirely
/// from the keyboard — arrow to another option, Enter, and the draft is edited
/// on a record the server will reject.
class _Lockable extends StatelessWidget {
  const _Lockable({required this.locked, required this.child});

  final bool locked;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!locked) return child;
    return ExcludeFocus(
      child: IgnorePointer(child: Opacity(opacity: 0.5, child: child)),
    );
  }
}
