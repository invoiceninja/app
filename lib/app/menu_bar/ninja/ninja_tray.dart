import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:admin/app/menu_bar/ninja/ninja_cast.dart';
import 'package:admin/app/menu_bar/ninja/ninja_icon_renderer.dart';
import 'package:admin/app/menu_bar/ninja/ninja_pose.dart';
import 'package:flutter/foundation.dart';

/// The ninja in a tray (docs/menu-bar-timer.md): the Mac's drawing and moves at
/// 16 to 48 pixels, in the logo's black disc, at twelve frames a second.

/// What a size can show: 16 and 20 pixels act with the face alone and move
/// only in whole pixels; 24 adds in-betweens and a one-eye wink; 32 and up
/// everything, a little tilt and the smiling eye among it.
enum NinjaTrayClass { small, medium, large }

/// One size of tray icon, square, in pixels.
@immutable
class NinjaTraySize {
  const NinjaTraySize(this.pixels);

  final int pixels;

  /// The triage's column it follows: 16, 20, 24 or 32. KDE's 22 is a drawing
  /// of its own and acts as 24 does.
  int get column => pixels < 18
      ? 16
      : pixels < 22
      ? 20
      : pixels < 28
      ? 24
      : 32;

  NinjaTrayClass get sizeClass => switch (column) {
    16 || 20 => NinjaTrayClass.small,
    24 => NinjaTrayClass.medium,
    _ => NinjaTrayClass.large,
  };

  /// The envelope is half the icon's height, in whole pixels: one scale
  /// both ways, never a stretch, and the disc crops its corners.
  int get envelope => pixels ~/ 2;

  /// The disc's grey edge, on a dark bar.
  double get rim => pixels <= 24 ? 1 : pixels / 25.6;

  /// Pixels per unit of the 666-unit logo.
  double get pixelsPerUnit => envelope / (453.4 - 205.7);

  /// Pixels per point of the Mac's drawing.
  double get pixelsPerPoint => pixelsPerUnit / (28 / 470);

  /// Pixels the envelope moves so its top and bottom are on whole pixels
  /// (half a pixel up where its height and the icon's differ by an odd one).
  double get nudge {
    final top = (pixels - envelope) / 2;
    return top.floorToDouble() - top;
  }

  @override
  bool operator ==(Object other) =>
      other is NinjaTraySize && other.pixels == pixels;

  @override
  int get hashCode => pixels.hashCode;

  @override
  String toString() => 'NinjaTraySize($pixels)';
}

/// What a move needs beyond the rules every move gets in a tray
/// ([NinjaTrayClip.trayPose]).
@immutable
class NinjaTrayTweak {
  const NinjaTrayTweak({
    this.propScale = 1,
    this.tiltToSide = false,
    this.tiltToBob = false,
    this.propRaise = 0,
    this.propX,
    this.propReach = 99,
    this.dropCap = 1,
    this.splitPixel = false,
  });

  /// The prop drawn this much bigger.
  final double propScale;

  /// A tilt becomes a 1 px jerk to that side.
  final bool tiltToSide;

  /// A tilt towards the time becomes a 1 px bob down.
  final bool tiltToBob;

  /// The prop moved up, in points, and to [propX] points from the middle.
  final double propRaise;
  final double? propX;

  /// The prop kept this close to the middle, in points, inside the disc.
  final double propReach;

  /// A crouch's drop, at most this share of the envelope's height.
  final double dropCap;

  /// A sword's halves part a pixel.
  final bool splitPixel;
}

/// A drawing held for [hold] frames at twelve a second: the animator's
/// exposure sheets, where a move was timed by hand rather than sampled.
@immutable
class NinjaTrayCel {
  const NinjaTrayCel(this.hold, this.pose, {this.drop = 0});

  final int hold;
  final NinjaPose pose;

  /// Pixels down, or up when below 0.
  final int drop;
}

/// How a move of the cast plays at one size: as on the Mac with the tray's
/// rules, changed ([change], [tweak], [cels]), or not at all, the event's own
/// move ([fallback]) playing in its place.
@immutable
class NinjaTrayVariant {
  const NinjaTrayVariant({
    this.change = '',
    this.tweak = const NinjaTrayTweak(),
    this.fallback,
    this.cels,
  });

  /// What is different from the Mac's, in the animator's words.
  final String change;
  final NinjaTrayTweak tweak;
  final String? fallback;
  final List<NinjaTrayCel>? cels;

