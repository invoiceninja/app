import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/auto_timesheets_controls.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/repositories/task_repository.dart'
    show TimeLogReplaceResult;
import 'package:admin/domain/tasks/activity_recording.dart';
import 'package:admin/domain/tasks/timeline_lane.dart' show kLaneSnapMinutes;
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/text_input_focus.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/expense_lines_choice.dart'
    show ltrValue, pointArrows;
import 'package:admin/ui/features/shell/widgets/recording_sidebar_row.dart'
    show RecordingPauseMenu;
import 'package:admin/ui/features/tasks/auto_timesheets/lane_drafts.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_drafts_model.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart'
    show laneDurationLabel;
import 'package:admin/utils/formatting.dart' show formatTimeOfDay;

/// Asks when to split [row]; null when cancelled.
typedef AskSplit =
    Future<DateTime?> Function(BuildContext context, DraftRow row);

/// Asks where [row]'s time goes; null when cancelled.
typedef AskDestination =
    Future<TimesheetDestination?> Function(BuildContext context, DraftRow row);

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
    this.military = false,
  });

  final TimesheetDraftsModel model;
  final AutoTimesheetsControls controls;
  final ToastController toasts;
  final AskDestination askDestination;
  final AskSplit askSplit;
  final bool military;

  @override
  State<DraftsColumn> createState() => _DraftsColumnState();
}

class _DraftsColumnState extends State<DraftsColumn> {
  bool _awayOpen = false;

  /// The opened row's place on the screen, for one opened on the timeline.
  BuildContext? _openRow;

  /// Just after a row left, when the next one is under the pointer: the second
  /// click of a double-click is not meant for it.
  Timer? _settling;

  /// Just after a click opened a row: the second click of a double-click
  /// does not close it.
  Timer? _opening;

  @override
  void initState() {
    super.initState();
    _model.addListener(_onModel);
  }

  @override
  void didUpdateWidget(DraftsColumn old) {
    super.didUpdateWidget(old);
    if (identical(old.model, widget.model)) return;
    old.model.removeListener(_onModel);
    _model.addListener(_onModel);
  }

  /// A draft opened on the timeline: its row in view, with the focus.
  void _onModel() {
    if (!_model.takeReveal()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _openRow;
      if (!mounted || row == null || !row.mounted) return;
      Focus.of(row).requestFocus();
      for (final policy in [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        unawaited(Scrollable.ensureVisible(row, alignmentPolicy: policy));
      }
    });
  }

