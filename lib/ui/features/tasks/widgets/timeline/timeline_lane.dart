import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/entry_edits.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/client_name_label.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/projects/widgets/project_name_label.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/dashed_outline.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/lane_draft.dart';
import 'package:admin/ui/features/tasks/widgets/running_duration_label.dart';
import 'package:admin/ui/features/tasks/widgets/time_log_problem_message.dart';
import 'package:admin/utils/bidi.dart';
import 'package:admin/utils/formatting.dart';

/// What a lane change was, for its toast.
enum LaneChange { move, resize, remove, split }

/// Saves a lane change. The lane has already checked it ([LaneEdit.problem]
/// is null) and that it changes something.
typedef LaneCommit =
    Future<void> Function(LaneBlock block, LaneEdit edit, LaneChange change);

/// Opens the New entry form for a range the user drew; the lane keeps the
/// ghost up until it completes. [anchor] is the ghost in global coordinates.
typedef LaneCreate =
    Future<void> Function(
      Date day,
      int startMinute,
      int stopMinute,
      Rect anchor,
    );

/// The lane's minutes as text: "1h 30m", "45m", "2h".
String laneDurationLabel(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  if (h == 0) return '${m}m';
  if (m == 0) return '${h}h';
  return '${h}h ${m}m';
}

/// A window of one entry that Time check marks on the lane
/// (docs/time-audit.md § Where Time check shows).
class LaneMark {
  const LaneMark({
    required this.taskId,
    required this.entry,
    required this.from,
    required this.to,
    required this.semantics,
    this.label,
  });

  final String taskId;
  final TimeEntry entry;
  final DateTime from;
  final DateTime to;

  /// Drawn in a preview's dashed outline: "Takes off 12:30 – 1:30 PM".
  final String? label;

  /// Read after the block's own label: "Overlap, 12:30 to 1:30 PM".
  final String semantics;
}

/// What Time check draws over the lane.
class LaneMarks {
  const LaneMarks({this.overlaps = const [], this.focus, this.preview});

  static const none = LaneMarks();

  /// Windows two tasks' entries share: striped amber inside each block.
  final List<LaneMark> overlaps;

  /// The entries of the issue picked in the panel: outlined amber while the
  /// rest dim. Null when none is picked.
  final Set<(String, TimeEntry)>? focus;

  /// The part a fix under the pointer takes off: a dashed outline with its
  /// [LaneMark.label].
  final LaneMark? preview;

  bool get isEmpty => overlaps.isEmpty && focus == null && preview == null;
}

/// A meeting from the device's calendar on the lane: a dashed accent
/// outline (dotted ink3 and MAYBE for a tentative one), with Log and Hide on
/// hover; one screen-reader button with Log and Hide as actions.
class LaneSuggestion {
  const LaneSuggestion({
    required this.key,
    required this.day,
    required this.startMinute,
    required this.endMinute,
    required this.title,
    required this.range,
    required this.who,
    required this.semantics,
    required this.logLabel,
    required this.onLog,
    required this.onHide,
    this.maybe = false,
  });

  final String key;

  /// The day it is drawn on, from [startMinute] to [endMinute] wall-clock.
  final Date day;
  final int startMinute;
  final int endMinute;
  final String title;

  /// "10:00 – 11:00 AM · 1h".
  final String range;

  /// "3 people from acme.com", or empty.
  final String who;
  final String semantics;

  /// "Log 1h".
  final String logLabel;

  /// Opens the Log meeting popover beside [anchor] (global).
  final void Function(Rect anchor) onLog;
  final VoidCallback onHide;
  final bool maybe;
}

/// A day, or a week of days, on a 24-hour axis: the logged time as blocks to
/// drag, resize and draw new ones on (docs/timeline-lane.md). The rules are
/// `timeline_lane.dart` in `lib/domain`; this draws them and turns pointers,
/// keys and screen-reader actions into [LaneEdit]s for [onCommit].
class TimelineLane extends StatefulWidget {
  const TimelineLane({
    super.key,
    required this.days,
    required this.tasks,
    required this.canEdit,
    required this.onCommit,
    required this.onOpen,
    this.onCreate,
    this.onUndo,
    this.isChosen,
    this.onChoose,
    this.splitRequest,
    this.military = false,
    this.maxColumns = 3,
    this.hourHeight = 48,
    this.dayHeader,
    this.now = DateTime.now,
    this.bottomClearance = 0,
    this.marks = LaneMarks.none,
    this.suggestions = const [],
    this.drafts = const [],
    this.meetingMatch,
  });

  /// Time check's overlaps, picked issue and fix preview.
  final LaneMarks marks;

  /// Meetings from the device's calendar to log, drawn as dashed outlines
  /// under the worked blocks.
  /// docs/device-meetings.md § On the lane a meeting to log is a dashed outline
  final List<LaneSuggestion> suggestions;

  /// Automatic timesheets' drafts, faint in their gaps under the worked
  /// blocks (docs/automatic-timesheets.md § Drafts show in their gaps on the
  /// timeline).
  final List<LaneDraft> drafts;

  /// The logged meeting a block's entry matches, if any: the block carries
  /// "Meeting logged" with the meeting's title in its tooltip.
  final String? Function(LaneBlock block)? meetingMatch;

  /// Room kept below the last hour, and under the touch bar, for a
  /// floating button over the lane (`fabScrollClearance`).
  final double bottomClearance;

  /// One day (the Day view) or seven (the Calendar's Week).
  final List<Date> days;
  final List<Task> tasks;

  /// Whether the user may change this task's time; a block they may not is
  /// drawn but never dragged.
  final bool Function(Task task) canEdit;
  final LaneCommit onCommit;

  /// Opens the task's editor (a click, Enter, Edit).
  final void Function(Task task) onOpen;

  /// Null where the user may not log time: no drawing new blocks.
  final LaneCreate? onCreate;

  /// ⌘Z / Ctrl+Z inside the lane.
  final VoidCallback? onUndo;

  /// Whether a block's entry is chosen on the Day view's selection bar, and
  /// how a Shift / ⌘ / Ctrl click chooses one (docs/entry-bulk-edit.md).
  final bool Function(LaneBlock block)? isChosen;
  final void Function(LaneBlock block)? onChoose;

  /// Set by the selection bar's Split: the entry to show the split line on.
  /// The lane takes it, and clears it.
  final ValueNotifier<({String taskId, TimeEntry entry})?>? splitRequest;

  final bool military;

  /// Side by side before "+N": 3 on a day, 2 in a week.
  final int maxColumns;
  final double hourHeight;

  /// The column heading above each day, when there are several.
  final Widget Function(Date day)? dayHeader;

  final DateTime Function() now;

  @override
  State<TimelineLane> createState() => TimelineLaneState();
}

enum _Mode { move, resizeStart, resizeEnd, create }

class _Drag {
  _Drag({
    required this.mode,
    required this.day,
    required this.start,
    required this.end,
    this.block,
    this.grab = 0,
    this.anchor = 0,
  }) : origin = day;

  final _Mode mode;
  final LaneBlock? block;

  /// The day the drag began on.
  final Date origin;

  /// Minutes from the block's start to the pointer, for a move.
  final int grab;

  /// Where a create began.
  final int anchor;
  Date day;
  int start;
  int end;
  LaneEdit? edit;

  TimeLogProblem? get problem => edit?.problem;
}

/// A range drawn on touch, waiting for its handles and Next.
class _Pending {
  _Pending(this.day, this.start, this.end);
  Date day;
  int start;
  int end;
}

class TimelineLaneState extends State<TimelineLane> {
  static const double _gutter = 56;

  /// The shortest a block is drawn, in minutes, so a short one stays a target.
  static const int _minDrawn = 30;

  final ScrollController _scroll = ScrollController();
  final GlobalKey _laneKey = GlobalKey();
  final FocusNode _laneFocus = FocusNode(debugLabel: 'timeline lane');

  /// [laneBlocks] per day, worked out once per task list and minute: a drag
  /// redraws every frame, and the Week's list is every active task of the
  /// company. Only the tasks with time near the days shown are looked at.
  List<Task>? _memoFor;
  List<Task> _nearTasks = const [];
  final Map<Date, (int, List<LaneBlock>)> _memo = {};

  List<LaneBlock> _blocksOf(Date day, DateTime now) {
    if (!identical(_memoFor, widget.tasks)) {
      _memoFor = widget.tasks;
      _memo.clear();
      _nearTasks = tasksNearDays(widget.tasks, widget.days, now: now);
    }
    final minute = now.millisecondsSinceEpoch ~/ 60000;
    final hit = _memo[day];
    if (hit != null && hit.$1 == minute) return hit.$2;
    final blocks = laneBlocks(_nearTasks, day, now: now);
    _memo[day] = (minute, blocks);
    return blocks;
  }

  Timer? _ticker;
  _Drag? _drag;
  _Pending? _pending;

  /// The range whose New entry form is open; drawn as a ghost until it closes.
  _Pending? _creating;

  /// The block a touch selected, by [LaneBlock.key]: its handles and the
  /// action bar show.
  String? _selected;

  /// The split line across a block: its task and entry (by value, so a sync
  /// that moves the log's indices can't move it onto another entry), its day,
  /// and where it is.
  ({String taskId, TimeEntry entry, Date day, int minute})? _split;

