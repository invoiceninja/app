import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart' show kDraftMinLength;
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/dashed_outline.dart';

/// How sure a draft is of its place, or time away from the keyboard.
enum LaneDraftKind { sure, check, unassigned, away }

/// Time recorded and not logged, on the lane.
class LaneDraft {
  const LaneDraft({
    required this.key,
    required this.day,
    required this.startMinute,
    required this.endMinute,
    required this.title,
    required this.kind,
    required this.lengthOf,
    this.detail = '',
    this.lit = false,
    this.open = false,
    this.earliest = 0,
    this.latest = kLaneMinutes,
    this.lastStart = kLaneMinutes,
    this.firstEnd = 0,
    this.onOpen,
    this.onResize,
  });

  final int key;
  final Date day;
  final int startMinute;
  final int endMinute;
  final String title;
  final String detail;
  final LaneDraftKind kind;

  /// Minutes it would log from a start to an end, its breaks left out.
  final int Function(int start, int end) lengthOf;

  /// Pointed at in the Drafts column.
  final bool lit;

  /// Opened there: it has grips.
  final bool open;

  /// How far its ends may go: to what is logged or drafted beside it, and now.
  final int earliest;
  final int latest;

  /// How near they may come to each other: something recorded stays in it.
  final int lastStart;
  final int firstEnd;

  final VoidCallback? onOpen;

  /// Moves an end; the one left out stays exactly where it is.
  final void Function({int? start, int? end})? onResize;
}

/// [draft] in its gap: a faint outline with its text at full contrast, lit
/// while pointed at, with a grip on each end once opened.
class LaneDraftView extends StatefulWidget {
  const LaneDraftView({
    super.key,
    required this.draft,
    required this.start,
    required this.width,
    required this.hourHeight,
    required this.times,
  });

  final LaneDraft draft;

  /// From the lane's start edge.
  final double start;
  final double width;
  final double hourHeight;

  /// "9:30 – 10:00 AM · 30m".
  final String Function(int start, int end, int length) times;

  @override
  State<LaneDraftView> createState() => _LaneDraftViewState();
}

class _LaneDraftViewState extends State<LaneDraftView> {
  /// Room around an open draft for its grips.
  static const double _grip = 5;

  bool _hover = false;
  bool _focus = false;

  /// The ends while one is dragged.
  ({int start, int end})? _drag;
  double _dragFrom = 0;

  double _y(int minute) => minute / 60 * widget.hourHeight;

  void _move(double globalY, {required bool top}) {
    final d = widget.draft;
    final step = HardwareKeyboard.instance.isAltPressed ? 1 : kLaneSnapMinutes;
    final edge = top ? d.startMinute : d.endMinute;
    final to = edge + ((globalY - _dragFrom) / widget.hourHeight * 60).round();
    // Within half a step it stays put, as an entry's edge does.
    final at = (to - edge).abs() * 2 < step ? edge : snapMinute(to, step: step);
    final least = kDraftMinLength.inMinutes;
    setState(() {
      if (top) {
        final from = math.min(d.earliest, d.startMinute);
        final last = math.min(d.lastStart, d.endMinute - least);
        _drag = (start: at.clamp(from, math.max(from, last)), end: d.endMinute);
      } else {
        final until = math.max(d.latest, d.endMinute);
        final first = math.max(d.firstEnd, d.startMinute + least);
        _drag = (
          start: d.startMinute,
          end: at.clamp(math.min(until, first), until),
        );
      }
    });
  }

