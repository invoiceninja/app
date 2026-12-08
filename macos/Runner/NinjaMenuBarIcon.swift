import Cocoa

/// The menu bar timer's icon: the logo's envelope, traced from the logo at its
/// own proportions, and the ninja inside it (docs/menu-bar-timer.md).
struct NinjaMenuBarIcon {
  struct Pose: Equatable {
    /// How far the flap is lifted: 0 shut, 1 the logo's brow, 1.5 a raised one,
    /// and past that thrown open above the envelope.
    var flap: CGFloat = 1
    /// How far the eyes have come up out of the pocket.
    var rise: CGFloat = 1
    /// Where they look: 1 is at the time.
    var look: CGFloat = 0
    var eyes: CGFloat = 1
    /// 1 open, 0 shut, -1 shut and smiling.
    var left: CGFloat = 1
    var right: CGFloat = 1
    /// Off the ground, in points.
    var lift: CGFloat = 0
    /// Its height; the width gives way, so that it keeps its volume.
    var tall: CGFloat = 1
    /// In degrees, towards the time.
    var tilt: CGFloat = 0
    /// Round, showing its back, and head over heels: once is 1.
    var turn: CGFloat = 0
    var flip: CGFloat = 0
    /// Sideways, in points, towards the time.
    var side: CGFloat = 0
    /// How far a sword has cut across it, and how far apart that left its halves.
    var blade: CGFloat = 0
    var split: CGFloat = 0
    /// Something behind it: how big, and how far out.
    var prop = Prop.sparks
    var propSize: CGFloat = 0
    var propWay: CGFloat = 0

    /// The logo.
    static let awake = Pose()
    /// A plain envelope.
    static let asleep = Pose(flap: 0, rise: 0)
    /// A sidelong look at the time, while the menu asks about a night the Mac
    /// slept through.
    static let wary = Pose(flap: 1.2, look: 1, left: 0.4, right: 0.4)

    /// For a bar that has the time on the left.
    var mirrored: Pose {
      var pose = self
      swap(&pose.left, &pose.right)
      pose.look = -look
      pose.tilt = -tilt
      pose.turn = -turn
      pose.side = -side
      return pose
    }
  }

  enum Prop { case sparks, zed }

  enum Ease {
    case rise, fall, glide, spring

    func callAsFunction(_ t: CGFloat) -> CGFloat {
      switch self {
      case .rise: return t * (2 - t)
      case .fall: return t * t
      case .glide: return t * t * (3 - 2 * t)
      // Past it, back, and still.
      case .spring: return 1 - cos(2.5 * .pi * t) * pow(1 - t, 3)
      }
    }
  }

  struct Key {
    let at: TimeInterval
    let value: CGFloat
    let over: TimeInterval
    let ease: Ease

    init(_ at: TimeInterval, to value: CGFloat, over: TimeInterval, _ ease: Ease = .glide) {
      self.at = at
      self.value = value
      self.over = over
      self.ease = ease
    }
  }

  /// Each part of the pose has keys of its own, so that they can overlap. Every
  /// key starts from wherever its part is, so a move can begin in the middle of
  /// another.
  struct Move {
    let end: Pose
    let prop: Prop?
    let keys: [WritableKeyPath<Pose, CGFloat>: [Key]]
    let duration: TimeInterval

    init(
      to end: Pose, with prop: Prop? = nil, _ keys: [WritableKeyPath<Pose, CGFloat>: [Key]] = [:]
    ) {
      self.end = end
      self.prop = prop
      self.keys = keys
      duration = keys.values.joined().map { $0.at + $0.over }.max() ?? Move.quick
    }

    private static let quick: TimeInterval = 0.2
    private static let parts: [WritableKeyPath<Pose, CGFloat>] = [
      \.flap, \.rise, \.look, \.eyes, \.left, \.right, \.lift, \.tall, \.tilt, \.turn, \.flip,
      \.side, \.blade, \.split, \.propSize, \.propWay,
    ]

