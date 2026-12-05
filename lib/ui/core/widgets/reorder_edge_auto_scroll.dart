import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// What a reorderable list hands its `onReorderStart` / `onReorderEnd`, so
/// [ReorderEdgeAutoScroll] knows when an item is being dragged.
class ReorderAutoScrollHandle {
  ReorderAutoScrollHandle._(this._state);

  final _ReorderEdgeAutoScrollState _state;

  /// Pass as `onReorderStart`.
  void start(int index) => _state._start();

  /// Pass as `onReorderEnd`.
  void end(int index) => _state._end();
}

/// Scrolls the screen while a list item is dragged to the top or bottom of
/// the visible area, so a long list can be reordered without stopping to
/// scroll (docs/reordering-long-lists.md).
///
/// For a `ReorderableListView` laid out inside an outer scroll view
/// (`shrinkWrap: true` with `NeverScrollableScrollPhysics`): the list's own
/// auto-scroll drives its own Scrollable, which can't move, so dragging a line
/// item past the bottom of an invoice's form went nowhere. This drives the
/// nearest vertical Scrollable above the list instead.
///
/// After each step it re-sends the last pointer move (unchanged) so the list
/// recomputes where the item would drop: the rows moved under a pointer that
/// stood still, and the list only looks again on a move.
///
/// ```dart
/// ReorderEdgeAutoScroll(
///   builder: (context, scroll) => ReorderableListView.builder(
///     onReorderStart: scroll.start,
///     onReorderEnd: scroll.end,
///     ...
///   ),
/// )
/// ```
class ReorderEdgeAutoScroll extends StatefulWidget {
  const ReorderEdgeAutoScroll({
    super.key,
    required this.builder,
    this.edge = 64,
    this.maxSpeed = 1000,
  });

  final Widget Function(BuildContext context, ReorderAutoScrollHandle scroll)
  builder;

  /// How deep, from the top or bottom of the visible area, the zone is where
  /// a dragged item starts the scroll (capped at a quarter of the area).
  final double edge;

  /// Pixels per second at the very edge; the speed grows with the depth into
  /// the zone, so it starts gently.
  final double maxSpeed;

  @override
  State<ReorderEdgeAutoScroll> createState() => _ReorderEdgeAutoScrollState();
}

class _ReorderEdgeAutoScrollState extends State<ReorderEdgeAutoScroll>
    with SingleTickerProviderStateMixin {
  late final ReorderAutoScrollHandle _handle = ReorderAutoScrollHandle._(this);
  late final Ticker _ticker = createTicker(_tick);
  bool _dragging = false;
  PointerMoveEvent? _lastMove;
  Duration? _lastTick;

  /// The pointer the drag started with. Another finger on the screen during
  /// the drag neither steers the scroll nor, lifted, stops it.
  int? _dragPointer;

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _start() {
    _dragging = true;
    _dragPointer = _lastMove?.pointer;
    _lastTick = null;
    if (!_ticker.isActive) _ticker.start();
  }

  void _end() {
    _dragging = false;
    _dragPointer = null;
    if (_ticker.isActive) _ticker.stop();
  }

  // Kept whether or not a drag is on: this listener sees a move before the
  // list's drag recognizer does, so the move that starts a drag arrives while
  // `_dragging` is still false.
  void _onMove(PointerMoveEvent event) {
    final dragPointer = _dragPointer;
    if (_dragging && dragPointer != null && event.pointer != dragPointer) {
      return;
    }
    _lastMove = event;
  }

  void _onUpOrCancel(PointerEvent event) {
    if (_dragging) {
      if (event.pointer != (_dragPointer ?? _lastMove?.pointer)) return;
      _lastMove = null;
      _end();
      return;
    }
    if (_lastMove?.pointer == event.pointer) _lastMove = null;
  }

  void _tick(Duration elapsed) {
    final previous = _lastTick;
    _lastTick = elapsed;
    final move = _lastMove;
    if (!_dragging || move == null || previous == null || !mounted) return;
    final scrollable = Scrollable.maybeOf(context, axis: Axis.vertical);
    if (scrollable == null) return;
    final box = scrollable.context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy;
    final delta = edgeAutoScrollDelta(
      pointerY: move.position.dy,
      viewportTop: top,
      viewportBottom: top + box.size.height,
      edge: widget.edge,
      maxSpeed: widget.maxSpeed,
      seconds: (elapsed - previous).inMicroseconds / 1e6,
    );
    if (delta == 0) return;
    final position = scrollable.position;
    final target = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target == position.pixels) return;
    position.jumpTo(target);
    // The rows moved under a pointer that stood still: tell the list, which
    // only works out the drop slot on a move.
    final original = move.original ?? move;
    GestureBinding.instance.handlePointerEvent(
      original.copyWith(delta: Offset.zero, timeStamp: original.timeStamp),
    );
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerMove: _onMove,
    onPointerUp: _onUpOrCancel,
    onPointerCancel: _onUpOrCancel,
    child: widget.builder(context, _handle),
  );
}

/// How far to scroll for a dragged item at [pointerY] (global) over
/// [seconds], given the visible area from [viewportTop] to [viewportBottom]:
/// negative up, positive down, zero outside the edge zones. The speed grows
/// with the depth into a zone up to [maxSpeed] at the edge (and past it), and
/// the zone is never deeper than a quarter of the area, so a short area keeps
/// a still middle.
double edgeAutoScrollDelta({
  required double pointerY,
  required double viewportTop,
  required double viewportBottom,
  required double edge,
  required double maxSpeed,
  required double seconds,
}) {
  final height = viewportBottom - viewportTop;
  if (height <= 0 || seconds <= 0) return 0;
  final zone = edge.clamp(0.0, height / 4);
  if (zone <= 0) return 0;
  final intoTop = viewportTop + zone - pointerY;
  if (intoTop > 0) {
    return -maxSpeed * (intoTop / zone).clamp(0.0, 1.0) * seconds;
  }
  final intoBottom = pointerY - (viewportBottom - zone);
  if (intoBottom > 0) {
    return maxSpeed * (intoBottom / zone).clamp(0.0, 1.0) * seconds;
  }
  return 0;
}
