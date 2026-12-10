import Cocoa

/// What the menu bar's icon does, and when (docs/menu-bar-timer.md).
extension NinjaMenuBarIcon {
  // MARK: The loved ones

  /// A timer started: the envelope crouches and hops, and as it lands the flap
  /// flies open and out pop the eyes. They find the time, blink, and down comes
  /// the brow: game face.
  static let wake = Move(
    to: .awake,
    [
      \.tall: [
        Key(0, to: 0.84, over: 0.17), Key(0.2, to: 1.08, over: 0.06, .rise),
        Key(0.25, to: 0.98, over: 0.08), Key(0.36, to: 1.05, over: 0.06),
        Key(0.42, to: 0.84, over: 0.06, .rise), Key(0.48, to: 1, over: 0.3, .spring),
        // The brow lands.
        Key(0.98, to: 0.92, over: 0.05, .rise), Key(1.04, to: 1, over: 0.36, .spring),
      ],
      \.lift: [Key(0.23, to: 2, over: 0.1, .rise), Key(0.33, to: 0, over: 0.09, .fall)],
      \.flap: [
        Key(0, to: 0, over: 0.15), Key(0.36, to: 3, over: 0.12, .rise),
        Key(0.48, to: 2, over: 0.3, .spring), Key(0.86, to: 2.2, over: 0.07, .rise),
        Key(0.93, to: 0.7, over: 0.07, .fall), Key(1.02, to: 1, over: 0.36, .spring),
      ],
      \.rise: [Key(0, to: 0, over: 0.15), Key(0.41, to: 1, over: 0.3, .spring)],
      \.eyes: [Key(0.41, to: 1.15, over: 0.1), Key(0.9, to: 1, over: 0.1)],
      \.look: [Key(0.64, to: 1, over: 0.07, .rise), Key(0.9, to: 0, over: 0.08)],
      \.tilt: [Key(0.68, to: 2.5, over: 0.16, .rise), Key(0.84, to: 0, over: 0.12)],
      \.left: blink(0.87), \.right: blink(0.87),
    ])

  /// Changed to another task: it spins round, showing the side with the stamp,
  /// and comes back in character.
  static let spin = Move(
    to: .awake,
    [
      \.look: [
        Key(0, to: -1, over: 0.1), Key(0.2, to: 1, over: 0.06), Key(0.5, to: 0, over: 0.12),
      ],
      \.tall: [
        Key(0.03, to: 0.87, over: 0.15), Key(0.19, to: 1.07, over: 0.06, .rise),
        Key(0.25, to: 0.98, over: 0.1), Key(0.42, to: 1.05, over: 0.08),
        Key(0.5, to: 0.86, over: 0.06, .rise),
        Key(0.56, to: 1, over: 0.4, .spring),
      ],
      \.tilt: [Key(0.02, to: -3, over: 0.15), Key(0.18, to: 0, over: 0.1)],
      \.turn: [Key(0.17, to: 1, over: 0.36)],
      \.lift: [Key(0.22, to: 2, over: 0.14, .rise), Key(0.36, to: 0, over: 0.15, .fall)],
      \.flap: [
        Key(0.02, to: 0.75, over: 0.14), Key(0.4, to: 1.9, over: 0.15, .rise),
        Key(0.58, to: 1, over: 0.4, .spring),
      ],
    ])

  /// Stopped from the menu: a job well done.
  static let wink = Move(
    to: .awake,
    [
      \.tall: [
        Key(0, to: 0.9, over: 0.12), Key(0.12, to: 1.02, over: 0.1, .rise),
        Key(0.22, to: 1, over: 0.2, .spring), Key(0.66, to: 0.96, over: 0.08),
        Key(0.76, to: 1, over: 0.24, .spring),
      ],
      \.tilt: [
        Key(0, to: -1.5, over: 0.12), Key(0.12, to: 4.8, over: 0.14, .rise),
        Key(0.26, to: 4, over: 0.3), Key(0.66, to: 0, over: 0.34, .spring),
      ],
      \.flap: [
        Key(0, to: 0.85, over: 0.12), Key(0.14, to: 1.4, over: 0.14, .rise),
        Key(0.66, to: 1, over: 0.34, .spring),
      ],
      \.right: [Key(0.12, to: -1, over: 0.1), Key(0.66, to: 1, over: 0.1)],
    ])

  /// Nothing left to time: it nods off, catches itself, and is gone.
  static let doze = Move(
    to: .asleep,
    [
      \.left: drowse, \.right: drowse,
      \.flap: [
        Key(0, to: 1.25, over: 0.3), Key(0.4, to: 1.5, over: 0.08, .rise),
        Key(0.6, to: 0, over: 0.34, .fall),
      ],
      \.rise: [
        Key(0, to: 0.97, over: 0.34), Key(0.4, to: 1.05, over: 0.08, .rise),
        Key(0.66, to: 0, over: 0.26, .fall),
      ],
      \.tilt: [
        Key(0.04, to: 3.5, over: 0.34, .fall), Key(0.4, to: -1, over: 0.1, .rise),
        Key(0.52, to: 0, over: 0.2),
      ],
      \.tall: [
        Key(0, to: 0.94, over: 0.36), Key(0.4, to: 1.05, over: 0.08, .rise),
        Key(0.5, to: 1, over: 0.1), Key(0.62, to: 0.93, over: 0.34), Key(0.98, to: 1, over: 0.22),
      ],
    ])

  private static let drowse = [
    Key(0, to: 0.12, over: 0.34), Key(0.4, to: 1, over: 0.06, .rise), Key(0.56, to: 0, over: 0.16),
  ]

  /// The menu opens under it.
  static let notice = Move(
    to: .awake,
    [
      \.flap: [Key(0, to: 1.5, over: 0.1, .rise), Key(0.3, to: 1, over: 0.3, .spring)],
      \.tall: [Key(0, to: 1.04, over: 0.1, .rise), Key(0.24, to: 1, over: 0.3, .spring)],
      \.left: blink(0.18), \.right: blink(0.18),
    ])

  /// The same, asleep: the ninja takes a look.
  static let peek = Move(
    to: .asleep,
    [
      \.flap: [Key(0, to: 0.8, over: 0.16, .rise), Key(0.52, to: 0, over: 0.12, .fall)],
      \.rise: [Key(0.08, to: 0.9, over: 0.2, .spring), Key(0.48, to: 0, over: 0.14, .fall)],
      \.look: [Key(0.2, to: -0.8, over: 0.06), Key(0.36, to: 0.8, over: 0.08)],
      \.tall: [
        Key(0, to: 1.03, over: 0.16), Key(0.6, to: 0.95, over: 0.06, .rise),
        Key(0.66, to: 1, over: 0.24, .spring),
      ],
    ])

  /// Its eyes narrow, and then slide over to the time.
  static let suspect = Move(
    to: .wary,
    [
      \.flap: [Key(0, to: Pose.wary.flap, over: 0.2, .rise)],
      \.look: [Key(0.26, to: Pose.wary.look, over: 0.18)],
    ])

  // MARK: Now and then, instead

  /// A start: something inside wants out.
  static let rattle = Move(
    to: .awake,
    [
      \.tilt: [
        Key(0, to: -4, over: 0.07, .rise), Key(0.07, to: 0, over: 0.1, .fall),
        Key(0.28, to: 4, over: 0.07, .rise), Key(0.35, to: 0, over: 0.1, .fall),
      ],
      \.side: [
        Key(0, to: -1, over: 0.07, .rise), Key(0.28, to: 1, over: 0.07, .rise),
        Key(0.42, to: 0, over: 0.1),
      ],
      \.lift: hop(0, 0.7, 0.17) + hop(0.28, 0.7, 0.17),
      \.flap: [
        Key(0, to: 0, over: 0.1), Key(0.63, to: 3, over: 0.1, .rise),
        Key(0.73, to: 1.95, over: 0.24, .spring), Key(1.05, to: 0.7, over: 0.07, .fall),
        Key(1.12, to: 1, over: 0.36, .spring),
      ],
      \.rise: [Key(0, to: 0, over: 0.1), Key(0.66, to: 1, over: 0.28, .spring)],
      \.eyes: [Key(0.66, to: 1.15, over: 0.1), Key(1, to: 1, over: 0.1)],
      \.tall: [
        Key(0.47, to: 0.8, over: 0.13), Key(0.62, to: 1.08, over: 0.06, .rise),
        Key(0.69, to: 1, over: 0.3, .spring), Key(1.1, to: 0.92, over: 0.05, .rise),
        Key(1.15, to: 1, over: 0.33, .spring),
      ],
      \.left: blink(0.98), \.right: blink(0.98),
    ])

