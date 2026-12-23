import 'dart:async';

import 'package:collection/collection.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart'
    show HardwareKeyboard, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/auto_timesheets_controls.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/timesheets_backlog.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/task_repository.dart'
    show TimeLogReplaceResult;
import 'package:admin/domain/tasks/activity_recording.dart';
import 'package:admin/domain/tasks/timeline_lane.dart' show kLaneSnapMinutes;
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';
import 'package:admin/domain/tasks/recording_platform.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/text_input_focus.dart';
import 'package:admin/ui/core/utils/undo_chord.dart';
import 'package:admin/ui/core/widgets/key_cap.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/expense_lines_choice.dart'
    show pointArrows;
import 'package:admin/ui/features/shell/widgets/recording_sidebar_row.dart'
    show RecordingPauseMenu, recordingActionKey;
import 'package:admin/ui/features/tasks/auto_timesheets/lane_drafts.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/other_company_drafts.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_drafts_model.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart'
    show laneDurationLabel;
import 'package:admin/utils/formatting.dart' show formatTimeOfDay;

/// Asks when to split [row]; null when cancelled.
typedef AskSplit =
    Future<DateTime?> Function(BuildContext context, DraftRow row);

/// Asks where [row]'s time goes; null when cancelled. With [logs], the time in
/// words, answering logs it at once.
typedef AskDestination =
    Future<TimesheetDestination?> Function(
      BuildContext context,
      DraftRow row, {
      String? logs,
    });

/// "1h 20m drafted for Northwind Studio".
String draftedForText(BuildContext context, DraftedElsewhere o) =>
    context.tr('drafts_elsewhere', {
      'duration': laneDurationLabel(
        o.spans
            .fold(Duration.zero, (sum, s) => sum + s.end.difference(s.start))
            .inMinutes,
      ),
      'company': ownDirection(context, o.company),
    });

/// What says a record is about to be deleted: that of the day shown, else of
/// the first day whose is, with that day. Null while none is.
({String text, Date? other})? draftsGoing(
  BuildContext context,
  TimesheetDraftsModel model,
  TimesheetsBacklog? backlog,
  String Function(Date day)? dayLabel,
) {
  final going = backlog?.going ?? const [];
  if (backlog == null || going.isEmpty || !model.loaded) return null;
  String date(Date d) => ownDirection(context, dayLabel?.call(d) ?? d.toIso());
  final here = going.any((d) => d.day == model.day);
  final day = here ? model.day! : going.first.day;
  return (
    text: context.tr(here ? 'drafts_day_goes' : 'drafts_other_day_goes', {
      if (!here) 'day': date(day),
      'date': date(backlog.deletedOn(day)),
    }),
    other: here ? null : day,
  );
}

/// "9:30 – 10:00 AM": AM or PM once where both ends share it.
String draftTimes(DateTime a, DateTime b, {required bool military}) {
  String clock(DateTime t) {
    final l = t.toLocal();
    return formatTimeOfDay(l.hour, l.minute, military: military);
  }

  final from = clock(a);
  final to = clock(b);
  final half = from.lastIndexOf(' ');
  final same = half > 0 && to.endsWith(from.substring(half));
  return '${same ? from.substring(0, half) : from} – $to';
}

/// Which times are logged twice.
String draftsTwice(
  BuildContext context,
  List<TimeSpan> twice, {
  required bool military,
}) => context.tr('drafts_logged_twice', {
  'times': [
    for (final s in twice) draftTimes(s.start, s.end, military: military),
  ].join(', '),
});

/// The Day view's Drafts (design C1, C3): the day's suggested entries by
/// client, Check and Unassigned under them, Away last, the recording state and
/// Approve-all on top (docs/automatic-timesheets.md § The Drafts column).
///
/// Nothing is logged but by Approve: the row says where its time goes first,
/// and Approve-all takes only the sure ones.
class DraftsColumn extends StatefulWidget {
  const DraftsColumn({
    super.key,
    required this.model,
    required this.controls,
    required this.toasts,
    required this.askDestination,
    required this.askSplit,
    this.onSwitchCompany,
    this.military = false,
    this.onClose,
    this.dayLabel,
    this.backlog,
    this.onShowDay,
  });

  final TimesheetDraftsModel model;
  final AutoTimesheetsControls controls;
  final ToastController toasts;
  final AskDestination askDestination;
  final AskSplit askSplit;

  /// Shows the same day in another company, done once it is or was refused.
  final Future<void> Function(String companyId, String name)? onSwitchCompany;
  final bool military;

  /// Set where it is a dialog's: that has the edge, and the keys to start
  /// with.
  final VoidCallback? onClose;

  /// How the sheet names the day it is over.
  final String Function(Date day)? dayLabel;

  /// The past days about to be deleted unreviewed.
  final TimesheetsBacklog? backlog;
  final ValueChanged<Date>? onShowDay;

  @override
  State<DraftsColumn> createState() => _DraftsColumnState();
}

class _DraftsColumnState extends State<DraftsColumn> {
  bool _awayOpen = false;

  /// The rows' focus by [DraftRow.key], the rows in the order they are listed,
  /// and the one the focus is in, itself or in its details.
  final Map<int, FocusNode> _nodes = {};
  List<int> _order = const [];
  int? _at;

  /// Just after a row left, when the next one is under the pointer: the second
  /// click of a double-click is not meant for it.
  Timer? _settling;

  /// Just after a click opened a row: the second click of a double-click
  /// does not close it.
  Timer? _opening;

  /// Just after a click ticked a row: [_tickedRow] is the one a second click
  /// is not meant for, or null for all of them, where an open draft closed and
  /// moved the others.
  Timer? _ticking;
  int? _tickedRow;

  void _tick(DraftRow r) {
    if (_opening != null) return;
    if (_ticking != null && (_tickedRow == null || _tickedRow == r.key)) return;
    _ticking?.cancel();
    _ticking = Timer(kDoubleTapTimeout, () => _ticking = null);
    _tickedRow = _model.opened == null ? r.key : null;
    _model.tick(r);
  }