  bool get asIs => change.isEmpty && fallback == null && cels == null;
}

/// The animator's triage of every move at every tray size (docs/menu-bar-timer.md):
/// each plays as it is, simplified, or falls back to the event's own move.
abstract final class NinjaSizeVariants {
  /// How the cast's [name] plays at [pixels].
  static NinjaTrayVariant of(String name, int pixels) {
    final size = NinjaTraySize(pixels);
    final sizeClass = size.sizeClass;
    final small = sizeClass == NinjaTrayClass.small;
    final large = sizeClass == NinjaTrayClass.large;
    final column = size.column;
    NinjaTrayVariant simplified(
      String change, [
      NinjaTrayTweak tweak = const NinjaTrayTweak(),
    ]) => NinjaTrayVariant(change: change, tweak: tweak);
    NinjaTrayVariant fallBack(String to) => NinjaTrayVariant(fallback: to);
    const asIs = NinjaTrayVariant();

    switch (name) {
      // Timed by hand, drawing by drawing.
      case 'wake':
        return NinjaTrayVariant(
          change: 'timed by hand: peek, pop, find the time, blink, game face',
          cels: _startCels(sizeClass),
        );
      case 'spin':
        return NinjaTrayVariant(
          change: 'timed by hand: a turn with no edge-on frame',
          cels: _switchCels(sizeClass),
        );
      case 'wink':
        return NinjaTrayVariant(
          change: small
              ? "the smiling eye can't be drawn: a slow contented blink and "
                    'a 1 px bow'
              : large
              ? 'timed by hand'
              : 'the smiling eye is a shut eye: a plain one-eye wink',
          cels: _stopCels(sizeClass),
        );
      case 'doze':
        return NinjaTrayVariant(
          change: 'timed by hand: droop, catch, flump',
          cels: _dozeCels(sizeClass),
        );
      // Tilt is the whole gag: below 32 it becomes whole-pixel motion.
      case 'neck' when !large:
        return simplified(
          'the neck-crack tilts become a 1 px jerk left and right',
          const NinjaTrayTweak(tiltToSide: true),
        );
      case 'tap' when !large:
        return simplified(
          'each foot-tap tilt becomes a 1 px bob down',
          const NinjaTrayTweak(tiltToBob: true),
        );
      case 'rattle' when !large:
        return simplified(
          'the rattle is its 1 px side-to-side hops alone, no tilt',
        );
      case 'whoops' when !large:
        return simplified(
          'the end shake is dropped; the wrong-way turn carries it',
        );
      case 'chop' when !large:
        return simplified(
          'the wind-up and chop are whole-pixel slides, no tilt',
        );
      case 'shades' when !large:
        return simplified('the cool lean is dropped; the shades carry it');
      case 'faint' when !large:
        return simplified('the sway is dropped; the flap slams shut');
      case 'dizzy' when !large:
        return simplified(
          'the triple turn and the eyes rolling carry it, no wobble',
        );
      case 'shrug' when !large:
        return simplified(
          "the shrug's tilt is dropped; the raised brow and glance carry it",
        );
      case 'deflate':
        // Without squash the air has nowhere to go: it sinks instead.
        return simplified(
          'flattening becomes sinking: it drops 40% of its height into the '
          "disc's lower edge, in whole pixels",
          const NinjaTrayTweak(dropCap: 0.4),
        );
      case 'slash' when small:
        return simplified(
          'the cut line is 1 px and the halves part 1 px; no shake',
          const NinjaTrayTweak(splitPixel: true),
        );
      // Props that need help at small sizes.
      case 'yawn' || 'snore' when small:
        final scale = column == 16 ? 1.5 : 1.25;
        return simplified(
          'the Z drawn ${column == 16 ? '1.5' : '1.25'}x so it is a readable '
          '4 px letter',
          NinjaTrayTweak(propScale: scale),
        );
      case 'boomerang':
        return simplified(
          'the dart drawn ${small ? '1.8' : '1.5'}x, 2 pt higher and turning '
          "at the disc's edge instead of off it"
          '${large ? '' : '; the smiling catch is shut eyes'}',
          NinjaTrayTweak(
            propScale: small ? 1.8 : 1.5,
            propRaise: 2,
            propReach: 8,
          ),
        );
      case 'bubble' when column == 16:
        return fallBack('doze');
      case 'bubble' when column == 20:
        return simplified(
          'the bubble drawn 1.3x',
          const NinjaTrayTweak(propScale: 1.3),
        );
      case 'fireworks' when !large:
        return simplified(
          'the bursts read as sparkle; the smiling eyes are shut eyes',
        );
      case 'disguise' when small:
        return fallBack('notice');
      case 'disguise' when !large:
        return simplified('the nose and moustache read as one dark blot');
      case 'shells' when small:
        return fallBack('spin');
      case 'shells' when !large:
        return simplified(
          "three cups, no eyes on them; the swaps read, the ninja's face "
          'does not',
        );
      case 'parkour' when small:
        return fallBack('wake');
      case 'crane' when column == 16:
        return fallBack('wink');
      case 'child' when column == 16:
        return fallBack('notice');
      case 'stamped' when small:
        return simplified(
          'the edge-on frame is skipped, so it is on its back at once; the '
          'tick carries it',
        );
      case 'letter' || 'note' when small:
        return simplified(
          "the letter's writing is one dark line, not three merged into a "
          'grey bar',
        );
      case 'posted' when small:
        return simplified(
          'the slot is a 1 px bar; it drops through in whole pixels',
        );
      case 'barbell' when small:
        return simplified(
          'the bar is a 1 px line with 2 px plates; the lift reads from the '
          'bar rising, not a crouch',
        );
      case 'glee' when small:
        return simplified(
          'sparks drawn 1.35x so each is a 3 px star; the smiling eyes are '
          'shut eyes',
          const NinjaTrayTweak(propScale: 1.35),
        );
      case 'glee' when !large:
        return simplified('the smiling eyes are shut eyes');
      case 'hello' when !large:
        return simplified(
          'the smiling eyes are shut eyes and the wobble is gone: a happy '
          'blink and the flap thrown up',
        );
      case 'exhale' when !large:
        return simplified(
          'the smile at the end is shut eyes; the long brow lift carries it',
        );
      case 'closeUp' when small:
        return simplified(
          'bigger eyes and raised brow only; no stretch toward you',
        );
      case 'sunrise' when small:
        return simplified(
          'the sun drawn 1.3x, rising behind it',
          const NinjaTrayTweak(propScale: 1.3),
        );
      case 'moonlight':
        return simplified(
          'the moon drawn 1.6x and 3 pt nearer the middle, so its crescent '
          "clears the disc's edge",
          const NinjaTrayTweak(propScale: 1.6, propX: -6),
        );
      default:
        return asIs;
    }
  }