  /// A start: is the coast clear?
  static let periscope = Move(
    to: .awake,
    [
      \.flap: [
        Key(0, to: 0.8, over: 0.2, .rise), Key(0.68, to: 0, over: 0.08, .fall),
        Key(0.9, to: 2.4, over: 0.1, .rise), Key(1.03, to: 0.7, over: 0.08, .fall),
        Key(1.12, to: 1, over: 0.36, .spring),
      ],
      \.rise: [
        Key(0.06, to: 0.8, over: 0.24, .spring),
        Key(0.64, to: 0, over: 0.1, .fall), Key(0.9, to: 1, over: 0.2, .spring),
      ],
      \.look: [
        Key(0.22, to: -1, over: 0.07), Key(0.44, to: 1, over: 0.08), Key(0.7, to: 0, over: 0.05),
      ],
      \.tall: [
        Key(0.7, to: 0.82, over: 0.12), Key(0.86, to: 1.08, over: 0.06, .rise),
        Key(0.94, to: 1, over: 0.1), Key(1.06, to: 0.88, over: 0.05, .rise),
        Key(1.12, to: 1, over: 0.36, .spring),
      ],
      \.lift: hop(0.87, 2, 0.2),
    ])

  /// A switch: head over heels.
  static let somersault = Move(
    to: .awake,
    [
      \.tall: [
        Key(0, to: 0.82, over: 0.16), Key(0.18, to: 1.06, over: 0.06, .rise),
        Key(0.25, to: 1, over: 0.1), Key(0.54, to: 0.84, over: 0.06, .rise),
        Key(0.6, to: 1, over: 0.36, .spring),
      ],
      \.flip: [Key(0.2, to: 1, over: 0.33)],
      \.lift: hop(0.2, 1.6, 0.34),
      \.flap: [
        Key(0, to: 0.75, over: 0.16), Key(0.44, to: 1.9, over: 0.12, .rise),
        Key(0.62, to: 1, over: 0.36, .spring),
      ],
      \.left: blink(0.66), \.right: blink(0.66),
    ])

  /// A switch: the wrong way round. Nobody saw that.
  static let whoops = Move(
    to: .awake,
    [
      \.look: [
        Key(0, to: -1, over: 0.1), Key(0.18, to: 1, over: 0.06), Key(0.6, to: 0, over: 0.1),
      ],
      \.tilt: [Key(0.02, to: -3, over: 0.14), Key(0.17, to: 0, over: 0.08)]
        + shake(0.64, 1.6, 2, each: 0.07),
      \.tall: [
        Key(0.02, to: 0.87, over: 0.14), Key(0.18, to: 1.06, over: 0.06, .rise),
        Key(0.24, to: 1, over: 0.1), Key(0.54, to: 0.86, over: 0.05, .rise),
        Key(0.59, to: 1, over: 0.2, .spring), Key(0.8, to: 0.9, over: 0.09),
        Key(0.89, to: 1.04, over: 0.06, .rise), Key(0.97, to: 1, over: 0.08),
        Key(1.11, to: 0.86, over: 0.05, .rise), Key(1.16, to: 1, over: 0.34, .spring),
      ],
      \.turn: [Key(0.16, to: 1.5, over: 0.42), Key(0.88, to: 2, over: 0.22)],
      \.lift: hop(0.2, 2, 0.34) + hop(0.89, 1.4, 0.22),
      \.flap: [
        Key(0.02, to: 0.75, over: 0.14), Key(0.6, to: 1.45, over: 0.2),
        Key(1.16, to: 1, over: 0.34, .spring),
      ],
      \.left: blink(1.18), \.right: blink(1.18),
    ])

  /// A stop: hooray!
  static let glee = Move(
    to: .awake, with: .sparks,
    [
      \.tall: [
        Key(0, to: 0.84, over: 0.14), Key(0.15, to: 1.05, over: 0.06, .rise),
        Key(0.22, to: 1, over: 0.1), Key(0.38, to: 0.74, over: 0.06, .rise),
        Key(0.46, to: 0.8, over: 0.16), Key(0.66, to: 1, over: 0.4, .spring),
      ],
      \.lift: hop(0.16, 2, 0.22),
      \.flap: [Key(0.08, to: 1.4, over: 0.1), Key(0.9, to: 1, over: 0.3, .spring)],
      \.left: [Key(0.06, to: -1, over: 0.1), Key(0.9, to: 1, over: 0.1)],
      \.right: [Key(0.06, to: -1, over: 0.1), Key(0.9, to: 1, over: 0.1)],
      \.propSize: [Key(0.38, to: 1, over: 0.14, .rise), Key(0.58, to: 0, over: 0.12, .fall)],
      \.propWay: [Key(0.38, to: 1, over: 0.12, .rise), Key(0.58, to: 0, over: 0.14, .fall)],
    ])

  /// A stop: a clean cut.
  static let slash = Move(
    to: .awake,
    [
      \.flap: [
        Key(0, to: 0.72, over: 0.16), Key(0.64, to: 1.45, over: 0.1, .rise),
        Key(1.12, to: 1, over: 0.36, .spring),
      ],
      \.tall: [
        Key(0, to: 0.9, over: 0.18), Key(0.2, to: 1, over: 0.06),
        Key(1.08, to: 0.9, over: 0.05, .rise), Key(1.13, to: 1, over: 0.36, .spring),
      ],
      \.blade: [Key(0.22, to: 1, over: 0.1), Key(1.07, to: 0, over: 0.01)],
      \.split: [Key(0.5, to: 1, over: 0.12, .rise), Key(1, to: 0, over: 0.08, .fall)],
      \.rise: [Key(0.7, to: 0.82, over: 0.08), Key(0.98, to: 1, over: 0.08)],
      \.look: [
        Key(0.7, to: 0.6, over: 0.08), Key(0.85, to: -0.6, over: 0.08),
        Key(0.98, to: 0, over: 0.06),
      ],
      \.tilt: shake(1.09, 2, 4, each: 0.06),
      \.left: blink(1.14), \.right: blink(1.14),
    ])

  /// Nodding off: a yawn, and it's snoring.
  static let yawn = Move(
    to: .asleep, with: .zed,
    [
      \.left: [Key(0, to: 0, over: 0.24)], \.right: [Key(0, to: 0, over: 0.24)],
      \.flap: [
        Key(0, to: 2.6, over: 0.4), Key(0.62, to: 0, over: 0.22, .fall),
      ],
      \.tall: [
        Key(0, to: 0.9, over: 0.12), Key(0.12, to: 0.98, over: 0.34),
        Key(0.62, to: 0.76, over: 0.26), Key(0.9, to: 0.82, over: 0.24),
        Key(1.16, to: 0.77, over: 0.24), Key(1.46, to: 1, over: 0.34),
      ],
      \.rise: [Key(0, to: 1.08, over: 0.3), Key(0.6, to: 0, over: 0.2, .fall)],
      \.propSize: [Key(0.94, to: 1, over: 0.2, .rise), Key(1.4, to: 0, over: 0.14, .fall)],
      \.propWay: [Key(0.94, to: 1, over: 0.56, .rise)],
    ])

  /// Nodding off: out like a light.
  static let faint = Move(
    to: .asleep,
    [
      \.flap: [
        Key(0, to: 1.5, over: 0.1, .rise), Key(0.42, to: 0, over: 0.12, .fall),
      ],
      \.rise: [Key(0, to: 1, over: 0.05), Key(0.42, to: 0, over: 0.12, .fall)],
      \.left: [Key(0.16, to: 0, over: 0.2)], \.right: [Key(0.16, to: 0, over: 0.2)],
      \.tilt: [
        Key(0, to: -2, over: 0.16), Key(0.18, to: 3.5, over: 0.26),
        Key(0.44, to: 0, over: 0.1, .fall),
      ],
      \.tall: [
        Key(0.02, to: 1.05, over: 0.14), Key(0.44, to: 0.74, over: 0.1, .fall),
        Key(0.56, to: 1, over: 0.4, .spring),
      ],
    ])

  /// The menu, awake: at your service.
  static let salute = Move(
    to: .awake,
    [
      \.tall: [
        Key(0, to: 0.9, over: 0.08), Key(0.08, to: 1.06, over: 0.06, .rise),
        Key(0.15, to: 1, over: 0.08), Key(0.26, to: 0.92, over: 0.05, .rise),
        Key(0.31, to: 1, over: 0.3, .spring),
      ],
      \.lift: hop(0.09, 1.8, 0.18),
      \.flap: [Key(0.06, to: 1.9, over: 0.1, .rise), Key(0.36, to: 1, over: 0.3, .spring)],
    ])

  /// The menu, awake: a look at what's on it.
  static let peer = Move(
    to: .awake,
    [
      \.rise: [Key(0, to: 0.72, over: 0.12, .rise), Key(0.5, to: 1, over: 0.14)],
      \.flap: [Key(0, to: 1.4, over: 0.12, .rise), Key(0.5, to: 1, over: 0.3, .spring)],
      \.tall: [Key(0, to: 0.95, over: 0.14), Key(0.48, to: 1, over: 0.3, .spring)],
      \.look: [
        Key(0.16, to: -0.5, over: 0.1), Key(0.32, to: 0.5, over: 0.12), Key(0.5, to: 0, over: 0.1),
      ],
    ])