  bool get _touch => switch (Theme.of(context).platform) {
    TargetPlatform.iOS || TargetPlatform.android => true,
    _ => false,
  };

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToStart());
    widget.splitRequest?.addListener(_onSplitRequest);
  }

  void _onSplitRequest() {
    final request = widget.splitRequest?.value;
    if (request == null) return;
    widget.splitRequest!.value = null;
    final now = widget.now();
    for (final day in widget.days) {
      for (final b in _blocksOf(day, now)) {
        if (b.task.id == request.taskId && b.entry == request.entry) {
          _startSplit(b, day);
          return;
        }
      }
    }
  }

  /// Shows the split line across [b], at its middle to the quarter hour.
  void _startSplit(LaneBlock b, Date day) {
    if (!_editable(b) ||
        b.isRunning ||
        b.continuesBefore ||
        b.continuesAfter ||
        b.endMinute - b.startMinute < 2) {
      return;
    }
    final mid = snapMinute((b.startMinute + b.endMinute) ~/ 2);
    setState(() {
      _selected = null;
      _split = (
        taskId: b.task.id,
        entry: b.entry,
        day: day,
        minute: mid.clamp(b.startMinute + 1, b.endMinute - 1),
      );
    });
    // Esc cancels it.
    _laneFocus.requestFocus();
  }

  LaneBlock? _splitBlock(DateTime now) {
    final split = _split;
    if (split == null) return null;
    for (final b in _blocksOf(split.day, now)) {
      if (b.task.id == split.taskId && b.entry == split.entry) return b;
    }
    return null;
  }

  Future<void> _commitSplit(LaneBlock b) async {
    final split = _split;
    if (split == null) return;
    setState(() => _split = null);
    final edit = splitEntry(
      laneLog(b.task),
      b.index,
      laneInstant(split.day, split.minute),
    );
    if (edit == null || edit.problem != null) return;
    await widget.onCommit(b, (
      log: edit.log,
      problem: null,
      dueDate: b.task.dueDate,
    ), LaneChange.split);
  }

  @override
  void didUpdateWidget(TimelineLane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.splitRequest != widget.splitRequest) {
      oldWidget.splitRequest?.removeListener(_onSplitRequest);
      widget.splitRequest?.addListener(_onSplitRequest);
    }
    final opened = _openOf(widget.drafts);
    if (_draftDrag != null && opened?.key != _draftDrag?.key) {
      _draftDrag = null;
      final gone = _openOf(oldWidget.drafts)?.onGone;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _giveFocusBack(orElse: gone),
      );
    }
    if (opened != null && opened.key != _openOf(oldWidget.drafts)?.key) {
      if (opened.key != _openedHere) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _revealDraft(opened),
        );
      }
      _openedHere = null;
    }
    if (oldWidget.days.first != widget.days.first ||
        oldWidget.days.length != widget.days.length) {
      _memoFor = null;
    }
    if (oldWidget.days.first != widget.days.first) {
      _selected = null;
      _pending = null;
      _split = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToStart());
    }
  }

  /// Scrolls to a draft opened in the column where it is out of sight.
  void _revealDraft(LaneDraft d) {
    if (!mounted || !_scroll.hasClients) return;
    final p = _scroll.position;
    final top = _y(d.startMinute) - 24;
    final bottom = _y(d.endMinute) + 24;
    if (top >= p.pixels && bottom <= p.pixels + p.viewportDimension) return;
    final to = top.clamp(0.0, p.maxScrollExtent);
    final time = InMotion.of(context)(InMotion.base);
    if (time == Duration.zero) {
      _scroll.jumpTo(to);
    } else {
      unawaited(_scroll.animateTo(to, duration: time, curve: InMotion.move));
    }
  }

  /// The draft just opened by a click here: it is in sight, and scrolling
  /// would move the lane from under a second click.
  int? _openedHere;

  /// The open draft's end being dragged: to [at], held [grab] from its edge.
  ({int key, bool top, int at, int grab})? _draftDrag;
  FocusNode? _focusBefore;

  static LaneDraft? _openOf(List<LaneDraft> drafts) =>
      drafts.where((d) => d.open).firstOrNull;

  @override
  void dispose() {
    widget.splitRequest?.removeListener(_onSplitRequest);
    _ticker?.cancel();
    _scroll.dispose();
    _laneFocus.dispose();
    super.dispose();
  }

  /// Opens on the first entry, or on 8:00, half an hour above it.
  void _scrollToStart() {
    if (!mounted || !_scroll.hasClients) return;
    var first = 8 * 60;
    for (final day in widget.days) {
      for (final b in _blocksOf(day, widget.now())) {
        if (b.startMinute < first) first = b.startMinute;
      }
    }
    final y = (first - 30).clamp(0, kLaneMinutes) / 60 * widget.hourHeight;
    _scroll.jumpTo(y.clamp(0, _scroll.position.maxScrollExtent));
  }

  double _y(int minute) => minute / 60 * widget.hourHeight;
  int _minuteAt(double y) => (y / widget.hourHeight * 60).round();

  int get _step =>
      HardwareKeyboard.instance.isAltPressed ? 1 : kLaneSnapMinutes;

  /// Whether the pointer's [minute] is within half a step of [edge].
  bool _near(int minute, int edge) => (minute - edge).abs() * 2 < _step;

  /// The pointer in the lane's own coordinates (below the gutter's left).
  /// The pointer in the lane's own coordinates, x measured from the start
  /// edge (the hour column's side), so the same day maths serves a
  /// right-to-left layout.
  Offset? _local(Offset global) {
    final box = _laneKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return null;
    final p = box.globalToLocal(global);
    return _rtl ? Offset(box.size.width - p.dx, p.dy) : p;
  }

  bool get _rtl => Directionality.of(context) == TextDirection.rtl;

  double get _laneWidth {
    final box = _laneKey.currentContext?.findRenderObject() as RenderBox?;
    return box?.size.width ?? 0;
  }

  int _dayIndexAt(double x) {
    final w = (_laneWidth - _gutter) / widget.days.length;
    if (w <= 0) return 0;
    return ((x - _gutter) / w).floor().clamp(0, widget.days.length - 1);
  }

  int _entryMinutes(LaneBlock b) {
    final e = b.entry;
    final stop = e.stop ?? widget.now();
    return math.max(0, stop.difference(e.start!).inMinutes);
  }

  bool _editable(LaneBlock b) => !b.locked && widget.canEdit(b.task);

  // ---- drags -------------------------------------------------------------

  void _startBlockDrag(LaneBlock b, _Mode mode, Offset global, Date day) {
    // ⌘Z / Ctrl+Z, the shortcut the hint names, undoes it from here.
    _laneFocus.requestFocus();
    if (!_editable(b)) return;
    if (mode == _Mode.move &&
        (b.isRunning || b.continuesBefore || b.continuesAfter)) {
      return;
    }
    if (mode == _Mode.resizeStart && b.continuesBefore) return;
    if (mode == _Mode.resizeEnd && (b.continuesAfter || b.isRunning)) return;
    final p = _local(global);
    if (p == null) return;
    setState(() {
      _drag = _Drag(
        mode: mode,
        block: b,
        day: day,
        start: b.startMinute,
        end: b.endMinute,
        grab: _minuteAt(p.dy) - b.startMinute,
      );
    });
  }

  void _updateDrag(Offset global) {
    final d = _drag;
    final p = _local(global);
    if (d == null || p == null) return;
    final minute = _minuteAt(p.dy);
    final now = widget.now();
    setState(() {
      switch (d.mode) {
        case _Mode.move:
          final b = d.block!;
          final len = _entryMinutes(b);
          final day = widget.days[_dayIndexAt(p.dx)];
          // Within half a step of where it was, on its own day, it stays put:
          // a timer's 9:07 would otherwise snap to 9:00 on a 2 px wobble.
          if (day == d.origin && _near(minute - d.grab, b.startMinute)) {
            d
              ..day = day
              ..start = b.startMinute
              ..end = b.endMinute
              ..edit = null;
            break;
          }
          final start = snapMinute(
            minute - d.grab,
            step: _step,
          ).clamp(0, math.max(0, kLaneMinutes - len)).toInt();
          d
            ..day = day
            ..start = start
            ..end = start + len
            ..edit = moveLaneEntry(
              b.task,
              b.index,
              day: day,
              startMinute: start,
              now: now,
            );
        case _Mode.resizeStart:
          final b = d.block!;
          if (_near(minute, b.startMinute)) {
            d
              ..start = b.startMinute
              ..edit = null;
            break;
          }
          final start = snapMinute(minute, step: _step).clamp(0, d.end - 1);
          d
            ..start = start
            ..edit = resizeLaneEntry(
              b.task,
              b.index,
              day: d.day,
              startMinute: start,
              now: now,
            );
        case _Mode.resizeEnd:
          final b = d.block!;
          if (_near(minute, b.endMinute)) {
            d
              ..end = b.endMinute
              ..edit = null;
            break;
          }
          final end = snapMinute(
            minute,
            step: _step,
          ).clamp(d.start + 1, kLaneMinutes);
          d
            ..end = end
            ..edit = resizeLaneEntry(
              b.task,
              b.index,
              day: d.day,
              stopMinute: end,
              now: now,
            );
        case _Mode.create:
          final at = snapMinute(minute, step: _step).clamp(0, kLaneMinutes);
          var start = math.min(d.anchor, at), end = math.max(d.anchor, at);
          if (end == start) end = math.min(kLaneMinutes, start + _step);
          d
            ..start = start
            ..end = end;
      }
    });
  }

  Future<void> _endDrag() async {
    final d = _drag;
    if (d == null) return;
    setState(() => _drag = null);
    if (d.mode == _Mode.create) {
      await _create(d.day, d.start, d.end);
      return;
    }
    final edit = d.edit;
    final b = d.block!;
    // A refused drop springs back: the ghost already said why.
    if (edit == null || edit.problem != null) return;
    if (!laneEditChanges(b.task, edit)) return;
    await widget.onCommit(
      b,
      edit,
      d.mode == _Mode.move ? LaneChange.move : LaneChange.resize,
    );
  }

  void _cancelDrag() {
    if (_drag != null) setState(() => _drag = null);
  }

  void _startCreate(Offset global) {
    // ⌘Z / Ctrl+Z, the shortcut the hint names, undoes it from here.
    _laneFocus.requestFocus();
    if (widget.onCreate == null) return;
    final p = _local(global);
    if (p == null) return;
    final at = snapMinute(_minuteAt(p.dy), step: _step).clamp(0, kLaneMinutes);
    setState(() {
      _selected = null;
      _drag = _Drag(
        mode: _Mode.create,
        day: widget.days[_dayIndexAt(p.dx)],
        start: at,
        end: math.min(kLaneMinutes, at + _step),
        anchor: at,
      );
    });
  }

  /// A click (or Next on touch) on empty space: an hour from the quarter
  /// clicked.
  Future<void> _clickCreate(Offset global) async {
    if (widget.onCreate == null) return;
    final p = _local(global);
    if (p == null) return;
    final start = (_minuteAt(p.dy) ~/ kLaneSnapMinutes * kLaneSnapMinutes)
        .clamp(0, kLaneMinutes - kLaneSnapMinutes);
    final day = widget.days[_dayIndexAt(p.dx)];
    if (_touch) {
      setState(() {
        _selected = null;
        _pending = _Pending(day, start, math.min(kLaneMinutes, start + 60));
      });
      return;
    }
    await _create(day, start, math.min(kLaneMinutes, start + 60));
  }

  Future<void> _create(Date day, int start, int end) async {
    final onCreate = widget.onCreate;
    if (onCreate == null || end <= start) return;
    setState(() {
      _pending = null;
      _creating = _Pending(day, start, end);
    });
    final rect = _globalRect(widget.days.indexOf(day), start, end);
    try {
      await onCreate(day, start, end, rect);
    } finally {
      if (mounted) setState(() => _creating = null);
    }
  }

  Rect _globalRect(int dayIndex, int start, int end) {
    final box = _laneKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return Rect.zero;
    final w = (box.size.width - _gutter) / widget.days.length;
    final fromStart = _gutter + dayIndex * w;
    // rtl: physical — a global rectangle, for the form placed beside it.
    final x = _rtl ? box.size.width - fromStart - w : fromStart;
    final topLeft = box.localToGlobal(Offset(x, _y(start)));
    return topLeft & Size(w, _y(end) - _y(start));
  }

  // ---- keyboard and screen readers ---------------------------------------

  /// Moves [b] by [move] minutes, or its end by [resize] (a running block's
  /// start, since its end is now).
  /// [day] is the column the block is drawn in: a block across midnight is
  /// measured on it.
  Future<void> _nudge(
    LaneBlock b,
    Date day, {
    int move = 0,
    int resize = 0,
  }) async {
    if (!_editable(b)) return;
    final now = widget.now();
    LaneEdit? edit;
    LaneChange change;
    if (move != 0) {
      if (b.continuesBefore || b.continuesAfter) return;
      change = LaneChange.move;
      final start = b.startMinute + move;
      if (b.isRunning) {
        if (start < 0) return;
        edit = resizeLaneEntry(
          b.task,
          b.index,
          day: day,
          startMinute: start,
          now: now,
        );
      } else {
        final len = _entryMinutes(b);
        if (start < 0 || start + len > kLaneMinutes) return;
        edit = moveLaneEntry(
          b.task,
          b.index,
          day: day,
          startMinute: start,
          now: now,
        );
      }
    } else {
      if (b.isRunning || b.continuesAfter) return;
      change = LaneChange.resize;
      final end = b.endMinute + resize;
      if (end > kLaneMinutes) return;
      edit = resizeLaneEntry(
        b.task,
        b.index,
        day: day,
        stopMinute: end,
        now: now,
      );
    }
    if (edit == null) return;
    if (edit.problem != null) {
      _announceProblem(edit.problem!);
      return;
    }
    if (!laneEditChanges(b.task, edit)) return;
    await widget.onCommit(b, edit, change);
  }

  void _announceProblem(TimeLogProblem problem) {
    final text = _problemText(context, problem);
    SemanticsService.sendAnnouncement(
      View.of(context),
      stripBidiControls(text),
      Directionality.of(context),
    );
  }

  Future<void> _remove(LaneBlock b) async {
    if (!_editable(b)) return;
    final edit = removeLaneEntry(b.task, b.index);
    if (edit == null) return;
    setState(() => _selected = null);
    await widget.onCommit(b, edit, LaneChange.remove);
  }

  KeyEventResult _onBlockKey(LaneBlock b, Date day, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final key = event.logicalKey;
    final step = HardwareKeyboard.instance.isAltPressed ? 1 : kLaneSnapMinutes;
    if (key == LogicalKeyboardKey.arrowUp) {
      unawaited(
        shift ? _nudge(b, day, resize: -step) : _nudge(b, day, move: -step),
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      unawaited(
        shift ? _nudge(b, day, resize: step) : _nudge(b, day, move: step),
      );
      return KeyEventResult.handled;
    }
    if (event is KeyRepeatEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      widget.onOpen(b.task);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      unawaited(_remove(b));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _onLaneKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final hw = HardwareKeyboard.instance;
    final primary = switch (Theme.of(context).platform) {
      TargetPlatform.macOS || TargetPlatform.iOS => hw.isMetaPressed,
      _ => hw.isControlPressed,
    };
    if (primary &&
        !hw.isShiftPressed &&
        event.logicalKey == LogicalKeyboardKey.keyZ &&
        widget.onUndo != null) {
      widget.onUndo!();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_draftDrag != null) {
        _cancelDraftDrag();
        return KeyEventResult.handled;
      }
      if (_drag != null ||
          _pending != null ||
          _selected != null ||
          _split != null) {
        setState(() {
          _drag = null;
          _pending = null;
          _selected = null;
          _split = null;
        });
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  // ---- build --------------------------------------------------------------

  String _clock(int minute) {
    final m = minute.clamp(0, kLaneMinutes);
    return formatTimeOfDay((m ~/ 60) % 24, m % 60, military: widget.military);
  }

  String _range(int start, int end) => '${_clock(start)} – ${_clock(end)}';

  String _problemText(BuildContext context, TimeLogProblem p) {
    if (p.kind == TimeLogProblemKind.overlap && p.from != null) {
      final from = p.from!.toLocal(), to = p.to?.toLocal();
      final range = to == null
          ? _clock(from.hour * 60 + from.minute)
          : _range(from.hour * 60 + from.minute, to.hour * 60 + to.minute);
      return context.tr('timeline_overlaps', {
        'range': ltrValue(context, range),
      });
    }
    return timeLogProblemMessage(context, p);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final now = widget.now();
    final today = Date.today();
    final height = widget.hourHeight * 24;
    return Focus(
      focusNode: _laneFocus,
      skipTraversal: true,
      onKeyEvent: _onLaneKey,
      child: Column(
        children: [
          if (widget.dayHeader != null)
            // One height for every heading, whatever its all-day strip holds.
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(width: _gutter),
                  for (final d in widget.days)
                    Expanded(child: widget.dayHeader!(d)),
                ],
              ),
            ),
          Expanded(
            child: Stack(
              children: [
                SingleChildScrollView(
                  controller: _scroll,
                  padding: EdgeInsets.only(bottom: widget.bottomClearance),
                  child: SizedBox(
                    key: _laneKey,
                    height: height,
                    child: LayoutBuilder(
                      builder: (context, c) {
                        final dayWidth =
                            (c.maxWidth - _gutter) / widget.days.length;
                        return Stack(
                          clipBehavior: Clip.none,
                          children: [
                            _grid(tokens),
                            _background(),
                            for (final d in widget.drafts) ?_draft(d, dayWidth),
                            for (var i = 0; i < widget.days.length; i++)
                              ..._daySuggestions(i, dayWidth),
                            for (var i = 0; i < widget.days.length; i++)
                              ..._dayBlocks(context, i, dayWidth, now),
                            if (_openOf(widget.drafts) case final d?)
                              ..._draftGrips(d, dayWidth),
                            if (_drag != null) _ghost(context, dayWidth),
                            if (_pending != null)
                              _pendingGhost(context, _pending!, dayWidth),
                            if (_creating != null)
                              _rangeGhost(context, _creating!, dayWidth),
                            for (var i = 0; i < widget.days.length; i++)
                              if (widget.days[i] == today)
                                _nowLine(tokens, i, dayWidth, now),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                if (_pending != null ||
                    _selectedBlock(now) != null ||
                    _splitBlock(now) != null)
                  PositionedDirectional(
                    start: 8,
                    end: 8,
                    bottom: 8 + widget.bottomClearance,
                    child: _touchBar(context, now),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _grid(InTheme tokens) => Positioned.fill(
    child: IgnorePointer(
      child: CustomPaint(
        painter: _GridPainter(
          rtl: _rtl,
          hourHeight: widget.hourHeight,
          gutter: _gutter,
          days: widget.days.length,
          line: tokens.border,
          half: tokens.border.withValues(alpha: 0.45),
        ),
        child: Column(
          children: [
            for (var h = 0; h < 24; h++)
              SizedBox(
                height: widget.hourHeight,
                child: Align(
                  alignment: AlignmentDirectional.topStart,
                  child: SizedBox(
                    width: _gutter - 10,
                    child: h == 0
                        ? null
                        : Transform.translate(
                            offset: const Offset(0, -7),
                            child: LtrText(
                              formatHourLabel(h, military: widget.military),
                              textAlign: TextAlign.end,
                              style: TextStyle(
                                fontSize: 11,
                                color: tokens.ink3,
                              ),
                            ),
                          ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  /// Empty space: drag to draw (mouse), click for an hour, long-press on
  /// touch.
  Widget _background() => PositionedDirectional(
    start: _gutter,
    end: 0,
    top: 0,
    bottom: 0,
    child: GestureDetector(
      dragStartBehavior: DragStartBehavior.down,
      supportedDevices: _dragDevices,
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _laneFocus.requestFocus(),
      onTapUp: (d) {
        if (_selected != null || _pending != null) {
          setState(() {
            _selected = null;
            _pending = null;
          });
          return;
        }
        if (!_touch) unawaited(_clickCreate(d.globalPosition));
      },
      onLongPressStart: (d) {
        if (_touch) _startCreate(d.globalPosition);
      },
      onLongPressMoveUpdate: (d) {
        if (_touch) _updateDrag(d.globalPosition);
      },
      onLongPressEnd: (_) {
        final d = _drag;
        if (!_touch || d == null) return;
        // On touch the drawn range waits for its handles and Next.
        setState(() {
          _drag = null;
          final end = d.end - d.start < 30 ? d.start + 60 : d.end;
          _pending = _Pending(d.day, d.start, math.min(kLaneMinutes, end));
        });
      },
      onVerticalDragStart: _touch
          ? null
          : (d) => _startCreate(d.globalPosition),
      onVerticalDragUpdate: _touch
          ? null
          : (d) => _updateDrag(d.globalPosition),
      onVerticalDragEnd: _touch ? null : (_) => unawaited(_endDrag()),
      onVerticalDragCancel: _touch ? null : _cancelDrag,
    ),
  );

  Widget? _draft(LaneDraft d, double dayWidth) {
    final i = widget.days.indexOf(d.day);
    if (i < 0) return null;
    final (from, to) = _draftEnds(d);
    return LaneDraftView(
      key: ValueKey('draft-${d.key}'),
      draft: d,
      from: from,
      to: to,
      start: _gutter + i * dayWidth + 4,
      width: dayWidth - 12,
      hourHeight: widget.hourHeight,
      times: (from, to, length) =>
          '${_range(from, to)} · ${laneDurationLabel(length)}',
      onOpen: d.onOpen == null
          ? null
          : () {
              if (!d.open) _openedHere = d.key;
              d.onOpen!();
            },
    );
  }

  /// [d]'s ends, one of them where its grip is dragged to.
  (int, int) _draftEnds(LaneDraft d) => switch (_draftDrag) {
    (:final key, top: true, :final at, grab: _) when key == d.key => (
      at,
      d.endMinute,
    ),
    (:final key, top: false, :final at, grab: _) when key == d.key => (
      d.startMinute,
      at,
    ),
    _ => (d.startMinute, d.endMinute),
  };

  List<Widget> _draftGrips(LaneDraft d, double dayWidth) {
    final i = widget.days.indexOf(d.day);
    if (i < 0 || d.onResize == null) return const [];
    final (from, to) = _draftEnds(d);
    final top = _y(from) + 1;
    return [
      for (final isTop in [true, false])
        LaneDraftGrip(
          key: ValueKey(isTop ? 'draft_grip_start' : 'draft_grip_end'),
          start: _gutter + i * dayWidth + 4,
          width: dayWidth - 12,
          isTop: isTop,
          y: isTop ? top : top + laneDraftHeight(from, to, widget.hourHeight),
          onStart: (g) => _startDraftDrag(d, g, top: isTop),
          onUpdate: _updateDraftDrag,
          onEnd: _endDraftDrag,
          onCancel: _cancelDraftDrag,
        ),
    ];
  }

  void _startDraftDrag(LaneDraft d, Offset global, {required bool top}) {
    final p = _local(global);
    if (p == null) return;
    // Esc is heard here; the keys go back to the column afterwards.
    _focusBefore = FocusManager.instance.primaryFocus;
    _laneFocus.requestFocus();
    final edge = top ? d.startMinute : d.endMinute;
    setState(
      () => _draftDrag = (
        key: d.key,
        top: top,
        at: edge,
        grab: _minuteAt(p.dy) - edge,
      ),
    );
  }

  void _updateDraftDrag(Offset global) {
    final drag = _draftDrag;
    final d = _openOf(widget.drafts);
    final p = _local(global);
    if (drag == null || d == null || d.key != drag.key || p == null) return;
    final to = _minuteAt(p.dy) - drag.grab;
    final edge = drag.top ? d.startMinute : d.endMinute;
    final at = _near(to, edge) ? edge : snapMinute(to, step: _step);
    final int low, high;
    if (drag.top) {
      low = math.min(d.earliest, d.startMinute);
      high = math.max(low, d.lastStart);
    } else {
      high = math.max(d.latest, d.endMinute);
      low = math.min(high, d.firstEnd);
    }
    setState(
      () => _draftDrag = (
        key: drag.key,
        top: drag.top,
        at: at.clamp(low, high),
        grab: drag.grab,
      ),
    );
  }

  void _endDraftDrag() {
    final drag = _draftDrag;
    final d = _openOf(widget.drafts);
    _cancelDraftDrag();
    if (drag == null || d == null || d.key != drag.key) return;
    if (drag.at == (drag.top ? d.startMinute : d.endMinute)) return;
    drag.top
        ? d.onResize?.call(start: drag.at)
        : d.onResize?.call(end: drag.at);
  }

  void _cancelDraftDrag() {
    if (_draftDrag == null) return;
    setState(() => _draftDrag = null);
    _giveFocusBack();
  }

  void _giveFocusBack({VoidCallback? orElse}) {
    final before = _focusBefore;
    _focusBefore = null;
    // Not from whatever took it meanwhile.
    if (!mounted || !_laneFocus.hasFocus) return;
    // A node keeps its context after its row has gone.
    if (before?.context?.mounted ?? false) {
      before!.requestFocus();
    } else {
      orElse?.call();
    }
  }

  /// The day's meetings to log, under its worked blocks.
  List<Widget> _daySuggestions(int dayIndex, double dayWidth) {
    final day = widget.days[dayIndex];
    final left = _gutter + dayIndex * dayWidth + 4;
    return [
      for (final s in widget.suggestions)
        if (s.day == day)
          // A meeting across midnight is drawn on its start day, to the
          // day's end.
          if (math.min(s.endMinute, kLaneMinutes) case final end)
            PositionedDirectional(
              key: ValueKey('suggestion-${s.key}'),
              start: left,
              top: _y(s.startMinute) + 1,
              width: dayWidth - 12,
              height:
                  math.max(_y(end) - _y(s.startMinute), _y(_minDrawn) - 2) - 2,
              child: _SuggestionView(
                suggestion: s,
                compact: _y(end) - _y(s.startMinute) < 40,
              ),
            ),
    ];
  }

  /// The day [b] is drawn on, for a block the touch bar acts on.
  Date _selectedDay(LaneBlock b) {
    final now = widget.now();
    for (final day in widget.days) {
      if (_blocksOf(day, now).any((x) => x.key == b.key)) {
        return day;
      }
    }
    return widget.days.first;
  }

  LaneBlock? _selectedBlock(DateTime now) {
    final key = _selected;
    if (key == null) return null;
    for (final day in widget.days) {
      for (final b in _blocksOf(day, now)) {
        if (b.key == key) return b;
      }
    }
    return null;
  }

  List<Widget> _dayBlocks(
    BuildContext context,
    int dayIndex,
    double dayWidth,
    DateTime now,
  ) {
    final day = widget.days[dayIndex];
    final layout = layoutLane(
      _blocksOf(day, now),
      maxColumns: widget.maxColumns,
      minMinutes: _minDrawn,
    );
    const overflowWidth = 34.0;
    final left = _gutter + dayIndex * dayWidth + 4;
    final inner = dayWidth - 8;
    final out = <Widget>[];
    final overflowColumns = <int, bool>{};
    // Each placed block's column width, for the split line over it.
    final widths = <String, double>{};
    for (final o in layout.overflow) {
      overflowColumns[o.startMinute] = true;
    }
    for (final p in layout.placed) {
      final b = p.block;
      final squeezed = layout.overflow.any(
        (o) =>
            o.columns == p.columns &&
            o.startMinute < b.endMinute &&
            o.blocks.any((h) => h.startMinute < b.endMinute),
      );
      final usable = squeezed ? inner - overflowWidth - 4 : inner;
      final w = usable / p.columns;
      widths[b.key] = w;
      final top = _y(b.startMinute);
      final h = math.max(_y(b.endMinute) - top, _y(_minDrawn) - 2);
      final dragging = _drag?.block?.key == b.key;
      out.add(
        PositionedDirectional(
          // One Stack holds every day, and an entry past midnight is a
          // block on each day it touches, under the same key.
          key: ValueKey('lane-${day.toIso()}-${b.key}'),
          start: left + p.column * w,
          top: top + 1,
          width: w - 4,
          height: h - 2,
          child: Opacity(
            opacity: dragging ? 0.35 : 1,
            child: _BlockView(
              block: b,
              lane: this,
              day: day,
              selected:
                  _selected == b.key || (widget.isChosen?.call(b) ?? false),
              editable: _editable(b),
              touch: _touch,
              compact: w < 260,
              width: w - 4,
            ),
          ),
        ),
      );
    }
    final split = _split;
    if (split != null && split.day == day) {
      for (final p in layout.placed) {
        final b = p.block;
        if (b.task.id != split.taskId || b.entry != split.entry) continue;
        final w = widths[b.key] ?? inner / p.columns;
        out.add(
          PositionedDirectional(
            start: left + p.column * w,
            top: _y(b.startMinute),
            width: w - 4,
            height: _y(b.endMinute) - _y(b.startMinute),
            child: _SplitLine(
              offset: _y(split.minute) - _y(b.startMinute),
              label: _clock(split.minute),
              onDrag: (global) {
                final at = _local(global);
                if (at == null) return;
                final m = snapMinute(
                  _minuteAt(at.dy),
                  step: _step,
                ).clamp(b.startMinute + 1, b.endMinute - 1);
                setState(
                  () => _split = (
                    taskId: split.taskId,
                    entry: split.entry,
                    day: split.day,
                    minute: m,
                  ),
                );
              },
            ),
          ),
        );
      }
    }
    for (final o in layout.overflow) {
      out.add(
        PositionedDirectional(
          start: left + inner - overflowWidth,
          top: _y(o.startMinute) + 1,
          width: overflowWidth,
          height: _y(_minDrawn) + 6,
          child: _OverflowChip(lane: this, blocks: o.blocks),
        ),
      );
    }
    return out;
  }

  Widget _ghost(BuildContext context, double dayWidth) {
    final d = _drag!;
    final i = widget.days.indexOf(d.day);
    if (i < 0) return const SizedBox.shrink();
    final problem = d.problem;
    final label = problem != null
        ? _problemText(context, problem)
        : '${_range(d.start, d.end)} · ${laneDurationLabel(d.end - d.start)}';
    return _GhostBox(
      left: _gutter + i * dayWidth + 4,
      top: _y(d.start),
      width: dayWidth - 12,
      height: math.max(_y(d.end) - _y(d.start), 22),
      label: label,
      refused: problem != null,
    );
  }

  Widget _rangeGhost(BuildContext context, _Pending p, double dayWidth) {
    final i = widget.days.indexOf(p.day);
    if (i < 0) return const SizedBox.shrink();
    return _GhostBox(
      left: _gutter + i * dayWidth + 4,
      top: _y(p.start),
      width: dayWidth - 12,
      height: math.max(_y(p.end) - _y(p.start), 22),
      label:
          '${_range(p.start, p.end)} · ${laneDurationLabel(p.end - p.start)}',
      refused: false,
    );
  }

  /// The touch range with two round handles to drag.
  Widget _pendingGhost(BuildContext context, _Pending p, double dayWidth) {
    final i = widget.days.indexOf(p.day);
    if (i < 0) return const SizedBox.shrink();
    final left = _gutter + i * dayWidth + 4;
    final top = _y(p.start), bottom = _y(p.end);
    return PositionedDirectional(
      start: left,
      top: top - 12,
      width: dayWidth - 12,
      height: bottom - top + 24,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            top: 12,
            bottom: 12,
            child: _GhostFill(
              label:
                  '${_range(p.start, p.end)} · '
                  '${laneDurationLabel(p.end - p.start)}',
              refused: false,
            ),
          ),
          PositionedDirectional(
            start: 16,
            top: 0,
            child: _Handle(
              label: context.tr('start'),
              onDrag: (g) => _movePendingEdge(g, start: true),
            ),
          ),
          PositionedDirectional(
            end: 16,
            bottom: 0,
            child: _Handle(
              label: context.tr('end'),
              onDrag: (g) => _movePendingEdge(g, start: false),
            ),
          ),
        ],
      ),
    );
  }

  void _movePendingEdge(Offset global, {required bool start}) {
    final p = _pending;
    final at = _local(global);
    if (p == null || at == null) return;
    final m = snapMinute(_minuteAt(at.dy)).clamp(0, kLaneMinutes);
    setState(() {
      if (start) {
        p.start = math.min(m, p.end - kLaneSnapMinutes);
      } else {
        p.end = math.max(m, p.start + kLaneSnapMinutes);
      }
    });
  }

  Widget _nowLine(InTheme tokens, int dayIndex, double dayWidth, DateTime now) {
    final local = now.toLocal();
    final minute = local.hour * 60 + local.minute;
    final y = _y(minute);
    return PositionedDirectional(
      start: 0,
      top: y - 9,
      width: _gutter + (dayIndex + 1) * dayWidth,
      height: 18,
      child: IgnorePointer(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            PositionedDirectional(
              start: _gutter + dayIndex * dayWidth,
              end: 0,
              top: 8,
              height: 2,
              child: ColoredBox(color: tokens.overdue),
            ),
            PositionedDirectional(
              start: 2,
              width: _gutter - 6,
              top: 0,
              height: 18,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.overdue,
                  borderRadius: BorderRadius.circular(InRadii.r1),
                ),
                child: Center(
                  child: LtrText(
                    _clock(minute),
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: tokens.onOverdue,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _touchBar(BuildContext context, DateTime now) {
    final tokens = context.inTheme;
    final pending = _pending;
    final selected = _selectedBlock(now);
    final splitting = _splitBlock(now);
    final children = <Widget>[];
    if (splitting != null) {
      children.addAll([
        Expanded(
          child: Text(
            context.tr('entries_split_at_time', {
              'time': ltrValue(context, _clock(_split!.minute)),
            }),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: tokens.ink, fontWeight: FontWeight.w600),
          ),
        ),
        TextButton(
          onPressed: () => setState(() => _split = null),
          child: Text(context.tr('cancel')),
        ),
        const SizedBox(width: InSpacing.sm),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
          onPressed: () => unawaited(_commitSplit(splitting)),
          child: Text(context.tr('entries_split')),
        ),
      ]);
    } else if (pending != null) {
      children.addAll([
        Expanded(
          child: LtrText(
            '${_range(pending.start, pending.end)} · '
            '${laneDurationLabel(pending.end - pending.start)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: tokens.ink, fontWeight: FontWeight.w600),
          ),
        ),
        TextButton(
          onPressed: () => setState(() => _pending = null),
          child: Text(context.tr('cancel')),
        ),
        const SizedBox(width: InSpacing.sm),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
          onPressed: () =>
              unawaited(_create(pending.day, pending.start, pending.end)),
          child: Text(context.tr('next')),
        ),
      ]);
    } else if (selected != null) {
      children.addAll([
        IconButton(
          tooltip: context.tr('close'),
          icon: const Icon(Icons.close),
          onPressed: () => setState(() => _selected = null),
        ),
        Expanded(
          child: Text(
            taskPrimaryLabel(selected.task),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: tokens.ink, fontWeight: FontWeight.w600),
          ),
        ),
        TextButton.icon(
          onPressed: () => widget.onOpen(selected.task),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: Text(context.tr('edit')),
        ),
        if (_editable(selected) &&
            !selected.isRunning &&
            !selected.continuesBefore &&
            !selected.continuesAfter)
          TextButton.icon(
            onPressed: () => _startSplit(selected, _selectedDay(selected)),
            icon: const Icon(Icons.content_cut, size: 18),
            label: Text(context.tr('entries_split')),
          ),
        if (_editable(selected))
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: tokens.overdue),
            onPressed: () => unawaited(_remove(selected)),
            icon: const Icon(Icons.delete_outline, size: 18),
            label: Text(context.tr('delete')),
          ),
      ]);
    }
    return Material(
      color: tokens.surface,
      elevation: 3,
      borderRadius: BorderRadius.circular(InRadii.r2),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(children: children),
      ),
    );
  }
}

/// Every pointer the lane takes a drag from. Not the trackpad: a two-finger
/// scroll arrives as a trackpad pan, which a drag recognizer here would win
/// from the scroll view, drawing or moving time instead of scrolling.
const Set<PointerDeviceKind> _dragDevices = {
  PointerDeviceKind.mouse,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.touch,
  PointerDeviceKind.unknown,
};

/// "9 AM", "13:00".
String formatHourLabel(int hour, {required bool military}) {
  if (military) return '${hour.toString().padLeft(2, '0')}:00';
  final h12 = hour % 12 == 0 ? 12 : hour % 12;
  return '$h12 ${hour >= 12 ? 'PM' : 'AM'}';
}

/// The split line across a block being split: drag it, then Split.
class _SplitLine extends StatelessWidget {
  const _SplitLine({
    required this.offset,
    required this.label,
    required this.onDrag,
  });

  /// From the block's top.
  final double offset;
  final String label;
  final ValueChanged<Offset> onDrag;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return GestureDetector(
      dragStartBehavior: DragStartBehavior.down,
      supportedDevices: _dragDevices,
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: (d) => onDrag(d.globalPosition),
      onTapDown: (d) => onDrag(d.globalPosition),
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeRow,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            PositionedDirectional(
              start: 0,
              end: 0,
              top: offset - 1,
              height: 2,
              child: ColoredBox(color: tokens.overdue),
            ),
            PositionedDirectional(
              end: 4,
              top: offset - 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: tokens.overdue,
                  borderRadius: BorderRadius.circular(InRadii.r1),
                ),
                child: LtrText(
                  label,
                  style: TextStyle(fontSize: 11, color: tokens.onOverdue),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter({
    required this.rtl,
    required this.hourHeight,
    required this.gutter,
    required this.days,
    required this.line,
    required this.half,
  });

  /// The hour column is on the right, and the days run leftwards.
  final bool rtl;
  final double hourHeight;
  final double gutter;
  final int days;
  final Color line;
  final Color half;

  @override
  void paint(Canvas canvas, Size size) {
    // rtl: physical — a canvas, mirrored by hand.
    double x(double fromStart) => rtl ? size.width - fromStart : fromStart;
    final full = Paint()..color = line;
    final dim = Paint()..color = half;
    for (var h = 0; h < 24; h++) {
      final y = h * hourHeight;
      canvas.drawLine(Offset(x(gutter), y), Offset(x(size.width), y), full);
      final m = y + hourHeight / 2;
      canvas.drawLine(Offset(x(gutter), m), Offset(x(size.width), m), dim);
    }
    final w = (size.width - gutter) / days;
    for (var d = 0; d <= days; d++) {
      final at = x(gutter + d * w);
      canvas.drawLine(Offset(at, 0), Offset(at, size.height), full);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) =>
      old.rtl != rtl ||
      old.hourHeight != hourHeight ||
      old.days != days ||
      old.line != line ||
      old.half != half;
}

class _GhostBox extends StatelessWidget {
  const _GhostBox({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required this.label,
    required this.refused,
  });

  final double left, top, width, height;
  final String label;
  final bool refused;

  @override
  Widget build(BuildContext context) => PositionedDirectional(
    start: left,
    top: top,
    width: width,
    height: height,
    child: IgnorePointer(
      child: _GhostFill(label: label, refused: refused),
    ),
  );
}

class _GhostFill extends StatelessWidget {
  const _GhostFill({required this.label, required this.refused});

  final String label;
  final bool refused;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final edge = refused ? tokens.overdue : tokens.accent;
    return Semantics(
      liveRegion: true,
      label: stripBidiControls(label),
      // Its text is the label: read once.
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: (refused ? tokens.overdueSoft : tokens.accentSoft).withValues(
            alpha: 0.85,
          ),
          border: Border.all(color: edge, width: 2),
          borderRadius: BorderRadius.circular(InRadii.r1),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: LtrText(
            label,
            // A refusal is a sentence in the user's language.
            keepRtlScript: true,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: refused ? tokens.overdue : tokens.accentInk,
            ),
          ),
        ),
      ),
    );
  }
}

class _Handle extends StatelessWidget {
  const _Handle({required this.label, required this.onDrag});

  final String label;
  final ValueChanged<Offset> onDrag;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Semantics(
      label: label,
      child: GestureDetector(
        dragStartBehavior: DragStartBehavior.down,
        supportedDevices: _dragDevices,
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (d) => onDrag(d.globalPosition),
        child: SizedBox(
          width: 44,
          height: 24,
          child: Center(
            child: Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                color: tokens.surface,
                shape: BoxShape.circle,
                border: Border.all(color: tokens.accent, width: 2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OverflowChip extends StatelessWidget {
  const _OverflowChip({required this.lane, required this.blocks});

  final TimelineLaneState lane;
  final List<LaneBlock> blocks;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return PopupMenuButton<LaneBlock>(
      tooltip: context.tr('timeline_more_entries', {
        'count': '${blocks.length}',
      }),
      padding: EdgeInsets.zero,
      onSelected: (b) => lane.widget.onOpen(b.task),
      itemBuilder: (_) => [
        for (final b in blocks)
          PopupMenuItem(
            value: b,
            child: Text(
              '${taskPrimaryLabel(b.task)} · '
              '${ltrValue(context, lane._range(b.startMinute, b.endMinute))}',
            ),
          ),
      ],
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.surface,
          border: Border.all(color: tokens.border),
          borderRadius: BorderRadius.circular(InRadii.r1),
        ),
        child: Center(
          child: Text(
            '+${blocks.length}',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: tokens.ink2,
            ),
          ),
        ),
      ),
    );
  }
}

/// One block: its look, its handles, and the gestures that move it.
class _BlockView extends StatefulWidget {
  const _BlockView({
    required this.block,
    required this.lane,
    required this.day,
    required this.selected,
    required this.editable,
    required this.touch,
    required this.compact,
    required this.width,
  });

  final double width;
  final LaneBlock block;
  final TimelineLaneState lane;
  final Date day;
  final bool selected;
  final bool editable;
  final bool touch;

  /// A narrow column (the week): time under the name, not beside it.
  final bool compact;

  @override
  State<_BlockView> createState() => _BlockViewState();
}

class _BlockViewState extends State<_BlockView> {
  final FocusNode _focus = FocusNode();
  bool _hover = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  LaneBlock get b => widget.block;
  TimelineLaneState get lane => widget.lane;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final editable = widget.editable;
    final canMove =
        editable && !b.isRunning && !b.continuesBefore && !b.continuesAfter;
    final canStretchStart = editable && !b.continuesBefore;
    final canStretchEnd = editable && !b.isRunning && !b.continuesAfter;
    final marks = lane.widget.marks;
    final marked = [
      for (final m in marks.overlaps)
        if (m.taskId == b.task.id && m.entry == b.entry) m.semantics,
      if (marks.preview case final p?
          when p.taskId == b.task.id && p.entry == b.entry)
        p.semantics,
    ];
    final label =
        '${taskPrimaryLabel(b.task)}, '
        '${lane._range(b.startMinute, b.endMinute)}'
        '${b.locked ? ', ${context.tr('timeline_invoiced')}' : ''}'
        '${marked.map((m) => ', $m').join()}';

    final face = _BlockFace(
      block: b,
      day: widget.day,
      lane: lane,
      compact: widget.compact,
      width: widget.width,
    );

    Widget body = Focus(
      focusNode: _focus,
      onKeyEvent: (_, e) => lane._onBlockKey(b, widget.day, e),
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasFocus;
          return DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(InRadii.r1),
              border: focused || widget.selected
                  ? Border.all(color: tokens.accent, width: 2)
                  : null,
            ),
            child: face,
          );
        },
      ),
    );

    // Mouse: drag the body to move, click to open.
    body = GestureDetector(
      dragStartBehavior: DragStartBehavior.down,
      supportedDevices: const {
        PointerDeviceKind.mouse,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
        PointerDeviceKind.unknown,
      },
      behavior: HitTestBehavior.opaque,
      onTap: () {
        _focus.requestFocus();
        final hw = HardwareKeyboard.instance;
        final choose = lane.widget.onChoose;
        if (choose != null &&
            widget.editable &&
            (hw.isShiftPressed || hw.isMetaPressed || hw.isControlPressed)) {
          choose(b);
          return;
        }
        lane.widget.onOpen(b.task);
      },
      onPanStart: canMove
          ? (d) {
              // A Shift / Cmd / Ctrl click chooses: a wobble mustn't move it.
              final hw = HardwareKeyboard.instance;
              if (hw.isShiftPressed ||
                  hw.isMetaPressed ||
                  hw.isControlPressed) {
                return;
              }
              lane._startBlockDrag(b, _Mode.move, d.globalPosition, widget.day);
            }
          : null,
      onPanUpdate: canMove ? (d) => lane._updateDrag(d.globalPosition) : null,
      onPanEnd: canMove ? (_) => unawaited(lane._endDrag()) : null,
      onPanCancel: canMove ? lane._cancelDrag : null,
      child: MouseRegion(
        cursor: b.locked
            ? SystemMouseCursors.forbidden
            : canMove
            ? SystemMouseCursors.grab
            : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: body,
      ),
    );

    // Touch: tap to select, long-press and drag to move.
    body = GestureDetector(
      dragStartBehavior: DragStartBehavior.down,
      supportedDevices: const {PointerDeviceKind.touch},
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (widget.selected) {
          lane.widget.onOpen(b.task);
        } else {
          lane.setState(() {
            lane._pending = null;
            lane._selected = b.key;
          });
        }
      },
      onLongPressStart: canMove
          ? (d) {
              lane.setState(() => lane._selected = b.key);
              lane._startBlockDrag(b, _Mode.move, d.globalPosition, widget.day);
            }
          : null,
      onLongPressMoveUpdate: canMove
          ? (d) => lane._updateDrag(d.globalPosition)
          : null,
      onLongPressEnd: canMove ? (_) => unawaited(lane._endDrag()) : null,
      child: body,
    );

    if (b.locked) {
      body = Tooltip(message: context.tr('timeline_invoiced'), child: body);
    }

    final edges = <Widget>[];
    // The grips of the hovered block, and of the one being dragged: a grip
    // that went away as the pointer left the block would end its drag.
    final showMouseEdges =
        !widget.touch && (_hover || lane._drag?.block?.key == b.key);
    if (showMouseEdges && canStretchStart) {
      edges.add(_edge(top: true, touch: false));
    }
    if (showMouseEdges && canStretchEnd) {
      edges.add(_edge(top: false, touch: false));
    }
    if (widget.touch && widget.selected) {
      if (canStretchStart) edges.add(_edge(top: true, touch: true));
      if (canStretchEnd) edges.add(_edge(top: false, touch: true));
    }

    return Semantics(
      button: true,
      label: label,
      onTap: () => lane.widget.onOpen(b.task),
      customSemanticsActions: editable
          ? {
              if (canMove || b.isRunning)
                CustomSemanticsAction(
                  label: context.tr(
                    b.isRunning
                        ? 'timeline_start_later'
                        : 'timeline_move_later',
                  ),
                ): () =>
                    lane._nudge(b, widget.day, move: kLaneSnapMinutes),
              if (canMove || b.isRunning)
                CustomSemanticsAction(
                  label: context.tr(
                    b.isRunning
                        ? 'timeline_start_earlier'
                        : 'timeline_move_earlier',
                  ),
                ): () =>
                    lane._nudge(b, widget.day, move: -kLaneSnapMinutes),
              if (canStretchEnd)
                CustomSemanticsAction(
                  label: context.tr('timeline_make_longer'),
                ): () =>
                    lane._nudge(b, widget.day, resize: kLaneSnapMinutes),
              if (canStretchEnd)
                CustomSemanticsAction(
                  label: context.tr('timeline_make_shorter'),
                ): () =>
                    lane._nudge(b, widget.day, resize: -kLaneSnapMinutes),
              CustomSemanticsAction(label: context.tr('delete')): () =>
                  lane._remove(b),
            }
          : null,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: body),
          ...edges,
        ],
      ),
    );
  }

  /// A resize grip: 6 px on the edge with a mouse, a round handle on touch.
  Widget _edge({required bool top, required bool touch}) {
    final tokens = context.inTheme;
    final mode = top ? _Mode.resizeStart : _Mode.resizeEnd;
    final child = touch
        ? Center(
            child: Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                color: tokens.surface,
                shape: BoxShape.circle,
                border: Border.all(color: tokens.accent, width: 2),
              ),
            ),
          )
        : Center(
            child: Container(
              width: 24,
              height: 3,
              decoration: BoxDecoration(
                color: tokens.ink3,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          );
    final grip = GestureDetector(
      dragStartBehavior: DragStartBehavior.down,
      supportedDevices: _dragDevices,
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (d) =>
          lane._startBlockDrag(b, mode, d.globalPosition, widget.day),
      onVerticalDragUpdate: (d) => lane._updateDrag(d.globalPosition),
      onVerticalDragEnd: (_) => unawaited(lane._endDrag()),
      onVerticalDragCancel: lane._cancelDrag,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeUpDown,
        child: SizedBox(
          height: touch ? 24 : 8,
          width: touch ? InSizes.touchTarget : null,
          child: child,
        ),
      ),
    );
    if (touch) {
      return top
          ? PositionedDirectional(start: 12, top: -12, child: grip)
          : PositionedDirectional(end: 12, bottom: -12, child: grip);
    }
    return top
        ? Positioned(left: 0, right: 0, top: -2, child: grip)
        : Positioned(left: 0, right: 0, bottom: -2, child: grip);
  }
}

/// What a block shows: the task, client · project, the times.
class _BlockFace extends StatelessWidget {
  const _BlockFace({
    required this.block,
    required this.day,
    required this.lane,
    required this.compact,
    required this.width,
  });

  final LaneBlock block;
  final Date day;
  final TimelineLaneState lane;
  final bool compact;

  /// The block's width: the times beside the name take up to two thirds.
  final double width;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final b = block;
    final running = b.kind == LaneBlockKind.running;
    final booked = b.kind == LaneBlockKind.booked;
    final notBillable = b.kind == LaneBlockKind.notBillable;
    final ink = running ? tokens.onRunningFill : tokens.ink;
    final ink2 = running
        ? tokens.onRunningFill.withValues(alpha: 0.85)
        : tokens.ink3;
    final fill = switch (b.kind) {
      LaneBlockKind.running => tokens.runningFill,
      LaneBlockKind.worked => tokens.accentSoft,
      LaneBlockKind.notBillable => tokens.surfaceAlt,
      LaneBlockKind.booked => tokens.surface,
    };
    final minutes = b.endMinute - b.startMinute;
    final times = running
        ? '${lane._clock(b.startMinute)} – ${context.tr('now')}'
        : '${lane._range(b.startMinute, b.endMinute)} · '
              '${laneDurationLabel(minutes)}';
    final titleStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: ink,
      height: 1.2,
    );
    final subStyle = TextStyle(fontSize: 12, color: ink2, height: 1.2);

    Widget title = Text(
      taskPrimaryLabel(b.task),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: titleStyle,
    );
    final lead = <Widget>[
      if (running) ...[
        Icon(Icons.radio_button_checked, size: 13, color: ink),
        const SizedBox(width: 4),
      ],
      if (booked) ...[_BookedTag(color: tokens.ink3), const SizedBox(width: 6)],
    ];
    final trail = <Widget>[
      if (notBillable) ...[
        const SizedBox(width: 4),
        Icon(Icons.money_off, size: 13, color: tokens.ink3),
      ],
      if (b.locked) ...[
        const SizedBox(width: 4),
        Icon(Icons.lock_outline, size: 13, color: ink2),
      ],
    ];
    // "Meeting logged", at the block's end: the meeting this entry holds.
    final meeting = lane.widget.meetingMatch?.call(b);
    final Widget? mark = meeting == null
        ? null
        : Padding(
            padding: const EdgeInsetsDirectional.only(start: 6),
            child: Tooltip(
              message: context.tr('meetings_matches', {'title': meeting}),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.event_available,
                    size: 14,
                    color: running ? ink : tokens.paidInk,
                  ),
                  if (!compact) ...[
                    const SizedBox(width: 3),
                    Text(
                      context.tr('meetings_logged_mark'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: running ? ink : tokens.paidInk,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
    final clock = running
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!compact) ...[
                Flexible(
                  // Left to right though "now" may be a right-to-left word:
                  // it still comes after the start.
                  child: LtrText(
                    times,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: subStyle,
                  ),
                ),
                Text('  ', style: subStyle),
              ],
              RunningDurationLabel(
                start: b.entry.start!,
                showDot: false,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: ink,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          )
        : LtrText(
            times,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: subStyle.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          );
    final names = _ClientProject(task: b.task, style: subStyle);

    final h = lane._y(minutes);
    final Widget content;
    if (minutes < 30) {
      content = Row(
        children: [
          ...lead,
          if (mark == null) Flexible(child: title) else Expanded(child: title),
          ...trail,
          ?mark,
        ],
      );
    } else if (compact) {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ...lead,
              if (mark == null)
                Flexible(child: title)
              else
                Expanded(child: title),
              ...trail,
              ?mark,
            ],
          ),
          // Flexible, so a block a pixel short clips its last line, as the
          // ClipRect around it already does in a release build, instead of
          // overflowing the Column.
          if (h >= 36)
            Flexible(
              child: Row(children: [Flexible(child: clock)]),
            ),
          if (h >= 54) Flexible(child: names),
        ],
      );
    } else if (h < 40) {
      content = Row(
        children: [
          ...lead,
          // Name and names share what the times leave, the times flush end.
          Expanded(
            child: Row(
              children: [
                Flexible(child: title),
                const SizedBox(width: 8),
                Flexible(child: names),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width * 2 / 3),
            child: clock,
          ),
          ...trail,
          ?mark,
        ],
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ...lead,
              Expanded(child: title),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: width * 2 / 3),
                child: clock,
              ),
              ...trail,
              ?mark,
            ],
          ),
          const SizedBox(height: 2),
          names,
        ],
      );
    }

    final bar = switch (b.kind) {
      LaneBlockKind.worked => tokens.accent,
      LaneBlockKind.notBillable => tokens.ink4,
      _ => null,
    };
    // Time check: the shared minutes striped, a picked issue's blocks
    // outlined (the rest dimmed), and a previewed fix's cut dashed.
    final marks = lane.widget.marks;
    final span = math.max(1, b.endMinute - b.startMinute);
    (double, double)? fraction(LaneMark m) {
      final from = laneMinuteOf(m.from, day).clamp(b.startMinute, b.endMinute);
      final to = laneMinuteOf(m.to, day).clamp(b.startMinute, b.endMinute);
      if (to <= from) return null;
      return ((from - b.startMinute) / span, (to - b.startMinute) / span);
    }

    final stripes = [
      for (final m in marks.overlaps)
        if (m.taskId == b.task.id && m.entry == b.entry) fraction(m),
    ].whereType<(double, double)>().toList();
    final preview = marks.preview;
    final cut =
        preview != null &&
            preview.taskId == b.task.id &&
            preview.entry == b.entry
        ? fraction(preview)
        : null;
    final focus = marks.focus;
    final picked = focus != null && focus.contains((b.task.id, b.entry));
    final dimmed = focus != null && !picked;
    // One tree shape in every state, so a hover in the panel repaints the
    // lane and never remounts a block's labels; the dim is painted too, never
    // an Opacity, which would give every block its own layer.
    return CustomPaint(
      painter: booked
          ? _HatchPainter(tokens.ink4.withValues(alpha: 0.35))
          : null,
      foregroundPainter: _MarkPainter(
        dim: dimmed ? tokens.surface.withValues(alpha: 0.55) : null,
        outline: picked ? 2 : (stripes.isNotEmpty ? 1 : 0),
        outlineColor: tokens.warning,
        cut: cut,
        cutColor: tokens.warningInk,
        label: cut == null ? null : preview?.label,
        labelFill: tokens.warningSoft,
        textDirection: Directionality.of(context),
      ),
      child: Container(
        clipBehavior: Clip.hardEdge,
        decoration: BoxDecoration(
          color: booked ? null : fill,
          borderRadius: BorderRadius.circular(InRadii.r1),
          border: booked ? Border.all(color: tokens.ink4) : null,
        ),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: stripes.isEmpty
                    ? null
                    : _StripePainter(
                        stripes,
                        tokens.warningSoft,
                        tokens.warning.withValues(alpha: 0.3),
                      ),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (bar != null)
                  notBillable
                      ? SizedBox(
                          width: 3,
                          child: CustomPaint(painter: _DashPainter(bar)),
                        )
                      : SizedBox(width: 3, child: ColoredBox(color: bar)),
                Expanded(
                  child: Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(
                      bar == null ? 8 : 6,
                      minutes < 30 ? 1 : 4,
                      8,
                      1,
                    ),
                    child: ClipRect(child: content),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ClientProject extends StatelessWidget {
  const _ClientProject({required this.task, required this.style});

  final Task task;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final hasClient = task.clientId.isNotEmpty;
    final hasProject = task.projectId.isNotEmpty;
    if (!hasClient && !hasProject) return const SizedBox.shrink();
    return Row(
      children: [
        if (hasClient)
          Flexible(
            child: ClientNameLabel(clientId: task.clientId, style: style),
          ),
        if (hasClient && hasProject) Text(' · ', style: style),
        if (hasProject)
          Flexible(
            child: ProjectNameLabel(projectId: task.projectId, style: style),
          ),
      ],
    );
  }
}

class _BookedTag extends StatelessWidget {
  const _BookedTag({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border.all(color: color),
      borderRadius: BorderRadius.circular(InRadii.r1),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        context.tr('booked').toUpperCase(),
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
          color: color,
        ),
      ),
    ),
  );
}

class _HatchPainter extends CustomPainter {
  _HatchPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1;
    canvas.save();
    canvas.clipRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        const Radius.circular(InRadii.r1),
      ),
    );
    for (var x = -size.height; x < size.width; x += 8) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), p);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HatchPainter old) => old.color != color;
}

