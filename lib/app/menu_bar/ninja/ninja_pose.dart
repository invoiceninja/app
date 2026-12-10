import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// The menu bar timer's ninja, as numbers: a Dart port of
/// `macos/Runner/NinjaMenuBarIcon.swift`'s `Pose`, `Ease`, `Key` and `Move`
/// (docs/menu-bar-timer.md). Nothing here draws; `ninja_icon_renderer.dart`
/// does.
///
/// Every number is the Swift's. `tools/ninja_parity` dumps the poses the Swift
/// plays and `test/app/menu_bar/ninja/ninja_parity_test.dart` checks these
/// against them, so a change here that the Swift doesn't have fails a test.

/// Swift's `min`, which keeps the first when the second is NaN.
double swiftMin(double x, double y) => y < x ? y : x;

/// Swift's `max`, which keeps the first when the second is NaN.
double swiftMax(double x, double y) => y >= x ? y : x;

/// Something with the ninja, drawn by the renderer.
enum NinjaProp {
  sparks,
  zed,
  sun,
  moon,
  fireworks,
  bubble,
  child,
  ears,
  barbell,
  dart,
  smoke,
  slot,
  letter,
  shades,
  disguise,
  tick;

  /// The rest go in front of it, or are a part of it.
  bool get isBehind => index <= NinjaProp.dart.index;
}

/// What the envelope folds itself into.
enum NinjaForm { star, plane, crane, ball, log, trio, runner, boat, battery }

/// The parts of a pose a move animates, in the Swift's order (`Move.parts`):
/// the order they are worked out in. `facing` is not one; it only mirrors.
enum NinjaPart {
  flap,
  rise,
  look,
  eyes,
  left,
  right,
  lift,
  tall,
  tilt,
  turn,
  flip,
  side,
  blade,
  split,
  sink,
  propSize,
  propWay,
  propX,
  propY,
  propTurn,
  folded,
  formX,
  formY,
  formTurn,
  formWay,
}

@immutable
class NinjaPose {
  const NinjaPose({
    this.flap = 1,
    this.rise = 1,
    this.look = 0,
    this.eyes = 1,
    this.left = 1,
    this.right = 1,
    this.lift = 0,
    this.tall = 1,
    this.tilt = 0,
    this.turn = 0,
    this.flip = 0,
    this.side = 0,
    this.blade = 0,
    this.split = 0,
    this.sink = 0,
    this.prop = NinjaProp.sparks,
    this.propSize = 0,
    this.propWay = 0,
    this.propX = 0,
    this.propY = 0,
    this.propTurn = 0,
    this.form = NinjaForm.star,
    this.folded = 0,
    this.formX = 0,
    this.formY = 0,
    this.formTurn = 0,
    this.formWay = 0,
    this.facing = 1,
  });

  /// How far the flap is lifted: 0 shut, 1 the logo's brow, 1.5 a raised one,
  /// and past that thrown open above the envelope.
  final double flap;

  /// How far the eyes have come up out of the pocket.
  final double rise;

  /// Where they look: 1 is at the time.
  final double look;
  final double eyes;

  /// 1 open, 0 shut, -1 shut and smiling.
  final double left;
  final double right;

  /// Off the ground, in points.
  final double lift;

  /// Its height; the width gives way, so that it keeps its volume.
  final double tall;

  /// In degrees, towards the time.
  final double tilt;

  /// Round, showing its back, and head over heels: once is 1.
  final double turn;
  final double flip;

  /// Sideways, in points, towards the time.
  final double side;

  /// How far a sword has cut across it, and how far apart that left its halves.
  final double blade;
  final double split;

  /// Down through a slot, in points.
  final double sink;

  /// Something with it: how big, where, in points from the middle, and how far
  /// along and round.
  final NinjaProp prop;
  final double propSize;
  final double propWay;
  final double propX;
  final double propY;
  final double propTurn;

  /// What it has turned into, how far, where, and how far round.
  final NinjaForm form;
  final double folded;
  final double formX;
  final double formY;
  final double formTurn;
  final double formWay;