  @override
  void dispose() {
    _model.removeListener(_onModel);
    // Not while the tree is being taken down.
    scheduleMicrotask(_model.light);
    _settling?.cancel();
    _opening?.cancel();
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

  /// "9:30 – 10:00 AM": AM or PM once where both ends share it.
  String _range(DateTime a, DateTime b) {
    final from = _clock(a);
    final to = _clock(b);
    final half = from.lastIndexOf(' ');
    final same = half > 0 && to.endsWith(from.substring(half));
    return '${same ? from.substring(0, half) : from} – $to';
  }

  static String _length(Iterable<TimeSpan> spans) => laneDurationLabel(
    spans
        .fold(Duration.zero, (sum, s) => sum + s.end.difference(s.start))
        .inMinutes,
  );

  /// [byKey]: from the keyboard, where nothing moves under a pointer.
  Future<void> _approve(List<DraftRow> rows, {bool byKey = false}) async {
    if (!byKey && !_settled()) return;
    // What was pointed at goes, and says nothing as it does.
    _model.light();
    final l10n = Localization.of(context);
    String tr(String key, [Map<String, String>? p]) =>
        l10n?.lookup(key, p) ?? key;
    final toasts = widget.toasts;
    final model = _model;
    final DraftsApproved? done;
    try {
      done = await model.approve(rows);
    } catch (_) {
      toasts.error(tr('timeline_not_saved'));
      return;
    }
    if (done == null) return;
    final approval = done;
    final approved = approval.outcome.approved;
    // Entries, as the task will show them: a draft with a break is two.
    final entries = approval.outcome.changes.expand((c) => c.entries).length;
    if (approved.isNotEmpty) {
      toasts.success(
        tr(entries == 1 ? 'drafts_added_one' : 'drafts_added', {
          'count': '$entries',
          'duration': _length(approved.expand((d) => d.spans)),
        }),
        action: NotifyAction(tr('undo'), undo: true, () async {
          if (!await model.undo(approval)) {
            toasts.error(tr('drafts_undo_partly'));
          }
        }),
      );
    }
    final refused = approval.outcome.refused;
    if (refused.isEmpty) return;
    // Nobody's rule refused it: the save itself failed.
    refused.any((d) => d.why == null || d.why == TimeLogReplaceResult.invalid)
        ? toasts.error(tr('timeline_not_saved'))
        : toasts.info(tr('drafts_some_refused'));
  }

  /// Puts [row] on one of its places: it moves to that client's drafts.
  void _pick(DraftRow row, TimesheetDestination to, {bool byKey = false}) {
    if (byKey || _settled()) _model.assign(row, to);
  }

  Future<void> _notWork(DraftRow row, {bool byKey = false}) async {
    if (!byKey && !_settled()) return;
    final l10n = Localization.of(context);
    String tr(String key) => l10n?.lookup(key) ?? key;
    final toasts = widget.toasts;
    final undo = await _model.markNotWork([row]);
    toasts.success(
      tr('drafts_marked_not_work'),
      action: NotifyAction(tr('undo'), undo: true, () => unawaited(undo())),
    );
  }

  Future<void> _assign(DraftRow row) async {
    final to = await widget.askDestination(context, row);
    if (to != null) _model.assign(row, to);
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
    if (_model.opened != row.key) {
      _model.open(row.key);
    } else if (row.ready && !_model.approving) {
      unawaited(_approve([row], byKey: true));
    }
  }

  @override
  Widget build(BuildContext context) => _Keys(
    keys: {
      const SingleActivator(
        LogicalKeyboardKey.enter,
        shift: true,
        includeRepeats: false,
      ): () {
        final sure = _model.sureRows;
        if (sure.isNotEmpty && !_model.approving) {
          unawaited(_approve(sure, byKey: true));
        }
      },
    },
    child: _body(context),
  );

  /// What the keys do while the focus is in the opened draft [r].
  Map<ShortcutActivator, VoidCallback> _openKeys(DraftRow r) => {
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
    const SingleActivator(LogicalKeyboardKey.keyN, includeRepeats: false): () =>
        unawaited(_notWork(r, byKey: true)),
    // As an entry's end on the timeline.
    for (final (key, by) in const [
      (LogicalKeyboardKey.arrowDown, kLaneSnapMinutes),
      (LogicalKeyboardKey.arrowUp, -kLaneSnapMinutes),
    ])
      SingleActivator(key, shift: true): () =>
          _model.resize(r, end: r.spans.last.end.add(Duration(minutes: by))),
  };

  Widget _body(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_model, widget.controls.recorder]),
      builder: (context, _) {
        final t = context.inTheme;
        return Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: t.surface,
            border: Border.all(color: t.border),
            borderRadius: BorderRadius.circular(InRadii.r2),
          ),
          child: LayoutBuilder(
            builder: (context, c) {
              final top = _top(context);
              final list = _list(context);
              // Too short to keep the top in place: it all scrolls.
              if (c.maxHeight <
                  MediaQuery.textScalerOf(context).scale(1) * 400) {
                return SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [top, ...list],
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
                ],
              );
            },
          ),
        );
      },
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
              Semantics(
                header: true,
                headingLevel: 2,
                child: Text(context.tr('drafts'), style: text.titleMedium),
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
                onPressed: () =>
                    context.go('/settings/device_settings/time_tracking'),
              ),
            ],
          ),
          _recording(context),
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
                onPressed: _model.approving
                    ? null
                    : () => unawaited(_approve(sure)),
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
    final label = paused
        ? until == null
              ? context.tr('paused')
              : until.hour == 0 && until.minute == 0
              ? context.tr('recording_paused_until_tomorrow')
              : context.tr('recording_paused_until', {'time': _clock(until)})
        : [
            context.tr('recording_on_this_mac'),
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
            label: Text(context.tr(paused ? 'resume' : 'pause')),
          ),
        ),
      ],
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
                    'duration': _length(approved.expand((d) => d.spans)),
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

  List<Widget> _list(BuildContext context) {
    if (_model.failed) {
      return [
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
      ];
    }
    if (!_model.loaded) return const [];
    final rows = _model.rows;
    final clients = <String, List<DraftRow>>{};
    final check = <DraftRow>[];
    final unassigned = <DraftRow>[];
    for (final r in rows) {
      final to = r.destination;
      if (to == null) {
        unassigned.add(r);
      } else if (r.chosen || r.draft.confidence == DraftConfidence.sure) {
        clients.putIfAbsent(_model.placeOf(to).clientId, () => []).add(r);
      } else {
        check.add(r);
      }
    }
    return [
      if (rows.isEmpty) _note(context, 'drafts_none'),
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
      if (_model.away.isNotEmpty) ..._away(context, _model.away),
    ];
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
    final range = _range(r.spans.first.start, r.spans.last.end);
    final length = laneDurationLabel(r.length.inMinutes);
    // Large text: the times go under the name, which keeps its width.
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 13;
    final small = text.bodySmall?.copyWith(color: t.ink3);
    final row = Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 3),
            // Said in words by the row's section.
            child: ExcludeSemantics(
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
          const SizedBox(width: 8),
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
    // Its own context: the row's focus, which a click takes too, so the keys
    // work from there on.
    late BuildContext inside;
    final tail = open ? null : trailing;
    final shown = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: open ? t.accentSoft : Colors.transparent,
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  expanded: open,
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
                    },
                    child: InkWell(
                      key: ValueKey('drafts_row_${r.key}'),
                      onTap: () {
                        Focus.of(inside).requestFocus();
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
                      child: Builder(
                        builder: (context) {
                          inside = context;
                          if (open) _openRow = context;
                          return row;
                        },
                      ),
                    ),
                  ),
                ),
              ),
              if (tail != null) ...[tail, const SizedBox(width: 8)],
            ],
          ),
        ),
        if (actions.isNotEmpty && !open)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(40, 0, 8, 8),
            child: Wrap(spacing: 8, runSpacing: 6, children: actions),
          ),
        if (open) _details(context, r),
      ],
    );
    // Always there, so opening a row never moves it in the tree and the
    // focus stays.
    return _Keys(keys: open ? _openKeys(r) : const {}, child: shown);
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
                    onPressed: () => unawaited(_notWork(r)),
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
      detail: draftApps(r),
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
        _action(context, 'drafts_other', () => _assign(r)),
      ],
    );
  }

  Widget _unassignedRow(BuildContext context, DraftRow r) => _row(
    context,
    r,
    title: draftSubject(r),
    detail: context.tr('drafts_no_match'),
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
        onPressed: () => unawaited(_notWork(r)),
        child: Text(context.tr('drafts_not_work')),
      ),
    ],
  );

  static final _small = OutlinedButton.styleFrom(
    minimumSize: const Size(48, 34),
    padding: const EdgeInsets.symmetric(horizontal: 12),
  );

  Widget _action(
    BuildContext context,
    String key,
    Future<void> Function() onPressed,
  ) => TextButton(
    style: TextButton.styleFrom(
      minimumSize: const Size(48, 34),
      foregroundColor: context.inTheme.accentInk,
    ),
    onPressed: () => unawaited(onPressed()),
    child: Text(context.tr(key)),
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
            padding: const EdgeInsetsDirectional.fromSTEB(40, 2, 16, 8),
            child: Text(
              [
                ltrValue(context, _range(a.start, a.end)),
                laneDurationLabel(a.length.inMinutes),
                if (a.event case final e? when e.title.isNotEmpty) e.title,
              ].join(' · '),
              style: text.bodySmall?.copyWith(color: t.ink2),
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