/// Time check's overlap: warning stripes over warningSoft inside the
/// fractions of the block that two tasks share.
class _StripePainter extends CustomPainter {
  _StripePainter(this.bands, this.soft, this.line);

  final List<(double, double)> bands;
  final Color soft;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = soft;
    final p = Paint()
      ..color = line
      ..strokeWidth = 1.5;
    for (final (a, b) in bands) {
      final r = Rect.fromLTRB(0, a * size.height, size.width, b * size.height);
      canvas.save();
      canvas.clipRect(r);
      canvas.drawRect(r, fill);
      for (var x = -r.height; x < size.width; x += 6) {
        canvas.drawLine(Offset(x, r.bottom), Offset(x + r.height, r.top), p);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_StripePainter old) =>
      old.soft != soft || old.line != line || !listEquals(old.bands, bands);
}

/// Time check over a block: the amber outline of an overlap (1 px) or a
/// picked issue (2 px), drawn inside the edge so the text never moves, and a
/// previewed fix's cut as dashes with its label on a warningSoft chip.
class _MarkPainter extends CustomPainter {
  _MarkPainter({
    required this.dim,
    required this.outline,
    required this.outlineColor,
    required this.cut,
    required this.cutColor,
    required this.label,
    required this.labelFill,
    required this.textDirection,
  });

