import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/entry_edits.dart';
import 'package:admin/domain/tasks/task_rounding.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/in_date_field.dart';
import 'package:admin/ui/core/widgets/in_time_field.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/tasks/widgets/time_log_problem_message.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart'
    show laneDurationLabel;
import 'package:admin/utils/formatting.dart';
import 'package:admin/ui/features/help/open_help.dart';
import 'package:admin/domain/help/help_dialogs.dart';

/// The time log selection bar's dialogs (docs/entry-bulk-edit.md): each
/// shows the result before Save and returns the task's new log, or null.

String _clock(DateTime? t, bool military) {
  final l = t?.toLocal();
  return l == null ? '' : formatTimeOfDay(l.hour, l.minute, military: military);
}

String _range(TimeEntry e, bool military) => e.stop == null
    ? '${_clock(e.start, military)} – …'
    : '${_clock(e.start, military)} – ${_clock(e.stop, military)}';

int _minutes(TimeEntry e) =>
    (e.stop ?? DateTime.now()).difference(e.start!).inMinutes;

Future<List<TimeEntry>?> _show(
  BuildContext context,
  Widget Function(BuildContext) builder, {
  HelpDialog? help,
}) => showDialog<List<TimeEntry>>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: help == null ? builder : helpScoped(help, builder),
);

/// The dialog shell every one of them shares: title, body, an error line,
/// Cancel and the primary.
class _EditDialog extends StatelessWidget {
  const _EditDialog({
    required this.title,
    required this.children,
    required this.primary,
    required this.onSave,
    this.error,
    this.enterSaves = false,
  });

  /// A dialog with nothing to type in (Merge): its primary takes focus, so
  /// Enter saves. The others hold a multi-line field, a dropdown or a date or
  /// time field, where Enter does something else, so they show no ↵.
  final bool enterSaves;

  final String title;
  final List<Widget> children;
  final String primary;
  final VoidCallback? onSave;
  final String? error;

  @override
  Widget build(BuildContext context) {
    return FormSaveScope(
      onSubmit: () async => onSave?.call(),
      enabled: onSave != null,
      child: AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...children,
                if (error != null) ...[
                  const SizedBox(height: InSpacing.sm),
                  Text(
                    error!,
                    style: TextStyle(color: context.inTheme.overdue),
                  ),
                ],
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
            label: primary,
            onPressed: onSave,
            autofocus: enterSaves,
            showEnterHint: enterSaves && onSave != null,
          ),
        ],
      ),
    );
  }
}

/// One entry in a preview: its times (and what they become) and its words.
class _PreviewRow extends StatelessWidget {
  const _PreviewRow({required this.text, this.detail, this.strong = false});

  final String text;
  final String? detail;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Times and dates: a value, laid out left to right in every
          // language, its arrow with it.
          LtrText(
            text,
            style: TextStyle(
              fontSize: 13,
              fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
              color: tokens.ink,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (detail != null && detail!.trim().isNotEmpty)
            Text(
              detail!.replaceAll('\n', '; '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: tokens.ink3),
            ),
        ],
      ),
    );
  }
}

/// One task's chosen entries: its log and the indices into it.
typedef EntryGroup = ({List<TimeEntry> log, Set<int> chosen});

/// What a dialog decided, to run on each task's chosen entries.
typedef EntryOp = EntryEdit Function(List<TimeEntry> log, Set<int> chosen);

// ---- Description -----------------------------------------------------------

/// The new description for every chosen entry of every group.
Future<EntryOp?> showEntryDescriptionDialog(
  BuildContext context, {
  required List<EntryGroup> groups,
}) => showDialog<EntryOp>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: (_) => _DescriptionDialog(groups: groups),
);

class _DescriptionDialog extends StatefulWidget {
  const _DescriptionDialog({required this.groups});

  final List<EntryGroup> groups;

  @override
  State<_DescriptionDialog> createState() => _DescriptionDialogState();
}

class _DescriptionDialogState extends State<_DescriptionDialog> {
  final _text = TextEditingController();
  DescriptionEdit _mode = DescriptionEdit.replace;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  List<TimeEntry> get _result => [
    for (final g in widget.groups)
      for (final i in g.chosen.toList()..sort())
        setEntriesDescription(
          [g.log[i]],
          {0},
          text: _text.text.trim(),
          mode: _mode,
        ).log.single,
  ];

