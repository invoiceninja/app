import 'package:admin/app/menu_bar/ninja/ninja_pose.dart';
import 'package:flutter/foundation.dart';

/// A move played once from wherever the icon was, as the Mac's
/// `NinjaMenuBarTimer.play(_:)` and `frame()` do: the pose at any moment, and
/// whether it is over. Time is whatever monotonic clock the caller ticks with,
/// in seconds.
class NinjaPlayback {
  NinjaPlayback([NinjaPose rest = NinjaPose.asleep])
    : _move = NinjaMove(to: rest),
      _from = rest,
      _pose = rest;

  NinjaMove _move;
  NinjaPose _from;
  NinjaPose _pose;
  double _start = double.negativeInfinity;

  /// The pose last worked out.
  NinjaPose get pose => _pose;

  NinjaMove get move => _move;

  /// Plays [move] from the pose the icon has now, starting at [now].
  void play(NinjaMove move, double now) {
    _move = move;
    _from = _pose;
    _start = now;
  }

  /// Puts the icon at [pose] at once, as Reduce Motion does.
  void jumpTo(NinjaPose pose) {
    _move = NinjaMove(to: pose);
    _from = pose;
    _pose = pose;
    _start = double.negativeInfinity;
  }

  /// The pose at [now], which becomes [pose].
  NinjaPose poseAt(double now) => _pose = _move.poseAt(now - _start, _from);

  /// Whether the move has finished by [now].
  bool isDone(double now) => now - _start >= _move.duration;
}

/// Moves drawn for one size of icon in place of the Mac's, by the name the
/// cast gives them (`NinjaCastPart.name`): at 16 px a tray icon can't show
/// what 37 px can, so a move may be redesigned for a size. Sizes with nothing
/// here play the Mac's moves.
@immutable
class NinjaSizeVariants {
  const NinjaSizeVariants([this._bySize = const {}]);

  /// Pixel width to a move's name to the move played at that width.
  final Map<int, Map<String, NinjaMove>> _bySize;

  /// The move to play for [name] at [pixelSize]: its variant, else [move].
  NinjaMove moveFor(String name, NinjaMove move, int pixelSize) =>
      _bySize[pixelSize]?[name] ?? move;
}