  /// The menu, asleep: caught napping.
  static let startle = Move(
    to: .asleep,
    [
      \.lift: hop(0.02, 2, 0.2),
      \.tall: [
        Key(0.22, to: 0.86, over: 0.05, .rise), Key(0.27, to: 1, over: 0.3, .spring),
        Key(0.7, to: 0.92, over: 0.1), Key(0.82, to: 1, over: 0.2),
      ],
      \.flap: [
        Key(0.02, to: 2.2, over: 0.1, .rise), Key(0.6, to: 1.2, over: 0.1),
        Key(0.74, to: 0, over: 0.12, .fall),
      ],
      \.rise: [Key(0.04, to: 1, over: 0.2, .spring), Key(0.72, to: 0, over: 0.12, .fall)],
      \.eyes: [Key(0.04, to: 1.2, over: 0.1), Key(0.56, to: 1, over: 0.1)],
      \.left: [Key(0.56, to: 0, over: 0.1)], \.right: [Key(0.56, to: 0, over: 0.1)],
    ])

  /// One eye only.
  static let oneEye = Move(
    to: .asleep,
    [
      \.left: [Key(0, to: 0, over: 0.01)],
      \.flap: [Key(0, to: 1.1, over: 0.24), Key(1.06, to: 0, over: 0.2, .fall)],
      \.rise: [Key(0.04, to: 1, over: 0.22), Key(1.06, to: 0, over: 0.18, .fall)],
      \.right: [
        Key(0.02, to: 0.1, over: 0.02), Key(0.28, to: 1, over: 0.12), Key(0.96, to: 0, over: 0.12),
      ],
      \.look: [Key(0.46, to: 1, over: 0.08), Key(0.72, to: -0.6, over: 0.1)],
      \.tall: [Key(1.1, to: 0.94, over: 0.12), Key(1.22, to: 1, over: 0.2)],
    ])

  /// Animations have just been turned on.
  static func hello(_ end: Pose) -> Move {
    let eyes = [Key(0.3, to: -1, over: 0.1), Key(1.1, to: end.left, over: 0.1)]
    return Move(
      to: end,
      [
        \.tall: [
          Key(0, to: 0.86, over: 0.13), Key(0.13, to: 1.06, over: 0.08, .rise),
          Key(0.22, to: 1, over: 0.3, .spring),
        ],
        \.flap: [
          Key(0.12, to: 2, over: 0.12, .rise), Key(1.14, to: end.flap, over: 0.3),
        ],
        \.rise: [Key(0.14, to: 1, over: 0.26, .spring), Key(1.18, to: end.rise, over: 0.24)],
        \.left: eyes, \.right: eyes,
        \.tilt: [
          Key(0.32, to: 4.5, over: 0.14), Key(0.46, to: -4, over: 0.2), Key(0.66, to: 4, over: 0.2),
          Key(0.86, to: -3, over: 0.18), Key(1.04, to: 0, over: 0.16),
        ],
      ])
  }

  // MARK: More starts

  /// Cracks its neck.
  static let neck = Move(
    to: .awake,
    [
      \.left: [Key(0, to: 0.45, over: 0.12), Key(1.02, to: 1, over: 0.08)],
      \.right: [Key(0, to: 0.45, over: 0.12), Key(1.02, to: 1, over: 0.08)],
      \.flap: [
        Key(0.04, to: 1.1, over: 0.26), Key(1.02, to: 0.72, over: 0.07, .fall),
        Key(1.1, to: 1, over: 0.3, .spring),
      ],
      \.rise: [Key(0.08, to: 1, over: 0.24)],
      \.tilt: [
        Key(0.4, to: -1, over: 0.06), Key(0.46, to: 5, over: 0.06, .rise),
        Key(0.68, to: -5, over: 0.08, .rise), Key(0.94, to: 0, over: 0.1),
      ],
      \.tall: [
        Key(0.46, to: 0.95, over: 0.04), Key(0.5, to: 1, over: 0.14),
        Key(0.7, to: 0.95, over: 0.04),
        Key(0.74, to: 1, over: 0.14), Key(1.06, to: 0.93, over: 0.05),
        Key(1.11, to: 1, over: 0.3, .spring),
      ],
    ])

  /// Behind its own letter, in case you're looking.
  static let letter = Move(
    to: .awake, with: .letter,
    [
      \.flap: [
        Key(0, to: 0, over: 0.1), Key(0.1, to: 1.5, over: 0.2, .rise),
        Key(1.3, to: 0.72, over: 0.08, .fall), Key(1.4, to: 1, over: 0.3, .spring),
      ],
      \.rise: [Key(0, to: 0, over: 0.1), Key(0.5, to: 1, over: 0.02)],
      \.propSize: [
        Key(0.22, to: 0.92, over: 0.18, .rise), Key(0.8, to: 0.25, over: 0.16),
        Key(1.24, to: 0, over: 0.1, .fall),
      ],
      \.tall: [
        Key(0, to: 0.9, over: 0.12), Key(0.18, to: 1.02, over: 0.12, .rise),
        Key(0.32, to: 1, over: 0.2), Key(1.32, to: 0.92, over: 0.05),
        Key(1.37, to: 1, over: 0.3, .spring),
      ],
      \.look: [
        Key(0.94, to: -1, over: 0.06), Key(1.1, to: 1, over: 0.08), Key(1.26, to: 0, over: 0.06),
      ],
    ])

  /// From nowhere.
  static let poof = Move(
    to: .awake, with: .smoke,
    [
      \.tall: [
        Key(0, to: 0.82, over: 0.2), Key(0.4, to: 1, over: 0.1), Key(1.1, to: 0.92, over: 0.05),
        Key(1.15, to: 1, over: 0.3, .spring),
      ],
      \.propSize: [Key(0.2, to: 1, over: 0.12, .rise), Key(0.46, to: 0, over: 0.34, .fall)],
      \.propWay: [Key(0.2, to: 1, over: 0.14, .rise), Key(0.46, to: 1.15, over: 0.34)],
      \.flap: [
        Key(0, to: 0, over: 0.1), Key(0.36, to: 1.45, over: 0.02),
        Key(1.04, to: 0.72, over: 0.07, .fall),
        Key(1.12, to: 1, over: 0.34, .spring),
      ],
      \.rise: [Key(0, to: 0, over: 0.1), Key(0.36, to: 1, over: 0.02)],
      \.left: [Key(0, to: 0, over: 0.1), Key(0.82, to: 1, over: 0.08)],
      \.right: [Key(0, to: 0, over: 0.1), Key(0.82, to: 1, over: 0.08)],
    ])

  /// Once round the walls.
  static let parkour = Move(
    to: .awake, as: .runner,
    [
      \.tall: [
        Key(0, to: 0.8, over: 0.2), Key(0.36, to: 1, over: 0.1),
        Key(1.5, to: 0.8, over: 0.06, .rise),
        Key(1.58, to: 1, over: 0.36, .spring),
      ],
      \.flap: [
        Key(0, to: 0.9, over: 0.2), Key(1.48, to: 1.6, over: 0.1),
        Key(1.66, to: 1, over: 0.3, .spring),
      ],
      \.rise: [Key(0, to: 1, over: 0.2)],
      \.folded: [Key(0.22, to: 1, over: 0.12), Key(1.36, to: 0, over: 0.12)],
      \.formWay: [Key(0.2, to: 0, over: 0), Key(0.34, to: 1, over: 1)],
    ])

  // MARK: More switches

  /// Folds itself into a throwing star.
  static let star = Move(
    to: .awake, as: .star,
    [
      \.tilt: [Key(0, to: -3, over: 0.16), Key(0.18, to: 0, over: 0.06)],
      \.tall: [
        Key(0, to: 0.85, over: 0.18), Key(0.3, to: 1, over: 0.1),
        Key(0.9, to: 0.8, over: 0.06, .rise),
        Key(0.98, to: 1, over: 0.36, .spring),
      ],
      \.folded: [Key(0.2, to: 1, over: 0.16), Key(0.74, to: 0, over: 0.14)],
      \.formTurn: [Key(0.2, to: -0.5, over: 0), Key(0.22, to: 1.75, over: 0.66)],
      \.flap: [
        Key(0, to: 0.75, over: 0.16), Key(0.6, to: 1.9, over: 0.2),
        Key(1, to: 1, over: 0.34, .spring),
      ],
      \.left: blink(1.06), \.right: blink(1.06),
    ])