  /// Painted over a block another issue's outline leaves out, to dim it.
  final Color? dim;
  final double outline;
  final Color outlineColor;
  final (double, double)? cut;
  final Color cutColor;
  final String? label;
  final Color labelFill;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    final veil = dim;
    if (veil != null) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Offset.zero & size,
          const Radius.circular(InRadii.r1),
        ),
        Paint()..color = veil,
      );
    }
    if (outline > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(outline / 2),
          const Radius.circular(InRadii.r1),
        ),
        Paint()
          ..color = outlineColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = outline,
      );
    }
    final band = cut;
    if (band == null) return;
    final top = band.$1 * size.height, bottom = band.$2 * size.height;
    // Under 2 px there is no box to draw.
    if (bottom - top < 2) return;
    final r = Rect.fromLTRB(1, top + 1, size.width - 1, bottom - 1);
    final p = Paint()
      ..color = cutColor
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    void dash(Offset a, Offset b) {
      final len = (b - a).distance;
      if (len == 0) return;
      final d = (b - a) / len;
      for (var t = 0.0; t < len; t += 8) {
        canvas.drawLine(a + d * t, a + d * math.min(t + 4, len), p);
      }
    }

    dash(r.topLeft, r.topRight);
    dash(r.topRight, r.bottomRight);
    dash(r.bottomRight, r.bottomLeft);
    dash(r.bottomLeft, r.topLeft);

    // The label only where the box can hold a line of it, on its own fill so
    // it never mixes with the block's text.
    final text = label;
    if (text == null || r.height < 18 || r.width < 40) return;
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: cutColor,
        ),
      ),
      textDirection: textDirection,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: r.width - 16);
    final x = textDirection == TextDirection.rtl
        ? r.right - 8 - tp.width
        : r.left + 8;
    final y = r.bottom - 4 - tp.height;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(x - 4, y - 1, tp.width + 8, tp.height + 2),
        const Radius.circular(InRadii.r1),
      ),
      Paint()..color = labelFill,
    );
    tp.paint(canvas, Offset(x, y));
    tp.dispose();
  }

  @override
  bool shouldRepaint(_MarkPainter old) =>
      old.dim != dim ||
      old.outline != outline ||
      old.outlineColor != outlineColor ||
      old.cut != cut ||
      old.cutColor != cutColor ||
      old.label != label ||
      old.labelFill != labelFill ||
      old.textDirection != textDirection;
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    for (var y = 0.0; y < size.height; y += 6) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 3), p);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

