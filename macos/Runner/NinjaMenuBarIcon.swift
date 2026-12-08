import Cocoa

/// The menu bar timer's icon: the logo's envelope, traced from the logo at its
/// own proportions, and the ninja inside it (docs/menu-bar-timer.md).
struct NinjaMenuBarIcon {
  struct Pose: Equatable {
    /// How far the flap is lifted: 0 shut, 1 the logo's brow, 1.8 edge-on, and
    /// past that thrown open above the envelope.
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
    /// Once around is 1.
    var turn: CGFloat = 0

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
      return pose
    }
  }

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
    let keys: [WritableKeyPath<Pose, CGFloat>: [Key]]
    let duration: TimeInterval

    init(to end: Pose, _ keys: [WritableKeyPath<Pose, CGFloat>: [Key]] = [:]) {
      self.end = end
      self.keys = keys
      duration = keys.values.joined().map { $0.at + $0.over }.max() ?? Move.quick
    }

    private static let quick: TimeInterval = 0.2
    private static let parts: [WritableKeyPath<Pose, CGFloat>] = [
      \.flap, \.rise, \.look, \.eyes, \.left, \.right, \.lift, \.tall, \.tilt, \.turn,
    ]

    func pose(at time: TimeInterval, from start: Pose) -> Pose {
      guard time < duration else { return end }
      var pose = start
      // Caught in a turn, it goes the short way round.
      pose.turn -= pose.turn.rounded()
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
        Key(0.6, to: 0, over: 0.34, .fall), Key(0.94, to: 0.16, over: 0.06, .rise),
        Key(1, to: 0, over: 0.08, .fall),
      ],
      \.rise: [
        Key(0, to: 0.9, over: 0.34), Key(0.4, to: 1.05, over: 0.08, .rise),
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

  static func settle(to pose: Pose) -> Move {
    switch pose {
    case .asleep: return doze
    case .wary: return suspect
    default: return Move(to: pose)
    }
  }

  private static func blink(_ at: TimeInterval) -> [Key] {
    [Key(at, to: 0, over: 0.06, .fall), Key(at + 0.1, to: 1, over: 0.09, .rise)]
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
      func paper(_ path: NSBezierPath) {
        context.compositingOperation = darkBar ? .sourceOver : .destinationOut
        path.fill()
      }
      func ink(_ path: NSBezierPath) {
        context.compositingOperation = darkBar ? .destinationOut : .sourceOver
        path.fill()
      }

      // It stands on its bottom edge, tips onto a corner, and goes no higher
      // than there is room.
      let scale: CGFloat = darkBar ? 28 / 478 : 26.6 / 478
      let (top, ground): (CGFloat, CGFloat) = darkBar ? (205.7, 453.4) : (185, 474)
      let floor = size.height / 2 + (ground - 329.5) * scale
      let lifted = min(1, max(0, pose.flap))
      let thrown = max(0, pose.flap - 1) / 0.8
      let tilt = pose.tilt * .pi / 180
      let height =
        (ground - top + 62 * max(0, thrown - 1)) * scale * pose.tall + 28 * abs(sin(tilt))
      let around = cos(pose.turn * 2 * .pi)
      let width = max(0.06, abs(around)) / sqrt(pose.tall)
      let corner = tilt < 0 ? -14 * width : 14 * width
      let stage = NSAffineTransform()
      stage.translateX(
        by: size.width / 2 + corner, yBy: floor - min(pose.lift, floor - height - 0.5))
      stage.rotate(byRadians: tilt)
      stage.translateX(by: -corner, yBy: 0)
      stage.scaleX(by: scale * width, yBy: scale * pose.tall)
      stage.translateX(by: -335, yBy: -ground)
      stage.concat()

      let edge = folds.map {
        (x: $0.x, y: $0.shut + ($0.brow - $0.shut) * lifted - ($0.brow - 205.7) * thrown)
      }
      if !darkBar {
        NSBezierPath(
          roundedRect: NSRect(x: 75, y: 185, width: 520, height: 289), xRadius: 16, yRadius: 16
        ).fill()
        if around > 0, thrown > 1 {
          let outline = path(edge.map { ($0.x, $0.y) })
          outline.lineWidth = 40
          outline.lineJoinStyle = .round
          outline.stroke()
        }
      }
      if around > 0 {
        // The gap that makes the brow is gone once the flap is clear of it.
        let gap = min(1, max(0, 2.6 - 2.6 * thrown))
        let under = zip(edge, folds).map {
          ($0.x, min($1.shut, $0.y + ($1.under - $1.brow) * gap))
        }
        paper(path(under + folds.reversed().map { ($0.x, $0.shut) }))
        ink(eye(x: 244.2, open: pose.left, pose))
        ink(eye(x: 419.8, open: pose.right, pose))
        // Over the eyes, which look out from between them.
        paper(path([(564, 205.7), (100, 205.7)] + edge.map { ($0.x, $0.y) }))
        panels.forEach { paper(path($0)) }
      } else {
        paper(NSBezierPath(rect: NSRect(x: 96, y: 205.7, width: 478, height: 247.7)))
        address.forEach { ink(NSBezierPath(rect: $0)) }
      }
      context.restoreGraphicsState()
      return true
    }
    image.isTemplate = true
    return image
  }

  /// A round eye, narrowed to a line as it shuts, that can bend into a smile.
  private static func eye(x: CGFloat, open: CGFloat, _ pose: Pose) -> NSBezierPath {
    let radius = 33 * pose.eyes
    let y = 287 + 90 * (1 - pose.rise)
    let smile = max(0, -open)
    let half = 7 + (radius - 7) * min(1, max(0, open)) + 4 * smile
    let around = stride(from: CGFloat(0), to: 2 * .pi, by: .pi / 24).map { angle -> Point in
      let dx = cos(angle), dy = sin(angle) * radius
      return (
        x + pose.look * 24 + dx * radius,
        y + min(half, max(-half, dy)) + 36 * smile * (dx * dx - 0.65)
      )
    }
    return path(around)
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