  @override
  Widget build(BuildContext context) {
    final text = _text.text.trim();
    final mode = _mode;
    EntryEdit op(List<TimeEntry> log, Set<int> chosen) =>
        setEntriesDescription(log, chosen, text: text, mode: mode);
    return _EditDialog(
      title: context.tr('description'),
      primary: context.tr('save'),
      onSave: () => Navigator.of(context).pop<EntryOp>(op),
      children: [
        RadioGroup<DescriptionEdit>(
          groupValue: _mode,
          onChanged: (m) => setState(() => _mode = m ?? _mode),
          child: Column(
            children: [
              RadioListTile<DescriptionEdit>(
                value: DescriptionEdit.replace,
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr('entries_description_replace')),
              ),
              RadioListTile<DescriptionEdit>(
                value: DescriptionEdit.append,
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr('entries_description_append')),
              ),
            ],
          ),
        ),
        LabeledField(
          label: context.tr('description'),
          child: TextField(
            controller: _text,
            autofocus: true,
            minLines: 1,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: context.tr('description')),
          ),
        ),
        const SizedBox(height: InSpacing.sm),
        for (final e in _result)
          _PreviewRow(
            text: e.description.isEmpty
                ? '—'
                : e.description.replaceAll('\n', '; '),
          ),
      ],
    );
  }
}

// ---- Shift times ------------------------------------------------------------

enum _ShiftMode { earlier, later, toDay }

/// Earlier, later, or to another day, for every chosen entry of every group;
/// Save waits until no group's result would be refused.
Future<EntryOp?> showShiftTimesDialog(
  BuildContext context, {
  required List<EntryGroup> groups,
  required Formatter? formatter,
}) => showDialog<EntryOp>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: helpScoped(
    HelpDialogs.shiftTimes,
    (_) => _ShiftDialog(groups: groups, formatter: formatter),
  ),
);

class _ShiftDialog extends StatefulWidget {
  const _ShiftDialog({required this.groups, required this.formatter});

  final List<EntryGroup> groups;
  final Formatter? formatter;

  @override
  State<_ShiftDialog> createState() => _ShiftDialogState();
}

class _ShiftDialogState extends State<_ShiftDialog> {
  _ShiftMode _mode = _ShiftMode.later;
  int _minutesBy = 15;
  Date? _day;

  bool get _military => widget.formatter?.settings.enableMilitaryTime ?? false;

  /// The shift as an operation, or null while it has no day yet.
  EntryOp? get _op {
    final mode = _mode, by = _minutesBy, day = _day;
    return switch (mode) {
      _ShiftMode.earlier => (log, chosen) => shiftEntries(
        log,
        chosen,
        Duration(minutes: -by),
      ),
      _ShiftMode.later => (log, chosen) => shiftEntries(
        log,
        chosen,
        Duration(minutes: by),
      ),
      _ShiftMode.toDay =>
        day == null
            ? null
            : (log, chosen) => moveEntriesToDay(log, chosen, day),
    };
  }

  /// Why a running entry among the chosen can't go where this shift puts
  /// it: only its start moves, so to another day it would run for days, and
  /// later it could start after now.
  String? _runningRefusal() {
    final now = DateTime.now();
    for (final (before, after) in _pairs()) {
      if (!before.isRunning) continue;
      if (_mode == _ShiftMode.toDay && _day != null) {
        return 'entries_shift_running_day';
      }
      if (after.start!.isAfter(now)) return 'entries_shift_running_future';
    }
    return null;
  }

