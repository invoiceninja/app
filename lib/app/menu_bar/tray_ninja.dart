import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/app/menu_bar/ninja/ninja_cast.dart';
import 'package:admin/app/menu_bar/ninja/ninja_icon_renderer.dart';
import 'package:admin/app/menu_bar/ninja/ninja_pose.dart';
import 'package:admin/app/menu_bar/ninja/ninja_tray.dart';

final _log = Logger('TrayNinja');

/// What a tray icon is drawn at: its sizes in pixels, largest first, on a
/// dark bar or a light one, and whether the system asks for less motion.
@immutable
class TrayIconSpec {
  const TrayIconSpec({
    required this.sizes,
    required this.darkBar,
    this.reduceMotion = false,
  });

  /// As `windows/runner/tray_timer.cpp` sends it; null for anything else.
  static TrayIconSpec? fromMap(Object? map) {
    if (map is! Map) return null;
    final size = map['size'];
    if (size is! int || size < 8 || size > 256) return null;
    return TrayIconSpec(
      sizes: [size],
      darkBar: map['dark'] == true,
      reduceMotion: map['motion'] == false,
    );
  }

  final List<int> sizes;
  final bool darkBar;
  final bool reduceMotion;

  @override
  bool operator ==(Object other) =>
      other is TrayIconSpec &&
      listEquals(other.sizes, sizes) &&
      other.darkBar == darkBar &&
      other.reduceMotion == reduceMotion;

  @override
  int get hashCode => Object.hash(Object.hashAll(sizes), darkBar, reduceMotion);

  @override
  String toString() =>
      'TrayIconSpec($sizes, ${darkBar ? 'dark' : 'light'}'
      '${reduceMotion ? ', still' : ''})';
}

/// The ninja on a Windows or Linux tray icon (docs/menu-bar-timer.md), as
/// `NinjaMenuBarTimer.swift` plays it on the Mac: a move when something has
/// just happened, picked by [NinjaCast], and otherwise the pose for the state,
/// drawn by the same renderer. Every frame is drawn at each of the spec's
/// sizes and handed to [show], one at a time: a frame drawn while the last is
/// still being shown replaces any waiting, and the last one always arrives.
class TrayNinja {
  TrayNinja({
    required this.show,
    required this.still,
    NinjaCast? cast,
    this.ticking = true,
  }) : _cast = cast ?? NinjaCast();

  /// Puts frames on the icon, one per size of the spec, in its order.
  final Future<void> Function(List<NinjaFrame> images) show;

  /// Whether the icon is to keep still: Animate the Icon off, or the system
  /// asking for less motion.
  final bool Function() still;

  /// Off in tests, which [step] by hand.
  final bool ticking;

  final NinjaCast _cast;

  static const frameTime = Duration(microseconds: 1000000 ~/ NinjaTrayClip.fps);

  TrayIconSpec? _spec;
  bool _mirrored = false;
  TrayMark? _mark;
  NinjaPose _rest = NinjaPose.asleep;

  /// Where the icon is, as the Mac's moves have it: what a choice of move
  /// goes by.
  NinjaPose _pose = NinjaPose.asleep;

  // The move playing, if one is.
  NinjaMove? _move;
  NinjaPose _from = NinjaPose.asleep;
  int _frame = 0;
  int _length = 0;
  Map<int, NinjaTrayClip> _clips = const {};

  /// Where each size has got to, which the next move starts from.
  final Map<int, NinjaPose> _raw = {};
  Timer? _ticker;

  // Drawing, one frame at a time.
  List<NinjaTrayFrame>? _pending;
  List<NinjaTrayFrame>? _shown;
  TrayIconSpec? _shownSpec;
  bool _shownMirrored = false;
  TrayMark? _shownMark;
  bool _drawing = false;
  Completer<void>? _drawn;
  bool _failed = false;

  NinjaPose get pose => _pose;

  /// Whether a move is playing.
  bool get busy => _move != null;

  TrayIconSpec? get spec => _spec;

  /// The sizes and bar to draw at; null draws nothing.
  set spec(TrayIconSpec? spec) {
    if (spec == _spec) return;
    _spec = spec;
    // A move made for other sizes ends where it was going.
    if (_move case final move?) {
      _stop();
      _pose = move.to;
    }
    _raw.clear();
    settle();
  }

  /// For a bar whose time is on the left.
  set mirrored(bool mirrored) {
    if (mirrored == _mirrored) return;
    _mirrored = mirrored;
    _redraw();
  }

  /// Automatic timesheets' mark in the icon's corner; null is none.
  set mark(TrayMark? mark) {
    if (mark == _mark) return;
    _mark = mark;
    _redraw();
  }

  /// The pose for the state, which the icon settles into once nothing is
  /// playing.
  set rest(NinjaPose pose) {
    _rest = pose;
    settle();
  }