  /// Which way a thing with a front faces.
  final double facing;

  /// The logo.
  static const awake = NinjaPose();

  /// A plain envelope.
  static const asleep = NinjaPose(flap: 0, rise: 0);

  /// A sidelong look at the time, while the menu asks about a night the
  /// computer slept through.
  static const wary = NinjaPose(flap: 1.2, look: 1, left: 0.4, right: 0.4);

  double operator [](NinjaPart part) => switch (part) {
    NinjaPart.flap => flap,
    NinjaPart.rise => rise,
    NinjaPart.look => look,
    NinjaPart.eyes => eyes,
    NinjaPart.left => left,
    NinjaPart.right => right,
    NinjaPart.lift => lift,
    NinjaPart.tall => tall,
    NinjaPart.tilt => tilt,
    NinjaPart.turn => turn,
    NinjaPart.flip => flip,
    NinjaPart.side => side,
    NinjaPart.blade => blade,
    NinjaPart.split => split,
    NinjaPart.sink => sink,
    NinjaPart.propSize => propSize,
    NinjaPart.propWay => propWay,
    NinjaPart.propX => propX,
    NinjaPart.propY => propY,
    NinjaPart.propTurn => propTurn,
    NinjaPart.folded => folded,
    NinjaPart.formX => formX,
    NinjaPart.formY => formY,
    NinjaPart.formTurn => formTurn,
    NinjaPart.formWay => formWay,
  };

  /// Every part, in [NinjaPart] order.
  List<double> get parts => [for (final part in NinjaPart.values) this[part]];

  /// A pose with [values] (in [NinjaPart] order) for its parts.
  NinjaPose withParts(
    List<double> values, {
    NinjaProp? prop,
    NinjaForm? form,
    double? facing,
  }) {
    double v(NinjaPart part) => values[part.index];
    return NinjaPose(
      flap: v(NinjaPart.flap),
      rise: v(NinjaPart.rise),
      look: v(NinjaPart.look),
      eyes: v(NinjaPart.eyes),
      left: v(NinjaPart.left),
      right: v(NinjaPart.right),
      lift: v(NinjaPart.lift),
      tall: v(NinjaPart.tall),
      tilt: v(NinjaPart.tilt),
      turn: v(NinjaPart.turn),
      flip: v(NinjaPart.flip),
      side: v(NinjaPart.side),
      blade: v(NinjaPart.blade),
      split: v(NinjaPart.split),
      sink: v(NinjaPart.sink),
      prop: prop ?? this.prop,
      propSize: v(NinjaPart.propSize),
      propWay: v(NinjaPart.propWay),
      propX: v(NinjaPart.propX),
      propY: v(NinjaPart.propY),
      propTurn: v(NinjaPart.propTurn),
      form: form ?? this.form,
      folded: v(NinjaPart.folded),
      formX: v(NinjaPart.formX),
      formY: v(NinjaPart.formY),
      formTurn: v(NinjaPart.formTurn),
      formWay: v(NinjaPart.formWay),
      facing: facing ?? this.facing,
    );
  }

  /// The same pose with one part changed.
  NinjaPose withPart(NinjaPart part, double value) =>
      withParts(parts..[part.index] = value);

  /// For a bar that has the time on the left.
  NinjaPose get mirrored {
    final v = parts;
    v[NinjaPart.left.index] = right;
    v[NinjaPart.right.index] = left;
    for (final part in const [
      NinjaPart.look,
      NinjaPart.tilt,
      NinjaPart.turn,
      NinjaPart.side,
      NinjaPart.propX,
      NinjaPart.propTurn,
      NinjaPart.formX,
      NinjaPart.formTurn,
    ]) {
      v[part.index] = -v[part.index];
    }
    return withParts(v, facing: -facing);
  }

  @override
  bool operator ==(Object other) =>
      other is NinjaPose &&
      other.prop == prop &&
      other.form == form &&
      other.facing == facing &&
      listEquals(other.parts, parts);

  @override
  int get hashCode => Object.hash(prop, form, facing, Object.hashAll(parts));