/// A meeting to log on the lane: the shipped block's layout (a calendar icon
/// and the title, the times at the end; who attended on line 2) inside a
/// 1.5 px dashed accent outline on the surface, dotted ink3 for a Maybe.
/// Hover and focus add a 2 px accent ring outside the dash, and Log and Hide
/// at line 2's end; a click opens the Log popover.
///
/// Only a tap is its own: a drag, a long press and the lane's focus tap pass
/// through to the lane underneath, so time can still be drawn across a
/// meeting's span. Its look ignores the pointer, and its tap and hover
/// layers are translucent; only Log and Hide stop the lane.
class _SuggestionView extends StatefulWidget {
  const _SuggestionView({required this.suggestion, required this.compact});

  final LaneSuggestion suggestion;
  final bool compact;

  @override
  State<_SuggestionView> createState() => _SuggestionViewState();
}

class _SuggestionViewState extends State<_SuggestionView> {
  bool _hover = false;
  bool _focus = false;

  /// A narrow column's Maybe mark is an icon, its word a tooltip shown while
  /// the pointer is over the meeting (the look ignores the pointer, so drags
  /// reach the lane: the tooltip is shown from the suggestion's own hover).
  final _maybeTip = GlobalKey<TooltipState>();
  bool _maybeIcon = false;