  void _drop() {
    final d = widget.draft;
    final to = _drag;
    setState(() => _drag = null);
    if (to == null) return;
    if (to.start != d.startMinute) {
      d.onResize?.call(start: to.start);
    } else if (to.end != d.endMinute) {
      d.onResize?.call(end: to.end);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.draft;
    final from = _drag?.start ?? d.startMinute;
    final to = _drag?.end ?? d.endMinute;
    final height = math.max(_y(to) - _y(from), 12.0);
    final grips = d.open && d.onResize != null;
    final around = grips ? _grip : 0.0;
    final times = widget.times(from, to, d.lengthOf(from, to));
    final face = _face(context, times, height - 2);
    return PositionedDirectional(
      start: widget.start,
      top: _y(from) + 1 - around,
      width: widget.width,
      height: height - 2 + around * 2,
      child: Stack(
        children: [
          Positioned.fill(
            top: around,
            bottom: around,
            child: d.onOpen == null
                // Nothing to open: a click there draws an entry.
                ? IgnorePointer(child: face)
                : _button(context, face, times),
          ),
          if (grips) ...[_edge(top: true), _edge(top: false)],
        ],
      ),
    );
  }

  Widget _button(BuildContext context, Widget face, String times) {
    final d = widget.draft;
    void nudge(int by) => d.onResize?.call(end: d.endMinute + by);
    return Semantics(
      container: true,
      button: true,
      selected: d.open,
      label: [
        context.tr('draft'),
        d.title,
        if (d.detail.isNotEmpty) d.detail,
        times,
      ].join(' · '),
      onTap: d.onOpen,
      customSemanticsActions: {
        if (d.open && d.onResize != null) ...{
          CustomSemanticsAction(
            label: context.tr('timeline_make_longer'),
          ): () =>
              nudge(kLaneSnapMinutes),
          CustomSemanticsAction(
            label: context.tr('timeline_make_shorter'),
          ): () =>
              nudge(-kLaneSnapMinutes),
        },
      },
      child: ExcludeSemantics(
        child: Focus(
          onFocusChange: (v) => setState(() => _focus = v),
          onKeyEvent: (_, event) {
            if (event is! KeyDownEvent ||
                (event.logicalKey != LogicalKeyboardKey.enter &&
                    event.logicalKey != LogicalKeyboardKey.space)) {
              return KeyEventResult.ignored;
            }
            d.onOpen!();
            return KeyEventResult.handled;
          },
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hover = true),
            onExit: (_) => setState(() => _hover = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: d.onOpen,
              child: face,
            ),
          ),
        ),
      ),
    );
  }

  Widget _face(BuildContext context, String times, double height) {
    final t = context.inTheme;
    final d = widget.draft;
    final on = d.lit || d.open || _hover || _focus;
    final line = switch (d.kind) {
      LaneDraftKind.sure => t.accentInk,
      LaneDraftKind.check => t.warningInk,
      _ => t.ink3,
    };
    final sub = TextStyle(fontSize: 12, height: 1.2, color: t.ink2);
    final scaler = MediaQuery.textScalerOf(context);
    final row = scaler.scale(13) * 1.2;
    final two = height >= row + scaler.scale(12) * 1.2 + 13;
    final title = Row(
      children: [
        if (d.kind == LaneDraftKind.away) ...[
          Icon(Icons.hourglass_empty, size: 14, color: t.ink3),
          const SizedBox(width: 6),
        ] else if (on) ...[
          _tag(context, line),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  d.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: on ? t.ink : t.ink2,
                  ),
                ),
              ),
              if (!two && d.detail.isNotEmpty) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    d.detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sub,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        LtrText(
          times,
          maxLines: 1,
          style: sub.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
    return CustomPaint(
      painter: DashedOutline(
        // Faint until pointed at; the text never is.
        color: on ? line : line.withValues(alpha: 0.45),
        fill: !on
            ? Colors.transparent
            : switch (d.kind) {
                LaneDraftKind.sure => t.accentSoft,
                LaneDraftKind.check => t.warningSoft,
                _ => t.surfaceAlt,
              },
        dotted: d.kind == LaneDraftKind.away,
        solid: on && d.kind == LaneDraftKind.sure,
        ring: d.open || _focus ? t.accentInk : null,
      ),
      // Too short for a line of text: the outline alone, named by the column.
      child: height < row + 2
          ? const SizedBox.expand()
          : Padding(
              padding: EdgeInsetsDirectional.fromSTEB(10, two ? 5 : 0, 10, 0),
              child: two
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        title,
                        const SizedBox(height: 3),
                        if (d.detail.isNotEmpty)
                          Text(
                            d.detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: sub,
                          ),
                      ],
                    )
                  : Center(child: title),
            ),
    );
  }

  Widget _tag(BuildContext context, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    decoration: BoxDecoration(
      border: Border.all(color: color),
      // As low as it is, r1 would round it into a pill.
      borderRadius: BorderRadius.circular(InRadii.r1 / 2),
    ),
    child: Text(
      context.tr('draft').toUpperCase(),
      style: TextStyle(
        fontSize: 10,
        height: 1.3,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.6,
        color: color,
      ),
    ),
  );

  Widget _edge({required bool top}) {
    final t = context.inTheme;
    return Positioned(
      left: 0,
      right: 0,
      top: top ? 0 : null,
      bottom: top ? null : 0,
      height: _grip * 2,
      child: GestureDetector(
        key: ValueKey(top ? 'draft_grip_start' : 'draft_grip_end'),
        dragStartBehavior: DragStartBehavior.down,
        // Not the trackpad: a two-finger scroll is not a drag.
        supportedDevices: const {
          PointerDeviceKind.mouse,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
          PointerDeviceKind.touch,
          PointerDeviceKind.unknown,
        },
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onVerticalDragStart: (e) => _dragFrom = e.globalPosition.dy,
        onVerticalDragUpdate: (e) => _move(e.globalPosition.dy, top: top),
        onVerticalDragEnd: (_) => _drop(),
        onVerticalDragCancel: () {
          if (_drag != null) setState(() => _drag = null);
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeUpDown,
          child: Center(
            child: Container(
              width: 28,
              height: 5,
              decoration: BoxDecoration(
                color: t.accentInk,
                border: Border.all(color: t.surface),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