  @override
  String toString() {
    final changed = [
      for (final part in NinjaPart.values)
        if (this[part] != NinjaPose.awake[part]) '${part.name}: ${this[part]}',
    ];
    return 'NinjaPose(${[...changed, 'prop: ${prop.name}', 'form: ${form.name}', if (facing != 1) 'facing: $facing'].join(', ')})';
  }
}

/// How a key gets from where its part was to its value.
enum NinjaEase {
  rise,
  fall,
  glide,

  /// Past it, back, and still.
  spring;

  double call(double t) => switch (this) {
    NinjaEase.rise => t * (2 - t),
    NinjaEase.fall => t * t,
    NinjaEase.glide => t * t * (3 - 2 * t),
    NinjaEase.spring =>
      1 - math.cos(2.5 * math.pi * t) * math.pow(1 - t, 3).toDouble(),
  };
}

/// One part of a pose going to [value], starting [at] seconds into a move and
/// taking [over] seconds.
@immutable
class NinjaKey {
  const NinjaKey(this.at, this.value, this.over, [this.ease = NinjaEase.glide]);

  final double at;
  final double value;
  final double over;
  final NinjaEase ease;

  @override
  bool operator ==(Object other) =>
      other is NinjaKey &&
      other.at == at &&
      other.value == value &&
      other.over == over &&
      other.ease == ease;

  @override
  int get hashCode => Object.hash(at, value, over, ease);

  @override
  String toString() => 'NinjaKey($at, $value, $over, ${ease.name})';
}

/// Each part of the pose has keys of its own, so that they can overlap. Every
/// key starts from wherever its part is, so a move can begin in the middle of
/// another.
class NinjaMove {
  NinjaMove({
    required this.to,
    this.prop,
    this.form,
    Map<NinjaPart, List<NinjaKey>> keys = const {},
  }) : keys = Map.unmodifiable(keys),
       duration =
           keys.values
               .expand((k) => k)
               .map((k) => k.at + k.over)
               .fold<double?>(null, (a, b) => a == null ? b : swiftMax(a, b)) ??
           quick;

  /// Where it ends.
  final NinjaPose to;
  final NinjaProp? prop;
  final NinjaForm? form;
  final Map<NinjaPart, List<NinjaKey>> keys;

  /// Seconds, to the end of its last key.
  final double duration;

  /// How long whatever an earlier move left takes to go home.
  static const quick = 0.2;

  /// Each part's keys, with a quick one first to take home whatever an earlier
  /// move left of a part this one doesn't start on at once.
  late final List<List<NinjaKey>> _played = [
    for (final part in NinjaPart.values)
      () {
        final own = keys[part] ?? const <NinjaKey>[];
        if (own.isEmpty || own.first.at >= quick) {
          return [NinjaKey(0, to[part], quick), ...own];
        }
        return own;
      }(),
  ];

  /// The pose [time] seconds in, having started from [start].
  NinjaPose poseAt(double time, NinjaPose start) {
    if (!(time < duration)) return to;
    final v = start.parts;
    // Caught in a turn, it goes the short way round.
    for (final part in const [
      NinjaPart.turn,
      NinjaPart.flip,
      NinjaPart.formTurn,
    ]) {
      v[part.index] -= _rounded(v[part.index]);
    }
    // By when an earlier move's is gone.
    final settled = time >= quick;
    for (final part in NinjaPart.values) {
      final keys = _played[part.index];
      for (var i = 0; i < keys.length; i++) {
        final key = keys[i];
        if (!(time > key.at)) continue;
        final until = i + 1 < keys.length
            ? swiftMin(time, keys[i + 1].at)
            : time;
        final t = swiftMin(1, (until - key.at) / key.over);
        v[part.index] += (key.value - v[part.index]) * key.ease(t);
      }
    }
    return start.withParts(
      v,
      prop: settled ? (prop ?? start.prop) : start.prop,
      form: settled ? (form ?? start.form) : start.form,
    );
  }

  /// Swift's `rounded()`: half away from zero.
  static double _rounded(double v) => v.isFinite ? v.roundToDouble() : v;
}