  /// In the post; and here's the next one.
  static let posted = Move(
    to: .awake, with: .slot,
    [
      \.propSize: [Key(0.2, to: 1, over: 0.1), Key(1.24, to: 0, over: 0.14)],
      \.tall: [
        Key(0, to: 0.86, over: 0.16), Key(0.18, to: 1.05, over: 0.08, .rise),
        Key(0.3, to: 1, over: 0.1),
        Key(1.26, to: 0.86, over: 0.05, .rise), Key(1.31, to: 1, over: 0.32, .spring),
      ],
      \.lift: [Key(0.18, to: 2, over: 0.12, .rise), Key(0.32, to: 0, over: 0.06, .fall)],
      \.sink: [
        Key(0.32, to: 20, over: 0.14, .fall), Key(0.64, to: 8.5, over: 0.12, .rise),
        Key(1.1, to: 0, over: 0.12),
      ],
      \.flap: [
        Key(0, to: 0.75, over: 0.16), Key(0.5, to: 1.4, over: 0.04),
        Key(1.26, to: 1, over: 0.34, .spring),
      ],
      \.look: [
        Key(0.76, to: -1, over: 0.07), Key(0.94, to: 1, over: 0.08), Key(1.1, to: 0, over: 0.06),
      ],
    ])

  /// Find the ninja.
  static let shells = Move(
    to: .awake, as: .trio,
    [
      \.tall: [
        Key(0, to: 0.84, over: 0.18), Key(0.34, to: 1, over: 0.1),
        Key(1.72, to: 0.84, over: 0.06, .rise),
        Key(1.8, to: 1, over: 0.36, .spring),
      ],
      \.folded: [Key(0.2, to: 1, over: 0.16), Key(1.58, to: 0, over: 0.14)],
      \.formWay: [
        Key(0.2, to: 0, over: 0), Key(0.44, to: 1, over: 0.26), Key(0.72, to: 2, over: 0.22),
        Key(0.96, to: 3, over: 0.2), Key(1.18, to: 4, over: 0.28),
      ],
      \.flap: [Key(1.4, to: 1.6, over: 0.1), Key(1.82, to: 1, over: 0.3, .spring)],
    ])

  /// That was a log all along.
  static let log = Move(
    to: .awake, with: .smoke, as: .log,
    [
      \.tall: [
        Key(0, to: 0.82, over: 0.2), Key(0.36, to: 1, over: 0.06), Key(2.04, to: 0.92, over: 0.05),
        Key(2.1, to: 1, over: 0.3, .spring),
      ],
      \.propSize: [
        Key(0.2, to: 1, over: 0.1, .rise), Key(0.4, to: 0, over: 0.3, .fall),
        Key(1.32, to: 1, over: 0.1, .rise), Key(1.52, to: 0, over: 0.32, .fall),
      ],
      \.propWay: [
        Key(0.2, to: 1, over: 0.12, .rise), Key(0.4, to: 1.12, over: 0.3), Key(1, to: 0.2, over: 0),
        Key(1.32, to: 1, over: 0.12, .rise), Key(1.52, to: 1.12, over: 0.32),
      ],
      \.folded: [Key(0.34, to: 1, over: 0), Key(1.46, to: 0, over: 0)],
      \.formY: [Key(0.34, to: 1.4, over: 0), Key(0.4, to: -2.6, over: 0.14, .fall)],
      \.formTurn: [
        Key(0.54, to: 0.02, over: 0.08), Key(0.62, to: -0.015, over: 0.1),
        Key(0.72, to: 0, over: 0.08),
      ],
      \.flap: [
        Key(1.2, to: 1.45, over: 0.1), Key(2, to: 0.75, over: 0.07, .fall),
        Key(2.08, to: 1, over: 0.32, .spring),
      ],
      \.look: [Key(1.8, to: 0.8, over: 0.08), Key(1.98, to: 0, over: 0.06)],
    ])

  /// Screwed up, and smoothed out again.
  static let crumpled = Move(
    to: .awake, as: .ball,
    [
      \.left: [Key(0, to: 0, over: 0.1), Key(1.26, to: 1, over: 0.1)],
      \.right: [Key(0, to: 0, over: 0.1), Key(1.26, to: 1, over: 0.1)],
      \.side: shake(0.04, 1.2, 3, each: 0.05),
      \.tall: [
        Key(0, to: 0.86, over: 0.2), Key(0.36, to: 1, over: 0.06),
        Key(1.02, to: 0.82, over: 0.06, .rise), Key(1.1, to: 1, over: 0.36, .spring),
      ],
      \.folded: [Key(0.2, to: 1, over: 0.14), Key(0.9, to: 0, over: 0.12)],
      \.formY: [
        Key(0.2, to: 0, over: 0), Key(0.34, to: -1.3, over: 0.06),
        Key(0.4, to: 1.8, over: 0.1, .rise),
        Key(0.5, to: -1.3, over: 0.1, .fall), Key(0.6, to: 0.6, over: 0.07, .rise),
        Key(0.67, to: -1.3, over: 0.07, .fall),
      ],
      \.formTurn: [Key(0.2, to: 0, over: 0), Key(0.36, to: 0.35, over: 0.5)],
      \.flap: [Key(0.8, to: 1.4, over: 0.1), Key(1.26, to: 1, over: 0.3, .spring)],
    ])

  /// Again? Already? It's all going round.
  static let dizzy = Move(
    to: .awake,
    [
      \.turn: [Key(0.1, to: 3, over: 0.62)],
      \.tall: [
        Key(0, to: 0.88, over: 0.1), Key(0.12, to: 1.02, over: 0.1), Key(0.7, to: 0.88, over: 0.06),
        Key(0.78, to: 1, over: 0.3, .spring),
      ],
      \.flap: [Key(0.5, to: 1.45, over: 0.2), Key(1.7, to: 1, over: 0.3, .spring)],
      \.tilt: [
        Key(0.72, to: 3.5, over: 0.2), Key(0.92, to: -3.5, over: 0.26),
        Key(1.18, to: 2.4, over: 0.24),
        Key(1.42, to: 0, over: 0.2),
      ],
      \.look: [
        Key(0.7, to: 0.9, over: 0.12), Key(0.82, to: -0.9, over: 0.2),
        Key(1.02, to: 0.9, over: 0.2),
        Key(1.22, to: -0.6, over: 0.18), Key(1.4, to: 0, over: 0.12),
      ],
      \.rise: [
        Key(0.1, to: 1, over: 0.1), Key(0.7, to: 1.12, over: 0.08), Key(0.78, to: 0.86, over: 0.2),
        Key(0.98, to: 1.12, over: 0.2), Key(1.18, to: 0.88, over: 0.2),
        Key(1.38, to: 1, over: 0.14),
      ],
      \.left: blink(1.56), \.right: blink(1.56),
    ])

  // MARK: More stops

  /// Hits the clock.
  static let chop = Move(
    to: .awake,
    [
      \.flap: [
        Key(0, to: 0.72, over: 0.14), Key(0.5, to: 1.3, over: 0.12),
        Key(0.86, to: 1, over: 0.3, .spring),
      ],
      \.look: [Key(0, to: 1, over: 0.08), Key(0.84, to: 0, over: 0.08)],
      \.side: [
        Key(0.04, to: -2.2, over: 0.2), Key(0.27, to: 2.5, over: 0.04, .rise),
        Key(0.5, to: 0, over: 0.2),
      ],
      \.tilt: [
        Key(0.04, to: -4.5, over: 0.2), Key(0.27, to: 4.2, over: 0.04, .rise),
        Key(0.5, to: 0, over: 0.3, .spring),
      ],
      \.tall: [
        Key(0.04, to: 0.94, over: 0.2), Key(0.3, to: 1.01, over: 0.04),
        Key(0.34, to: 1, over: 0.2, .spring),
      ],
      \.lift: hop(0.2, 1, 0.1),
      \.left: blink(0.8), \.right: blink(0.8),
    ])

  /// Passed.
  static let stamped = Move(
    to: .awake, with: .tick,
    [
      \.turn: [Key(0.12, to: 0.5, over: 0.2), Key(0.96, to: 1, over: 0.22)],
      \.propSize: [
        Key(0.2, to: 1.4, over: 0), Key(0.32, to: 1, over: 0.06, .fall), Key(1.1, to: 0, over: 0),
      ],
      \.tall: [
        Key(0, to: 1.03, over: 0.2), Key(0.36, to: 0.78, over: 0.05, .rise),
        Key(0.42, to: 1, over: 0.34, .spring),
        Key(0.92, to: 0.93, over: 0.08), Key(1, to: 1.03, over: 0.06),
        Key(1.18, to: 0.9, over: 0.05, .rise),
        Key(1.23, to: 1, over: 0.3, .spring),
      ],
      \.lift: hop(0.14, 1.4, 0.2) + hop(1, 1.2, 0.18),
      \.flap: [Key(0.5, to: 1.4, over: 0.1), Key(1.24, to: 1, over: 0.3, .spring)],
    ])