  /// Each chosen entry as it becomes, in order.
  List<(TimeEntry, TimeEntry)> _pairs() {
    final out = <(TimeEntry, TimeEntry)>[];
    for (final (i, log) in [
      for (final g in widget.groups)
        for (final i in g.chosen.toList()..sort()) (i, g.log),
    ]) {
      final before = log[i];
      final after = switch (_mode) {
        _ShiftMode.earlier => shiftEntries(
          [before],
          {0},
          Duration(minutes: -_minutesBy),
        ).log.single,
        _ShiftMode.later => shiftEntries(
          [before],
          {0},
          Duration(minutes: _minutesBy),
        ).log.single,
        _ShiftMode.toDay =>
          _day == null
              ? before
              : moveEntriesToDay([before], {0}, _day!).log.single,
      };
      out.add((before, after));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final op = _op;
    // The first refusal any group's result would get.
    final problem = op == null
        ? null
        : widget.groups
              .map((g) => op(g.log, g.chosen).problem)
              .firstWhere((p) => p != null, orElse: () => null);
    final runningRefusal = _runningRefusal();
    String day(TimeEntry e) {
      final l = e.start!.toLocal();
      return widget.formatter?.date(Date(l.year, l.month, l.day).toIso()) ??
          Date(l.year, l.month, l.day).toIso();
    }

    return _EditDialog(
      title: context.tr('entries_shift_times'),
      primary: context.tr('save'),
      error: runningRefusal != null
          ? context.tr(runningRefusal)
          : problem == null
          ? null
          : timeLogProblemMessage(
              context,
              problem,
              formatter: widget.formatter,
            ),
      onSave: op == null || problem != null || runningRefusal != null
          ? null
          : () => Navigator.of(context).pop<EntryOp>(op),
      children: [
        RadioGroup<_ShiftMode>(
          groupValue: _mode,
          onChanged: (m) => setState(() => _mode = m ?? _mode),
          child: Column(
            children: [
              for (final (mode, key) in const [
                (_ShiftMode.earlier, 'entries_shift_earlier'),
                (_ShiftMode.later, 'entries_shift_later'),
                (_ShiftMode.toDay, 'entries_shift_to_day'),
              ])
                RadioListTile<_ShiftMode>(
                  value: mode,
                  contentPadding: EdgeInsets.zero,
                  title: Text(context.tr(key)),
                ),
            ],
          ),
        ),
        if (_mode == _ShiftMode.toDay)
          InDateField(
            value: _day?.toDateTime(),
            formatter: widget.formatter,
            labelText: context.tr('date'),
            onChanged: (picked) => setState(
              () => _day = picked == null
                  ? null
                  : Date(picked.year, picked.month, picked.day),
            ),
          )
        else
          DropdownButtonFormField<int>(
            initialValue: _minutesBy,
            decoration: InputDecoration(labelText: context.tr('duration')),
            items: [
              for (final m in const [5, 15, 30, 45, 60, 90, 120, 240])
                DropdownMenuItem(value: m, child: Text(laneDurationLabel(m))),
            ],
            onChanged: (m) => setState(() => _minutesBy = m ?? _minutesBy),
          ),
        const SizedBox(height: InSpacing.sm),
        for (final (before, after) in _pairs())
          _PreviewRow(
            text:
                '${day(before)} ${_range(before, _military)}  →  '
                '${day(after)} ${_range(after, _military)}',
            detail: before.description,
          ),
      ],
    );
  }
}

// ---- Merge ------------------------------------------------------------------

/// Whether the chosen entries can be merged: two or more, none running, all
/// starting on one day (docs/entry-bulk-edit.md, Merge). Null when they
/// can; else the key of why not.
String? mergeEntriesRefusal(List<TimeEntry> log, Set<int> chosen) {
  if (chosen.length < 2) return 'entries_merge_two';
  final days = <Date>{};
  for (final i in chosen) {
    final e = log[i];
    if (e.start == null || e.isRunning) return 'entries_merge_running';
    final l = e.start!.toLocal();
    days.add(Date(l.year, l.month, l.day));
  }
  if (days.length > 1) return 'entries_merge_one_day';
  return null;
}

Future<List<TimeEntry>?> showMergeEntriesDialog(
  BuildContext context, {
  required List<TimeEntry> log,
  required Set<int> chosen,
  required Formatter? formatter,
}) {
  final military = formatter?.settings.enableMilitaryTime ?? false;
  final merged = mergedEntry(log, chosen);
  final edit = mergeEntries(log, chosen);
  return _show(context, (ctx) {
    final problem = edit?.problem;
    return _EditDialog(
      enterSaves: true,
      title: ctx.tr('entries_merge'),
      primary: ctx.tr('entries_merge'),
      error: problem == null
          ? null
          : timeLogProblemMessage(ctx, problem, formatter: formatter),
      onSave: edit == null || problem != null
          ? null
          : () => Navigator.of(ctx).pop(edit.log),
      children: [
        Text(ctx.tr('entries_merge_help')),
        const SizedBox(height: InSpacing.sm),
        for (final i in chosen.toList()..sort())
          _PreviewRow(
            text:
                '${_range(log[i], military)} · '
                '${laneDurationLabel(_minutes(log[i]))}',
            detail: log[i].description,
          ),
        const Divider(),
        if (merged != null)
          _PreviewRow(
            strong: true,
            text:
                '${_range(merged, military)} · '
                '${laneDurationLabel(_minutes(merged))}',
            detail: merged.description,
          ),
        if (mergeChangesBillable(log, chosen))
          Padding(
            padding: const EdgeInsets.only(top: InSpacing.sm),
            child: Text(
              ctx.tr('entries_merge_billable'),
              style: TextStyle(fontSize: 13, color: ctx.inTheme.warning),
            ),
          ),
      ],
    );
  }, help: HelpDialogs.mergeEntries);
}

// ---- Split ------------------------------------------------------------------

Future<List<TimeEntry>?> showSplitEntryDialog(
  BuildContext context, {
  required List<TimeEntry> log,
  required int index,
  required Formatter? formatter,
  TaskRounding rounding = TaskRounding.none,
  // The minutes worked between two times, where [log] stands for time with
  // breaks in it.
  int Function(DateTime from, DateTime to)? worked,
}) => _show(
  context,
  (_) => _SplitDialog(
    log: log,
    index: index,
    formatter: formatter,
    rounding: rounding,
    worked: worked,
  ),
  help: HelpDialogs.splitEntry,
);

class _SplitDialog extends StatefulWidget {
  const _SplitDialog({
    required this.log,
    required this.index,
    required this.formatter,
    required this.rounding,
    this.worked,
  });