    func pose(at time: TimeInterval, from start: Pose) -> Pose {
      guard time < duration else { return end }
      var pose = start
      // Caught in a turn, it goes the short way round.
      pose.turn -= pose.turn.rounded()
      pose.flip -= pose.flip.rounded()
      // By when an earlier move's is gone.
      if let prop = prop, time >= Move.quick { pose.prop = prop }
      for part in Move.parts {
        var keys = self.keys[part] ?? []
        // Whatever an earlier move left of it goes home first.
        if keys.first.map({ $0.at >= Move.quick }) ?? true {
          keys.insert(Key(0, to: end[keyPath: part], over: Move.quick), at: 0)
        }
        for (i, key) in keys.enumerated() where time > key.at {
          let until = i + 1 < keys.count ? min(time, keys[i + 1].at) : time
          let t = min(1, CGFloat((until - key.at) / key.over))
          pose[keyPath: part] += (key.value - pose[keyPath: part]) * key.ease(t)
        }
      }
      return pose
    }
  }

  /// The versions of a move, the favourite first: the likeliest, though none is
  /// played twice running.
  struct Versions {
    let all: [Move]
    private var last: Int?

    init(_ all: Move...) { self.all = all }

    mutating func next<R: RandomNumberGenerator>(using random: inout R) -> Move {
      let odds = all.indices.map { $0 == last ? 0 : $0 == 0 ? 4 : 1 }
      var draw = Int.random(in: 0..<odds.reduce(0, +), using: &random)
      let pick = odds.firstIndex { odd in
        draw -= odd
        return draw < 0
      }!
      last = pick
      return all[pick]
    }
  }