  /// By air mail.
  static let airmail = Move(
    to: .awake, as: .plane,
    [
      \.flip: [Key(0.12, to: 0.25, over: 0.12), Key(1.68, to: 0, over: 0.12)],
      \.tall: [
        Key(0, to: 0.86, over: 0.14), Key(0.3, to: 1, over: 0.1),
        Key(1.82, to: 0.86, over: 0.05, .rise),
        Key(1.87, to: 1, over: 0.34, .spring),
      ],
      \.folded: [Key(0.24, to: 1, over: 0.1), Key(1.6, to: 0, over: 0.12)],
      \.formX: [
        Key(0.2, to: 0, over: 0), Key(0.3, to: -5, over: 0.18), Key(0.5, to: 6, over: 0.3),
        Key(0.8, to: -6, over: 0.3), Key(1.1, to: 5, over: 0.28), Key(1.38, to: 0, over: 0.2),
      ],
      \.formY: [
        Key(0.2, to: 0, over: 0), Key(0.3, to: -2, over: 0.18), Key(0.5, to: -3, over: 0.14),
        Key(0.64, to: 2.1, over: 0.3), Key(0.94, to: -3, over: 0.28), Key(1.3, to: 0, over: 0.2),
      ],
      \.formTurn: [
        Key(0.2, to: 0, over: 0), Key(0.3, to: 0.04, over: 0.16), Key(0.5, to: -1, over: 0.7),
        Key(1.2, to: -0.96, over: 0.1), Key(1.32, to: -1, over: 0.2),
      ],
      \.flap: [Key(1.5, to: 1.4, over: 0.1), Key(1.9, to: 1, over: 0.3, .spring)],
    ])

  /// A thousand of these, and you get a wish.
  static let crane = Move(
    to: .awake, as: .crane,
    [
      \.flip: [Key(0.12, to: 0.25, over: 0.12), Key(1.76, to: 0, over: 0.12)],
      \.tall: [
        Key(0, to: 0.86, over: 0.14), Key(0.3, to: 1, over: 0.1),
        Key(1.9, to: 0.86, over: 0.05, .rise),
        Key(1.95, to: 1, over: 0.34, .spring),
      ],
      \.folded: [Key(0.24, to: 1, over: 0.14), Key(1.66, to: 0, over: 0.14)],
      \.formWay: [Key(0.2, to: 0, over: 0), Key(0.5, to: 3, over: 1.1)],
      \.formY: [
        Key(0.2, to: -2, over: 0), Key(0.6, to: 1.6, over: 0.3), Key(0.9, to: 0.4, over: 0.2),
        Key(1.1, to: 1.6, over: 0.2), Key(1.4, to: -1, over: 0.26),
      ],
      \.flap: [Key(1.5, to: 1.4, over: 0.1), Key(1.98, to: 1, over: 0.3, .spring)],
    ])

  /// Well done.
  static let nod = Move(
    to: .awake,
    [
      \.left: [Key(0, to: 0, over: 0.12), Key(0.66, to: 1, over: 0.12)],
      \.right: [Key(0, to: 0, over: 0.12), Key(0.66, to: 1, over: 0.12)],
      \.flap: [
        Key(0, to: 1.2, over: 0.14), Key(0.18, to: 0.85, over: 0.14),
        Key(0.36, to: 1.2, over: 0.14), Key(0.52, to: 1, over: 0.2),
      ],
      \.tall: [
        Key(0, to: 1.02, over: 0.14), Key(0.18, to: 0.86, over: 0.14), Key(0.34, to: 1, over: 0.14),
        Key(0.5, to: 0.93, over: 0.1), Key(0.62, to: 1, over: 0.2),
      ],
      \.rise: [Key(0.18, to: 0.85, over: 0.14), Key(0.36, to: 1, over: 0.14)],
    ])

  /// Too cool.
  static let shades = Move(
    to: .awake, with: .shades,
    [
      \.propSize: [
        Key(0.2, to: 1.06, over: 0.18, .rise), Key(0.38, to: 1, over: 0.1),
        Key(1.42, to: 0, over: 0.16, .fall),
      ],
      \.flap: [Key(0.06, to: 1.35, over: 0.2), Key(1.5, to: 1, over: 0.3, .spring)],
      \.tall: [
        Key(0.06, to: 0.94, over: 0.14), Key(0.3, to: 1.02, over: 0.1), Key(0.4, to: 1, over: 0.2),
        Key(1.5, to: 0.95, over: 0.06), Key(1.56, to: 1, over: 0.24, .spring),
      ],
      \.tilt: [
        Key(0.62, to: 4, over: 0.26, .rise), Key(0.9, to: 3.4, over: 0.4),
        Key(1.34, to: 0, over: 0.2),
      ],
    ])

  /// After a few seconds: oh. All right.
  static let shrug = Move(
    to: .awake,
    [
      \.look: [Key(0, to: 1, over: 0.07), Key(0.36, to: 0, over: 0.07)],
      \.flap: [Key(0.02, to: 1.5, over: 0.1, .rise), Key(0.82, to: 1, over: 0.3, .spring)],
      \.tall: [
        Key(0.44, to: 1.02, over: 0.12), Key(0.66, to: 0.95, over: 0.1),
        Key(0.78, to: 1, over: 0.3, .spring),
      ],
      \.tilt: [Key(0.44, to: 3.6, over: 0.14, .rise), Key(0.72, to: 0, over: 0.16)],
      \.left: blink(0.2) + [Key(0.78, to: 1, over: 0.01)],
      \.right: blink(0.2) + [Key(0.78, to: 1, over: 0.01)],
    ])

  /// After hours: a long breath out.
  static let exhale = Move(
    to: .awake,
    [
      \.left: [
        Key(0.04, to: 0, over: 0.2), Key(0.9, to: -1, over: 0.16), Key(1.56, to: 1, over: 0.14),
      ],
      \.right: [
        Key(0.04, to: 0, over: 0.2), Key(0.9, to: -1, over: 0.16), Key(1.56, to: 1, over: 0.14),
      ],
      \.flap: [Key(0.04, to: 1.5, over: 0.4), Key(1.5, to: 1, over: 0.3)],
      \.tall: [
        Key(0, to: 1.09, over: 0.5), Key(0.62, to: 0.8, over: 0.6), Key(1.36, to: 1, over: 0.4),
      ],
    ])

  // MARK: More ways to nod off

  /// A bubble, as they do in cartoons.
  static let bubble = Move(
    to: .asleep, with: .bubble,
    [
      \.left: [
        Key(0, to: 0, over: 0.16), Key(1.3, to: 1, over: 0.04), Key(1.56, to: 0, over: 0.1),
      ],
      \.right: [
        Key(0, to: 0, over: 0.16), Key(1.3, to: 1, over: 0.04), Key(1.56, to: 0, over: 0.1),
      ],
      \.flap: [
        Key(0, to: 1.2, over: 0.2), Key(1.28, to: 1.7, over: 0.06, .rise),
        Key(1.58, to: 0, over: 0.22, .fall),
      ],
      \.rise: [Key(0, to: 1, over: 0.1), Key(1.58, to: 0, over: 0.2, .fall)],
      \.propX: [Key(0.2, to: 5, over: 0), Key(0.22, to: 7, over: 1)],
      \.propY: [Key(0.2, to: 2, over: 0), Key(0.22, to: 6.1, over: 0.5)],
      \.propSize: [
        Key(0.22, to: 0.75, over: 0.36), Key(0.6, to: 0.5, over: 0.26),
        Key(0.88, to: 0.95, over: 0.36),
        Key(1.27, to: 0, over: 0.02),
      ],
      \.tall: [
        Key(0, to: 0.74, over: 0.3), Key(0.6, to: 0.8, over: 0.26), Key(0.88, to: 0.74, over: 0.38),
        Key(1.28, to: 1, over: 0.06, .rise), Key(1.6, to: 0.93, over: 0.2),
        Key(1.8, to: 1, over: 0.2),
      ],
    ])

  /// All the air goes out of it.
  static let deflate = Move(
    to: .asleep,
    [
      \.left: [Key(0, to: 0, over: 0.2)], \.right: [Key(0, to: 0, over: 0.2)],
      \.flap: [Key(0, to: 1.3, over: 0.14), Key(0.2, to: 0, over: 0.4, .fall)],
      \.rise: [Key(0, to: 1, over: 0.1), Key(0.3, to: 0, over: 0.3, .fall)],
      \.tall: [
        Key(0, to: 1.06, over: 0.16), Key(0.18, to: 0.3, over: 0.7), Key(1.12, to: 1, over: 0.14),
        Key(1.26, to: 0.94, over: 0.1), Key(1.36, to: 1, over: 0.2),
      ],
      \.tilt: shake(0.2, 1.1, 8, each: 0.07),
    ])

  // MARK: More for the menu

  /// Who, me?
  static let innocent = Move(
    to: .awake,
    [
      \.look: [
        Key(0, to: -1, over: 0.05, .rise), Key(0.24, to: 1, over: 0.06),
        Key(0.48, to: -1, over: 0.06),
        Key(0.72, to: 0, over: 0.06),
      ],
      \.flap: [Key(0, to: 1.5, over: 0.06, .rise), Key(0.78, to: 1, over: 0.3, .spring)],
      \.tall: [
        Key(0, to: 1.02, over: 0.05, .rise), Key(0.74, to: 0.95, over: 0.06),
        Key(0.8, to: 1, over: 0.28, .spring),
      ],
      \.left: blink(0.74), \.right: blink(0.74),
    ])

