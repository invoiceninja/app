import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';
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
    this.litBy,
    this.isLit,
    this.open = false,
    this.earliest = 0,
    this.latest = kLaneMinutes,
    this.lastStart = kLaneMinutes,
    this.firstEnd = 0,
    this.onOpen,
    this.onResize,
    this.onNudge,
    this.onGone,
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

  /// Whether it is pointed at in the Drafts column, and what says so: asked
  /// again by the draft alone, not by the whole timeline.
  final Listenable? litBy;
  final bool Function()? isLit;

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

  /// Moves its end by some minutes, for a screen reader.
  final void Function(int minutes)? onNudge;

  /// It went while an end was dragged, and what had the keys went with it.
  final VoidCallback? onGone;
}

/// [draft] in its gap: a faint outline with its text at full contrast, lit
/// while pointed at. A drag that starts on it draws an entry, as beside it.
class LaneDraftView extends StatefulWidget {
  const LaneDraftView({
    super.key,
    required this.draft,
    required this.start,
    required this.width,
    required this.hourHeight,
    required this.times,
    required this.from,
    required this.to,
    this.onOpen,
  });

  final LaneDraft draft;

  /// Its ends as drawn: moved, while a grip is dragged.
  final int from;
  final int to;
  final VoidCallback? onOpen;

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
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final d = widget.draft;
    double y(int minute) => minute / 60 * widget.hourHeight;
    final height = laneDraftHeight(widget.from, widget.to, widget.hourHeight);
    final times = widget.times(
      widget.from,
      widget.to,
      d.lengthOf(widget.from, widget.to),
    );
    // The look takes no clicks: what is under it does.
    final face = IgnorePointer(
      child: ListenableBuilder(
        listenable: d.litBy ?? kNeverChanges,
        builder: (context, _) => _face(context, times, height),
      ),
    );
    return PositionedDirectional(
      start: widget.start,
      top: y(widget.from) + 1,
      width: widget.width,
      height: height,
      child: d.onOpen == null ? face : _button(context, face, times),
    );
  }

  Widget _button(BuildContext context, Widget face, String times) {
    final d = widget.draft;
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
      onTap: widget.onOpen,
      customSemanticsActions: {
        if (d.open && d.onNudge != null) ...{
          CustomSemanticsAction(
            label: context.tr('timeline_make_longer'),
          ): () =>
              d.onNudge!(kLaneSnapMinutes),
          CustomSemanticsAction(
            label: context.tr('timeline_make_shorter'),
          ): () =>
              d.onNudge!(-kLaneSnapMinutes),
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
            widget.onOpen?.call();
            return KeyEventResult.handled;
          },
          child: Stack(
            children: [
              Positioned.fill(child: face),
              Positioned.fill(
                child: MouseRegion(
                  hitTestBehavior: HitTestBehavior.translucent,
                  cursor: SystemMouseCursors.click,
                  onEnter: (_) => setState(() => _hover = true),
                  onExit: (_) => setState(() => _hover = false),
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: widget.onOpen,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _face(BuildContext context, String times, double height) {
    final t = context.inTheme;
    final d = widget.draft;
    final on = (d.isLit?.call() ?? false) || d.open || _hover || _focus;
    final line = switch (d.kind) {
      LaneDraftKind.sure => t.accentInk,
      LaneDraftKind.check => t.warningInk,
      _ => t.ink3,
    };
    final sub = TextStyle(fontSize: 12, height: 1.2, color: t.ink2);
    final scaler = MediaQuery.textScalerOf(context);
    final row = scaler.scale(13) * 1.2;
    final two = height >= row + scaler.scale(12) * 1.2 + 13;
    // In a narrow lane, or at large text: the tag goes first, then the times
    // are cut short. The title keeps a place.
    final room = widget.width - 20;
    final tagged = on && room >= scaler.scale(220);
    final title = Row(
      children: [
        if (d.kind == LaneDraftKind.away) ...[
          Icon(Icons.hourglass_empty, size: 14, color: t.ink3),
          const SizedBox(width: 6),
        ] else if (tagged) ...[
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
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: math.max(0, room * 0.6)),
          child: LtrText(
            times,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: sub.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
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
}

/// Never tells: for a draft that is not lit from anywhere.
final Listenable kNeverChanges = Listenable.merge(const []);

/// How tall a draft is drawn: never too low to be clicked.
double laneDraftHeight(int from, int to, double hourHeight) =>
    math.max((to - from) / 60 * hourHeight, 12.0) - 2;

/// One end's grip on the open draft, over the blocks beside it.
class LaneDraftGrip extends StatelessWidget {
  const LaneDraftGrip({
    super.key,
    required this.start,
    required this.width,
    required this.y,
    required this.isTop,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.onCancel,
  });

  final double start;
  final double width;

  /// The edge it is on.
  final double y;
  final bool isTop;
  final void Function(Offset global) onStart;
  final void Function(Offset global) onUpdate;
  final VoidCallback onEnd;
  final VoidCallback onCancel;

  /// Less of the neighbour than of the draft: the entry beside it has an edge
  /// of its own there.
  static const double _outside = 3;
  static const double _inside = 5;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return PositionedDirectional(
      start: start,
      width: width,
      top: y - (isTop ? _outside : _inside),
      height: _outside + _inside,
      child: GestureDetector(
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
        onVerticalDragStart: (e) => onStart(e.globalPosition),
        onVerticalDragUpdate: (e) => onUpdate(e.globalPosition),
        onVerticalDragEnd: (_) => onEnd(),
        onVerticalDragCancel: onCancel,
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeUpDown,
          child: Align(
            alignment: Alignment(0, isTop ? -0.6 : 0.6),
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
