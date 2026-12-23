/// A floating create button that steps aside while its list is read
/// (docs/pane-width-and-overflow.md § A floating button hides while its list
/// scrolls down).
///
/// The labelled button is up to half a phone's width, over the bottom-end
/// corner, which is where a list's amounts are. The clearance under the last
/// row (`fab_clearance.dart`) frees that row only; every other row passes
/// under the button on its way. So scrolling down hides it, scrolling up
/// brings it back, and it is always there when nothing more can be scrolled:
/// at the top, at the end, and over a list too short to move.
library;

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';

/// Whether the button shows, as the list under it says. Owned by the
/// screen's `State`: [FabScrollListener] writes it, [ScrollAwareFab] reads it.
class FabScrollVisibility extends ValueNotifier<bool> {
  FabScrollVisibility() : super(true);

  ScrollDirection _direction = ScrollDirection.idle;
  bool _byHand = false;
  bool _disposed = false;

  /// Which way [n] moved the page, or null when it doesn't say.
  ///
  /// [UserScrollNotification] alone is not enough: it comes from a finger that
  /// drags, and a quick flick can end within a move or two, with the page
  /// carried on by its own speed and no direction ever sent. So a scroll that
  /// a finger started is read by how it moves, too. One that the app started
  /// (a restored place, a field brought into view) says nothing.
  ScrollDirection? _directionOf(ScrollNotification n) {
    switch (n) {
      case UserScrollNotification():
        return n.direction;
      case ScrollStartNotification():
        _byHand = n.dragDetails != null;
      case ScrollUpdateNotification(:final scrollDelta?)
          when _byHand && scrollDelta != 0:
        return scrollDelta > 0
            ? ScrollDirection.reverse
            : ScrollDirection.forward;
      case ScrollEndNotification():
        _byHand = false;
        return ScrollDirection.idle;
    }
    return null;
  }

  void _read(ScrollMetrics m, {ScrollDirection? direction}) {
    if (direction != null) _direction = direction;
    // Edges first: a drag that cannot move the list any further still reports
    // its direction, and must not take the button away for good.
    if (!m.hasContentDimensions || m.extentBefore <= 0 || m.extentAfter <= 0) {
      _set(true);
      return;
    }
    switch (_direction) {
      case ScrollDirection.reverse:
        _set(false);
      case ScrollDirection.forward:
        _set(true);
      case ScrollDirection.idle:
        break;
    }
  }

  /// A list can report its metrics from inside a layout (a rotation, a page
  /// of rows landing), when nothing may ask for a rebuild.
  void _set(bool shown) {
    if (value == shown) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) value = shown;
      });
    } else {
      value = shown;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Wraps the screen's scrolling body and tells [visibility] what it did.
///
/// Only the body's own vertical scroll counts: a card that scrolls sideways
/// or inside itself says nothing about the page.
class FabScrollListener extends StatelessWidget {
  const FabScrollListener({
    required this.visibility,
    required this.child,
    super.key,
  });

  final FabScrollVisibility visibility;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return NotificationListener<Notification>(
      onNotification: (n) {
        final (metrics, depth) = switch (n) {
          ScrollNotification() => (n.metrics, n.depth),
          // Rows arriving, leaving or being filtered away.
          ScrollMetricsNotification() => (n.metrics, n.depth),
          _ => (null, 0),
        };
        if (metrics != null && depth == 0 && metrics.axis == Axis.vertical) {
          visibility._read(
            metrics,
            direction: n is ScrollNotification
                ? visibility._directionOf(n)
                : null,
          );
        }
        return false;
      },
      child: child,
    );
  }
}

/// [child], the create button, shown as [visibility] says. It stays mounted
/// and in place, and only scales away, so the Scaffold lays out the same and
/// the button keeps its focus node.
///
/// It never hides:
///
/// * under a pointer (a narrow desktop or tablet-with-mouse window reads by
///   hovering, and has the room);
/// * with a screen reader on ([MediaQueryData.accessibleNavigation]): it is
///   found by moving through the screen, not by scrolling back up;
/// * while it has the keyboard's focus;
/// * while [alwaysShown], for a body with no rows to cover.
class ScrollAwareFab extends StatefulWidget {
  const ScrollAwareFab({
    required this.visibility,
    required this.child,
    this.alwaysShown = false,
    super.key,
  });

  final FabScrollVisibility visibility;
  final bool alwaysShown;
  final Widget child;

  @override
  State<ScrollAwareFab> createState() => _ScrollAwareFabState();
}

class _ScrollAwareFabState extends State<ScrollAwareFab> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final stays =
        widget.alwaysShown ||
        _focused ||
        !Env.isTouchPrimary ||
        MediaQuery.accessibleNavigationOf(context);
    final motion = InMotion.of(context);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: ValueListenableBuilder<bool>(
        valueListenable: widget.visibility,
        builder: (context, scrolledShown, child) {
          final shown = stays || scrolledShown;
          return IgnorePointer(
            ignoring: !shown,
            child: AnimatedScale(
              scale: shown ? 1 : 0,
              duration: motion(InMotion.fast),
              curve: shown ? InMotion.out : InMotion.in_,
              child: child,
            ),
          );
        },
        child: widget.child,
      ),
    );
  }
}