  /// A good close look at you.
  static let closeUp = Move(
    to: .awake,
    [
      \.eyes: [Key(0.04, to: 1.35, over: 0.26), Key(0.74, to: 1, over: 0.2)],
      \.flap: [Key(0.04, to: 1.6, over: 0.26), Key(0.78, to: 1, over: 0.3, .spring)],
      \.tall: [Key(0.02, to: 1.1, over: 0.3), Key(0.74, to: 1, over: 0.2)],
      \.left: blink(0.44), \.right: blink(0.44),
    ])

  /// The little one.
  static let child = Move(
    to: .awake, with: .child,
    [
      \.tall: [Key(0, to: 0.8, over: 0.2), Key(1.5, to: 1, over: 0.36, .spring)],
      \.propSize: [Key(0.2, to: 1, over: 0), Key(1.46, to: 0, over: 0)],
      \.propX: [Key(0.2, to: 6, over: 0)],
      \.propY: [
        Key(0.2, to: 0, over: 0), Key(0.3, to: 6.8, over: 0.14, .rise),
        Key(1.26, to: 0, over: 0.12, .fall),
      ],
      \.propWay: [
        Key(0.2, to: 0, over: 0), Key(0.6, to: -1, over: 0.08), Key(0.84, to: 0, over: 0.08),
      ],
      \.look: [Key(0.66, to: 1, over: 0.1), Key(1.34, to: 0, over: 0.1)],
      \.rise: [
        Key(0, to: 1, over: 0.1), Key(0.66, to: 1.15, over: 0.1), Key(1.34, to: 1, over: 0.1),
      ],
      \.flap: [Key(0.64, to: 1.5, over: 0.1), Key(1.56, to: 1, over: 0.3, .spring)],
      \.left: blink(1.36), \.right: blink(1.36),
    ])

  /// Nobody here but us envelopes.
  static let disguise = Move(
    to: .awake, with: .disguise,
    [
      \.propSize: [Key(0.2, to: 1, over: 0.26, .spring), Key(1.3, to: 0, over: 0.14, .fall)],
      \.flap: [Key(0.04, to: 1.45, over: 0.16), Key(1.36, to: 1, over: 0.3, .spring)],
      \.look: [
        Key(0.56, to: -1, over: 0.08), Key(0.84, to: 1, over: 0.1), Key(1.1, to: 0, over: 0.08),
      ],
      \.tall: [
        Key(0.1, to: 0.94, over: 0.1), Key(0.24, to: 1, over: 0.2), Key(1.4, to: 0.95, over: 0.06),
        Key(1.46, to: 1, over: 0.2, .spring),
      ],
    ])

  /// The menu, for the third time: yes?
  static let stare = Move(
    to: .awake,
    [
      \.left: [Key(0, to: 0.4, over: 0.14), Key(0.86, to: 1, over: 0.12)],
      \.right: [Key(0, to: 0.4, over: 0.14), Key(0.86, to: 1, over: 0.12)],
      \.flap: [Key(0, to: 1.25, over: 0.14), Key(0.86, to: 1, over: 0.2)],
    ])

  /// The fourth: oh, honestly.
  static let eyeRoll = Move(
    to: .awake,
    [
      \.flap: [Key(0, to: 1.5, over: 0.12), Key(0.98, to: 1, over: 0.26, .spring)],
      \.look: [
        Key(0, to: -0.9, over: 0.16), Key(0.16, to: 0, over: 0.16, .rise),
        Key(0.32, to: 0.9, over: 0.16, .fall),
        Key(0.5, to: 0, over: 0.14),
      ],
      \.rise: [
        Key(0, to: 1, over: 0.1), Key(0.1, to: 1.24, over: 0.2), Key(0.32, to: 1, over: 0.2),
      ],
      \.tall: [
        Key(0.4, to: 1.07, over: 0.24), Key(0.68, to: 0.88, over: 0.14),
        Key(0.86, to: 1, over: 0.34, .spring),
      ],
      \.left: [Key(0.64, to: 0, over: 0.08), Key(0.92, to: 1, over: 0.1)],
      \.right: [Key(0.64, to: 0, over: 0.08), Key(0.92, to: 1, over: 0.1)],
    ])

  /// The fifth: turns its back.
  static let coldShoulder = Move(
    to: .awake,
    [
      \.left: [Key(0, to: 0, over: 0.1), Key(1.5, to: 1, over: 0.1)],
      \.right: [Key(0, to: 0, over: 0.1), Key(1.5, to: 1, over: 0.1)],
      \.turn: [Key(0.16, to: 0.5, over: 0.26), Key(1.3, to: 1, over: 0.26)],
      \.tall: [
        Key(0, to: 0.96, over: 0.12), Key(0.4, to: 0.92, over: 0.05),
        Key(0.46, to: 1, over: 0.2, .spring), Key(0.9, to: 1.04, over: 0.14),
        Key(1.06, to: 1, over: 0.1),
      ],
      \.tilt: [
        Key(0.2, to: 0, over: 0.1), Key(0.86, to: -2, over: 0.14), Key(1.1, to: 0, over: 0.14),
      ],
      \.flap: [
        Key(0.16, to: 1, over: 0.2), Key(1.3, to: 1.3, over: 0.1), Key(1.56, to: 1, over: 0.24),
      ],
    ])

  /// The menu, asleep: back later.
  static let note = Move(
    to: .asleep, with: .letter,
    [
      \.flap: [Key(0, to: 1.5, over: 0.2, .rise), Key(1.14, to: 0, over: 0.2, .fall)],
      \.rise: [Key(0, to: -0.4, over: 0.01)],
      \.propSize: [Key(0.2, to: 0.92, over: 0.18, .rise), Key(1, to: 0, over: 0.16, .fall)],
      \.tall: [
        Key(0, to: 0.95, over: 0.14), Key(0.2, to: 1.02, over: 0.1), Key(0.32, to: 1, over: 0.2),
        Key(1.2, to: 0.94, over: 0.08), Key(1.28, to: 1, over: 0.2),
      ],
    ])

  /// The menu, asleep: not so loud.
  static let snore = Move(
    to: .asleep, with: .zed,
    [
      \.tall: [
        Key(0, to: 1.05, over: 0.24), Key(0.26, to: 0.76, over: 0.34), Key(0.7, to: 0.8, over: 0.3),
        Key(1.02, to: 1, over: 0.3),
      ],
      \.propSize: [Key(0.42, to: 1, over: 0.16, .rise), Key(0.94, to: 0, over: 0.12, .fall)],
      \.propWay: [Key(0.42, to: 1, over: 0.5, .rise)],
    ])

  /// Asleep, and asked again: it has turned its back.
  static let notNow = Move(
    to: .asleep,
    [
      \.turn: [Key(0.04, to: 0.5, over: 0.24), Key(1, to: 1, over: 0.36)],
      \.tall: [
        Key(0, to: 0.94, over: 0.1), Key(0.26, to: 0.9, over: 0.06),
        Key(0.32, to: 1, over: 0.24, .spring), Key(1, to: 0.96, over: 0.2),
        Key(1.3, to: 1, over: 0.2),
      ],
    ])

  // MARK: More after a sleep

  /// The time? The *time*?
  static let doubleTake = Move(
    to: .wary,
    [
      \.look: [
        Key(0, to: 1, over: 0.1), Key(0.34, to: 0, over: 0.1), Key(0.6, to: 1, over: 0.05, .rise),
      ],
      \.left: [Key(0, to: 1, over: 0.1), Key(1.1, to: Pose.wary.left, over: 0.16)],
      \.right: [Key(0, to: 1, over: 0.1), Key(1.1, to: Pose.wary.right, over: 0.16)],
      \.flap: [
        Key(0, to: 1, over: 0.1), Key(0.6, to: 1.7, over: 0.07, .rise),
        Key(1.1, to: Pose.wary.flap, over: 0.16),
      ],
      \.eyes: [Key(0.6, to: 1.15, over: 0.07), Key(1.1, to: 1, over: 0.14)],
      \.tall: [Key(0.6, to: 1.06, over: 0.06, .rise), Key(0.68, to: 1, over: 0.2)],
    ])

  /// Its foot goes.
  static let tap = Move(
    to: .wary,
    [
      \.flap: [Key(0, to: Pose.wary.flap, over: 0.2, .rise)],
      \.look: [Key(0.22, to: Pose.wary.look, over: 0.16)],
      \.tilt: [0.5, 0.72, 0.94].flatMap {
        [Key($0, to: 3, over: 0.1, .rise), Key($0 + 0.1, to: 0, over: 0.07, .fall)]
      },
    ])

  // MARK: Occasions