  NinjaPose get rest => _rest;

  /// Puts the icon at [pose] at once, with nothing playing.
  void jumpTo(NinjaPose pose) {
    _stop();
    _rest = pose;
    _pose = pose;
    _raw.clear();
    _redraw();
  }

  /// Plays the cast's answer to [event].
  void play(NinjaEvent event) {
    if (_spec == null || still()) return settle();
    final part = _cast.next(event);
    playMove(part.name, part.move);
  }

  /// Plays [move], by its name in the cast, from wherever the icon is.
  void playMove(String name, NinjaMove move) {
    final spec = _spec;
    if (spec == null || still()) return settle();
    _move = move;
    _from = _pose;
    _frame = 0;
    _clips = {
      for (final pixels in spec.sizes)
        pixels: NinjaTrayClip.play(
          name,
          move,
          _raw[pixels] ?? _pose,
          NinjaTraySize(pixels),
        ),
    };
    _length = _clips.values.map((c) => c.frames.length).fold(1, math.max);
    if (ticking) _ticker ??= Timer.periodic(frameTime, (_) => step());
  }

  /// The next frame.
  @visibleForTesting
  void step() {
    final move = _move;
    final spec = _spec;
    if (move == null || spec == null) return _stop();
    _frame++;
    final done = _frame >= _length;
    _pose = done ? move.to : move.poseAt(_frame / NinjaTrayClip.fps, _from);
    final frames = <NinjaTrayFrame>[];
    for (final pixels in spec.sizes) {
      final clip = _clips[pixels]!.frames;
      final frame = clip[math.min(_frame, clip.length) - 1];
      _raw[pixels] = frame.raw;
      frames.add(frame);
    }
    _draw(frames);
    if (done) {
      _stop();
      // The state may have moved on while it played.
      settle();
    }
  }

  /// Brings the icon to [rest], unless a move is playing.
  void settle() {
    final keepStill = _spec == null || still();
    if (busy && !keepStill) return;
    if (keepStill) {
      _stop();
      _pose = _rest;
      _raw.clear();
      return _redraw();
    }
    if (_pose != _rest) {
      if (_rest == NinjaPose.asleep) return play(const NinjaNap());
      if (_rest == NinjaPose.wary) return play(const NinjaSlept());
      return playMove('', NinjaMove(to: _rest));
    }
    if (_shown == null || _shownSpec != _spec) _redraw();
  }

  /// Done drawing what has been asked for.
  Future<void> get drawn =>
      _drawing ? (_drawn ??= Completer()).future : Future.value();

  void dispose() {
    _stop();
    _pending = null;
  }

  void _stop() {
    _ticker?.cancel();
    _ticker = null;
    _move = null;
    _clips = const {};
  }

  /// The pose the icon is at, again: the rest, or the move's frame.
  void _redraw() {
    final spec = _spec;
    if (spec == null) return;
    if (busy && _frame > 0) {
      return _draw([
        for (final pixels in spec.sizes)
          _clips[pixels]!.frames[math.min(
                _frame,
                _clips[pixels]!.frames.length,
              ) -
              1],
      ]);
    }
    _draw([
      for (final pixels in spec.sizes)
        NinjaTrayFrame.rest(_rest, NinjaTraySize(pixels)),
    ]);
  }

  void _draw(List<NinjaTrayFrame> frames) {
    _pending = frames;
    if (_drawing) return;
    _drawing = true;
    unawaited(_drawAll());
  }

  Future<void> _drawAll() async {
    try {
      for (var frames = _pending; frames != null; frames = _pending) {
        _pending = null;
        final spec = _spec;
        if (spec == null || frames.length != spec.sizes.length) continue;
        if (listEquals(frames, _shown) &&
            spec == _shownSpec &&
            _mirrored == _shownMirrored &&
            _mark == _shownMark) {
          continue;
        }
        final mark = _mark;
        try {
          final images = [
            for (final (i, pixels) in spec.sizes.indexed)
              await NinjaTrayIcon.render(
                frames[i],
                NinjaTraySize(pixels),
                darkBar: spec.darkBar,
                mirrored: _mirrored,
                mark: mark,
              ),
          ];
          await show(images);
          _shown = frames;
          _shownSpec = spec;
          _shownMirrored = _mirrored;
          _shownMark = mark;
          _failed = false;
        } catch (e, st) {
          // The icon keeps what it had. Once, not twelve times a second.
          if (!_failed) _log.warning('tray icon not drawn: $e', e, st);
          _failed = true;
        }
      }
    } finally {
      // In the same turn as the last look for a frame waiting, so one asked
      // for from here on starts another round.
      _drawing = false;
      _drawn?.complete();
      _drawn = null;
    }
  }
}