  // The animator's exposure sheets (tray.swift): a drawing and how many
  // frames it is held. `turn` stands for how far round, as the drawings had
  // it: 0.18 is narrowed, 0.34 its back narrowed, 0.5 its back.

  static NinjaTrayCel _cel(
    int hold, {
    double flap = 1,
    double rise = 1,
    double eyes = 1,
    double left = 1,
    double right = 1,
    double look = 0,
    double turn = 0,
    double tilt = 0,
    int drop = 0,
  }) => NinjaTrayCel(
    hold,
    NinjaPose(
      flap: flap,
      rise: rise,
      eyes: eyes,
      left: left,
      right: right,
      look: look,
      turn: turn,
      tilt: tilt,
    ),
    drop: drop,
  );

  static NinjaTrayCel _asleep(int hold, {int drop = 0}) =>
      NinjaTrayCel(hold, NinjaPose.asleep, drop: drop);

  static NinjaTrayCel _awake(int hold) => NinjaTrayCel(hold, NinjaPose.awake);

  /// Turned [around] (1 its front, -1 its back), on its way round.
  static double _round(double around, {bool second = false}) {
    final half = math.acos(around.clamp(-1, 1)) / (2 * math.pi);
    return second ? 1 - half : half;
  }

  /// A timer starts: asleep, the eyes peek through a slit, the flap pops up
  /// with wide eyes and a 1 px hop, they find the time, blink, and the brow
  /// comes down.
  static List<NinjaTrayCel> _startCels(NinjaTrayClass k) => [
    _asleep(2),
    _cel(1, flap: 0.6, rise: 0.75, left: 0.5, right: 0.5),
    _cel(2, flap: 1.5, eyes: 1.15, drop: -1),
    if (k != NinjaTrayClass.small) _cel(1, flap: 1.25, eyes: 1.05),
    _cel(3, look: 1, tilt: k == NinjaTrayClass.large ? 3 : 0),
    _cel(1, left: 0, right: 0, look: 1),
    _cel(1, flap: 0.8),
    _awake(3),
  ];

