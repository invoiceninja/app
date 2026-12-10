import 'package:admin/app/menu_bar/ninja/ninja_pose.dart';

/// What the menu bar's icon does: a Dart port of
/// `macos/Runner/NinjaMenuBarMoves.swift`, key for key (docs/menu-bar-timer.md).
/// The Swift is the reference; `tools/ninja_parity` checks the two agree.
abstract final class NinjaMoves {
  // The loved ones

  /// A timer started: the envelope crouches and hops, and as it lands the flap
  /// flies open and out pop the eyes. They find the time, blink, and down comes
  /// the brow: game face.
  static final wake = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.tall: [
        _k(0, 0.84, 0.17), _k(0.2, 1.08, 0.06, NinjaEase.rise),
        _k(0.25, 0.98, 0.08), _k(0.36, 1.05, 0.06),
        _k(0.42, 0.84, 0.06, NinjaEase.rise),
        _k(0.48, 1, 0.3, NinjaEase.spring),
        // The brow lands.
        _k(0.98, 0.92, 0.05, NinjaEase.rise),
        _k(1.04, 1, 0.36, NinjaEase.spring),
      ],
      NinjaPart.lift: [
        _k(0.23, 2, 0.1, NinjaEase.rise),
        _k(0.33, 0, 0.09, NinjaEase.fall),
      ],
      NinjaPart.flap: [
        _k(0, 0, 0.15),
        _k(0.36, 3, 0.12, NinjaEase.rise),
        _k(0.48, 2, 0.3, NinjaEase.spring),
        _k(0.86, 2.2, 0.07, NinjaEase.rise),
        _k(0.93, 0.7, 0.07, NinjaEase.fall),
        _k(1.02, 1, 0.36, NinjaEase.spring),
      ],
      NinjaPart.rise: [_k(0, 0, 0.15), _k(0.41, 1, 0.3, NinjaEase.spring)],
      NinjaPart.eyes: [_k(0.41, 1.15, 0.1), _k(0.9, 1, 0.1)],
      NinjaPart.look: [_k(0.64, 1, 0.07, NinjaEase.rise), _k(0.9, 0, 0.08)],
      NinjaPart.tilt: [_k(0.68, 2.5, 0.16, NinjaEase.rise), _k(0.84, 0, 0.12)],
      NinjaPart.left: _blink(0.87),
      NinjaPart.right: _blink(0.87),
    },
  );

  /// Changed to another task: it spins round, showing the side with the stamp,
  /// and comes back in character.
  static final spin = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.look: [_k(0, -1, 0.1), _k(0.2, 1, 0.06), _k(0.5, 0, 0.12)],
      NinjaPart.tall: [
        _k(0.03, 0.87, 0.15),
        _k(0.19, 1.07, 0.06, NinjaEase.rise),
        _k(0.25, 0.98, 0.1),
        _k(0.42, 1.05, 0.08),
        _k(0.5, 0.86, 0.06, NinjaEase.rise),
        _k(0.56, 1, 0.4, NinjaEase.spring),
      ],
      NinjaPart.tilt: [_k(0.02, -3, 0.15), _k(0.18, 0, 0.1)],
      NinjaPart.turn: [_k(0.17, 1, 0.36)],
      NinjaPart.lift: [
        _k(0.22, 2, 0.14, NinjaEase.rise),
        _k(0.36, 0, 0.15, NinjaEase.fall),
      ],
      NinjaPart.flap: [
        _k(0.02, 0.75, 0.14),
        _k(0.4, 1.9, 0.15, NinjaEase.rise),
        _k(0.58, 1, 0.4, NinjaEase.spring),
      ],
    },
  );

  /// Stopped from the menu: a job well done.
  static final wink = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.tall: [
        _k(0, 0.9, 0.12),
        _k(0.12, 1.02, 0.1, NinjaEase.rise),
        _k(0.22, 1, 0.2, NinjaEase.spring),
        _k(0.66, 0.96, 0.08),
        _k(0.76, 1, 0.24, NinjaEase.spring),
      ],
      NinjaPart.tilt: [
        _k(0, -1.5, 0.12),
        _k(0.12, 4.8, 0.14, NinjaEase.rise),
        _k(0.26, 4, 0.3),
        _k(0.66, 0, 0.34, NinjaEase.spring),
      ],
      NinjaPart.flap: [
        _k(0, 0.85, 0.12),
        _k(0.14, 1.4, 0.14, NinjaEase.rise),
        _k(0.66, 1, 0.34, NinjaEase.spring),
      ],
      NinjaPart.right: [_k(0.12, -1, 0.1), _k(0.66, 1, 0.1)],
    },
  );

  /// Nothing left to time: it nods off, catches itself, and is gone.
  static final doze = NinjaMove(
    to: NinjaPose.asleep,
    keys: {
      NinjaPart.left: _drowse,
      NinjaPart.right: _drowse,
      NinjaPart.flap: [
        _k(0, 1.25, 0.3),
        _k(0.4, 1.5, 0.08, NinjaEase.rise),
        _k(0.6, 0, 0.34, NinjaEase.fall),
      ],
      NinjaPart.rise: [
        _k(0, 0.97, 0.34),
        _k(0.4, 1.05, 0.08, NinjaEase.rise),
        _k(0.66, 0, 0.26, NinjaEase.fall),
      ],
      NinjaPart.tilt: [
        _k(0.04, 3.5, 0.34, NinjaEase.fall),
        _k(0.4, -1, 0.1, NinjaEase.rise),
        _k(0.52, 0, 0.2),
      ],
      NinjaPart.tall: [
        _k(0, 0.94, 0.36),
        _k(0.4, 1.05, 0.08, NinjaEase.rise),
        _k(0.5, 1, 0.1),
        _k(0.62, 0.93, 0.34),
        _k(0.98, 1, 0.22),
      ],
    },
  );

  static final _drowse = [
    _k(0, 0.12, 0.34),
    _k(0.4, 1, 0.06, NinjaEase.rise),
    _k(0.56, 0, 0.16),
  ];

  /// The menu opens under it.
  static final notice = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.flap: [
        _k(0, 1.5, 0.1, NinjaEase.rise),
        _k(0.3, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.tall: [
        _k(0, 1.04, 0.1, NinjaEase.rise),
        _k(0.24, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.left: _blink(0.18),
      NinjaPart.right: _blink(0.18),
    },
  );

  /// The same, asleep: the ninja takes a look.
  static final peek = NinjaMove(
    to: NinjaPose.asleep,
    keys: {
      NinjaPart.flap: [
        _k(0, 0.8, 0.16, NinjaEase.rise),
        _k(0.52, 0, 0.12, NinjaEase.fall),
      ],
      NinjaPart.rise: [
        _k(0.08, 0.9, 0.2, NinjaEase.spring),
        _k(0.48, 0, 0.14, NinjaEase.fall),
      ],
      NinjaPart.look: [_k(0.2, -0.8, 0.06), _k(0.36, 0.8, 0.08)],
      NinjaPart.tall: [
        _k(0, 1.03, 0.16),
        _k(0.6, 0.95, 0.06, NinjaEase.rise),
        _k(0.66, 1, 0.24, NinjaEase.spring),
      ],
    },
  );

  /// Its eyes narrow, and then slide over to the time.
  static final suspect = NinjaMove(
    to: NinjaPose.wary,
    keys: {
      NinjaPart.flap: [_k(0, NinjaPose.wary.flap, 0.2, NinjaEase.rise)],
      NinjaPart.look: [_k(0.26, NinjaPose.wary.look, 0.18)],
    },
  );

  // Now and then, instead

  /// A start: something inside wants out.
  static final rattle = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.tilt: [
        _k(0, -4, 0.07, NinjaEase.rise),
        _k(0.07, 0, 0.1, NinjaEase.fall),
        _k(0.28, 4, 0.07, NinjaEase.rise),
        _k(0.35, 0, 0.1, NinjaEase.fall),
      ],
      NinjaPart.side: [
        _k(0, -1, 0.07, NinjaEase.rise),
        _k(0.28, 1, 0.07, NinjaEase.rise),
        _k(0.42, 0, 0.1),
      ],
      NinjaPart.lift: _hop(0, 0.7, 0.17) + _hop(0.28, 0.7, 0.17),
      NinjaPart.flap: [
        _k(0, 0, 0.1),
        _k(0.63, 3, 0.1, NinjaEase.rise),
        _k(0.73, 1.95, 0.24, NinjaEase.spring),
        _k(1.05, 0.7, 0.07, NinjaEase.fall),
        _k(1.12, 1, 0.36, NinjaEase.spring),
      ],
      NinjaPart.rise: [_k(0, 0, 0.1), _k(0.66, 1, 0.28, NinjaEase.spring)],
      NinjaPart.eyes: [_k(0.66, 1.15, 0.1), _k(1, 1, 0.1)],
      NinjaPart.tall: [
        _k(0.47, 0.8, 0.13),
        _k(0.62, 1.08, 0.06, NinjaEase.rise),
        _k(0.69, 1, 0.3, NinjaEase.spring),
        _k(1.1, 0.92, 0.05, NinjaEase.rise),
        _k(1.15, 1, 0.33, NinjaEase.spring),
      ],
      NinjaPart.left: _blink(0.98),
      NinjaPart.right: _blink(0.98),
    },
  );

  /// A start: is the coast clear?
  static final periscope = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.flap: [
        _k(0, 0.8, 0.2, NinjaEase.rise),
        _k(0.68, 0, 0.08, NinjaEase.fall),
        _k(0.9, 2.4, 0.1, NinjaEase.rise),
        _k(1.03, 0.7, 0.08, NinjaEase.fall),
        _k(1.12, 1, 0.36, NinjaEase.spring),
      ],
      NinjaPart.rise: [
        _k(0.06, 0.8, 0.24, NinjaEase.spring),
        _k(0.64, 0, 0.1, NinjaEase.fall),
        _k(0.9, 1, 0.2, NinjaEase.spring),
      ],
      NinjaPart.look: [_k(0.22, -1, 0.07), _k(0.44, 1, 0.08), _k(0.7, 0, 0.05)],
      NinjaPart.tall: [
        _k(0.7, 0.82, 0.12),
        _k(0.86, 1.08, 0.06, NinjaEase.rise),
        _k(0.94, 1, 0.1),
        _k(1.06, 0.88, 0.05, NinjaEase.rise),
        _k(1.12, 1, 0.36, NinjaEase.spring),
      ],
      NinjaPart.lift: _hop(0.87, 2, 0.2),
    },
  );

  /// A switch: head over heels.
  static final somersault = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.tall: [
        _k(0, 0.82, 0.16),
        _k(0.18, 1.06, 0.06, NinjaEase.rise),
        _k(0.25, 1, 0.1),
        _k(0.54, 0.84, 0.06, NinjaEase.rise),
        _k(0.6, 1, 0.36, NinjaEase.spring),
      ],
      NinjaPart.flip: [_k(0.2, 1, 0.33)],
      NinjaPart.lift: _hop(0.2, 1.6, 0.34),
      NinjaPart.flap: [
        _k(0, 0.75, 0.16),
        _k(0.44, 1.9, 0.12, NinjaEase.rise),
        _k(0.62, 1, 0.36, NinjaEase.spring),
      ],
      NinjaPart.left: _blink(0.66),
      NinjaPart.right: _blink(0.66),
    },
  );

  /// A switch: the wrong way round. Nobody saw that.
  static final whoops = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.look: [_k(0, -1, 0.1), _k(0.18, 1, 0.06), _k(0.6, 0, 0.1)],
      NinjaPart.tilt:
          [_k(0.02, -3, 0.14), _k(0.17, 0, 0.08)] +
          _shake(0.64, 1.6, 2, each: 0.07),
      NinjaPart.tall: [
        _k(0.02, 0.87, 0.14),
        _k(0.18, 1.06, 0.06, NinjaEase.rise),
        _k(0.24, 1, 0.1),
        _k(0.54, 0.86, 0.05, NinjaEase.rise),
        _k(0.59, 1, 0.2, NinjaEase.spring),
        _k(0.8, 0.9, 0.09),
        _k(0.89, 1.04, 0.06, NinjaEase.rise),
        _k(0.97, 1, 0.08),
        _k(1.11, 0.86, 0.05, NinjaEase.rise),
        _k(1.16, 1, 0.34, NinjaEase.spring),
      ],
      NinjaPart.turn: [_k(0.16, 1.5, 0.42), _k(0.88, 2, 0.22)],
      NinjaPart.lift: _hop(0.2, 2, 0.34) + _hop(0.89, 1.4, 0.22),
      NinjaPart.flap: [
        _k(0.02, 0.75, 0.14),
        _k(0.6, 1.45, 0.2),
        _k(1.16, 1, 0.34, NinjaEase.spring),
      ],
      NinjaPart.left: _blink(1.18),
      NinjaPart.right: _blink(1.18),
    },
  );

  /// A stop: hooray!
  static final glee = NinjaMove(
    to: NinjaPose.awake,
    prop: NinjaProp.sparks,
    keys: {
      NinjaPart.tall: [
        _k(0, 0.84, 0.14),
        _k(0.15, 1.05, 0.06, NinjaEase.rise),
        _k(0.22, 1, 0.1),
        _k(0.38, 0.74, 0.06, NinjaEase.rise),
        _k(0.46, 0.8, 0.16),
        _k(0.66, 1, 0.4, NinjaEase.spring),
      ],
      NinjaPart.lift: _hop(0.16, 2, 0.22),
      NinjaPart.flap: [_k(0.08, 1.4, 0.1), _k(0.9, 1, 0.3, NinjaEase.spring)],
      NinjaPart.left: [_k(0.06, -1, 0.1), _k(0.9, 1, 0.1)],
      NinjaPart.right: [_k(0.06, -1, 0.1), _k(0.9, 1, 0.1)],
      NinjaPart.propSize: [
        _k(0.38, 1, 0.14, NinjaEase.rise),
        _k(0.58, 0, 0.12, NinjaEase.fall),
      ],
      NinjaPart.propWay: [
        _k(0.38, 1, 0.12, NinjaEase.rise),
        _k(0.58, 0, 0.14, NinjaEase.fall),
      ],
    },
  );

  /// A stop: a clean cut.
  static final slash = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.flap: [
        _k(0, 0.72, 0.16),
        _k(0.64, 1.45, 0.1, NinjaEase.rise),
        _k(1.12, 1, 0.36, NinjaEase.spring),
      ],
      NinjaPart.tall: [
        _k(0, 0.9, 0.18),
        _k(0.2, 1, 0.06),
        _k(1.08, 0.9, 0.05, NinjaEase.rise),
        _k(1.13, 1, 0.36, NinjaEase.spring),
      ],
      NinjaPart.blade: [_k(0.22, 1, 0.1), _k(1.07, 0, 0.01)],
      NinjaPart.split: [
        _k(0.5, 1, 0.12, NinjaEase.rise),
        _k(1, 0, 0.08, NinjaEase.fall),
      ],
      NinjaPart.rise: [_k(0.7, 0.82, 0.08), _k(0.98, 1, 0.08)],
      NinjaPart.look: [
        _k(0.7, 0.6, 0.08),
        _k(0.85, -0.6, 0.08),
        _k(0.98, 0, 0.06),
      ],
      NinjaPart.tilt: _shake(1.09, 2, 4, each: 0.06),
      NinjaPart.left: _blink(1.14),
      NinjaPart.right: _blink(1.14),
    },
  );

  /// Nodding off: a yawn, and it's snoring.
  static final yawn = NinjaMove(
    to: NinjaPose.asleep,
    prop: NinjaProp.zed,
    keys: {
      NinjaPart.left: [_k(0, 0, 0.24)],
      NinjaPart.right: [_k(0, 0, 0.24)],
      NinjaPart.flap: [_k(0, 2.6, 0.4), _k(0.62, 0, 0.22, NinjaEase.fall)],
      NinjaPart.tall: [
        _k(0, 0.9, 0.12),
        _k(0.12, 0.98, 0.34),
        _k(0.62, 0.76, 0.26),
        _k(0.9, 0.82, 0.24),
        _k(1.16, 0.77, 0.24),
        _k(1.46, 1, 0.34),
      ],
      NinjaPart.rise: [_k(0, 1.08, 0.3), _k(0.6, 0, 0.2, NinjaEase.fall)],
      NinjaPart.propSize: [
        _k(0.94, 1, 0.2, NinjaEase.rise),
        _k(1.4, 0, 0.14, NinjaEase.fall),
      ],
      NinjaPart.propWay: [_k(0.94, 1, 0.56, NinjaEase.rise)],
    },
  );

  /// Nodding off: out like a light.
  static final faint = NinjaMove(
    to: NinjaPose.asleep,
    keys: {
      NinjaPart.flap: [
        _k(0, 1.5, 0.1, NinjaEase.rise),
        _k(0.42, 0, 0.12, NinjaEase.fall),
      ],
      NinjaPart.rise: [_k(0, 1, 0.05), _k(0.42, 0, 0.12, NinjaEase.fall)],
      NinjaPart.left: [_k(0.16, 0, 0.2)],
      NinjaPart.right: [_k(0.16, 0, 0.2)],
      NinjaPart.tilt: [
        _k(0, -2, 0.16),
        _k(0.18, 3.5, 0.26),
        _k(0.44, 0, 0.1, NinjaEase.fall),
      ],
      NinjaPart.tall: [
        _k(0.02, 1.05, 0.14),
        _k(0.44, 0.74, 0.1, NinjaEase.fall),
        _k(0.56, 1, 0.4, NinjaEase.spring),
      ],
    },
  );

  /// The menu, awake: at your service.
  static final salute = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.tall: [
        _k(0, 0.9, 0.08),
        _k(0.08, 1.06, 0.06, NinjaEase.rise),
        _k(0.15, 1, 0.08),
        _k(0.26, 0.92, 0.05, NinjaEase.rise),
        _k(0.31, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.lift: _hop(0.09, 1.8, 0.18),
      NinjaPart.flap: [
        _k(0.06, 1.9, 0.1, NinjaEase.rise),
        _k(0.36, 1, 0.3, NinjaEase.spring),
      ],
    },
  );

  /// The menu, awake: a look at what's on it.
  static final peer = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.rise: [_k(0, 0.72, 0.12, NinjaEase.rise), _k(0.5, 1, 0.14)],
      NinjaPart.flap: [
        _k(0, 1.4, 0.12, NinjaEase.rise),
        _k(0.5, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.tall: [_k(0, 0.95, 0.14), _k(0.48, 1, 0.3, NinjaEase.spring)],
      NinjaPart.look: [
        _k(0.16, -0.5, 0.1),
        _k(0.32, 0.5, 0.12),
        _k(0.5, 0, 0.1),
      ],
    },
  );

  /// The menu, asleep: caught napping.
  static final startle = NinjaMove(
    to: NinjaPose.asleep,
    keys: {
      NinjaPart.lift: _hop(0.02, 2, 0.2),
      NinjaPart.tall: [
        _k(0.22, 0.86, 0.05, NinjaEase.rise),
        _k(0.27, 1, 0.3, NinjaEase.spring),
        _k(0.7, 0.92, 0.1),
        _k(0.82, 1, 0.2),
      ],
      NinjaPart.flap: [
        _k(0.02, 2.2, 0.1, NinjaEase.rise),
        _k(0.6, 1.2, 0.1),
        _k(0.74, 0, 0.12, NinjaEase.fall),
      ],
      NinjaPart.rise: [
        _k(0.04, 1, 0.2, NinjaEase.spring),
        _k(0.72, 0, 0.12, NinjaEase.fall),
      ],
      NinjaPart.eyes: [_k(0.04, 1.2, 0.1), _k(0.56, 1, 0.1)],
      NinjaPart.left: [_k(0.56, 0, 0.1)],
      NinjaPart.right: [_k(0.56, 0, 0.1)],
    },
  );

  /// One eye only.
  static final oneEye = NinjaMove(
    to: NinjaPose.asleep,
    keys: {
      NinjaPart.left: [_k(0, 0, 0.01)],
      NinjaPart.flap: [_k(0, 1.1, 0.24), _k(1.06, 0, 0.2, NinjaEase.fall)],
      NinjaPart.rise: [_k(0.04, 1, 0.22), _k(1.06, 0, 0.18, NinjaEase.fall)],
      NinjaPart.right: [
        _k(0.02, 0.1, 0.02),
        _k(0.28, 1, 0.12),
        _k(0.96, 0, 0.12),
      ],
      NinjaPart.look: [_k(0.46, 1, 0.08), _k(0.72, -0.6, 0.1)],
      NinjaPart.tall: [_k(1.1, 0.94, 0.12), _k(1.22, 1, 0.2)],
    },
  );

  /// Animations have just been turned on.
  static NinjaMove hello(NinjaPose end) {
    final eyes = [_k(0.3, -1, 0.1), _k(1.1, end.left, 0.1)];
    return NinjaMove(
      to: end,
      keys: {
        NinjaPart.tall: [
          _k(0, 0.86, 0.13),
          _k(0.13, 1.06, 0.08, NinjaEase.rise),
          _k(0.22, 1, 0.3, NinjaEase.spring),
        ],
        NinjaPart.flap: [
          _k(0.12, 2, 0.12, NinjaEase.rise),
          _k(1.14, end.flap, 0.3),
        ],
        NinjaPart.rise: [
          _k(0.14, 1, 0.26, NinjaEase.spring),
          _k(1.18, end.rise, 0.24),
        ],
        NinjaPart.left: eyes,
        NinjaPart.right: eyes,
        NinjaPart.tilt: [
          _k(0.32, 4.5, 0.14),
          _k(0.46, -4, 0.2),
          _k(0.66, 4, 0.2),
          _k(0.86, -3, 0.18),
          _k(1.04, 0, 0.16),
        ],
      },
    );
  }

  // More starts

  /// Cracks its neck.
  static final neck = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.left: [_k(0, 0.45, 0.12), _k(1.02, 1, 0.08)],
      NinjaPart.right: [_k(0, 0.45, 0.12), _k(1.02, 1, 0.08)],
      NinjaPart.flap: [
        _k(0.04, 1.1, 0.26),
        _k(1.02, 0.72, 0.07, NinjaEase.fall),
        _k(1.1, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.rise: [_k(0.08, 1, 0.24)],
      NinjaPart.tilt: [
        _k(0.4, -1, 0.06),
        _k(0.46, 5, 0.06, NinjaEase.rise),
        _k(0.68, -5, 0.08, NinjaEase.rise),
        _k(0.94, 0, 0.1),
      ],
      NinjaPart.tall: [
        _k(0.46, 0.95, 0.04),
        _k(0.5, 1, 0.14),
        _k(0.7, 0.95, 0.04),
        _k(0.74, 1, 0.14),
        _k(1.06, 0.93, 0.05),
        _k(1.11, 1, 0.3, NinjaEase.spring),
      ],
    },
  );

  /// Behind its own letter, in case you're looking.
  static final letter = NinjaMove(
    to: NinjaPose.awake,
    prop: NinjaProp.letter,
    keys: {
      NinjaPart.flap: [
        _k(0, 0, 0.1),
        _k(0.1, 1.5, 0.2, NinjaEase.rise),
        _k(1.3, 0.72, 0.08, NinjaEase.fall),
        _k(1.4, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.rise: [_k(0, 0, 0.1), _k(0.5, 1, 0.02)],
      NinjaPart.propSize: [
        _k(0.22, 0.92, 0.18, NinjaEase.rise),
        _k(0.8, 0.25, 0.16),
        _k(1.24, 0, 0.1, NinjaEase.fall),
      ],
      NinjaPart.tall: [
        _k(0, 0.9, 0.12),
        _k(0.18, 1.02, 0.12, NinjaEase.rise),
        _k(0.32, 1, 0.2),
        _k(1.32, 0.92, 0.05),
        _k(1.37, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.look: [_k(0.94, -1, 0.06), _k(1.1, 1, 0.08), _k(1.26, 0, 0.06)],
    },
  );

  /// From nowhere.
  static final poof = NinjaMove(
    to: NinjaPose.awake,
    prop: NinjaProp.smoke,
    keys: {
      NinjaPart.tall: [
        _k(0, 0.82, 0.2),
        _k(0.4, 1, 0.1),
        _k(1.1, 0.92, 0.05),
        _k(1.15, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.propSize: [
        _k(0.2, 1, 0.12, NinjaEase.rise),
        _k(0.46, 0, 0.34, NinjaEase.fall),
      ],
      NinjaPart.propWay: [
        _k(0.2, 1, 0.14, NinjaEase.rise),
        _k(0.46, 1.15, 0.34),
      ],
      NinjaPart.flap: [
        _k(0, 0, 0.1),
        _k(0.36, 1.45, 0.02),
        _k(1.04, 0.72, 0.07, NinjaEase.fall),
        _k(1.12, 1, 0.34, NinjaEase.spring),
      ],
      NinjaPart.rise: [_k(0, 0, 0.1), _k(0.36, 1, 0.02)],
      NinjaPart.left: [_k(0, 0, 0.1), _k(0.82, 1, 0.08)],
      NinjaPart.right: [_k(0, 0, 0.1), _k(0.82, 1, 0.08)],
    },
  );

  /// Once round the walls.
  static final parkour = NinjaMove(
    to: NinjaPose.awake,
    form: NinjaForm.runner,
    keys: {
      NinjaPart.tall: [
        _k(0, 0.8, 0.2),
        _k(0.36, 1, 0.1),
        _k(1.5, 0.8, 0.06, NinjaEase.rise),
        _k(1.58, 1, 0.36, NinjaEase.spring),
      ],
      NinjaPart.flap: [
        _k(0, 0.9, 0.2),
        _k(1.48, 1.6, 0.1),
        _k(1.66, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.rise: [_k(0, 1, 0.2)],
      NinjaPart.folded: [_k(0.22, 1, 0.12), _k(1.36, 0, 0.12)],
      NinjaPart.formWay: [_k(0.2, 0, 0), _k(0.34, 1, 1)],
    },
  );

  // More switches

  /// Folds itself into a throwing star.
  static final star = NinjaMove(
    to: NinjaPose.awake,
    form: NinjaForm.star,
    keys: {
      NinjaPart.tilt: [_k(0, -3, 0.16), _k(0.18, 0, 0.06)],
      NinjaPart.tall: [
        _k(0, 0.85, 0.18),
        _k(0.3, 1, 0.1),
        _k(0.9, 0.8, 0.06, NinjaEase.rise),
        _k(0.98, 1, 0.36, NinjaEase.spring),
      ],
      NinjaPart.folded: [_k(0.2, 1, 0.16), _k(0.74, 0, 0.14)],
      NinjaPart.formTurn: [_k(0.2, -0.5, 0), _k(0.22, 1.75, 0.66)],
      NinjaPart.flap: [
        _k(0, 0.75, 0.16),
        _k(0.6, 1.9, 0.2),
        _k(1, 1, 0.34, NinjaEase.spring),
      ],
      NinjaPart.left: _blink(1.06),
      NinjaPart.right: _blink(1.06),
    },
  );

  /// In the post; and here's the next one.
  static final posted = NinjaMove(
    to: NinjaPose.awake,
    prop: NinjaProp.slot,
    keys: {
      NinjaPart.propSize: [_k(0.2, 1, 0.1), _k(1.24, 0, 0.14)],
      NinjaPart.tall: [
        _k(0, 0.86, 0.16),
        _k(0.18, 1.05, 0.08, NinjaEase.rise),
        _k(0.3, 1, 0.1),
        _k(1.26, 0.86, 0.05, NinjaEase.rise),
        _k(1.31, 1, 0.32, NinjaEase.spring),
      ],
      NinjaPart.lift: [
        _k(0.18, 2, 0.12, NinjaEase.rise),
        _k(0.32, 0, 0.06, NinjaEase.fall),
      ],
      NinjaPart.sink: [
        _k(0.32, 20, 0.14, NinjaEase.fall),
        _k(0.64, 8.5, 0.12, NinjaEase.rise),
        _k(1.1, 0, 0.12),
      ],
      NinjaPart.flap: [
        _k(0, 0.75, 0.16),
        _k(0.5, 1.4, 0.04),
        _k(1.26, 1, 0.34, NinjaEase.spring),
      ],
      NinjaPart.look: [_k(0.76, -1, 0.07), _k(0.94, 1, 0.08), _k(1.1, 0, 0.06)],
    },
  );

  /// Find the ninja.
  static final shells = NinjaMove(
    to: NinjaPose.awake,
    form: NinjaForm.trio,
    keys: {
      NinjaPart.tall: [
        _k(0, 0.84, 0.18),
        _k(0.34, 1, 0.1),
        _k(1.72, 0.84, 0.06, NinjaEase.rise),
        _k(1.8, 1, 0.36, NinjaEase.spring),
      ],
      NinjaPart.folded: [_k(0.2, 1, 0.16), _k(1.58, 0, 0.14)],
      NinjaPart.formWay: [
        _k(0.2, 0, 0),
        _k(0.44, 1, 0.26),
        _k(0.72, 2, 0.22),
        _k(0.96, 3, 0.2),
        _k(1.18, 4, 0.28),
      ],
      NinjaPart.flap: [_k(1.4, 1.6, 0.1), _k(1.82, 1, 0.3, NinjaEase.spring)],
    },
  );

  /// That was a log all along.
  static final log = NinjaMove(
    to: NinjaPose.awake,
    prop: NinjaProp.smoke,
    form: NinjaForm.log,
    keys: {
      NinjaPart.tall: [
        _k(0, 0.82, 0.2),
        _k(0.36, 1, 0.06),
        _k(2.04, 0.92, 0.05),
        _k(2.1, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.propSize: [
        _k(0.2, 1, 0.1, NinjaEase.rise),
        _k(0.4, 0, 0.3, NinjaEase.fall),
        _k(1.32, 1, 0.1, NinjaEase.rise),
        _k(1.52, 0, 0.32, NinjaEase.fall),
      ],
      NinjaPart.propWay: [
        _k(0.2, 1, 0.12, NinjaEase.rise),
        _k(0.4, 1.12, 0.3),
        _k(1, 0.2, 0),
        _k(1.32, 1, 0.12, NinjaEase.rise),
        _k(1.52, 1.12, 0.32),
      ],
      NinjaPart.folded: [_k(0.34, 1, 0), _k(1.46, 0, 0)],
      NinjaPart.formY: [_k(0.34, 1.4, 0), _k(0.4, -2.6, 0.14, NinjaEase.fall)],
      NinjaPart.formTurn: [
        _k(0.54, 0.02, 0.08),
        _k(0.62, -0.015, 0.1),
        _k(0.72, 0, 0.08),
      ],
      NinjaPart.flap: [
        _k(1.2, 1.45, 0.1),
        _k(2, 0.75, 0.07, NinjaEase.fall),
        _k(2.08, 1, 0.32, NinjaEase.spring),
      ],
      NinjaPart.look: [_k(1.8, 0.8, 0.08), _k(1.98, 0, 0.06)],
    },
  );

  /// Screwed up, and smoothed out again.
  static final crumpled = NinjaMove(
    to: NinjaPose.awake,
    form: NinjaForm.ball,
    keys: {
      NinjaPart.left: [_k(0, 0, 0.1), _k(1.26, 1, 0.1)],
      NinjaPart.right: [_k(0, 0, 0.1), _k(1.26, 1, 0.1)],
      NinjaPart.side: _shake(0.04, 1.2, 3, each: 0.05),
      NinjaPart.tall: [
        _k(0, 0.86, 0.2),
        _k(0.36, 1, 0.06),
        _k(1.02, 0.82, 0.06, NinjaEase.rise),
        _k(1.1, 1, 0.36, NinjaEase.spring),
      ],
      NinjaPart.folded: [_k(0.2, 1, 0.14), _k(0.9, 0, 0.12)],
      NinjaPart.formY: [
        _k(0.2, 0, 0),
        _k(0.34, -1.3, 0.06),
        _k(0.4, 1.8, 0.1, NinjaEase.rise),
        _k(0.5, -1.3, 0.1, NinjaEase.fall),
        _k(0.6, 0.6, 0.07, NinjaEase.rise),
        _k(0.67, -1.3, 0.07, NinjaEase.fall),
      ],
      NinjaPart.formTurn: [_k(0.2, 0, 0), _k(0.36, 0.35, 0.5)],
      NinjaPart.flap: [_k(0.8, 1.4, 0.1), _k(1.26, 1, 0.3, NinjaEase.spring)],
    },
  );

  /// Again? Already? It's all going round.
  static final dizzy = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.turn: [_k(0.1, 3, 0.62)],
      NinjaPart.tall: [
        _k(0, 0.88, 0.1),
        _k(0.12, 1.02, 0.1),
        _k(0.7, 0.88, 0.06),
        _k(0.78, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.flap: [_k(0.5, 1.45, 0.2), _k(1.7, 1, 0.3, NinjaEase.spring)],
      NinjaPart.tilt: [
        _k(0.72, 3.5, 0.2),
        _k(0.92, -3.5, 0.26),
        _k(1.18, 2.4, 0.24),
        _k(1.42, 0, 0.2),
      ],
      NinjaPart.look: [
        _k(0.7, 0.9, 0.12),
        _k(0.82, -0.9, 0.2),
        _k(1.02, 0.9, 0.2),
        _k(1.22, -0.6, 0.18),
        _k(1.4, 0, 0.12),
      ],
      NinjaPart.rise: [
        _k(0.1, 1, 0.1),
        _k(0.7, 1.12, 0.08),
        _k(0.78, 0.86, 0.2),
        _k(0.98, 1.12, 0.2),
        _k(1.18, 0.88, 0.2),
        _k(1.38, 1, 0.14),
      ],
      NinjaPart.left: _blink(1.56),
      NinjaPart.right: _blink(1.56),
    },
  );

  // More stops

  /// Hits the clock.
  static final chop = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.flap: [
        _k(0, 0.72, 0.14),
        _k(0.5, 1.3, 0.12),
        _k(0.86, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.look: [_k(0, 1, 0.08), _k(0.84, 0, 0.08)],
      NinjaPart.side: [
        _k(0.04, -2.2, 0.2),
        _k(0.27, 2.5, 0.04, NinjaEase.rise),
        _k(0.5, 0, 0.2),
      ],
      NinjaPart.tilt: [
        _k(0.04, -4.5, 0.2),
        _k(0.27, 4.2, 0.04, NinjaEase.rise),
        _k(0.5, 0, 0.3, NinjaEase.spring),
      ],
      NinjaPart.tall: [
        _k(0.04, 0.94, 0.2),
        _k(0.3, 1.01, 0.04),
        _k(0.34, 1, 0.2, NinjaEase.spring),
      ],
      NinjaPart.lift: _hop(0.2, 1, 0.1),
      NinjaPart.left: _blink(0.8),
      NinjaPart.right: _blink(0.8),
    },
  );

  /// Passed.
  static final stamped = NinjaMove(
    to: NinjaPose.awake,
    prop: NinjaProp.tick,
    keys: {
      NinjaPart.turn: [_k(0.12, 0.5, 0.2), _k(0.96, 1, 0.22)],
      NinjaPart.propSize: [
        _k(0.2, 1.4, 0),
        _k(0.32, 1, 0.06, NinjaEase.fall),
        _k(1.1, 0, 0),
      ],
      NinjaPart.tall: [
        _k(0, 1.03, 0.2),
        _k(0.36, 0.78, 0.05, NinjaEase.rise),
        _k(0.42, 1, 0.34, NinjaEase.spring),
        _k(0.92, 0.93, 0.08),
        _k(1, 1.03, 0.06),
        _k(1.18, 0.9, 0.05, NinjaEase.rise),
        _k(1.23, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.lift: _hop(0.14, 1.4, 0.2) + _hop(1, 1.2, 0.18),
      NinjaPart.flap: [_k(0.5, 1.4, 0.1), _k(1.24, 1, 0.3, NinjaEase.spring)],
    },
  );

  /// By air mail.
  static final airmail = NinjaMove(
    to: NinjaPose.awake,
    form: NinjaForm.plane,
    keys: {
      NinjaPart.flip: [_k(0.12, 0.25, 0.12), _k(1.68, 0, 0.12)],
      NinjaPart.tall: [
        _k(0, 0.86, 0.14),
        _k(0.3, 1, 0.1),
        _k(1.82, 0.86, 0.05, NinjaEase.rise),
        _k(1.87, 1, 0.34, NinjaEase.spring),
      ],
      NinjaPart.folded: [_k(0.24, 1, 0.1), _k(1.6, 0, 0.12)],
      NinjaPart.formX: [
        _k(0.2, 0, 0),
        _k(0.3, -5, 0.18),
        _k(0.5, 6, 0.3),
        _k(0.8, -6, 0.3),
        _k(1.1, 5, 0.28),
        _k(1.38, 0, 0.2),
      ],
      NinjaPart.formY: [
        _k(0.2, 0, 0),
        _k(0.3, -2, 0.18),
        _k(0.5, -3, 0.14),
        _k(0.64, 2.1, 0.3),
        _k(0.94, -3, 0.28),
        _k(1.3, 0, 0.2),
      ],
      NinjaPart.formTurn: [
        _k(0.2, 0, 0),
        _k(0.3, 0.04, 0.16),
        _k(0.5, -1, 0.7),
        _k(1.2, -0.96, 0.1),
        _k(1.32, -1, 0.2),
      ],
      NinjaPart.flap: [_k(1.5, 1.4, 0.1), _k(1.9, 1, 0.3, NinjaEase.spring)],
    },
  );

  /// A thousand of these, and you get a wish.
  static final crane = NinjaMove(
    to: NinjaPose.awake,
    form: NinjaForm.crane,
    keys: {
      NinjaPart.flip: [_k(0.12, 0.25, 0.12), _k(1.76, 0, 0.12)],
      NinjaPart.tall: [
        _k(0, 0.86, 0.14),
        _k(0.3, 1, 0.1),
        _k(1.9, 0.86, 0.05, NinjaEase.rise),
        _k(1.95, 1, 0.34, NinjaEase.spring),
      ],
      NinjaPart.folded: [_k(0.24, 1, 0.14), _k(1.66, 0, 0.14)],
      NinjaPart.formWay: [_k(0.2, 0, 0), _k(0.5, 3, 1.1)],
      NinjaPart.formY: [
        _k(0.2, -2, 0),
        _k(0.6, 1.6, 0.3),
        _k(0.9, 0.4, 0.2),
        _k(1.1, 1.6, 0.2),
        _k(1.4, -1, 0.26),
      ],
      NinjaPart.flap: [_k(1.5, 1.4, 0.1), _k(1.98, 1, 0.3, NinjaEase.spring)],
    },
  );

  /// Well done.
  static final nod = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.left: [_k(0, 0, 0.12), _k(0.66, 1, 0.12)],
      NinjaPart.right: [_k(0, 0, 0.12), _k(0.66, 1, 0.12)],
      NinjaPart.flap: [
        _k(0, 1.2, 0.14),
        _k(0.18, 0.85, 0.14),
        _k(0.36, 1.2, 0.14),
        _k(0.52, 1, 0.2),
      ],
      NinjaPart.tall: [
        _k(0, 1.02, 0.14),
        _k(0.18, 0.86, 0.14),
        _k(0.34, 1, 0.14),
        _k(0.5, 0.93, 0.1),
        _k(0.62, 1, 0.2),
      ],
      NinjaPart.rise: [_k(0.18, 0.85, 0.14), _k(0.36, 1, 0.14)],
    },
  );

  /// Too cool.
  static final shades = NinjaMove(
    to: NinjaPose.awake,
    prop: NinjaProp.shades,
    keys: {
      NinjaPart.propSize: [
        _k(0.2, 1.06, 0.18, NinjaEase.rise),
        _k(0.38, 1, 0.1),
        _k(1.42, 0, 0.16, NinjaEase.fall),
      ],
      NinjaPart.flap: [_k(0.06, 1.35, 0.2), _k(1.5, 1, 0.3, NinjaEase.spring)],
      NinjaPart.tall: [
        _k(0.06, 0.94, 0.14),
        _k(0.3, 1.02, 0.1),
        _k(0.4, 1, 0.2),
        _k(1.5, 0.95, 0.06),
        _k(1.56, 1, 0.24, NinjaEase.spring),
      ],
      NinjaPart.tilt: [
        _k(0.62, 4, 0.26, NinjaEase.rise),
        _k(0.9, 3.4, 0.4),
        _k(1.34, 0, 0.2),
      ],
    },
  );

  /// After a few seconds: oh. All right.
  static final shrug = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.look: [_k(0, 1, 0.07), _k(0.36, 0, 0.07)],
      NinjaPart.flap: [
        _k(0.02, 1.5, 0.1, NinjaEase.rise),
        _k(0.82, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.tall: [
        _k(0.44, 1.02, 0.12),
        _k(0.66, 0.95, 0.1),
        _k(0.78, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.tilt: [_k(0.44, 3.6, 0.14, NinjaEase.rise), _k(0.72, 0, 0.16)],
      NinjaPart.left: _blink(0.2) + [_k(0.78, 1, 0.01)],
      NinjaPart.right: _blink(0.2) + [_k(0.78, 1, 0.01)],
    },
  );

  /// After hours: a long breath out.
  static final exhale = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.left: [_k(0.04, 0, 0.2), _k(0.9, -1, 0.16), _k(1.56, 1, 0.14)],
      NinjaPart.right: [_k(0.04, 0, 0.2), _k(0.9, -1, 0.16), _k(1.56, 1, 0.14)],
      NinjaPart.flap: [_k(0.04, 1.5, 0.4), _k(1.5, 1, 0.3)],
      NinjaPart.tall: [_k(0, 1.09, 0.5), _k(0.62, 0.8, 0.6), _k(1.36, 1, 0.4)],
    },
  );

  // More ways to nod off

  /// A bubble, as they do in cartoons.
  static final bubble = NinjaMove(
    to: NinjaPose.asleep,
    prop: NinjaProp.bubble,
    keys: {
      NinjaPart.left: [_k(0, 0, 0.16), _k(1.3, 1, 0.04), _k(1.56, 0, 0.1)],
      NinjaPart.right: [_k(0, 0, 0.16), _k(1.3, 1, 0.04), _k(1.56, 0, 0.1)],
      NinjaPart.flap: [
        _k(0, 1.2, 0.2),
        _k(1.28, 1.7, 0.06, NinjaEase.rise),
        _k(1.58, 0, 0.22, NinjaEase.fall),
      ],
      NinjaPart.rise: [_k(0, 1, 0.1), _k(1.58, 0, 0.2, NinjaEase.fall)],
      NinjaPart.propX: [_k(0.2, 5, 0), _k(0.22, 7, 1)],
      NinjaPart.propY: [_k(0.2, 2, 0), _k(0.22, 6.1, 0.5)],
      NinjaPart.propSize: [
        _k(0.22, 0.75, 0.36),
        _k(0.6, 0.5, 0.26),
        _k(0.88, 0.95, 0.36),
        _k(1.27, 0, 0.02),
      ],
      NinjaPart.tall: [
        _k(0, 0.74, 0.3),
        _k(0.6, 0.8, 0.26),
        _k(0.88, 0.74, 0.38),
        _k(1.28, 1, 0.06, NinjaEase.rise),
        _k(1.6, 0.93, 0.2),
        _k(1.8, 1, 0.2),
      ],
    },
  );

  /// All the air goes out of it.
  static final deflate = NinjaMove(
    to: NinjaPose.asleep,
    keys: {
      NinjaPart.left: [_k(0, 0, 0.2)],
      NinjaPart.right: [_k(0, 0, 0.2)],
      NinjaPart.flap: [_k(0, 1.3, 0.14), _k(0.2, 0, 0.4, NinjaEase.fall)],
      NinjaPart.rise: [_k(0, 1, 0.1), _k(0.3, 0, 0.3, NinjaEase.fall)],
      NinjaPart.tall: [
        _k(0, 1.06, 0.16),
        _k(0.18, 0.3, 0.7),
        _k(1.12, 1, 0.14),
        _k(1.26, 0.94, 0.1),
        _k(1.36, 1, 0.2),
      ],
      NinjaPart.tilt: _shake(0.2, 1.1, 8, each: 0.07),
    },
  );

  // More for the menu

  /// Who, me?
  static final innocent = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.look: [
        _k(0, -1, 0.05, NinjaEase.rise),
        _k(0.24, 1, 0.06),
        _k(0.48, -1, 0.06),
        _k(0.72, 0, 0.06),
      ],
      NinjaPart.flap: [
        _k(0, 1.5, 0.06, NinjaEase.rise),
        _k(0.78, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.tall: [
        _k(0, 1.02, 0.05, NinjaEase.rise),
        _k(0.74, 0.95, 0.06),
        _k(0.8, 1, 0.28, NinjaEase.spring),
      ],
      NinjaPart.left: _blink(0.74),
      NinjaPart.right: _blink(0.74),
    },
  );

  /// A good close look at you.
  static final closeUp = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.eyes: [_k(0.04, 1.35, 0.26), _k(0.74, 1, 0.2)],
      NinjaPart.flap: [_k(0.04, 1.6, 0.26), _k(0.78, 1, 0.3, NinjaEase.spring)],
      NinjaPart.tall: [_k(0.02, 1.1, 0.3), _k(0.74, 1, 0.2)],
      NinjaPart.left: _blink(0.44),
      NinjaPart.right: _blink(0.44),
    },
  );

  /// The little one.
  static final child = NinjaMove(
    to: NinjaPose.awake,
    prop: NinjaProp.child,
    keys: {
      NinjaPart.tall: [_k(0, 0.8, 0.2), _k(1.5, 1, 0.36, NinjaEase.spring)],
      NinjaPart.propSize: [_k(0.2, 1, 0), _k(1.46, 0, 0)],
      NinjaPart.propX: [_k(0.2, 6, 0)],
      NinjaPart.propY: [
        _k(0.2, 0, 0),
        _k(0.3, 6.8, 0.14, NinjaEase.rise),
        _k(1.26, 0, 0.12, NinjaEase.fall),
      ],
      NinjaPart.propWay: [_k(0.2, 0, 0), _k(0.6, -1, 0.08), _k(0.84, 0, 0.08)],
      NinjaPart.look: [_k(0.66, 1, 0.1), _k(1.34, 0, 0.1)],
      NinjaPart.rise: [_k(0, 1, 0.1), _k(0.66, 1.15, 0.1), _k(1.34, 1, 0.1)],
      NinjaPart.flap: [_k(0.64, 1.5, 0.1), _k(1.56, 1, 0.3, NinjaEase.spring)],
      NinjaPart.left: _blink(1.36),
      NinjaPart.right: _blink(1.36),
    },
  );

  /// Nobody here but us envelopes.
  static final disguise = NinjaMove(
    to: NinjaPose.awake,
    prop: NinjaProp.disguise,
    keys: {
      NinjaPart.propSize: [
        _k(0.2, 1, 0.26, NinjaEase.spring),
        _k(1.3, 0, 0.14, NinjaEase.fall),
      ],
      NinjaPart.flap: [
        _k(0.04, 1.45, 0.16),
        _k(1.36, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.look: [_k(0.56, -1, 0.08), _k(0.84, 1, 0.1), _k(1.1, 0, 0.08)],
      NinjaPart.tall: [
        _k(0.1, 0.94, 0.1),
        _k(0.24, 1, 0.2),
        _k(1.4, 0.95, 0.06),
        _k(1.46, 1, 0.2, NinjaEase.spring),
      ],
    },
  );

  /// The menu, for the third time: yes?
  static final stare = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.left: [_k(0, 0.4, 0.14), _k(0.86, 1, 0.12)],
      NinjaPart.right: [_k(0, 0.4, 0.14), _k(0.86, 1, 0.12)],
      NinjaPart.flap: [_k(0, 1.25, 0.14), _k(0.86, 1, 0.2)],
    },
  );

  /// The fourth: oh, honestly.
  static final eyeRoll = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.flap: [_k(0, 1.5, 0.12), _k(0.98, 1, 0.26, NinjaEase.spring)],
      NinjaPart.look: [
        _k(0, -0.9, 0.16),
        _k(0.16, 0, 0.16, NinjaEase.rise),
        _k(0.32, 0.9, 0.16, NinjaEase.fall),
        _k(0.5, 0, 0.14),
      ],
      NinjaPart.rise: [_k(0, 1, 0.1), _k(0.1, 1.24, 0.2), _k(0.32, 1, 0.2)],
      NinjaPart.tall: [
        _k(0.4, 1.07, 0.24),
        _k(0.68, 0.88, 0.14),
        _k(0.86, 1, 0.34, NinjaEase.spring),
      ],
      NinjaPart.left: [_k(0.64, 0, 0.08), _k(0.92, 1, 0.1)],
      NinjaPart.right: [_k(0.64, 0, 0.08), _k(0.92, 1, 0.1)],
    },
  );

  /// The fifth: turns its back.
  static final coldShoulder = NinjaMove(
    to: NinjaPose.awake,
    keys: {
      NinjaPart.left: [_k(0, 0, 0.1), _k(1.5, 1, 0.1)],
      NinjaPart.right: [_k(0, 0, 0.1), _k(1.5, 1, 0.1)],
      NinjaPart.turn: [_k(0.16, 0.5, 0.26), _k(1.3, 1, 0.26)],
      NinjaPart.tall: [
        _k(0, 0.96, 0.12),
        _k(0.4, 0.92, 0.05),
        _k(0.46, 1, 0.2, NinjaEase.spring),
        _k(0.9, 1.04, 0.14),
        _k(1.06, 1, 0.1),
      ],
      NinjaPart.tilt: [_k(0.2, 0, 0.1), _k(0.86, -2, 0.14), _k(1.1, 0, 0.14)],
      NinjaPart.flap: [_k(0.16, 1, 0.2), _k(1.3, 1.3, 0.1), _k(1.56, 1, 0.24)],
    },
  );

  /// The menu, asleep: back later.
  static final note = NinjaMove(
    to: NinjaPose.asleep,
    prop: NinjaProp.letter,
    keys: {
      NinjaPart.flap: [
        _k(0, 1.5, 0.2, NinjaEase.rise),
        _k(1.14, 0, 0.2, NinjaEase.fall),
      ],
      NinjaPart.rise: [_k(0, -0.4, 0.01)],
      NinjaPart.propSize: [
        _k(0.2, 0.92, 0.18, NinjaEase.rise),
        _k(1, 0, 0.16, NinjaEase.fall),
      ],
      NinjaPart.tall: [
        _k(0, 0.95, 0.14),
        _k(0.2, 1.02, 0.1),
        _k(0.32, 1, 0.2),
        _k(1.2, 0.94, 0.08),
        _k(1.28, 1, 0.2),
      ],
    },
  );

  /// The menu, asleep: not so loud.
  static final snore = NinjaMove(
    to: NinjaPose.asleep,
    prop: NinjaProp.zed,
    keys: {
      NinjaPart.tall: [
        _k(0, 1.05, 0.24),
        _k(0.26, 0.76, 0.34),
        _k(0.7, 0.8, 0.3),
        _k(1.02, 1, 0.3),
      ],
      NinjaPart.propSize: [
        _k(0.42, 1, 0.16, NinjaEase.rise),
        _k(0.94, 0, 0.12, NinjaEase.fall),
      ],
      NinjaPart.propWay: [_k(0.42, 1, 0.5, NinjaEase.rise)],
    },
  );

  /// Asleep, and asked again: it has turned its back.
  static final notNow = NinjaMove(
    to: NinjaPose.asleep,
    keys: {
      NinjaPart.turn: [_k(0.04, 0.5, 0.24), _k(1, 1, 0.36)],
      NinjaPart.tall: [
        _k(0, 0.94, 0.1),
        _k(0.26, 0.9, 0.06),
        _k(0.32, 1, 0.24, NinjaEase.spring),
        _k(1, 0.96, 0.2),
        _k(1.3, 1, 0.2),
      ],
    },
  );

  // More after a sleep

  /// The time? The *time*?
  static final doubleTake = NinjaMove(
    to: NinjaPose.wary,
    keys: {
      NinjaPart.look: [
        _k(0, 1, 0.1),
        _k(0.34, 0, 0.1),
        _k(0.6, 1, 0.05, NinjaEase.rise),
      ],
      NinjaPart.left: [_k(0, 1, 0.1), _k(1.1, NinjaPose.wary.left, 0.16)],
      NinjaPart.right: [_k(0, 1, 0.1), _k(1.1, NinjaPose.wary.right, 0.16)],
      NinjaPart.flap: [
        _k(0, 1, 0.1),
        _k(0.6, 1.7, 0.07, NinjaEase.rise),
        _k(1.1, NinjaPose.wary.flap, 0.16),
      ],
      NinjaPart.eyes: [_k(0.6, 1.15, 0.07), _k(1.1, 1, 0.14)],
      NinjaPart.tall: [_k(0.6, 1.06, 0.06, NinjaEase.rise), _k(0.68, 1, 0.2)],
    },
  );

  /// Its foot goes.
  static final tap = NinjaMove(
    to: NinjaPose.wary,
    keys: {
      NinjaPart.flap: [_k(0, NinjaPose.wary.flap, 0.2, NinjaEase.rise)],
      NinjaPart.look: [_k(0.22, NinjaPose.wary.look, 0.16)],
      NinjaPart.tilt: [
        for (final at in const [0.5, 0.72, 0.94]) ...[
          _k(at, 3, 0.1, NinjaEase.rise),
          _k(at + 0.1, 0, 0.07, NinjaEase.fall),
        ],
      ],
    },
  );

  // Occasions

  /// The first of the day.
  static final sunrise = NinjaMove(
    to: NinjaPose.awake,
    prop: NinjaProp.sun,
    keys: {
      NinjaPart.tall: [
        _k(0, 0.76, 0.22),
        _k(1.2, 1.08, 0.24),
        _k(1.5, 1, 0.34, NinjaEase.spring),
      ],
      NinjaPart.flap: [
        _k(0, 0, 0.1),
        _k(0.5, 1.5, 0.3),
        _k(1.52, 0.75, 0.07, NinjaEase.fall),
        _k(1.6, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.rise: [_k(0, 0, 0.1), _k(0.52, 1, 0.26)],
      NinjaPart.left: [_k(0, 0.2, 0.1), _k(0.84, 1, 0.14)] + _blink(1.36),
      NinjaPart.right: [_k(0, 0.2, 0.1), _k(0.84, 1, 0.14)] + _blink(1.36),
      NinjaPart.look: [_k(0.8, -0.8, 0.12), _k(1.3, 0, 0.1)],
      NinjaPart.propSize: [_k(0.2, 0.92, 0), _k(1.04, 0, 0.16, NinjaEase.fall)],
      NinjaPart.propX: [_k(0.2, -6, 0)],
      NinjaPart.propY: [_k(0.2, -0.5, 0), _k(0.22, 4.4, 0.6, NinjaEase.rise)],
      NinjaPart.propTurn: [_k(0.2, 0, 0), _k(0.22, 0.2, 1.1)],
    },
  );

  /// Late.
  static final moonlight = NinjaMove(
    to: NinjaPose.awake,
    prop: NinjaProp.moon,
    keys: {
      NinjaPart.tall: [_k(0, 0.76, 0.22), _k(1.44, 1, 0.36, NinjaEase.spring)],
      NinjaPart.flap: [
        _k(0, 0, 0.1),
        _k(0.4, 1.5, 0.24),
        _k(1.46, 0.75, 0.07, NinjaEase.fall),
        _k(1.54, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.rise: [
        _k(0, 0, 0.1),
        _k(0.42, 1, 0.22),
        _k(0.76, 1.12, 0.1),
        _k(1.2, 1, 0.1),
      ],
      NinjaPart.look: [_k(0.74, -1, 0.1), _k(1.2, 0, 0.1)],
      NinjaPart.propSize: [_k(0.2, 1, 0), _k(1.46, 0, 0)],
      NinjaPart.propX: [_k(0.2, -9, 0)],
      NinjaPart.propY: [
        _k(0.2, -2, 0),
        _k(0.22, 6, 0.5, NinjaEase.rise),
        _k(1.26, -2, 0.18, NinjaEase.fall),
      ],
      NinjaPart.left: _blink(1.24),
      NinjaPart.right: _blink(1.24),
    },
  );

  /// A new year.
  static final fireworks = NinjaMove(
    to: NinjaPose.awake,
    prop: NinjaProp.fireworks,
    keys: {
      NinjaPart.tall: [_k(0, 0.74, 0.2), _k(1.42, 1, 0.4, NinjaEase.spring)],
      NinjaPart.flap: [_k(0, 1.3, 0.16), _k(1.46, 1, 0.24)],
      NinjaPart.left: [_k(0, -1, 0.12), _k(1.46, 1, 0.1)],
      NinjaPart.right: [_k(0, -1, 0.12), _k(1.46, 1, 0.1)],
      NinjaPart.look: [_k(0.26, -0.8, 0.1), _k(0.6, 0.8, 0.12), _k(1, 0, 0.12)],
      NinjaPart.propSize: [_k(0.2, 1, 0), _k(1.44, 0, 0)],
      NinjaPart.propWay: [
        _k(0.2, 0, 0),
        _k(0.22, 0.8, 0.36, NinjaEase.rise),
        _k(0.58, 1.6, 0.4),
        _k(0.98, 2.7, 0.6, NinjaEase.rise),
      ],
    },
  );

  // The latest

  /// A start: the wrong animal.
  static final rabbit = NinjaMove(
    to: NinjaPose.awake,
    prop: NinjaProp.ears,
    keys: {
      NinjaPart.tall: [
        _k(0, 0.72, 0.2),
        _k(1.28, 1.04, 0.08, NinjaEase.rise),
        _k(1.36, 1, 0.2),
        _k(1.9, 0.93, 0.05, NinjaEase.rise),
        _k(1.95, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.flap: [
        _k(0.06, 0.6, 0.16),
        _k(1.04, 0, 0.1, NinjaEase.fall),
        _k(1.3, 1.6, 0.1, NinjaEase.rise),
        _k(1.86, 0.75, 0.07, NinjaEase.fall),
        _k(1.94, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.rise: [_k(0, 0, 0.1), _k(1.3, 1, 0.2, NinjaEase.spring)],
      NinjaPart.look: [_k(1.48, -1, 0.06), _k(1.64, 1, 0.08), _k(1.8, 0, 0.06)],
      NinjaPart.propSize: [_k(0.2, 1, 0), _k(1.16, 0, 0)],
      NinjaPart.propY: [
        _k(0.2, -7, 0),
        _k(0.26, 0.7, 0.16, NinjaEase.rise),
        _k(0.42, 0.3, 0.1),
        _k(1, -7, 0.13, NinjaEase.fall),
      ],
      NinjaPart.propTurn: _shake(0.58, 0.04, 4, each: 0.08),
    },
  );

  /// A start: some heavy lifting.
  static final barbell = NinjaMove(
    to: NinjaPose.awake,
    prop: NinjaProp.barbell,
    keys: {
      NinjaPart.tall: [
        _k(0, 0.7, 0.2),
        _k(1.42, 0.62, 0.05, NinjaEase.rise),
        _k(1.48, 1, 0.36, NinjaEase.spring),
      ],
      NinjaPart.flap: [
        _k(0, 1, 0.16),
        _k(0.24, 0.8, 0.1),
        _k(0.8, 1.45, 0.1),
        _k(1.46, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.rise: [_k(0.04, 1, 0.16)],
      NinjaPart.left: [_k(0.24, 0, 0.08), _k(0.8, -1, 0.1), _k(1.28, 1, 0.06)],
      NinjaPart.right: [_k(0.24, 0, 0.08), _k(0.8, -1, 0.1), _k(1.28, 1, 0.06)],
      NinjaPart.side: _shake(0.26, 0.6, 7, each: 0.06),
      NinjaPart.propSize: [_k(0.2, 1, 0), _k(1.46, 0, 0)],
      NinjaPart.propY: [
        _k(0.2, -1, 0),
        _k(0.24, 4.4, 0.16, NinjaEase.rise),
        _k(0.42, 3.8, 0.14),
        _k(0.6, 6.3, 0.16, NinjaEase.rise),
        _k(1.3, -1, 0.13, NinjaEase.fall),
      ],
      NinjaPart.propTurn: _shake(0.62, 0.011, 5, each: 0.1),
    },
  );

  /// A stop: it comes back.
  static final boomerang = NinjaMove(
    to: NinjaPose.awake,
    prop: NinjaProp.dart,
    keys: {
      NinjaPart.tall: [
        _k(0, 0.72, 0.18),
        _k(0.5, 1, 0.14),
        _k(1.1, 0.66, 0.07, NinjaEase.rise),
        _k(1.56, 1, 0.4, NinjaEase.spring),
      ],
      NinjaPart.tilt: [
        _k(0.26, -3, 0.1),
        _k(0.36, 2, 0.06, NinjaEase.rise),
        _k(0.5, 0, 0.12),
      ],
      NinjaPart.look: [
        _k(0.3, 1, 0.06),
        _k(0.62, 0, 0.06),
        _k(1.04, -1, 0.05),
        _k(1.26, 1, 0.2),
        _k(1.7, 0, 0.08),
      ],
      NinjaPart.left: [_k(0.66, -1, 0.08), _k(1.02, 1, 0.05)] + _blink(1.64),
      NinjaPart.right: [_k(0.66, -1, 0.08), _k(1.02, 1, 0.05)] + _blink(1.64),
      NinjaPart.flap: [
        _k(0.64, 1.3, 0.1),
        _k(1.06, 1.5, 0.06, NinjaEase.rise),
        _k(1.7, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.propSize: [
        _k(0.2, 1, 0.08),
        _k(0.46, 0, 0.04),
        _k(1.18, 1, 0.03),
        _k(1.46, 0, 0.04),
      ],
      NinjaPart.propX: [
        _k(0.2, -4, 0),
        _k(0.36, 13, 0.13, NinjaEase.rise),
        _k(0.8, -13, 0),
        _k(1.18, 13, 0.32),
      ],
      NinjaPart.propY: [_k(0.2, 2, 0), _k(0.22, 6.2, 0.1, NinjaEase.rise)],
      NinjaPart.propTurn: [_k(0.2, 0, 0), _k(0.22, 3, 1.3)],
    },
  );

  /// Nodding off: drifting, more like.
  static final boat = NinjaMove(
    to: NinjaPose.asleep,
    form: NinjaForm.boat,
    keys: {
      NinjaPart.left: [_k(0, 0, 0.14)],
      NinjaPart.right: [_k(0, 0, 0.14)],
      NinjaPart.flap: [_k(0, 1.1, 0.12), _k(0.24, 0, 0.04)],
      NinjaPart.rise: [_k(0, 1, 0.1), _k(0.24, 0, 0.04)],
      NinjaPart.flip: [_k(0.12, 0.25, 0.12), _k(1.92, 0, 0.12)],
      NinjaPart.tall: [
        _k(0, 0.88, 0.14),
        _k(0.3, 1, 0.1),
        _k(2.06, 0.93, 0.08),
        _k(2.14, 1, 0.22),
      ],
      NinjaPart.folded: [_k(0.24, 1, 0.14), _k(1.82, 0, 0.14)],
      NinjaPart.formWay: [_k(0.2, 0, 0), _k(0.26, 2, 1.7)],
      NinjaPart.formY: [
        _k(0.2, 0, 0),
        _k(0.4, 0.9, 0.3),
        _k(0.7, -0.3, 0.36),
        _k(1.06, 0.9, 0.36),
        _k(1.42, 0, 0.36),
      ],
      NinjaPart.formTurn: _shake(0.4, 0.035, 4, each: 0.3),
    },
  );

  /// The menu, asleep: nobody here. Just a battery.
  static final undercover = NinjaMove(
    to: NinjaPose.asleep,
    form: NinjaForm.battery,
    keys: {
      NinjaPart.tall: [
        _k(0, 0.86, 0.18),
        _k(0.32, 1, 0.06),
        _k(1.72, 0.92, 0.06, NinjaEase.rise),
        _k(1.78, 1, 0.3, NinjaEase.spring),
      ],
      NinjaPart.folded: [_k(0.2, 1, 0.12), _k(1.62, 0, 0.12)],
      NinjaPart.formWay: [_k(0.2, 0, 0), _k(0.66, 1, 0.1), _k(1.44, 0, 0.08)],
      NinjaPart.look: [_k(0.86, -1, 0.08), _k(1.1, 1, 0.1), _k(1.34, 0, 0.06)],
    },
  );

  // Keys

  static NinjaKey _k(
    double at,
    double value,
    double over, [
    NinjaEase ease = NinjaEase.glide,
  ]) => NinjaKey(at, value, over, ease);

  static List<NinjaKey> _blink(double at) => [
    NinjaKey(at, 0, 0.06, NinjaEase.fall),
    NinjaKey(at + 0.1, 1, 0.09, NinjaEase.rise),
  ];

  static List<NinjaKey> _hop(double at, double high, double over) => [
    NinjaKey(at, high, over / 2, NinjaEase.rise),
    NinjaKey(at + over / 2, 0, over / 2, NinjaEase.fall),
  ];

  /// To and fro, less each time.
  static List<NinjaKey> _shake(
    double at,
    double by,
    int times, {
    required double each,
  }) => [
    for (var i = 0; i < times; i++)
      NinjaKey(
        at + each * i,
        i.isEven ? by * (1 - i / (times + 2)) : -by * (1 - i / (times + 2)),
        each,
      ),
    NinjaKey(at + each * times, 0, each),
  ];
}