  /// The first of the day.
  static let sunrise = Move(
    to: .awake, with: .sun,
    [
      \.tall: [
        Key(0, to: 0.76, over: 0.22), Key(1.2, to: 1.08, over: 0.24),
        Key(1.5, to: 1, over: 0.34, .spring),
      ],
      \.flap: [
        Key(0, to: 0, over: 0.1), Key(0.5, to: 1.5, over: 0.3),
        Key(1.52, to: 0.75, over: 0.07, .fall), Key(1.6, to: 1, over: 0.3, .spring),
      ],
      \.rise: [Key(0, to: 0, over: 0.1), Key(0.52, to: 1, over: 0.26)],
      \.left: [Key(0, to: 0.2, over: 0.1), Key(0.84, to: 1, over: 0.14)] + blink(1.36),
      \.right: [Key(0, to: 0.2, over: 0.1), Key(0.84, to: 1, over: 0.14)] + blink(1.36),
      \.look: [Key(0.8, to: -0.8, over: 0.12), Key(1.3, to: 0, over: 0.1)],
      \.propSize: [Key(0.2, to: 0.92, over: 0), Key(1.04, to: 0, over: 0.16, .fall)],
      \.propX: [Key(0.2, to: -6, over: 0)],
      \.propY: [Key(0.2, to: -0.5, over: 0), Key(0.22, to: 4.4, over: 0.6, .rise)],
      \.propTurn: [Key(0.2, to: 0, over: 0), Key(0.22, to: 0.2, over: 1.1)],
    ])

  /// Late.
  static let moonlight = Move(
    to: .awake, with: .moon,
    [
      \.tall: [Key(0, to: 0.76, over: 0.22), Key(1.44, to: 1, over: 0.36, .spring)],
      \.flap: [
        Key(0, to: 0, over: 0.1), Key(0.4, to: 1.5, over: 0.24),
        Key(1.46, to: 0.75, over: 0.07, .fall), Key(1.54, to: 1, over: 0.3, .spring),
      ],
      \.rise: [
        Key(0, to: 0, over: 0.1), Key(0.42, to: 1, over: 0.22), Key(0.76, to: 1.12, over: 0.1),
        Key(1.2, to: 1, over: 0.1),
      ],
      \.look: [Key(0.74, to: -1, over: 0.1), Key(1.2, to: 0, over: 0.1)],
      \.propSize: [Key(0.2, to: 1, over: 0), Key(1.46, to: 0, over: 0)],
      \.propX: [Key(0.2, to: -9, over: 0)],
      \.propY: [
        Key(0.2, to: -2, over: 0), Key(0.22, to: 6, over: 0.5, .rise),
        Key(1.26, to: -2, over: 0.18, .fall),
      ],
      \.left: blink(1.24), \.right: blink(1.24),
    ])

  /// A new year.
  static let fireworks = Move(
    to: .awake, with: .fireworks,
    [
      \.tall: [Key(0, to: 0.74, over: 0.2), Key(1.42, to: 1, over: 0.4, .spring)],
      \.flap: [Key(0, to: 1.3, over: 0.16), Key(1.46, to: 1, over: 0.24)],
      \.left: [Key(0, to: -1, over: 0.12), Key(1.46, to: 1, over: 0.1)],
      \.right: [Key(0, to: -1, over: 0.12), Key(1.46, to: 1, over: 0.1)],
      \.look: [
        Key(0.26, to: -0.8, over: 0.1), Key(0.6, to: 0.8, over: 0.12), Key(1, to: 0, over: 0.12),
      ],
      \.propSize: [Key(0.2, to: 1, over: 0), Key(1.44, to: 0, over: 0)],
      \.propWay: [
        Key(0.2, to: 0, over: 0), Key(0.22, to: 0.8, over: 0.36, .rise),
        Key(0.58, to: 1.6, over: 0.4),
        Key(0.98, to: 2.7, over: 0.6, .rise),
      ],
    ])

  // MARK: The latest

  /// A start: the wrong animal.
  static let rabbit = Move(
    to: .awake, with: .ears,
    [
      \.tall: [
        Key(0, to: 0.72, over: 0.2), Key(1.28, to: 1.04, over: 0.08, .rise),
        Key(1.36, to: 1, over: 0.2), Key(1.9, to: 0.93, over: 0.05, .rise),
        Key(1.95, to: 1, over: 0.3, .spring),
      ],
      \.flap: [
        Key(0.06, to: 0.6, over: 0.16), Key(1.04, to: 0, over: 0.1, .fall),
        Key(1.3, to: 1.6, over: 0.1, .rise), Key(1.86, to: 0.75, over: 0.07, .fall),
        Key(1.94, to: 1, over: 0.3, .spring),
      ],
      \.rise: [Key(0, to: 0, over: 0.1), Key(1.3, to: 1, over: 0.2, .spring)],
      \.look: [
        Key(1.48, to: -1, over: 0.06), Key(1.64, to: 1, over: 0.08), Key(1.8, to: 0, over: 0.06),
      ],
      \.propSize: [Key(0.2, to: 1, over: 0), Key(1.16, to: 0, over: 0)],
      \.propY: [
        Key(0.2, to: -7, over: 0), Key(0.26, to: 0.7, over: 0.16, .rise),
        Key(0.42, to: 0.3, over: 0.1),
        Key(1, to: -7, over: 0.13, .fall),
      ],
      \.propTurn: shake(0.58, 0.04, 4, each: 0.08),
    ])

  /// A start: some heavy lifting.
  static let barbell = Move(
    to: .awake, with: .barbell,
    [
      \.tall: [
        Key(0, to: 0.7, over: 0.2), Key(1.42, to: 0.62, over: 0.05, .rise),
        Key(1.48, to: 1, over: 0.36, .spring),
      ],
      \.flap: [
        Key(0, to: 1, over: 0.16), Key(0.24, to: 0.8, over: 0.1), Key(0.8, to: 1.45, over: 0.1),
        Key(1.46, to: 1, over: 0.3, .spring),
      ],
      \.rise: [Key(0.04, to: 1, over: 0.16)],
      \.left: [
        Key(0.24, to: 0, over: 0.08), Key(0.8, to: -1, over: 0.1), Key(1.28, to: 1, over: 0.06),
      ],
      \.right: [
        Key(0.24, to: 0, over: 0.08), Key(0.8, to: -1, over: 0.1), Key(1.28, to: 1, over: 0.06),
      ],
      \.side: shake(0.26, 0.6, 7, each: 0.06),
      \.propSize: [Key(0.2, to: 1, over: 0), Key(1.46, to: 0, over: 0)],
      \.propY: [
        Key(0.2, to: -1, over: 0), Key(0.24, to: 4.4, over: 0.16, .rise),
        Key(0.42, to: 3.8, over: 0.14), Key(0.6, to: 6.3, over: 0.16, .rise),
        Key(1.3, to: -1, over: 0.13, .fall),
      ],
      \.propTurn: shake(0.62, 0.011, 5, each: 0.1),
    ])

  /// A stop: it comes back.
  static let boomerang = Move(
    to: .awake, with: .dart,
    [
      \.tall: [
        Key(0, to: 0.72, over: 0.18), Key(0.5, to: 1, over: 0.14),
        Key(1.1, to: 0.66, over: 0.07, .rise),
        Key(1.56, to: 1, over: 0.4, .spring),
      ],
      \.tilt: [
        Key(0.26, to: -3, over: 0.1), Key(0.36, to: 2, over: 0.06, .rise),
        Key(0.5, to: 0, over: 0.12),
      ],
      \.look: [
        Key(0.3, to: 1, over: 0.06), Key(0.62, to: 0, over: 0.06), Key(1.04, to: -1, over: 0.05),
        Key(1.26, to: 1, over: 0.2), Key(1.7, to: 0, over: 0.08),
      ],
      \.left: [Key(0.66, to: -1, over: 0.08), Key(1.02, to: 1, over: 0.05)] + blink(1.64),
      \.right: [Key(0.66, to: -1, over: 0.08), Key(1.02, to: 1, over: 0.05)] + blink(1.64),
      \.flap: [
        Key(0.64, to: 1.3, over: 0.1), Key(1.06, to: 1.5, over: 0.06, .rise),
        Key(1.7, to: 1, over: 0.3, .spring),
      ],
      \.propSize: [
        Key(0.2, to: 1, over: 0.08), Key(0.46, to: 0, over: 0.04), Key(1.18, to: 1, over: 0.03),
        Key(1.46, to: 0, over: 0.04),
      ],
      \.propX: [
        Key(0.2, to: -4, over: 0), Key(0.36, to: 13, over: 0.13, .rise), Key(0.8, to: -13, over: 0),
        Key(1.18, to: 13, over: 0.32),
      ],
      \.propY: [Key(0.2, to: 2, over: 0), Key(0.22, to: 6.2, over: 0.1, .rise)],
      \.propTurn: [Key(0.2, to: 0, over: 0), Key(0.22, to: 3, over: 1.3)],
    ])