  /// Another task: a glance back, a crouch, a full turn with no edge-on frame,
  /// and it lands in character looking at the time.
  static List<NinjaTrayCel> _switchCels(NinjaTrayClass k) => [
    _awake(1),
    _cel(2, look: -1),
    _cel(1, flap: 0.75, look: -1, drop: 1),
    _cel(1, turn: _round(0.45)),
    if (k != NinjaTrayClass.small) _cel(1, turn: _round(-0.55)),
    _cel(k == NinjaTrayClass.small ? 2 : 1, turn: 0.5),
    _cel(1, turn: _round(-0.5, second: true)),
    _cel(1, flap: 1.5, turn: _round(0.5, second: true)),
    _cel(2, flap: 1.5, eyes: 1.1, look: 1, drop: -1),
    _awake(3),
  ];

  /// Stopped: a job well done. A slow blink and a bow where a wink can't be
  /// drawn, one shut eye at 24, the smiling wink and a tilt at 32.
  static List<NinjaTrayCel> _stopCels(NinjaTrayClass k) => switch (k) {
    NinjaTrayClass.small => [
      _awake(1),
      _cel(1, flap: 0.8),
      _cel(4, flap: 1.35, left: 0, right: 0, drop: 1),
      _cel(1, flap: 1.15),
      _awake(2),
    ],
    NinjaTrayClass.medium => [
      _awake(1),
      _cel(1, flap: 0.8),
      _cel(4, flap: 1.4, right: 0, drop: 1),
      _cel(1, flap: 1.15),
      _awake(2),
    ],
    NinjaTrayClass.large => [
      _awake(1),
      _cel(1, flap: 0.8, tilt: -2),
      _cel(4, flap: 1.4, right: -1, tilt: 5),
      _cel(1, flap: 1.15, tilt: 2),
      _awake(2),
    ],
  };

  /// Nothing left to time: the lids droop and it sinks a pixel, catches
  /// itself, the eyes close, the flap comes down, and it lands with a flump.
  static List<NinjaTrayCel> _dozeCels(NinjaTrayClass k) {
    final tilt = k == NinjaTrayClass.large ? 1.0 : 0.0;
    return [
      _awake(1),
      _cel(2, flap: 1.1, left: 0.5, right: 0.5),
      _cel(2, flap: 1.2, left: 0.12, right: 0.12, tilt: 4 * tilt, drop: 1),
      _cel(1, flap: 1.5, tilt: -tilt, drop: -1),
      _cel(2, flap: 1.25),
      _cel(2, left: 0, right: 0),
      if (k != NinjaTrayClass.small)
        _cel(1, flap: 0.5, rise: 0.4, left: 0, right: 0),
      _asleep(1, drop: 1),
      _asleep(3),
    ];
  }
}

/// One frame of a tray icon: [pose] as drawn, [drop] pixels down, and [raw],
/// the Mac's pose it was made from, which the next move starts from.
@immutable
class NinjaTrayFrame {
  const NinjaTrayFrame(this.pose, {this.drop = 0, NinjaPose? raw})
    : raw = raw ?? pose;

  /// The rest pose, as it is drawn.
  NinjaTrayFrame.rest(NinjaPose pose, NinjaTraySize size)
    : this._made(NinjaTrayClip.trayPose(pose, size), pose);

  NinjaTrayFrame._made((NinjaPose, double) made, NinjaPose raw)
    : this(made.$1, drop: made.$2, raw: raw);

  final NinjaPose pose;
  final double drop;
  final NinjaPose raw;

  @override
  bool operator ==(Object other) =>
      other is NinjaTrayFrame && other.pose == pose && other.drop == drop;

  @override
  int get hashCode => Object.hash(pose, drop);
}

/// A move as a tray plays it at one size: frames at [fps], from the first
/// change to the pose it ends at.
class NinjaTrayClip {
  NinjaTrayClip._(this.name, this.frames);

  static const fps = 12;

  /// The move that plays at this size (a fall-back's, where it fell back).
  final String name;
  final List<NinjaTrayFrame> frames;