  void _setHover(bool hover) {
    setState(() => _hover = hover);
    if (!_maybeIcon) return;
    if (hover) {
      _maybeTip.currentState?.ensureTooltipVisible();
    } else {
      Tooltip.dismissAllToolTips();
    }
  }

  void _log() {
    final box = context.findRenderObject() as RenderBox?;
    final rect = box == null
        ? Rect.zero
        : box.localToGlobal(Offset.zero) & box.size;
    widget.suggestion.onLog(rect);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final s = widget.suggestion;
    final active = _hover || _focus;
    final ink = s.maybe ? tokens.ink2 : tokens.accentInk;
    final titleStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: ink,
      height: 1.2,
    );
    final subStyle = TextStyle(fontSize: 12, color: tokens.ink2, height: 1.2);
    final timesStyle = subStyle.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Semantics(
      container: true,
      button: true,
      label: s.semantics,
      onTap: _log,
      customSemanticsActions: {
        CustomSemanticsAction(label: context.tr('meetings_log_action')): _log,
        CustomSemanticsAction(label: context.tr('hide')): s.onHide,
      },
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, c) {
            // A narrow column (the Week's) moves the times to line 2 and
            // keeps Log and Hide off; a click still opens the popover.
            final narrow = c.maxWidth < 220;
            final roomForActions = c.maxWidth >= 160;
            final inlineActions = active && roomForActions;
            _maybeIcon = narrow && s.maybe;
            final title = Row(
              children: [
                Icon(Icons.event, size: 14, color: ink),
                const SizedBox(width: 5),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          s.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: titleStyle,
                        ),
                      ),
                      if (s.maybe) ...[
                        const SizedBox(width: 6),
                        // A narrow column keeps the mark, as an icon.
                        narrow
                            ? Tooltip(
                                key: _maybeTip,
                                message: context.tr('meetings_maybe'),
                                excludeFromSemantics: true,
                                child: Icon(
                                  Icons.help_outline,
                                  size: 12,
                                  color: tokens.ink3,
                                ),
                              )
                            : _MaybeTag(color: tokens.ink3),
                      ],
                    ],
                  ),
                ),
                // A short one's Log and Hide take the times' place.
                if (!narrow && !(widget.compact && inlineActions)) ...[
                  const SizedBox(width: 8),
                  LtrText(s.range, maxLines: 1, style: timesStyle),
                ],
              ],
            );
            final line2 = narrow
                ? LtrText(
                    s.range,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: timesStyle,
                  )
                : Text(
                    s.who,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: subStyle,
                  );
            final look = IgnorePointer(
              child: CustomPaint(
                painter: DashedOutline(
                  color: s.maybe ? tokens.ink3 : tokens.accent,
                  fill: tokens.surface,
                  dotted: s.maybe,
                  ring: active ? tokens.accent : null,
                ),
                child: Padding(
                  padding: widget.compact
                      ? const EdgeInsetsDirectional.fromSTEB(10, 0, 8, 0)
                      : const EdgeInsetsDirectional.fromSTEB(10, 5, 8, 5),
                  child: ClipRect(
                    child: widget.compact
                        ? Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: Padding(
                              // Clear of Log and Hide while they show.
                              padding: EdgeInsetsDirectional.only(
                                end: inlineActions ? 72 : 0,
                              ),
                              child: title,
                            ),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              title,
                              const SizedBox(height: 3),
                              Padding(
                                // Clear of Log and Hide while they show.
                                padding: EdgeInsetsDirectional.only(
                                  end: active && roomForActions ? 96 : 0,
                                ),
                                child: line2,
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            );
            return Focus(
              onFocusChange: (v) => setState(() => _focus = v),
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent &&
                    (event.logicalKey == LogicalKeyboardKey.enter ||
                        event.logicalKey == LogicalKeyboardKey.space)) {
                  _log();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Stack(
                children: [
                  Positioned.fill(child: look),
                  Positioned.fill(
                    child: MouseRegion(
                      hitTestBehavior: HitTestBehavior.translucent,
                      cursor: SystemMouseCursors.click,
                      onEnter: (_) => _setHover(true),
                      onExit: (_) => _setHover(false),
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: _log,
                      ),
                    ),
                  ),
                  if (inlineActions && !widget.compact)
                    PositionedDirectional(
                      end: 6,
                      bottom: 4,
                      child: _SuggestionActions(
                        logLabel: s.logLabel,
                        onLog: _log,
                        onHide: s.onHide,
                      ),
                    ),
                  // A short meeting's row: the two inline, Log as an icon.
                  if (inlineActions && widget.compact)
                    PositionedDirectional(
                      end: 6,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: _SuggestionActions(
                          logLabel: s.logLabel,
                          onLog: _log,
                          onHide: s.onHide,
                          iconOnly: true,
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Log 1h and Hide, at a suggestion's line 2 end while it is hovered or
/// focused.
class _SuggestionActions extends StatelessWidget {
  const _SuggestionActions({
    required this.logLabel,
    required this.onLog,
    required this.onHide,
    this.iconOnly = false,
  });

  final String logLabel;
  final VoidCallback onLog;
  final VoidCallback onHide;

  /// Log as an icon with the label as its tooltip, for a short row.
  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (iconOnly)
          SizedBox(
            width: 24,
            height: 24,
            child: IconButton.filled(
              tooltip: logLabel,
              padding: EdgeInsets.zero,
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              iconSize: 14,
              icon: const Icon(Icons.add_task),
              onPressed: onLog,
            ),
          )
        else
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 24),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
              textStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: onLog,
            child: Text(logLabel),
          ),
        const SizedBox(width: 4),
        SizedBox(
          width: 24,
          height: 24,
          child: IconButton(
            tooltip: context.tr('hide'),
            padding: EdgeInsets.zero,
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            iconSize: 14,
            icon: Icon(Icons.close, color: tokens.ink2),
            onPressed: onHide,
          ),
        ),
      ],
    );
  }
}

/// MAYBE, in the BOOKED tag's style.
class _MaybeTag extends StatelessWidget {
  const _MaybeTag({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
    decoration: BoxDecoration(
      border: Border.all(color: color),
      borderRadius: BorderRadius.circular(InRadii.r1),
    ),
    child: Text(
      context.tr('meetings_maybe').toUpperCase(),
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.6,
        color: color,
      ),
    ),
  );
}