  /// Nodding off: drifting, more like.
  static let boat = Move(
    to: .asleep, as: .boat,
    [
      \.left: [Key(0, to: 0, over: 0.14)], \.right: [Key(0, to: 0, over: 0.14)],
      \.flap: [Key(0, to: 1.1, over: 0.12), Key(0.24, to: 0, over: 0.04)],
      \.rise: [Key(0, to: 1, over: 0.1), Key(0.24, to: 0, over: 0.04)],
      \.flip: [Key(0.12, to: 0.25, over: 0.12), Key(1.92, to: 0, over: 0.12)],
      \.tall: [
        Key(0, to: 0.88, over: 0.14), Key(0.3, to: 1, over: 0.1), Key(2.06, to: 0.93, over: 0.08),
        Key(2.14, to: 1, over: 0.22),
      ],
      \.folded: [Key(0.24, to: 1, over: 0.14), Key(1.82, to: 0, over: 0.14)],
      \.formWay: [Key(0.2, to: 0, over: 0), Key(0.26, to: 2, over: 1.7)],
      \.formY: [
        Key(0.2, to: 0, over: 0), Key(0.4, to: 0.9, over: 0.3), Key(0.7, to: -0.3, over: 0.36),
        Key(1.06, to: 0.9, over: 0.36), Key(1.42, to: 0, over: 0.36),
      ],
      \.formTurn: shake(0.4, 0.035, 4, each: 0.3),
    ])

  /// The menu, asleep: nobody here. Just a battery.
  static let undercover = Move(
    to: .asleep, as: .battery,
    [
      \.tall: [
        Key(0, to: 0.86, over: 0.18), Key(0.32, to: 1, over: 0.06),
        Key(1.72, to: 0.92, over: 0.06, .rise),
        Key(1.78, to: 1, over: 0.3, .spring),
      ],
      \.folded: [Key(0.2, to: 1, over: 0.12), Key(1.62, to: 0, over: 0.12)],
      \.formWay: [
        Key(0.2, to: 0, over: 0), Key(0.66, to: 1, over: 0.1), Key(1.44, to: 0, over: 0.08),
      ],
      \.look: [
        Key(0.86, to: -1, over: 0.08), Key(1.1, to: 1, over: 0.1), Key(1.34, to: 0, over: 0.06),
      ],
    ])

  // MARK: Keys

  private static func blink(_ at: TimeInterval) -> [Key] {
    [Key(at, to: 0, over: 0.06, .fall), Key(at + 0.1, to: 1, over: 0.09, .rise)]
  }

  private static func hop(_ at: TimeInterval, _ high: CGFloat, _ over: TimeInterval) -> [Key] {
    [Key(at, to: high, over: over / 2, .rise), Key(at + over / 2, to: 0, over: over / 2, .fall)]
  }

  /// To and fro, less each time.
  private static func shake(
    _ at: TimeInterval, _ by: CGFloat, _ times: Int, each: TimeInterval
  ) -> [Key] {
    (0..<times).map { i in
      let less = by * (1 - CGFloat(i) / CGFloat(times + 2))
      return Key(at + each * Double(i), to: i % 2 == 0 ? less : -less, over: each)
    } + [Key(at + each * Double(times), to: 0, over: each)]
  }
}

/// Chooses what the icon does from what has happened, when, and chance.
struct NinjaMenuBarCast {
  enum Event: Equatable {
    /// [first] of the day.
    case start(first: Bool)
    /// How long after the last start or switch.
    case switched(after: TimeInterval)
    /// How long the timer had run.
    case stopped(after: TimeInterval)
    /// Nothing left to time.
    case nap
    /// [times] in a row.
    case menu(awake: Bool, times: Int)
    /// The Mac slept with a timer on.
    case slept
  }

  /// How likely a move is, beside the others for the same event.
  enum Odds: Int {
    case blueMoon = 1
    case rare = 6
    case occasional = 25
    case common = 60
    case favourite = 180
  }

  typealias Part = (name: String, odds: Odds, move: NinjaMenuBarIcon.Move)

  /// Newest last.
  private var played: [String] = []

  mutating func next<R: RandomNumberGenerator>(
    for event: Event, at date: Date, in calendar: Calendar = .current, using random: inout R
  ) -> Part {
    let now = calendar.dateComponents([.month, .day, .hour], from: date)
    var (chance, special) = Self.special(for: event, at: now)
    // Once is charming.
    let recent = Set(played.suffix(3))
    if chance < 100 { special.removeAll { recent.contains($0.name) } }
    if special.isEmpty { chance = 0 }
    let usual = Self.usual(for: event)
    // Not one of the last few.
    let tired = Set(
      played.filter { name in usual.contains { $0.name == name } }.suffix(min(3, usual.count - 2)))
    let parts =
      Int.random(in: 0..<100, using: &random) < chance
      ? special : usual.filter { !tired.contains($0.name) }
    // On International Ninja Day, anything goes.
    let odds = parts.map { now.month == 12 && now.day == 5 ? 1 : $0.odds.rawValue }
    var draw = Int.random(in: 0..<odds.reduce(0, +), using: &random)
    let pick = odds.firstIndex { odd in
      draw -= odd
      return draw < 0
    }!
    played = played.suffix(40) + [parts[pick].name]
    return parts[pick]
  }

  /// What suits the moment, and how often, in a hundred, it is seen.
  static func special(for event: Event, at now: DateComponents) -> (chance: Int, parts: [Part]) {
    typealias Icon = NinjaMenuBarIcon
    let hour = now.hour ?? 12
    switch event {
    case .start(true) where now.month == 1 && now.day == 1:
      return (100, [("fireworks", .favourite, Icon.fireworks)])
    case .start where hour >= 23 || hour < 5:
      return (50, [("moonlight", .favourite, Icon.moonlight)])
    case .start(true) where hour < 12:
      return (50, [("sunrise", .favourite, Icon.sunrise)])
    case .switched(let after) where after < 15:
      return (65, [("dizzy", .favourite, Icon.dizzy)])
    case .stopped(let after) where after < 10:
      return (65, [("shrug", .favourite, Icon.shrug)])
    case .stopped(let after) where after >= 4 * 3600:
      return (75, [("exhale", .common, Icon.exhale), ("shades", .common, Icon.shades)])
    // Pestered, it says so once, and then puts up with it: someone clicking to
    // see what it does next saw its back every time.
    case .menu(true, let times) where (6...8).contains(times):
      let cross: [Part] = [
        ("stare", .common, Icon.stare), ("eyeRoll", .common, Icon.eyeRoll),
        ("coldShoulder", .common, Icon.coldShoulder),
      ]
      return (100, [cross[times - 6]])
    case .menu(false, 6):
      return (100, [("notNow", .common, Icon.notNow)])
    default:
      return (0, [])
    }
  }

  static func usual(for event: Event) -> [Part] {
    typealias Icon = NinjaMenuBarIcon
    switch event {
    case .start:
      return [
        ("wake", .favourite, Icon.wake), ("rattle", .common, Icon.rattle),
        ("periscope", .common, Icon.periscope), ("neck", .favourite, Icon.neck),
        ("letter", .occasional, Icon.letter), ("poof", .occasional, Icon.poof),
        ("barbell", .occasional, Icon.barbell), ("rabbit", .rare, Icon.rabbit),
        ("parkour", .blueMoon, Icon.parkour),
      ]
    case .switched:
      return [
        ("spin", .favourite, Icon.spin), ("somersault", .favourite, Icon.somersault),
        ("posted", .common, Icon.posted), ("whoops", .occasional, Icon.whoops),
        ("star", .occasional, Icon.star), ("crumpled", .occasional, Icon.crumpled),
        ("shells", .rare, Icon.shells), ("log", .blueMoon, Icon.log),
      ]
    case .stopped:
      return [
        ("wink", .favourite, Icon.wink), ("glee", .common, Icon.glee),
        ("stamped", .common, Icon.stamped), ("chop", .common, Icon.chop),
        ("nod", .common, Icon.nod), ("slash", .occasional, Icon.slash),
        ("shades", .occasional, Icon.shades),
        ("boomerang", .occasional, Icon.boomerang), ("airmail", .rare, Icon.airmail),
        ("crane", .blueMoon, Icon.crane),
      ]
    case .nap:
      return [
        ("doze", .favourite, Icon.doze), ("yawn", .common, Icon.yawn),
        ("faint", .common, Icon.faint),
        ("bubble", .occasional, Icon.bubble), ("deflate", .occasional, Icon.deflate),
        ("boat", .rare, Icon.boat),
      ]
    case .menu(awake: true, _):
      return [
        ("notice", .favourite, Icon.notice), ("salute", .favourite, Icon.salute),
        ("peer", .common, Icon.peer), ("innocent", .favourite, Icon.innocent),
        ("closeUp", .favourite, Icon.closeUp), ("disguise", .rare, Icon.disguise),
        ("child", .blueMoon, Icon.child),
      ]
    case .menu(awake: false, _):
      return [
        ("peek", .favourite, Icon.peek), ("oneEye", .common, Icon.oneEye),
        ("startle", .common, Icon.startle), ("snore", .common, Icon.snore),
        ("note", .occasional, Icon.note), ("undercover", .rare, Icon.undercover),
      ]
    case .slept:
      return [
        ("suspect", .favourite, Icon.suspect), ("doubleTake", .common, Icon.doubleTake),
        ("tap", .common, Icon.tap),
      ]
    }
  }
}