  // MARK: Moves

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
      \.look: [Key(0, to: -1, over: 0.1), Key(0.2, to: 1, over: 0.06), Key(0.5, to: 0, over: 0.12)],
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
        Key(0, to: 0, over: 0.06), Key(0.63, to: 3, over: 0.1, .rise),
        Key(0.73, to: 1.95, over: 0.24, .spring), Key(1.05, to: 0.7, over: 0.07, .fall),
        Key(1.12, to: 1, over: 0.36, .spring),
      ],
      \.rise: [Key(0, to: 0, over: 0.06), Key(0.66, to: 1, over: 0.28, .spring)],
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
        Key(0, to: 0, over: 0.05), Key(0.06, to: 0.8, over: 0.24, .spring),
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
      \.look: [Key(0, to: -1, over: 0.1), Key(0.18, to: 1, over: 0.06), Key(0.6, to: 0, over: 0.1)],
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

  // MARK: Versions

  static let starts = Versions(wake, rattle, periscope)
  static let switches = Versions(spin, somersault, whoops)
  static let stops = Versions(wink, glee, slash)
  static let naps = Versions(doze, yawn, faint)
  static let greetings = Versions(notice, salute, peer)
  static let peeks = Versions(peek, oneEye, startle)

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

  // MARK: Drawing

  /// The same for every pose, or the time beside it would move, with room in it
  /// for a hop.
  static let size = NSSize(width: 34, height: 22)

  /// The eyes are dark on every menu bar, as the logo's are. A dark bar shows
  /// through eyes cut out of a solid envelope; a light one would show through
  /// white, so there the envelope is drawn in lines, and the eyes filled in.
  static func image(_ pose: Pose, darkBar: Bool) -> NSImage {
    let image = NSImage(size: size, flipped: true) { _ in
      guard let context = NSGraphicsContext.current else { return false }
      context.saveGraphicsState()
      NSColor.black.set()
      let paper: NSCompositingOperation = darkBar ? .sourceOver : .destinationOut
      let ink: NSCompositingOperation = darkBar ? .destinationOut : .sourceOver

      // It stands on its bottom edge, tips onto a corner, and goes no further
      // than there is room.
      let scale: CGFloat = darkBar ? 28 / 478 : 26.6 / 478
      let body =
        darkBar
        ? NSRect(x: 96, y: 205.7, width: 478, height: 247.7)
        : NSRect(x: 75, y: 185, width: 520, height: 289)
      let floor = size.height / 2 + (body.maxY - 329.5) * scale
      let tilt = pose.tilt * .pi / 180
      let around = cos(pose.turn * 2 * .pi)
      let over = cos(pose.flip * 2 * .pi)
      let wide = max(0.08, abs(around)) * min(1.13, 1 / sqrt(pose.tall))
      let high = max(0.12, abs(over)) * pose.tall
      let room = floor - 0.9 - body.height * scale * pose.tall - 28 * abs(sin(tilt))
      let lift = max(0, min(pose.lift, room))
      let sway = max(0, 16.2 - 14.5 * wide - 16 * abs(sin(tilt)))
      let corner = tilt < 0 ? -14 * wide : 14 * wide
      let stage = NSAffineTransform()
      stage.translateX(
        by: size.width / 2 + corner + min(sway, max(-sway, pose.side)), yBy: floor - lift)
      stage.rotate(byRadians: tilt)
      stage.translateX(by: -corner, yBy: (329.5 - body.maxY) * scale * pose.tall)
      stage.scaleX(by: scale * wide, yBy: scale * (over < 0 ? -high : high))
      stage.translateX(by: -335, yBy: -329.5)

      // The flap's edge is the brow, which stays however far the flap is thrown
      // open above it: without one, it is somebody else.
      let lifted = min(1, max(0, pose.flap))
      let raised = min(1, max(0, (pose.flap - 1) / 0.5))
      let edgeOn = abs(around) < 0.45 || abs(over) < 0.7
      let thrown =
        around < 0 || edgeOn
        ? 0 : min(max(0, pose.flap - 1.5) * 64, max(0, room - lift) / scale / pose.tall)
      let brow = folds.map {
        ($0.x, $0.shut + ($0.brow - $0.shut) * lifted - ($0.brow - 205.7) * 0.55 * raised)
      }
      let roof: Points =
        thrown == 0
        ? [(100, 205.7), (564, 205.7)]
        : folds.map { ($0.x, 205.7 - ($0.brow - 205.7) / 61.7 * thrown) }

      func lay(_ points: Points, sides: Bool = false) {
        context.compositingOperation = paper
        stage.transform(path(points)).fill()
        // The lines keep their weight, however it is squashed.
        context.compositingOperation = ink
        for (a, b) in zip(points, points.dropFirst() + points.prefix(1)) {
          let (dx, dy) = (b.0 - a.0, b.1 - a.1)
          let edge =
            a.1 == b.1 && (a.1 == 205.7 || a.1 == 453.4) || a.0 == b.0 && abs(a.0 - 335) > 230
          let across = wide * high * hypot(dx, dy) / max(0.01, hypot(dx * wide, dy * high))
          guard edge ? !darkBar : sides, across < 0.97, hypot(dx, dy) > 1 else { continue }
          let line = stage.transform(path([a, b]))
          line.lineWidth = 2.2 * (1 - across)
          line.lineCapStyle = .round
          line.stroke()
        }
      }

      func envelope() {
        if !darkBar {
          context.compositingOperation = .sourceOver
          outline(of: body, stage).fill()
          if thrown > 0 {
            let line = stage.transform(path(roof))
            line.lineWidth = 40 * scale
            line.lineJoinStyle = .round
            line.stroke()
          }
          let above = roof.reversed().map { ($0.0, $0.1 - 20.7) }
          stage.transform(path([(75, 474), (595, 474), (595, 185)] + above + [(75, 185)]))
            .addClip()
        }
        let back = [(96, 205.7), (574, 205.7), (574, 453.4), (96, 453.4)] as Points
        // No room for a face.
        if edgeOn { return lay(back) }
        if around < 0 {
          lay(back)
          context.compositingOperation = ink
          address.forEach { stage.transform(NSBezierPath(rect: $0)).fill() }
          return
        }
        let face = zip(brow, folds).map { (brow, fold) -> Point in
          let gap = (fold.under - fold.brow) / min(1, high)
          return (brow.0, brow.1 + min(gap, (fold.shut - brow.1) * (0.6 + 0.4 * lifted)))
        }
        lay(face + folds.reversed().map { ($0.x, $0.shut) })
        context.compositingOperation = ink
        stage.transform(eye(x: 244.2, open: pose.left, pose)).fill()
        stage.transform(eye(x: 419.8, open: pose.right, pose)).fill()
        // Over the eyes, which look out from between them.
        lay(roof.reversed() + brow)
        for (i, panel) in panels.enumerated() { lay(panel, sides: i < 2) }
      }

      if pose.propSize > 0.3 {
        props(pose).fill()
        // Behind it, with a little air between.
        context.compositingOperation = .destinationOut
        for shape in [outline(of: body, stage), stage.transform(path(roof))] {
          shape.lineWidth = 1.6
          shape.fill()
          shape.stroke()
        }
      }
      func slice(_ width: CGFloat, _ way: CGFloat) {
        outline(of: body, stage).addClip()
        context.compositingOperation = ink
        let line = stage.transform(path([(400, 142), (400 - 115 * way, 142 + 332 * way)]))
        line.lineWidth = width
        line.stroke()
      }
      if pose.split > 0 {
        for half in [-1, 1] as [CGFloat] {
          context.saveGraphicsState()
          let apart = NSAffineTransform()
          apart.translateX(by: half * pose.split * 1.5, yBy: -half * pose.split * 1.2)
          apart.concat()
          let (near, far) = (darkBar ? half * 10 : 0, half * 900)
          stage.transform(
            path([(454 + near, -14), (216 + near, 674), (335 + far, 674), (335 + far, -14)])
          ).addClip()
          envelope()
          if !darkBar { slice(2.2, 1) }
          context.restoreGraphicsState()
        }
      } else {
        envelope()
        if pose.blade > 0 { slice(1.1, pose.blade) }
      }
      context.restoreGraphicsState()
      return true
    }
    image.isTemplate = true
    return image
  }

  /// A round eye, flattened to a line as it shuts, that can bend into a smile.
  private static func eye(x: CGFloat, open: CGFloat, _ pose: Pose) -> NSBezierPath {
    let radius = 33 * pose.eyes
    let smile = max(0, -open)
    let open = min(1, max(0, open))
    let y = 287 + 90 * (1 - pose.rise) + 6 * (1 - open)
    let half = 8 + (radius - 8) * open + 3 * smile
    // From a circle to a bar with round ends.
    let square = 1 - 0.35 * (1 - open)
    func round(_ v: CGFloat) -> CGFloat { v < 0 ? -pow(-v, square) : pow(v, square) }
    return path(
      stride(from: CGFloat(0), to: 2 * .pi, by: .pi / 24).map { angle in
        let dx = round(cos(angle))
        return (
          x + pose.look * 24 + dx * radius,
          y + round(sin(angle)) * half + 36 * smile * (dx * dx - 0.65)
        )
      })
  }

  private static func props(_ pose: Pose) -> NSBezierPath {
    let (size, out) = (pose.propSize, pose.propWay)
    let middle = (x: NinjaMenuBarIcon.size.width / 2, y: NinjaMenuBarIcon.size.height / 2)
    switch pose.prop {
    case .sparks:
      let shape = NSBezierPath()
      for x in [-10.5, 0, 10.5] as [CGFloat] {
        shape.append(
          path(
            (0..<8).map {
              let angle = (CGFloat($0) / 8 + (out - 1) / 8) * 2 * .pi
              let r = $0 % 2 == 0 ? 2.9 * size : size
              return (middle.x + x + r * sin(angle), middle.y - 1 - 6.7 * out - r * cos(angle))
            }))
      }
      return shape
    case .zed:
      let (x, y) = (middle.x + 4 + 5 * out, middle.y - 2 - 5.8 * out)
      let (w, h, bar) = (2.2 * size, 2.5 * size, 1.15 * size)
      return path([
        (x - w, y - h), (x + w, y - h), (x + w, y - h + bar), (x - w + 1.4 * bar, y + h - bar),
        (x + w, y + h - bar), (x + w, y + h), (x - w, y + h), (x - w, y + h - bar),
        (x + w - 1.4 * bar, y - h + bar), (x - w, y - h + bar),
      ])
    }
  }

  /// Its corners stay round, however it is squashed.
  private static func outline(of body: NSRect, _ stage: NSAffineTransform) -> NSBezierPath {
    let corners = [
      NSPoint(x: body.minX, y: body.minY), NSPoint(x: body.maxX, y: body.minY),
      NSPoint(x: body.maxX, y: body.maxY), NSPoint(x: body.minX, y: body.maxY),
    ].map(stage.transform)
    let path = NSBezierPath()
    path.move(
      to: NSPoint(x: (corners[3].x + corners[0].x) / 2, y: (corners[3].y + corners[0].y) / 2))
    for i in 0..<4 { path.appendArc(from: corners[i], to: corners[(i + 1) % 4], radius: 0.89) }
    path.close()
    return path
  }

  private typealias Point = (CGFloat, CGFloat)
  private typealias Points = [Point]

  private static func path(_ points: Points) -> NSBezierPath {
    let path = NSBezierPath()
    for (i, point) in points.enumerated() {
      let p = NSPoint(x: point.0, y: point.1)
      if i == 0 { path.move(to: p) } else { path.line(to: p) }
    }
    path.close()
    return path
  }

  // Traced from the 666 x 666 logo. The brow is the gap between the flap and
  // the strip the eyes look out of.
  private static let shut: Points = [
    (100, 205.7), (145, 238.5), (161, 251.3), (211, 283.7), (264.5, 317.5), (277, 325.3),
    (299, 338.3), (306, 339), (324, 335.5), (335, 335.3), (354, 338.5), (364, 338.5),
    (377, 332.4), (400, 317), (452, 284), (503, 251.3), (520, 238.2), (564, 205.7),
  ]
  private static let brow: Points = [
    (100, 205.7), (123, 214.1), (188, 232.3), (281, 256.3), (320, 265.6), (332, 267.4),
    (344, 265.6), (383, 256.3), (476, 232.3), (541, 214.1), (564, 205.7),
  ]
  private static let underBrow: Points = [
    (100, 205.7), (145, 238.5), (182, 248), (224.7, 262), (275, 275.7), (298, 283.6),
    (324, 286.6), (344, 286.4), (364, 283.6), (389, 275.7), (438.5, 262), (482, 248),
    (520, 238.2), (564, 205.7),
  ]
  private static let panels: [Points] = [
    [(96, 234), (253, 334.7), (271, 347.8), (273.5, 353), (96, 434)],
    [(574, 234), (412, 334.7), (395, 347.4), (391.3, 353), (574, 434)],
    [
      (104, 453.4), (165, 423.7), (262, 380.8), (307, 362.8), (323, 357.6), (341, 357.6),
      (357, 362.8), (402, 380.8), (499, 423.7), (565, 453.4),
    ],
  ]
  /// The other side: a stamp, and where it's going.
  private static let address = [
    NSRect(x: 478, y: 238, width: 62, height: 72), NSRect(x: 215, y: 335, width: 190, height: 20),
    NSRect(x: 215, y: 384, width: 140, height: 20),
  ]

  /// The edge of the flap from corner to corner, at every x where any of its
  /// shapes turns, so that it can move from one to another.
  private static let folds: [(x: CGFloat, shut: CGFloat, brow: CGFloat, under: CGFloat)] = {
    func y(_ points: Points, at x: CGFloat) -> CGFloat {
      let i = max(1, points.firstIndex { $0.0 >= x } ?? points.count - 1)
      let (a, b) = (points[i - 1], points[i])
      return a.1 + (b.1 - a.1) * (x - a.0) / (b.0 - a.0)
    }
    return Set((shut + brow + underBrow).map { $0.0 }).sorted().map {
      ($0, y(shut, at: $0), y(brow, at: $0), y(underBrow, at: $0))
    }
  }()
}