  final List<TimeEntry> log;
  final int index;
  final Formatter? formatter;
  final int Function(DateTime from, DateTime to)? worked;

  /// How the server rounds the task's time: the split shown is one it leaves
  /// where it is ([roundedSplitAt]).
  final TaskRounding rounding;

  @override
  State<_SplitDialog> createState() => _SplitDialogState();
}

class _SplitDialogState extends State<_SplitDialog> {
  late DateTime _at = _middle();

  TimeEntry get _entry => widget.log[widget.index];

  /// The middle of the entry, to the quarter hour where that stays inside.
  DateTime _middle() {
    final e = _entry;
    final mid = e.start!.add(e.stop!.difference(e.start!) ~/ 2).toLocal();
    final snapped = DateTime(
      mid.year,
      mid.month,
      mid.day,
      mid.hour,
      (mid.minute / 15).round() * 15,
    ).toUtc();
    return snapped.isAfter(e.start!) && snapped.isBefore(e.stop!)
        ? snapped
        : mid.toUtc();
  }

  @override
  Widget build(BuildContext context) {
    final military = widget.formatter?.settings.enableMilitaryTime ?? false;
    final edit = splitEntry(
      widget.log,
      widget.index,
      _at,
      rounding: widget.rounding,
    );
    final rounded = roundedSplitAt(_entry, _at, widget.rounding);
    final at = edit == null ? _at : rounded!;
    final local = at.toLocal();
    final halves = [_entry.copyWith(stop: at), _entry.copyWith(start: at)];
    return _EditDialog(
      title: context.tr('entries_split'),
      primary: context.tr('entries_split'),
      error: edit != null
          ? null
          : context.tr(
              rounded == null
                  ? 'entries_split_too_short'
                  : 'entries_split_inside',
            ),
      onSave: edit == null || edit.problem != null
          ? null
          : () => Navigator.of(context).pop(edit.log),
      children: [
        InTimeField(
          value: TimeOfDay(hour: local.hour, minute: local.minute),
          formatter: widget.formatter,
          labelText: context.tr('entries_split_at'),
          onChanged: (t) {
            if (t == null) return;
            final start = _entry.start!.toLocal();
            var at = DateTime(
              start.year,
              start.month,
              start.day,
              t.hour,
              t.minute,
            ).toUtc();
            // An entry across midnight: a time before its start is on the
            // next day.
            if (at.isBefore(_entry.start!)) {
              at = DateTime(
                start.year,
                start.month,
                start.day + 1,
                t.hour,
                t.minute,
              ).toUtc();
            }
            setState(() => _at = at);
          },
        ),
        const SizedBox(height: InSpacing.sm),
        if (edit != null)
          for (final h in halves)
            _PreviewRow(
              text:
                  '${_range(h, military)} · '
                  '${laneDurationLabel(widget.worked?.call(h.start!, h.stop!) ?? _minutes(h))}',
              detail: h.description,
            ),
      ],
    );
  }
}