  /// The cast's [name], [move], from [from], at [size].
  factory NinjaTrayClip.play(
    String name,
    NinjaMove move,
    NinjaPose from,
    NinjaTraySize size,
  ) {
    var variant = NinjaSizeVariants.of(name, size.pixels);
    if (variant.fallback case final to?) {
      name = to;
      move = NinjaCast.everyMove[to]!;
      variant = NinjaSizeVariants.of(to, size.pixels);
    }
    if (variant.cels case final cels?) {
      return NinjaTrayClip._(name, [
        for (final cel in cels)
          for (var i = 0; i < cel.hold; i++)
            NinjaTrayFrame(cel.pose, drop: cel.drop.toDouble()),
      ]);
    }
    final count = math.max(1, (move.duration * fps).ceil());
    return NinjaTrayClip._(name, [
      for (var i = 1; i <= count; i++)
        () {
          final raw = move.poseAt(math.min(i / fps, move.duration), from);
          final (pose, drop) = trayPose(raw, size, variant.tweak);
          return NinjaTrayFrame(pose, drop: drop, raw: raw);
        }(),
    ]);
  }

  /// [pose] made safe for a tray at [size] (`trayPose` in the animator's
  /// allmoves.swift), with how many pixels it drops: no squash or stretch, a
  /// crouch a whole-pixel drop, hops, slides and sinks in whole pixels, below
  /// 32 no tilt, no edge-on instant in a turn and no smiling eye.
  static (NinjaPose, double) trayPose(
    NinjaPose pose,
    NinjaTraySize size, [
    NinjaTrayTweak tweak = const NinjaTrayTweak(),
  ]) {
    final m = size.pixelsPerPoint;
    final large = size.sizeClass == NinjaTrayClass.large;
    final v = pose.parts;
    double get(NinjaPart p) => v[p.index];
    void set(NinjaPart p, double value) => v[p.index] = value;
    double whole(double points) => (points * m).roundToDouble() / m;

    // A crouch keeps its bottom on the floor and lowers its top: here the
    // whole envelope drops by as much, so what is behind it still shows.
    final tall = get(NinjaPart.tall);
    var drop = tall < 1
        ? (math.min(tweak.dropCap, 1 - tall) * 239.7 * 28 / 470 * m)
              .roundToDouble()
        : 0.0;
    set(NinjaPart.tall, 1);
    final tilt = get(NinjaPart.tilt);
    set(NinjaPart.tilt, large ? tilt.clamp(-5, 5).toDouble() : 0);
    if (tweak.tiltToSide) {
      final jerk = tilt > 0.8
          ? 1
          : tilt < -0.8
          ? -1
          : 0;
      set(NinjaPart.side, get(NinjaPart.side) + jerk / m);
    }
    if (tweak.tiltToBob && tilt > 0.8) drop += 1;
    for (final part in const [NinjaPart.lift, NinjaPart.side, NinjaPart.sink]) {
      set(part, whole(get(part)));
    }
    if (!large) {
      for (final part in const [NinjaPart.turn, NinjaPart.flip]) {
        final value = get(part);
        if (math.cos(value * 2 * math.pi).abs() < 0.3 &&
            get(NinjaPart.folded) < 0.5) {
          // Past the edge: the nearest instant it still shows a face or its
          // back.
          final base = value.floorToDouble();
          final fraction = value - base;
          final near = const [0.2, 0.3, 0.7, 0.8].reduce(
            (a, b) => (a - fraction).abs() <= (b - fraction).abs() ? a : b,
          );
          set(part, base + near);
        }
      }
      // A smiling eye needs more than 3 px: below 32 it is a shut eye.
      set(NinjaPart.left, math.max(0, get(NinjaPart.left)));
      set(NinjaPart.right, math.max(0, get(NinjaPart.right)));
    }
    if (get(NinjaPart.propSize) > 0) {
      set(NinjaPart.propY, get(NinjaPart.propY) + tweak.propRaise);
      if (tweak.propX case final x?) set(NinjaPart.propX, x);
      set(
        NinjaPart.propX,
        get(NinjaPart.propX).clamp(-tweak.propReach, tweak.propReach),
      );
    }
    set(NinjaPart.propSize, get(NinjaPart.propSize) * tweak.propScale);
    if (tweak.splitPixel && get(NinjaPart.split) > 0) {
      set(NinjaPart.split, 1 / (1.5 * m));
    }
    return (pose.withParts(v), drop);
  }
}

/// What automatic timesheets puts in the icon's corner
/// (docs/automatic-timesheets.md § The recording indicator).
enum TrayMark { recording, paused }