  @override
  void initState() {
    super.initState();
    _model.addListener(_onModel);
    if (!_sheet) return;
    // It opens under the pointer: the second click of a double one is not
    // meant for what is there now.
    _settled();
    final reveal = _model.takeReveal();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final key = reveal ? _model.revealed : null;
      _order.contains(key) ? _focusRow(key) : _move(null, 1);
    });
  }

  bool get _sheet => widget.onClose != null;

  /// Has the focus in a sheet while nothing in it does, or its keys would be
  /// dead: before there is a draft, or once the button pressed is gone.
  final FocusNode _sheetNode = FocusNode(
    debugLabel: 'drafts sheet',
    skipTraversal: true,
  );

  void _keepFocus() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || _sheetNode.hasFocus) return;
    // While another app is in front the focus is only put aside: taken now, it
    // would not go back to the row it was on.
    final app = WidgetsBinding.instance.lifecycleState;
    if (app != null && app != AppLifecycleState.resumed) return;
    // Not from a dialog over it.
    if (ModalRoute.of(context)?.isCurrent ?? false) _sheetNode.requestFocus();
  });

  /// The shell binds ⌘Z for the pages in it; a sheet is over them all.
  late final Map<ShortcutActivator, Intent> _undoChord = undoChordShortcuts();

  @override
  void didUpdateWidget(DraftsColumn old) {
    super.didUpdateWidget(old);
    if (identical(old.model, widget.model)) return;
    old.model.removeListener(_onModel);
    _model.addListener(_onModel);
  }

  /// A draft opened on the timeline: its row in view, with the focus.
  void _onModel() {
    if (_sheet) _keepFocus();
    if (!_model.takeReveal()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final key = _model.revealed;
      key == null ? _move(null, 1) : _focusRow(key);
    });
  }

  void _focusRow(int? key, {bool scroll = true}) {
    final node = _nodes[key];
    final row = node?.context;
    if (node == null || row == null || !row.mounted) return;
    node.requestFocus();
    if (!scroll) return;
    for (final policy in [
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ]) {
      unawaited(Scrollable.ensureVisible(row, alignmentPolicy: policy));
    }
  }

  /// Moves the focus to the row before or after [from]; from outside the rows,
  /// to the first or the last.
  void _move(int? from, int by) {
    if (_order.isEmpty) return;
    final i = from == null ? -1 : _order.indexOf(from);
    final to = i < 0 ? (by > 0 ? 0 : _order.length - 1) : i + by;
    if (to >= 0 && to < _order.length) _focusRow(_order[to]);
  }

  /// Before [rows] go: a focus in one of them goes to the next that stays, or
  /// the keys would stop working.
  void _leave(Iterable<DraftRow> rows, {required bool scroll}) {
    final gone = {for (final r in rows) r.key};
    if (!gone.contains(_at)) return;
    final i = _order.indexOf(_at!);
    final next =
        _order.skip(i).where((k) => !gone.contains(k)).firstOrNull ??
        _order.take(i).where((k) => !gone.contains(k)).lastOrNull;
    if (next != null) _focusRow(next, scroll: scroll);
  }

  /// Lets go of the rows that are gone, once they are off the screen.
  void _prune() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    _nodes.removeWhere((key, node) {
      if (_order.contains(key)) return false;
      node.dispose();
      return true;
    });
  });

  @override
  void dispose() {
    _model.removeListener(_onModel);
    // Not while the tree is being taken down.
    scheduleMicrotask(_model.light);
    _settling?.cancel();
    _opening?.cancel();
    _ticking?.cancel();
    for (final node in _nodes.values) {
      node.dispose();
    }
    _awayNode.dispose();
    _sheetNode.dispose();
    super.dispose();
  }

  /// Whether a click may move a row now; it then starts the wait again.
  bool _settled() {
    if (_settling != null) return false;
    _settling = Timer(kDoubleTapTimeout, () => _settling = null);
    return true;
  }

  TimesheetDraftsModel get _model => widget.model;

  String _clock(DateTime t) {
    final l = t.toLocal();
    return formatTimeOfDay(l.hour, l.minute, military: widget.military);
  }

  String _range(DateTime a, DateTime b) =>
      draftTimes(a, b, military: widget.military);

  static Duration _sum(Iterable<TimeSpan> spans) =>
      spans.fold(Duration.zero, (sum, s) => sum + s.end.difference(s.start));

  static String _length(Iterable<TimeSpan> spans) =>
      laneDurationLabel(_sum(spans).inMinutes);

  /// [byKey]: from the keyboard, where nothing moves under a pointer.
  /// False when it was not taken at all: another approval was still running.
  /// [unseen]: Approve-all.
  Future<bool> _approve(
    List<DraftRow> rows, {
    bool byKey = false,
    bool unseen = false,
  }) async {
    if (!byKey && !_settled()) return false;
    final l10n = Localization.of(context);
    String tr(String key, [Map<String, String>? p]) =>
        l10n?.lookup(key, p) ?? key;
    final toasts = widget.toasts;
    final model = _model;
    if (!rows.any(model.accepts)) return false;
    _leave(rows, scroll: byKey);
    final DraftsApproved? done;
    try {
      done = await model.approve(rows, unseen: unseen);
    } catch (_) {
      toasts.error(tr('timeline_not_saved'));
      return true;
    }
    if (done == null) {
      // All of it turned out to be as surely another company's.
      if (unseen) toasts.info(tr('drafts_left_for_you'));
      return false;
    }
    final approval = done;
    final approved = approval.outcome.approved;
    // Entries, as the task will show them: a draft with a break is two.
    final entries = approval.outcome.changes.expand((c) => c.entries).length;
    if (approved.isNotEmpty) {
      toasts.success(
        tr(entries == 1 ? 'drafts_added_one' : 'drafts_added', {
          'count': '$entries',
          'duration': _length(approval.outcome.saved),
        }),
        action: NotifyAction(tr('undo'), undo: true, () async {
          if (!await model.undo(approval)) {
            toasts.error(tr('drafts_undo_partly'));
          }
        }),
      );
    }
    final away = approval.outcome.roundedAway;
    if (away.isNotEmpty) toasts.info(tr('assistant_task_rounds_away'));
    final full = approval.outcome.noRoom;
    if (full.isNotEmpty) toasts.info(tr('drafts_no_room'));
    // Rounding can take a few minutes of anything; more is said.
    final lost =
        _sum(approved.expand((d) => d.spans)) -
        _sum(approval.outcome.saved) -
        approval.outcome.changes.fold(
          Duration.zero,
          (sum, c) => sum + c.counted,
        );
    if (lost >= const Duration(minutes: 5)) {
      toasts.info(
        tr('drafts_rounding_left_out', {
          'duration': laneDurationLabel(lost.inMinutes),
        }),
      );
    }
    final refused = approval.outcome.refused.where(
      (r) => !away.contains(r.draft) && !full.contains(r.draft),
    );
    if (refused.isEmpty) return true;
    // Nobody's rule refused it: the save itself failed.
    refused.any((d) => d.why == null || d.why == TimeLogReplaceResult.invalid)
        ? toasts.error(tr('timeline_not_saved'))
        : toasts.info(tr('drafts_some_refused'));
    return true;
  }

  /// Puts [row] on one of its places: it moves to that client's drafts.
  void _pick(DraftRow row, TimesheetDestination to, {bool byKey = false}) {
    if (!_model.accepts(row) || (!byKey && !_settled())) return;
    // From one Check draft to the next, not after it to its client's drafts.
    if (byKey && _model.opened != row.key) _leave([row], scroll: true);
    _model.assign(row, to);
  }

  /// Leaves [rows] out of the drafts: not work, or [logged] already.
  Future<void> _notWork(
    List<DraftRow> rows, {
    bool byKey = false,
    bool logged = false,
  }) async {
    if (!byKey && !_settled()) return;
    final l10n = Localization.of(context);
    String tr(String key) => l10n?.lookup(key) ?? key;
    final toasts = widget.toasts;
    if (!rows.any(_model.accepts)) return;
    _leave(rows, scroll: byKey);
    final undo = logged
        ? await _model.markLogged(rows.single)
        : await _model.markNotWork(rows);
    toasts.success(
      tr(logged ? 'drafts_already_logged' : 'drafts_marked_not_work'),
      action: NotifyAction(tr('undo'), undo: true, () => unawaited(undo())),
    );
  }

  Future<void> _assign(DraftRow row) async {
    final to = await widget.askDestination(context, row);
    if (to != null) _model.assign(row, to);
  }

  /// Logs time away: nothing else is left to say once its place is named.
  Future<void> _addAway(AwaySpan away) async {
    final byKeys = _awayFocused;
    final row = _model.awayRow(away);
    final toasts = widget.toasts;
    final notSaved =
        Localization.of(context)?.lookup('timeline_not_saved') ??
        'timeline_not_saved';
    final to = await widget.askDestination(context, row, logs: _when(away));
    if (to == null) return;
    // The dialog said Add: the column gone, or another day shown since.
    if (!mounted || !_model.accepts(row)) {
      toasts.error(notSaved);
      return;
    }
    if (!await _approve([row.on(to)], byKey: true)) toasts.error(notSaved);
    // Its button is gone, and the keys with it.
    if (!byKeys || !mounted) return;
    _model.away.isEmpty ? _move(null, -1) : _awayNode.requestFocus();
  }

  final FocusNode _awayNode = FocusNode(debugLabel: 'drafts away');

  /// The focus is in the Away group.
  bool _awayFocused = false;

  String _when(AwaySpan a) =>
      '${_range(a.start, a.end)} · ${laneDurationLabel(a.length.inMinutes)}';

  /// Puts the ticked drafts on one place.
  Future<void> _assignTicked() async {
    final rows = _model.tickedRows;
    if (rows.isEmpty) return;
    final to = await widget.askDestination(context, rows.first);
    if (to != null) _model.assignAll(rows, to);
  }

  Future<void> _split(DraftRow row) async {
    final l10n = Localization.of(context);
    final toasts = widget.toasts;
    final at = await widget.askSplit(context, row);
    if (at != null && _model.split(row, at) == false) {
      toasts.info(l10n?.lookup('drafts_split_short') ?? 'drafts_split_short');
    }
  }

  /// Enter on a draft: opens it, and on an open one that has somewhere to go,
  /// approves it.
  void _enter(DraftRow row) {
    if (_model.tickedRows.isNotEmpty) {
      _model.tick(row);
    } else if (_model.opened != row.key) {
      _model.open(row.key);
    } else if (row.ready && !_model.approving) {
      unawaited(_approve([row], byKey: true));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _model,
      widget.controls.recorder,
      ?widget.backlog,
    ]),
    builder: (context, _) => _keyed(context),
  );

  Widget _keyed(BuildContext context) => _Keys(
    keys: {
      const SingleActivator(
        LogicalKeyboardKey.enter,
        shift: true,
        includeRepeats: false,
      ): () {
        final sure = _model.sureRows;
        // Not with some ticked: it would log others than those.
        if (sure.isNotEmpty && !_model.approving && _model.tickedRows.isEmpty) {
          unawaited(_approve(sure, byKey: true, unseen: true));
        }
      },
      const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(null, 1),
      const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(null, -1),
      if (_model.tickedRows.isNotEmpty)
        const SingleActivator(LogicalKeyboardKey.escape): _model.clearTicks
      else if (_model.opened != null)
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            _model.open(null),
    },
    child: !_sheet
        ? _body(context)
        : Shortcuts(
            shortcuts: _undoChord,
            child: Actions(
              actions: {UndoToastIntent: UndoToastAction(widget.toasts)},
              child: Focus(
                focusNode: _sheetNode,
                autofocus: true,
                includeSemantics: false,
                child: _body(context),
              ),
            ),
          ),
  );

  /// What the keys do while the focus is in [r], opened or not.
  Map<ShortcutActivator, VoidCallback> _rowKeys(DraftRow r) => {
    const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(r.key, 1),
    const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(r.key, -1),
    // The keys of one draft; N is for all that are ticked.
    if (_model.tickedRows.isEmpty) ..._oneKeys(r),
    const SingleActivator(LogicalKeyboardKey.keyN, includeRepeats: false): () {
      final ticked = _model.tickedRows;
      unawaited(_notWork(ticked.isEmpty ? [r] : ticked, byKey: true));
    },
  };

  Map<ShortcutActivator, VoidCallback> _oneKeys(DraftRow r) => {
    // On a closed one only where it shows its places.
    if (_model.opened == r.key || !r.settled)
      for (final (i, key) in const [
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit3,
      ].indexed)
        SingleActivator(key, includeRepeats: false): () {
          final places = r.candidates;
          if (i < places.length) {
            _pick(r, places[i].destination, byKey: true);
          }
        },
    // As an entry's end on the timeline.
    if (_model.opened == r.key)
      for (final (key, by) in const [
        (LogicalKeyboardKey.arrowDown, kLaneSnapMinutes),
        (LogicalKeyboardKey.arrowUp, -kLaneSnapMinutes),
      ])
        SingleActivator(key, shift: true): () => _model.nudgeEnd(r, by),
  };

  Widget _body(BuildContext context) {
    final t = context.inTheme;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: t.surface,
        border: _sheet ? null : Border.all(color: t.border),
        borderRadius: BorderRadius.circular(_sheet ? 0 : InRadii.r2),
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          final top = _top(context);
          final list = _list(context);
          final elsewhere = _elsewhere(context);
          final foot = _foot(context);
          // Too short to keep the top in place: it all scrolls.
          final least =
              400 + 48 * elsewhere.length + (_going(context) == null ? 0 : 52);
          if (c.maxHeight < MediaQuery.textScalerOf(context).scale(1) * least) {
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [top, ...list, ...elsewhere, ?foot],
              ),
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              top,
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: list,
                  ),
                ),
              ),
              ...elsewhere,
              ?foot,
            ],
          );
        },
      ),
    );
  }

  Widget _top(BuildContext context) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    final sure = _model.sureRows;
    final receipt = _model.receipt;
    final total = laneDurationLabel(_model.total.inMinutes);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Flexible(
                child: Semantics(
                  header: true,
                  headingLevel: _sheet ? 1 : 2,
                  child: Text(
                    [
                      context.tr('drafts'),
                      if (_sheet)
                        if (_model.day case final day?)
                          if (widget.dayLabel?.call(day) case final label?)
                            ownDirection(context, label),
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleMedium,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _model.loaded && _model.rows.isNotEmpty
                    ? Text(
                        receipt == null
                            ? total
                            : context.tr('drafts_left', {'duration': total}),
                        key: const Key('drafts_total'),
                        style: text.bodyMedium?.copyWith(color: t.ink3),
                      )
                    : const SizedBox.shrink(),
              ),
              IconButton(
                key: const Key('drafts_settings'),
                tooltip: context.tr('settings'),
                icon: const Icon(Icons.settings_outlined),
                onPressed: () {
                  final router = GoRouter.of(context);
                  widget.onClose?.call();
                  router.go('/settings/device_settings/time_tracking');
                },
              ),
              if (widget.onClose case final close?)
                IconButton(
                  key: const Key('drafts_close'),
                  tooltip: context.tr('close'),
                  icon: const Icon(Icons.close),
                  onPressed: close,
                ),
            ],
          ),
          _recording(context),
          ?_going(context),
          if (receipt != null) _receiptLine(context, receipt),
          if (sure.isNotEmpty) ...[
            const SizedBox(height: 8),
            Tooltip(
              richMessage: _approveTooltip(context, sure),
              child: FilledButton.icon(
                key: const Key('drafts_approve_all'),
                onHover: (on) => _model.light(sure: on),
                style: FilledButton.styleFrom(
                  // Its edge where the accent is the surface's own colour.
                  side: BorderSide(color: t.borderStrong),
                ),
                // Not with some ticked: it would log others than those.
                onPressed: _model.approving || _model.tickedRows.isNotEmpty
                    ? null
                    : () => unawaited(_approve(sure, unseen: true)),
                icon: const Icon(Icons.check, size: 18),
                label: Text(
                  context.tr('drafts_approve_count', {
                    'count': '${sure.length}',
                    'duration': _length(sure.expand((r) => r.spans)),
                  }),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Every place Approve-all sends time to, before it is pressed.
  InlineSpan _approveTooltip(BuildContext context, List<DraftRow> sure) =>
      TextSpan(
        text: [
          for (final r in sure)
            _arrows(
              context,
              '${laneDurationLabel(r.length.inMinutes)} → '
              '${_destination(context, r.destination!, client: true)}',
            ),
          context.tr('drafts_left_for_you'),
        ].join('\n'),
      );

  static String _arrows(BuildContext context, String text) =>
      pointArrows(text, rtl: Directionality.of(context) == TextDirection.rtl);

  /// "Homepage redesign", or "new task “Kickoff call”".
  String _destination(
    BuildContext context,
    TimesheetDestination to, {
    bool client = false,
  }) {
    final p = _model.placeOf(to);
    return [
      p.isNew
          ? context.tr('drafts_new_task_named', {'name': p.name})
          : p.name.isEmpty
          ? context.tr('task')
          : p.name,
      if (client && p.client.isNotEmpty) p.client,
      if (client && p.project.isNotEmpty) p.project,
    ].join(' · ');
  }

  Widget _recording(BuildContext context) {
    final t = context.inTheme;
    final recorder = widget.controls.recorder;
    final status = recorder.value;
    if (!status.isOn) return const SizedBox.shrink();
    final paused = status.mode == RecordingMode.paused;
    final until = status.pausedUntil?.toLocal();
    final since = status.since;
    final label = status.forReview
        ? [
            context.tr('paused'),
            context.tr('recording_review_to_resume'),
          ].join(' · ')
        : paused
        ? until == null
              ? context.tr('paused')
              : until.hour == 0 && until.minute == 0
              ? context.tr('recording_paused_until_tomorrow')
              : context.tr('recording_paused_until', {'time': _clock(until)})
        : [
            context.tr(recordingKey('recording_on_this_mac')),
            if (since != null)
              context.tr('recording_since', {'time': _clock(since)}),
          ].join(' · ');
    return Row(
      children: [
        if (paused)
          Icon(Icons.pause, size: 14, color: t.ink3)
        else
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: t.overdue, shape: BoxShape.circle),
          ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: t.ink3),
          ),
        ),
        RecordingPauseMenu(
          recorder: recorder,
          paused: paused,
          builder: (open) => OutlinedButton.icon(
            key: const Key('drafts_pause'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 36)),
            onPressed: open,
            icon: Icon(
              paused ? Icons.play_circle_outlined : Icons.pause,
              size: 16,
            ),
            label: Text(context.tr(recordingActionKey(status))),
          ),
        ),
      ],
    );
  }

  /// That this day's record is about to be deleted, else the first day's whose
  /// is.
  Widget? _going(BuildContext context) {
    final going = draftsGoing(context, _model, widget.backlog, widget.dayLabel);
    if (going == null) return null;
    final t = context.inTheme;
    return Padding(
      key: const Key('drafts_going'),
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Icon(Icons.auto_delete_outlined, size: 18, color: t.warning),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              going.text,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (going.other case final day? when widget.onShowDay != null)
            TextButton(
              key: const Key('drafts_going_review'),
              style: TextButton.styleFrom(minimumSize: const Size(64, 36)),
              onPressed: () {
                if (_settled()) widget.onShowDay!(day);
              },
              child: Text(context.tr('review')),
            ),
        ],
      ),
    );
  }

  /// Said in the warning tone: it is time billed twice.
  Widget _twiceLine(BuildContext context, List<TimeSpan> twice) {
    final t = context.inTheme;
    return Padding(
      key: const Key('drafts_logged_twice'),
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_outlined, size: 18, color: t.warningInk),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              draftsTwice(context, twice, military: widget.military),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          TextButton(
            key: const Key('drafts_logged_twice_dismiss'),
            style: TextButton.styleFrom(minimumSize: const Size(64, 36)),
            onPressed: _model.dismissLoggedTwice,
            child: Text(context.tr('dismiss')),
          ),
        ],
      ),
    );
  }

  Widget _receiptLine(BuildContext context, DraftsApproved receipt) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    final approved = receipt.outcome.approved;
    final names = {
      for (final d in approved) _destination(context, d.destination),
    };
    return Padding(
      key: const Key('drafts_receipt'),
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.check_circle, size: 18, color: t.paidInk),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr('drafts_approved', {
                    'count': '${approved.length}',
                    'duration': _length(receipt.outcome.saved),
                  }),
                  style: text.bodyMedium,
                ),
                Text(
                  names.join(', '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(color: t.ink3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  bool _switching = false;

  Future<void> _switchTo(DraftedElsewhere other) async {
    if (_switching || !_settled()) return;
    setState(() => _switching = true);
    try {
      await widget.onSwitchCompany?.call(other.companyId, other.company);
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  /// What waits in the user's other companies, a line each: its drafts are
  /// never in this list.
  List<Widget> _elsewhere(BuildContext context) {
    final t = context.inTheme;
    final all = _model.loaded && widget.onSwitchCompany != null
        ? _model.draftedElsewhere
        : const <DraftedElsewhere>[];
    return [
      for (final o in all)
        Container(
          key: ValueKey('drafts_elsewhere_${o.companyId}'),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: t.border)),
          ),
          padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  draftedForText(context, o),
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: t.ink2),
                ),
              ),
              // Keeps the keys while a dialog asks: a Cancel is back here.
              Opacity(
                opacity: _switching ? 0.35 : 1,
                child: _action(
                  context,
                  'drafts_switch',
                  () => _switchTo(o),
                  // There can be one for each company.
                  spoken: '${context.tr('drafts_switch')} ${o.company}',
                ),
              ),
            ],
          ),
        ),
    ];
  }

  /// What can be done with the ticked drafts; with none ticked, the keys.
  Widget? _foot(BuildContext context) {
    if (!_model.loaded || _model.rows.isEmpty) return null;
    final t = context.inTheme;
    final ticked = _model.tickedRows;
    if (ticked.isEmpty) {
      return switch (defaultTargetPlatform) {
        TargetPlatform.macOS ||
        TargetPlatform.windows ||
        TargetPlatform.linux => Container(
          key: const Key('drafts_keys'),
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 10),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: t.border)),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              for (final (keys, label) in [
                (['↑', '↓'], context.tr('navigate')),
                (['Space'], context.tr('select')),
                (['↵'], context.tr('open')),
                if (_model.sureRows.isNotEmpty)
                  (['⇧', '↵'], context.tr('approve')),
                (['1', '2'], context.tr('drafts_pick')),
                (['N'], context.tr('drafts_not_work')),
              ])
                KeyCapRow(keys: keys, label: label, dense: true),
            ],
          ),
        ),
        _ => null,
      };
    }
    final mayMerge = _model.mayMerge(ticked);
    final style = _small.copyWith(
      backgroundColor: WidgetStatePropertyAll(t.surface),
    );
    return Container(
      key: const Key('drafts_ticked'),
      color: t.accentSoft,
      padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                key: const Key('drafts_clear'),
                tooltip: context.tr('clear_selection'),
                icon: const Icon(Icons.close, size: 18),
                onPressed: _model.clearTicks,
              ),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    '${context.tr('count_selected', {'count': '${ticked.length}'})}'
                    ' · ${_length(ticked.expand((r) => r.spans))}',
                    style: TextStyle(fontWeight: FontWeight.w600, color: t.ink),
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Tooltip(
                  message: mayMerge ? '' : context.tr('drafts_merge_beside'),
                  child: OutlinedButton.icon(
                    key: const Key('drafts_merge'),
                    style: style,
                    onPressed: mayMerge
                        ? () {
                            if (_settled()) _model.merge(ticked);
                          }
                        : null,
                    icon: const Icon(Icons.call_merge, size: 16),
                    label: Text(context.tr('entries_merge')),
                  ),
                ),
                OutlinedButton(
                  key: const Key('drafts_assign_ticked'),
                  style: style,
                  onPressed: () => unawaited(_assignTicked()),
                  child: Text(context.tr('drafts_assign')),
                ),
                OutlinedButton(
                  key: const Key('drafts_not_work_ticked'),
                  style: style,
                  onPressed: () => unawaited(_notWork(ticked)),
                  child: Text(context.tr('drafts_not_work')),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _list(BuildContext context) {
    _order = const [];
    _prune();
    final failed = [
      if (_model.failed) ...[
        _note(context, 'drafts_failed'),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 16, 12),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const Key('drafts_retry'),
              onPressed: _model.retry,
              child: Text(context.tr('retry')),
            ),
          ),
        ),
      ],
    ];
    if (!_model.loaded) return failed;
    final rows = _model.rows;
    final clients = <String, List<DraftRow>>{};
    final check = <DraftRow>[];
    final unassigned = <DraftRow>[];
    for (final r in rows) {
      final to = r.destination;
      if (to == null) {
        unassigned.add(r);
      } else if (r.settled) {
        clients.putIfAbsent(_model.placeOf(to).clientId, () => []).add(r);
      } else {
        check.add(r);
      }
    }
    _order = [
      for (final r in [...clients.values.flattened, ...check, ...unassigned])
        r.key,
    ];
    return [
      // Drafted before, those stand.
      ...failed,
      if (_model.mayBeStale) _note(context, 'drafts_may_be_stale'),
      if (_model.loggedTwice case final twice when twice.isNotEmpty)
        _twiceLine(context, twice),
      if (rows.isEmpty)
        _note(
          context,
          _model.showsToday && widget.controls.recorder.value.isRecording
              ? 'drafts_none_yet'
              : 'drafts_none',
        ),
      for (final group in clients.values)
        ..._section(
          context,
          switch (_model.placeOf(group.first.destination!)) {
            DraftPlace(clientId: '') => context.tr('no_client'),
            // Not named on this device.
            DraftPlace(client: '') => context.tr('client'),
            final place => place.client,
          },
          group,
          _placedRow,
        ),
      if (check.isNotEmpty)
        ..._section(
          context,
          context.tr('drafts_check'),
          check,
          _checkRow,
          warn: true,
        ),
      if (unassigned.isNotEmpty)
        ..._section(
          context,
          context.tr('unassigned'),
          unassigned,
          _unassignedRow,
        ),
      if (_model.away.isNotEmpty)
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: (on) => _awayFocused = on,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _away(context, _model.away),
          ),
        ),
      if (_model.reviewed || _model.mayFinish) _dayDone(context),
    ];
  }

  /// "Done with this day", then what became of it, with its Undo: one button,
  /// so the keys stay where they were pressed.
  Widget _dayDone(BuildContext context) {
    final t = context.inTheme;
    final done = _model.reviewed;
    return Container(
      key: const Key('drafts_day_done'),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.border)),
      ),
      padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 8, 4),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Semantics(
            liveRegion: true,
            child: !done
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsetsDirectional.only(start: 8),
                    child: Text(
                      context.tr('drafts_day_reviewed'),
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: t.ink2),
                    ),
                  ),
          ),
          _action(
            context,
            done ? 'undo' : 'drafts_day_done',
            done ? _notDone : _finishDay,
            spoken: done
                ? '${context.tr('undo')} ${context.tr('drafts_day_reviewed')}'
                : null,
          ),
        ],
      ),
    );
  }

  Future<void> _finishDay() async {
    // The second click of a double one, the row above gone: or on the Undo.
    if (!_settled()) return;
    final toasts = widget.toasts;
    final notSaved =
        Localization.of(context)?.lookup('timeline_not_saved') ??
        'timeline_not_saved';
    try {
      await _model.finishDay();
    } catch (_) {
      toasts.error(notSaved);
    }
  }

  Future<void> _notDone() async {
    final day = _model.day;
    if (day == null || !_settled()) return;
    final toasts = widget.toasts;
    final notSaved =
        Localization.of(context)?.lookup('timeline_not_saved') ??
        'timeline_not_saved';
    if (!await _model.takeBackReview(_model.companyId, day)) {
      toasts.error(notSaved);
    }
  }

  Widget _note(BuildContext context, String key) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 16),
    child: Text(
      context.tr(key),
      style: Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(color: context.inTheme.ink3),
    ),
  );

  List<Widget> _section(
    BuildContext context,
    String title,
    List<DraftRow> rows,
    Widget Function(BuildContext context, DraftRow row) row, {
    bool warn = false,
  }) {
    final t = context.inTheme;
    final style = Theme.of(
      context,
    ).textTheme.labelMedium?.copyWith(color: warn ? t.warningInk : t.ink3);
    return [
      Divider(height: 1, color: t.border),
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 2),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                headingLevel: 3,
                child: Text(
                  title.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
            ),
            Text(_length(rows.expand((r) => r.spans)), style: style),
          ],
        ),
      ),
      for (final r in rows)
        MouseRegion(
          key: ValueKey('draft_${r.key}'),
          onEnter: (_) => _model.light(key: r.key),
          onExit: (_) => _model.light(),
          child: row(context, r),
        ),
      const SizedBox(height: 6),
    ];
  }

  /// The key that ticks with a click, as in a file list. Not Control on an
  /// Apple device: that is a right click, and VoiceOver's own key.
  static bool get _tickKeyHeld => switch (defaultTargetPlatform) {
    TargetPlatform.macOS ||
    TargetPlatform.iOS => HardwareKeyboard.instance.isMetaPressed,
    _ => HardwareKeyboard.instance.isControlPressed,
  };

  /// A row's own buttons, out of use while drafts are ticked. They keep their
  /// place, so ticking one moves nothing.
  static Widget _quiet(bool quiet, Widget child) => ExcludeFocus(
    excluding: quiet,
    child: IgnorePointer(
      ignoring: quiet,
      child: ExcludeSemantics(
        excluding: quiet,
        child: Opacity(opacity: quiet ? 0.35 : 1, child: child),
      ),
    ),
  );

  Widget _row(
    BuildContext context,
    DraftRow r, {
    required String title,
    required String detail,
    required Color level,
    required IconData bars,
    Widget? trailing,
    List<Widget> actions = const [],
  }) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    final open = _model.opened == r.key;
    final ticked = _model.isTicked(r);
    final selecting = _model.tickedRows.isNotEmpty;
    final range = _range(r.spans.first.start, r.spans.last.end);
    final length = laneDurationLabel(r.length.inMinutes);
    // Large text: the times go under the name, which keeps its width.
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 13;
    final small = text.bodySmall?.copyWith(color: t.ink3);
    final row = Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 24,
            height: 22,
            child: ValueListenableBuilder(
              valueListenable: _model.lit,
              // A box to tick while pointed at, and on all once one is.
              builder: (context, lit, bars) =>
                  selecting || (!open && lit.key == r.key)
                  ? ExcludeFocus(
                      child: Checkbox(
                        key: ValueKey('drafts_tick_${r.key}'),
                        semanticLabel: '${context.tr('select')} · $title',
                        value: ticked,
                        onChanged: (_) {
                          _tick(r);
                          // For N, Space and Esc, as a click on the row.
                          _nodes[r.key]?.requestFocus();
                        },
                        activeColor: t.accentInk,
                        checkColor: t.surface,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: const VisualDensity(
                          horizontal: -4,
                          vertical: -4,
                        ),
                      ),
                    )
                  : bars!,
              // Said in words by the row's section.
              child: ExcludeSemantics(
                child: Center(
                  child: Stack(
                    children: [
                      Icon(
                        Icons.signal_cellular_alt,
                        size: 16,
                        color: t.borderStrong,
                      ),
                      Icon(bars, size: 16, color: level),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: stacked ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                if (detail.isNotEmpty)
                  Text(
                    detail,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: small,
                  ),
                if (stacked) LtrText('$length · $range', style: small),
              ],
            ),
          ),
          if (!stacked) ...[
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                LtrText(
                  length,
                  style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                LtrText(range, style: small),
              ],
            ),
          ],
          const SizedBox(width: 8),
        ],
      ),
    );
    // The row's focus, which a click takes too, so the keys work from there on.
    final node = _nodes.putIfAbsent(r.key, FocusNode.new);
    final tail = open ? null : trailing;
    final shown = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: open || ticked ? t.accentSoft : Colors.transparent,
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  expanded: open,
                  selected: ticked,
                  // Once one is ticked a tap ticks.
                  customSemanticsActions: {
                    if (!selecting)
                      CustomSemanticsAction(label: context.tr('select')): () =>
                          _model.tick(r),
                  },
                  child: _Keys(
                    keys: {
                      const SingleActivator(
                        LogicalKeyboardKey.enter,
                        includeRepeats: false,
                      ): () =>
                          _enter(r),
                      // A held key's repeats, or they press the row itself
                      // and close what the first one opened.
                      const SingleActivator(LogicalKeyboardKey.enter): () {},
                      const SingleActivator(
                        LogicalKeyboardKey.space,
                        includeRepeats: false,
                      ): () =>
                          _model.tick(r),
                      const SingleActivator(LogicalKeyboardKey.space): () {},
                    },
                    child: InkWell(
                      key: ValueKey('drafts_row_${r.key}'),
                      focusNode: node,
                      onTap: () {
                        node.requestFocus();
                        if (selecting || _tickKeyHeld) {
                          _tick(r);
                          return;
                        }
                        if (_opening != null) return;
                        _opening = Timer(
                          kDoubleTapTimeout,
                          () => _opening = null,
                        );
                        _model.open(open ? null : r.key);
                      },
                      // Ink over the tint of an open row reads as grey.
                      hoverColor: open ? Colors.transparent : null,
                      focusColor: open
                          ? t.accentInk.withValues(alpha: 0.12)
                          : null,
                      splashColor: open ? Colors.transparent : null,
                      highlightColor: open ? Colors.transparent : null,
                      child: row,
                    ),
                  ),
                ),
              ),
              if (tail != null) ...[
                _quiet(selecting, tail),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        if (actions.isNotEmpty && !open)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(40, 0, 8, 8),
            child: _quiet(
              selecting,
              Wrap(spacing: 8, runSpacing: 6, children: actions),
            ),
          ),
        if (open) _details(context, r),
      ],
    );
    // Always there, so opening a row never moves it in the tree and the
    // focus stays.
    return _Keys(
      keys: _rowKeys(r),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (on) {
          if (on) {
            _at = r.key;
          } else if (_at == r.key) {
            _at = null;
          }
        },
        child: shown,
      ),
    );
  }

  /// The opened draft (design C2): where its time could go and why, what it is
  /// made of, and everything that can be done with it.
  Widget _details(BuildContext context, DraftRow r) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    final small = text.bodySmall?.copyWith(color: t.ink3);
    final to = r.destination;
    // The user's own pick, where it is none of the candidates.
    final other =
        r.chosen && !r.candidates.any((c) => _samePlace(r, c.destination, to!));
    final main = r.draft.evidence.first;
    final named = main.eventTitle.isNotEmpty ? main.eventTitle : main.title;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 8, 8),
      child: Material(
        color: t.surfaceAlt,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: t.border),
          borderRadius: BorderRadius.circular(InRadii.r2),
        ),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, c) in r.candidates.take(5).indexed)
                _choice(
                  context,
                  key: 'drafts_candidate_$i',
                  selected:
                      to != null && !other && _samePlace(r, c.destination, to),
                  title: _candidateName(context, c.destination),
                  detail: _why(context, c.reason),
                  onTap: () => _pick(r, c.destination),
                ),
              if (other)
                _choice(
                  context,
                  key: 'drafts_candidate_own',
                  selected: true,
                  title: _candidateName(context, to!),
                  detail: context.tr('drafts_why_you'),
                  onTap: () => unawaited(_assign(r)),
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const Key('drafts_another'),
                  style: TextButton.styleFrom(foregroundColor: t.accentInk),
                  onPressed: () => unawaited(_assign(r)),
                  icon: const Icon(Icons.search, size: 18),
                  label: Text(context.tr('drafts_another')),
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(8, 6, 8, 4),
                child: Text(
                  '${context.tr('drafts_why').toUpperCase()} · '
                  '${laneDurationLabel(r.draft.length.inMinutes)}',
                  style: text.labelMedium?.copyWith(color: t.ink3),
                ),
              ),
              for (final e in r.draft.evidence)
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(8, 2, 8, 2),
                  child: Row(
                    children: [
                      Icon(
                        e.eventKey.isEmpty
                            ? Icons.web_asset
                            : Icons.event_outlined,
                        size: 16,
                        color: t.ink3,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          [
                            if (e.appName.isNotEmpty) e.appName,
                            if (e.eventTitle.isNotEmpty)
                              e.eventTitle
                            else if (e.title.isNotEmpty)
                              e.title,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall?.copyWith(color: t.ink),
                        ),
                      ),
                      const SizedBox(width: 8),
                      LtrText(
                        laneDurationLabel(e.length.inMinutes),
                        style: small,
                      ),
                    ],
                  ),
                ),
              if (r.chosen && named.isNotEmpty)
                CheckboxListTile(
                  key: const Key('drafts_remember'),
                  value: r.remember,
                  onChanged: (v) => _model.setRemember(r, v ?? true),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  activeColor: t.accentInk,
                  title: Text(
                    context.tr('drafts_next_time', {
                      'name': named,
                      'place': _candidateName(context, to!),
                    }),
                  ),
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  OutlinedButton.icon(
                    key: const Key('drafts_split'),
                    style: _small,
                    onPressed: () => unawaited(_split(r)),
                    icon: const Icon(Icons.call_split, size: 16),
                    label: Text(context.tr('entries_split')),
                  ),
                  OutlinedButton(
                    key: const Key('drafts_open_not_work'),
                    style: _small,
                    onPressed: () => unawaited(_notWork([r])),
                    child: Text(context.tr('drafts_not_work')),
                  ),
                  FilledButton(
                    key: const Key('drafts_open_approve'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(64, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      side: BorderSide(color: t.borderStrong),
                    ),
                    onPressed: r.ready && !_model.approving
                        ? () => unawaited(_approve([r]))
                        : null,
                    child: Text(context.tr('approve')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Whether [r]'s place is its candidate [offered]: one for a new task not
  /// named yet takes the draft's own name.
  static bool _samePlace(
    DraftRow r,
    TimesheetDestination offered,
    TimesheetDestination to,
  ) => switch ((offered, to)) {
    (NewTaskDestination a, NewTaskDestination b) =>
      a.clientId == b.clientId &&
          a.projectId == b.projectId &&
          (a.name.trim().isEmpty ? r.draft.suggestedName : a.name).trim() ==
              b.name.trim(),
    _ => offered == to,
  };

  /// "Initech · Brand refresh", and the task where it is an existing one.
  String _candidateName(BuildContext context, TimesheetDestination to) {
    final p = _model.placeOf(to);
    return [
      if (!p.isNew) p.name.isEmpty ? context.tr('task') : p.name,
      if (p.client.isNotEmpty) p.client,
      if (p.project.isNotEmpty) p.project,
      if (p.isNew)
        p.name.isEmpty
            ? context.tr('drafts_new_task')
            : _destination(context, to),
    ].join(' · ');
  }

  String _why(BuildContext context, DraftReason reason) =>
      switch (reason.tier) {
        MatchTier.rule => context.tr('drafts_why_rule'),
        MatchTier.learned => context.tr('drafts_why_learned'),
        MatchTier.name || MatchTier.domain => context.tr('drafts_why_name', {
          'name': reason.matched,
        }),
        MatchTier.history => context.tr('drafts_why_history'),
      };

  Widget _choice(
    BuildContext context, {
    required String key,
    required bool selected,
    required String title,
    required String detail,
    required VoidCallback onTap,
  }) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        checked: selected,
        child: Material(
          color: selected ? t.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(InRadii.r1),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: Key(key),
            onTap: onTap,
            hoverColor: selected ? Colors.transparent : null,
            splashColor: selected ? Colors.transparent : null,
            highlightColor: selected ? Colors.transparent : null,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Icon(
                    selected
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    size: 20,
                    color: selected ? t.accentInk : t.ink3,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: text.bodyMedium),
                        Text(
                          detail,
                          style: text.bodySmall?.copyWith(color: t.ink3),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _placedRow(BuildContext context, DraftRow r) {
    final t = context.inTheme;
    final place = _model.placeOf(r.destination!);
    final what = draftSubject(r);
    final title = place.name.isEmpty ? what : place.name;
    final apps = draftApps(r);
    return _row(
      context,
      r,
      title: title,
      detail: [
        _arrows(
          context,
          '→ ${place.isNew ? context.tr('drafts_new_task') : _destination(context, r.destination!)}',
        ),
        if (place.project.isNotEmpty) place.project,
        if (apps.isNotEmpty) apps,
      ].join(' · '),
      level: t.paidInk,
      bars: Icons.signal_cellular_alt,
      trailing: r.ready
          ? IconButton.outlined(
              key: ValueKey('drafts_approve_${r.key}'),
              tooltip: '${context.tr('approve')} · $title',
              style: IconButton.styleFrom(
                side: BorderSide(color: t.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(InRadii.r2),
                ),
              ),
              icon: const Icon(Icons.check, size: 18),
              onPressed: _model.approving
                  ? null
                  : () => unawaited(_approve([r])),
            )
          : null,
      actions: [
        // A new task still to be named, or that the user may not make.
        if (!r.ready) _action(context, 'drafts_assign', () => _assign(r)),
      ],
    );
  }

  /// "May already be logged on “Front desk” · 9:00 – 9:30 AM".
  String? _maybeLogged(BuildContext context, DraftRow r) =>
      switch (r.maybeLogged) {
        null => null,
        final maybe => [
          context.tr('drafts_maybe_logged', {
            'task': maybe.task.isEmpty ? context.tr('task') : maybe.task,
          }),
          for (final s in maybe.spans) _range(s.start, s.end),
        ].join(' · '),
      };

  Widget? _alreadyLogged(BuildContext context, DraftRow r) =>
      r.maybeLogged == null
      ? null
      : _action(
          context,
          'drafts_already_logged',
          () => _notWork([r], logged: true),
          key: ValueKey('drafts_already_logged_${r.key}'),
        );

  Widget _checkRow(BuildContext context, DraftRow r) {
    final offered = r.candidates.take(3).toList();
    final places = [for (final c in offered) _model.placeOf(c.destination)];
    // By client, unless two of them are the same client's.
    final byClient =
        places.every((p) => p.client.isNotEmpty) &&
        {for (final p in places) p.clientId}.length == places.length;
    final names = [
      for (final p in places)
        byClient
            ? p.client
            // Two new tasks differ by their project, not by their name.
            : p.isNew && p.project.isNotEmpty
            ? p.project
            : p.name.isNotEmpty
            ? p.name
            : p.client.isNotEmpty
            ? p.client
            : context.tr('task'),
    ];
    return _row(
      context,
      r,
      title: draftSubject(r),
      detail:
          _maybeLogged(context, r) ??
          (r.alsoFor.isEmpty
              ? draftApps(r)
              : context.tr('drafts_could_be_for', {
                  'companies': [
                    _model.companyName,
                    for (final o in r.alsoFor) o.company,
                  ].where((n) => n.isNotEmpty).join(', '),
                })),
      level: context.inTheme.warningInk,
      bars: Icons.signal_cellular_alt_2_bar,
      actions: [
        for (final (i, c) in offered.indexed)
          OutlinedButton(
            key: ValueKey('drafts_pick_${r.key}_$i'),
            style: _small,
            onPressed: () => _pick(r, c.destination),
            child: Text(names[i], maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ?_alreadyLogged(context, r),
        // Theirs is said there: it waits to be checked in both.
        if (widget.onSwitchCompany != null)
          for (final o in r.alsoFor)
            _action(
              context,
              'drafts_switch',
              () => _switchTo(o),
              key: ValueKey('drafts_also_${r.key}_${o.companyId}'),
              named: '${context.tr('drafts_switch')} · ${o.company}',
            ),
        _action(context, 'drafts_other', () => _assign(r)),
      ],
    );
  }

  Widget _unassignedRow(BuildContext context, DraftRow r) => _row(
    context,
    r,
    title: draftSubject(r),
    detail: _maybeLogged(context, r) ?? context.tr('drafts_no_match'),
    level: context.inTheme.ink3,
    bars: Icons.signal_cellular_alt_1_bar,
    actions: [
      OutlinedButton(
        key: ValueKey('drafts_assign_${r.key}'),
        style: _small,
        onPressed: () => unawaited(_assign(r)),
        child: Text(context.tr('drafts_assign')),
      ),
      OutlinedButton(
        key: ValueKey('drafts_not_work_${r.key}'),
        style: _small,
        onPressed: () => unawaited(_notWork([r])),
        child: Text(context.tr('drafts_not_work')),
      ),
      ?_alreadyLogged(context, r),
    ],
  );

  static final _small = OutlinedButton.styleFrom(
    minimumSize: const Size(48, 34),
    padding: const EdgeInsets.symmetric(horizontal: 12),
  );

  Widget _action(
    BuildContext context,
    String label,
    Future<void> Function() onPressed, {
    Key? key,
    String? named,
    String? spoken,
  }) => TextButton(
    key: key,
    style: TextButton.styleFrom(
      minimumSize: const Size(48, 34),
      foregroundColor: context.inTheme.accentInk,
    ),
    onPressed: () => unawaited(onPressed()),
    child: Text(named ?? context.tr(label), semanticsLabel: spoken),
  );

  List<Widget> _away(BuildContext context, List<AwaySpan> away) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    final style = text.labelMedium?.copyWith(color: t.ink3);
    final total = laneDurationLabel(
      away.fold(Duration.zero, (sum, a) => sum + a.length).inMinutes,
    );
    return [
      Divider(height: 1, color: t.border),
      Material(
        type: MaterialType.transparency,
        child: Semantics(
          button: true,
          expanded: _awayOpen,
          child: InkWell(
            key: const Key('drafts_away'),
            focusNode: _awayNode,
            onTap: () => setState(() => _awayOpen = !_awayOpen),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 12, 10),
              child: Row(
                children: [
                  Icon(Icons.hourglass_empty, size: 16, color: t.ink3),
                  const SizedBox(width: 8),
                  Text(context.tr('drafts_away').toUpperCase(), style: style),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.tr('drafts_away_not_counted', {
                        'duration': total,
                      }),
                      textAlign: TextAlign.end,
                      style: text.bodySmall?.copyWith(color: t.ink3),
                    ),
                  ),
                  Icon(
                    _awayOpen ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: t.ink3,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      if (_awayOpen)
        for (final a in away)
          Padding(
            key: ValueKey('away_${a.start.millisecondsSinceEpoch}'),
            padding: const EdgeInsetsDirectional.fromSTEB(40, 0, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    [
                      ltrValue(context, _range(a.start, a.end)),
                      laneDurationLabel(a.length.inMinutes),
                      if (a.event case final e? when e.title.isNotEmpty)
                        e.title,
                    ].join(' · '),
                    style: text.bodySmall?.copyWith(color: t.ink2),
                  ),
                ),
                _quiet(
                  _model.tickedRows.isNotEmpty || _model.approving,
                  _action(
                    context,
                    'drafts_add_as',
                    () => _addAway(a),
                    // There is one for each time.
                    spoken: '${context.tr('drafts_add_as')} ${_when(a)}',
                  ),
                ),
              ],
            ),
          ),
    ];
  }
}

/// Single-key shortcuts for what has the focus inside [child]: quiet while the
/// G leader waits for its second key.
class _Keys extends StatelessWidget {
  const _Keys({required this.keys, required this.child});

  final Map<ShortcutActivator, VoidCallback> keys;
  final Widget child;

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: {
      for (final MapEntry(:key, :value) in keys.entries)
        key: VoidCallbackIntent(value),
    },
    child: Actions(
      actions: {
        VoidCallbackIntent: GuardedShortcutAction<VoidCallbackIntent>(
          onInvoke: (intent) {
            intent.callback();
            return null;
          },
        ),
      },
      child: child,
    ),
  );
}