/// Draws a tray icon: the logo's black disc, a grey ring around it on a dark
/// bar so it doesn't sink into it, and inside, white, the Mac's envelope at
/// one scale with its eyes cut out.
abstract final class NinjaTrayIcon {
  static const _black = ui.Color(0xFF050505);
  static const _ring = ui.Color(0xFF9E9E9E);
  static const _white = ui.Color(0xFFFFFFFF);

  static const _recording = ui.Color(0xFFFF3B30);

  /// The mark, in the lower corner by the clock, as the Mac's `marked` has it:
  /// a red dot while recording, two bars while paused, cut out of the ninja so
  /// it reads apart from it.
  static void _paintMark(
    ui.Canvas canvas,
    int pixels,
    TrayMark mark, {
    required bool darkBar,
  }) {
    // On whole pixels, or a 16-pixel icon blurs it.
    final d = (pixels * 0.44).roundToDouble();
    final gap = math.max(1, (pixels / 16).round()).toDouble();
    final p = pixels.toDouble();
    final box = ui.Rect.fromLTWH(p - d, p - d, d, d);
    canvas.drawOval(
      box.inflate(gap),
      ui.Paint()..blendMode = ui.BlendMode.clear,
    );
    switch (mark) {
      case TrayMark.recording:
        canvas.drawOval(box, ui.Paint()..color = _recording);
      case TrayMark.paused:
        final ink = ui.Paint()..color = darkBar ? _white : _black;
        final bar = math.max(2, (d * 0.3).round()).toDouble();
        final inset = math.max(1, (d * 0.1).round()).toDouble();
        for (final x in [box.left + inset, box.right - inset - bar]) {
          canvas.drawRect(ui.Rect.fromLTWH(x, box.top, bar, d), ink);
        }
    }
  }

  /// [frame] at [size], mirrored for a bar whose time is on the left.
  static Future<NinjaFrame> render(
    NinjaTrayFrame frame,
    NinjaTraySize size, {
    required bool darkBar,
    bool mirrored = false,
    TrayMark? mark,
  }) async {
    final p = size.pixels.toDouble();
    final m = size.pixelsPerPoint;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final middle = ui.Offset(p / 2, p / 2);
    canvas.drawCircle(
      middle,
      p / 2,
      ui.Paint()..color = darkBar ? _ring : _black,
    );
    final inner = ui.Path()
      ..addOval(ui.Rect.fromCircle(center: middle, radius: p / 2 - size.rim));
    canvas.drawPath(inner, ui.Paint()..color = _black);
    canvas
      ..save()
      ..clipPath(inner)
      // Its eyes are cut out of the white, and the disc shows through them.
      ..saveLayer(ui.Rect.fromLTWH(0, 0, p, p), ui.Paint())
      ..scale(m);
    NinjaIconRenderer.paint(
      canvas,
      mirrored ? frame.pose.mirrored : frame.pose,
      NinjaBar.dark,
      color: _white,
      drawing: NinjaDrawing(
        width: p / m,
        height: p / m,
        drop: (frame.drop + size.nudge) / m,
        pixelsPerPoint: m,
        simpler: size.sizeClass == NinjaTrayClass.small,
        cupsWithoutEyes: size.sizeClass == NinjaTrayClass.medium,
      ),
    );
    canvas
      ..restore()
      ..restore();
    if (mark != null) _paintMark(canvas, size.pixels, mark, darkBar: darkBar);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(size.pixels, size.pixels);
    picture.dispose();
    try {
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      final rgba = Uint8List.fromList(
        data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      _crispen(rgba, size.sizeClass == NinjaTrayClass.small ? 1 : 0.5);
      return NinjaFrame(size.pixels, size.pixels, rgba);
    } finally {
      image.dispose();
    }
  }

  /// Hand hinting's stand-in: pushes the greys of smoothed edges inside the
  /// disc towards black or white, so a line a pixel thin reads as a line and
  /// not a haze. What is see-through is left alone.
  static void _crispen(Uint8List rgba, double strength) {
    for (var i = 0; i < rgba.length; i += 4) {
      if (rgba[i + 3] < 253 || (rgba[i] - rgba[i + 2]).abs() > 2) continue;
      final l = rgba[i] / 255;
      final t = ((l - 0.5) * (1 + 0.9 * strength) + 0.5).clamp(0.0, 1.0);
      final v = (255 * (l + (t - l) * strength)).round().clamp(0, 255);
      rgba[i] = v;
      rgba[i + 1] = v;
      rgba[i + 2] = v;
    }
  }
}
