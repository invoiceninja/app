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
    /// Down through a slot, in points.
    var sink: CGFloat = 0
    /// Something with it: how big, where, in points from the middle, and how far
    /// along and round.
    var prop = Prop.sparks
    var propSize: CGFloat = 0
    var propWay: CGFloat = 0
    var propX: CGFloat = 0
    var propY: CGFloat = 0
    var propTurn: CGFloat = 0
    /// What it has turned into, how far, where, and how far round.
    var form = Form.star
    var folded: CGFloat = 0
    var formX: CGFloat = 0
    var formY: CGFloat = 0
    var formTurn: CGFloat = 0
    var formWay: CGFloat = 0
    /// Which way a thing with a front faces.
    var facing: CGFloat = 1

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
      pose.propX = -propX
      pose.propTurn = -propTurn
      pose.formX = -formX
      pose.formTurn = -formTurn
      pose.facing = -facing
      return pose
    }
  }

  enum Prop {
    case sparks, zed, sun, moon, fireworks, bubble, child, ears, barbell, dart
    case smoke, slot
    case letter, shades, disguise, tick

    /// The rest go in front of it, or are a part of it.
    var isBehind: Bool {
      switch self {
      case .sparks, .zed, .sun, .moon, .fireworks, .bubble, .child, .ears, .barbell, .dart:
        return true
      default: return false
      }
    }
  }

  enum Form { case star, plane, crane, ball, log, trio, runner, boat, battery }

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
    let form: Form?
    let keys: [WritableKeyPath<Pose, CGFloat>: [Key]]
    let duration: TimeInterval

    init(
      to end: Pose, with prop: Prop? = nil, as form: Form? = nil,
      _ keys: [WritableKeyPath<Pose, CGFloat>: [Key]] = [:]
    ) {
      self.end = end
      self.prop = prop
      self.form = form
      self.keys = keys
      duration = keys.values.joined().map { $0.at + $0.over }.max() ?? Move.quick
    }

    private static let quick: TimeInterval = 0.2
    private static let parts: [WritableKeyPath<Pose, CGFloat>] = [
      \.flap, \.rise, \.look, \.eyes, \.left, \.right, \.lift, \.tall, \.tilt, \.turn, \.flip,
      \.side, \.blade, \.split, \.sink, \.propSize, \.propWay, \.propX,
      \.propY, \.propTurn, \.folded, \.formX, \.formY, \.formTurn,
      \.formWay,
    ]

    func pose(at time: TimeInterval, from start: Pose) -> Pose {
      guard time < duration else { return end }
      var pose = start
      // Caught in a turn, it goes the short way round.
      pose.turn -= pose.turn.rounded()
      pose.flip -= pose.flip.rounded()
      pose.formTurn -= pose.formTurn.rounded()
      // By when an earlier move's is gone.
      if time >= Move.quick {
        pose.prop = prop ?? pose.prop
        pose.form = form ?? pose.form
      }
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
      let scale: CGFloat = darkBar ? 28 / 470 : 26.6 / 478
      let body =
        darkBar
        ? NSRect(x: 100, y: 209.7, width: 470, height: 239.7)
        : NSRect(x: 75, y: 185, width: 520, height: 289)
      let floor = size.height / 2 + (body.maxY - 329.5) * scale
      let around = cos(pose.turn * 2 * .pi)
      let over = cos(pose.flip * 2 * .pi)
      let shrunk = max(0.36, 1 - 1.28 * pose.folded)
      let wide = max(0.09, abs(around)) * min(1.13, 1 / sqrt(pose.tall)) * shrunk
      let lean = max(0, 16.5 - 14.5 * wide) / 16
      let tilt = min(lean, max(-lean, pose.tilt * .pi / 180))
      let high = max(0.1, max(0.12, abs(over)) * pose.tall * shrunk)
      let room = floor - 0.9 - body.height * scale * pose.tall - 28 * abs(sin(tilt))
      let lift = max(0, min(pose.lift, room))
      let sway = max(0, 16.2 - 14.5 * wide - 16 * abs(sin(tilt)) - 2 * pose.split)
      let corner = tilt < 0 ? -14 * wide : 14 * wide
      let stage = NSAffineTransform()
      stage.translateX(
        by: size.width / 2 + corner + min(sway, max(-sway, pose.side)),
        yBy: floor - lift + pose.sink)
      stage.rotate(byRadians: tilt)
      stage.translateX(by: -corner, yBy: (329.5 - body.maxY) * scale * pose.tall)
      stage.scaleX(by: scale * wide, yBy: scale * (over < 0 ? -high : high))
      stage.translateX(by: -335, yBy: -329.5)

      // The flap's edge is the brow, which stays however far the flap is thrown
      // open above it: without one, it is somebody else.
      let lifted = min(1, max(0, pose.flap))
      let raised = min(1, max(0, (pose.flap - 1) / 0.5))
      // How squashed it is, whatever its size: it keeps its face until it is too
      // thin for one, or the moves that shrink it blink.
      let (slim, flat) = (wide / shrunk, high / shrunk)
      let edgeOn = abs(around) < 0.24 || abs(over) < 0.3 || flat < 0.26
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

      // Each piece of paper is cut back all round, or at this size the lines
      // between look lighter than the logo's; less when squashed, or they fill it.
      let trim = min(1, max(0, (min(slim, flat) - 0.6) / 0.35)) * scale * shrunk
      func lay(_ points: Points, back: CGFloat = 4, sides: Bool = false) {
        let shape = stage.transform(path(points))
        context.compositingOperation = paper
        shape.fill()
        context.compositingOperation = ink
        shape.lineWidth = 2 * back * trim
        shape.lineJoinStyle = .round
        if trim > 0 { shape.stroke() }
        // They keep their weight, however it is squashed.
        for (a, b) in zip(points, points.dropFirst() + points.prefix(1)) {
          let (dx, dy) = (b.0 - a.0, b.1 - a.1)
          let edge =
            a.1 == b.1 && (a.1 == 205.7 || a.1 == 453.4) || a.0 == b.0 && abs(a.0 - 335) > 230
          let across = max(
            0.55, slim * flat * hypot(dx, dy) / max(0.01, hypot(dx * slim, dy * flat)))
          guard edge ? !darkBar : sides, across < 0.97, hypot(dx, dy) > 1 else { continue }
          let line = stage.transform(path([a, b]))
          line.lineWidth = 2 * back * trim + 2.2 * (1 - across) * shrunk
          line.lineCapStyle = .round
          line.stroke()
        }
      }

      // Pen, for what isn't the envelope: a shape in paper, a line, and a blot.
      func sheet(_ shape: NSBezierPath) {
        context.compositingOperation = .destinationOut
        shape.lineWidth = 2.2
        shape.fill()
        shape.stroke()
        context.compositingOperation = .sourceOver
        shape.lineWidth = 1.3
        shape.lineJoinStyle = .round
        if darkBar { shape.fill() } else { shape.stroke() }
      }
      func line(_ points: Points, _ width: CGFloat, _ at: NSAffineTransform) {
        context.compositingOperation = ink
        let line = NSBezierPath()
        for (i, p) in points.enumerated() {
          let p = at.transform(NSPoint(x: p.0, y: p.1))
          if i == 0 { line.move(to: p) } else { line.line(to: p) }
        }
        line.lineWidth = width
        line.lineCapStyle = .round
        line.lineJoinStyle = .round
        line.stroke()
      }
      func blot(_ shape: NSBezierPath) {
        context.compositingOperation = ink
        shape.fill()
      }
      func small(_ width: CGFloat, _ look: CGFloat, _ at: NSAffineTransform) {
        let (w, h) = (width / 2, width * 0.28)
        sheet(at.transform(path([(-w, -h), (w, -h), (w, h), (-w, h)])))
        line([(-w, -h), (0, -h * 0.1), (w, -h)], 0.8, at)
        for side in [-1, 1] as [CGFloat] {
          blot(at.transform(circle(side * w * 0.36 + look * w * 0.12, h * 0.2, width * 0.085)))
        }
      }
      func spot(_ x: CGFloat, _ y: CGFloat, turn: CGFloat = 0, size k: CGFloat = 1)
        -> NSAffineTransform
      {
        let at = NSAffineTransform()
        at.translateX(by: size.width / 2 + x, yBy: size.height / 2 - y)
        at.rotate(byRadians: turn * 2 * .pi)
        at.scale(by: max(0.01, k))
        return at
      }

      // On its face, coming up from the bottom edge.
      func wear() {
        context.saveGraphicsState()
        outline(of: body, stage).addClip()
        let at = NSAffineTransform(transform: stage as AffineTransform)
        at.translateX(by: 0, yBy: 130 * (1 - pose.propSize))
        for side in [-1, 1] as [CGFloat] {
          if pose.prop == .shades {
            blot(
              at.transform(
                path([
                  (332 + side * 22, 262), (332 + side * 146, 254), (332 + side * 138, 312),
                  (332 + side * 110, 330), (332 + side * 58, 330), (332 + side * 30, 312),
                ])))
            line([(300, 268), (364, 268)], 1.1, at)
            continue
          }
          let lens = circle(332 + side * 87.8, 288, 52, at)
          context.compositingOperation = paper
          lens.fill()
          context.compositingOperation = ink
          lens.lineWidth = 1
          lens.stroke()
          var pupil = pose
          pupil.eyes = 0.8
          let open = side < 0 ? pose.left : pose.right
          at.transform(eye(x: 332 + side * 87.8, open: open, pupil)).fill()
          line([(318, 282), (346, 282)], 1, at)
        }
        if pose.prop == .disguise {
          let half = [(44, 346), (92, 372), (134, 352), (112, 404), (56, 410)] as Points
          let whole = at.transform(
            path(
              [(332, 362)] + half.map { (332 + $0.0, $0.1) } + [(332, 388)]
                + half.reversed().map { (332 - $0.0, $0.1) }))
          context.compositingOperation = paper
          whole.lineWidth = 2
          whole.stroke()
          blot(whole)
        }
        context.restoreGraphicsState()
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
          if pose.prop == .tick, pose.propSize > 0 {
            let k = pose.propSize
            line(
              [(335 - 85 * k, 335), (335 - 25 * k, 335 + 55 * k), (335 + 95 * k, 335 - 75 * k)],
              3 * k, stage)
          } else {
            context.compositingOperation = ink
            address.forEach { stage.transform(NSBezierPath(rect: $0)).fill() }
          }
          return
        }
        let hair = 0.8 / scale
        let face = zip(brow, folds).map { (brow, fold) -> Point in
          let gap = (fold.under - fold.brow) / min(1, flat)
          let open = fold.shut - brow.1
          return (brow.0, brow.1 + min(open, max(hair, min(gap, open * (0.6 + 0.4 * lifted)))))
        }
        lay(face + folds.reversed().map { ($0.x, $0.shut) }, back: 1.5)
        context.compositingOperation = ink
        stage.transform(eye(x: 244.2, open: pose.left, pose)).fill()
        stage.transform(eye(x: 419.8, open: pose.right, pose)).fill()
        // Over the eyes, which look out from between them.
        lay(roof.reversed() + brow)
        for (i, panel) in panels.enumerated() { lay(panel, sides: i < 2) }
        if pose.prop == .shades || pose.prop == .disguise, pose.propSize > 0.02 {
          wear()
        }
      }

      func letter() {
        let top = max(345 - 190 * pose.propSize, body.maxY - (floor - lift - 1) / scale / pose.tall)
        context.saveGraphicsState()
        stage.transform(path(folds.map { ($0.x, $0.shut) } + [(564, 60), (100, 60)])).addClip()
        sheet(stage.transform(path([(196, top), (474, top), (474, 400), (196, 400)])))
        for (i, end) in ([424, 442, 396] as [CGFloat]).enumerated() {
          let y = top + 46 + 36 * CGFloat(i)
          line([(240, y), (end, y)], 1.1, stage)
        }
        context.restoreGraphicsState()
      }

      if pose.prop.isBehind, pose.propSize > (pose.prop == .sparks ? 0.6 : 0.2) {
        let at = spot(pose.propX, pose.propY, turn: pose.propTurn, size: pose.propSize)
        context.compositingOperation = .sourceOver
        switch pose.prop {
        case .sun:
          circle(0, 0, 3.1, at).fill()
          for i in 0..<8 {
            let angle = CGFloat(i) / 8 * 2 * .pi
            let ray = at.transform(
              path([
                (4.6 * cos(angle - 0.13), 4.6 * sin(angle - 0.13)),
                (6.6 * cos(angle), 6.6 * sin(angle)),
                (4.6 * cos(angle + 0.13), 4.6 * sin(angle + 0.13)),
              ]))
            ray.lineWidth = 0.5
            ray.fill()
            ray.stroke()
          }
        case .moon:
          circle(0, 0, 3.9, at).fill()
          context.compositingOperation = .destinationOut
          circle(1.9 * pose.facing, -1.3, 3.5, at).fill()
        case .fireworks:
          for (i, x) in ([-9, 8, 0] as [CGFloat]).enumerated() {
            let t = pose.propWay - CGFloat(i) * 0.8
            guard t > 0, t < 1 else { continue }
            for j in 0..<8 {
              let angle = (CGFloat(j) + 0.5) / 8 * 2 * .pi
              let (near, far) = (4.4 * t * t, 4.4 * t * (2 - t))
              let ray = NSBezierPath()
              let from = spot(x, 5.9)
              ray.move(to: from.transform(NSPoint(x: near * cos(angle), y: near * sin(angle))))
              ray.line(to: from.transform(NSPoint(x: far * cos(angle), y: far * sin(angle))))
              ray.lineWidth = 1.3 * (1 - 0.5 * t)
              ray.lineCapStyle = .round
              ray.stroke()
            }
          }
        case .bubble:
          let bubble = circle(0, 0, 3.7, at)
          bubble.lineWidth = 1.2
          bubble.stroke()
          let shine = NSBezierPath()
          shine.appendArc(
            withCenter: at.transform(NSPoint.zero), radius: 2 * pose.propSize, startAngle: 195,
            endAngle: 260)
          shine.lineWidth = 0.8
          shine.stroke()
        case .ears:
          for side in [-1, 1] as [CGFloat] {
            let at = spot(
              pose.propX + side * 2.6, pose.propY, turn: pose.propTurn + side * 0.025, size: 1)
            sheet(
              at.transform(NSBezierPath(ovalIn: NSRect(x: -1.7, y: -9, width: 3.4, height: 10))))
            blot(
              at.transform(NSBezierPath(ovalIn: NSRect(x: -0.5, y: -7, width: 1, height: 6))))
          }
        case .barbell:
          for (x, w, h) in [
            (0, 29, 1.4), (-12, 2.6, 6), (12, 2.6, 6), (-14.4, 1.8, 4), (14.4, 1.8, 4),
          ]
            as [(CGFloat, CGFloat, CGFloat)]
          {
            at.transform(
              NSBezierPath(
                roundedRect: NSRect(x: x - w / 2, y: -h / 2, width: w, height: h), xRadius: 0.7,
                yRadius: 0.7)
            ).fill()
          }
        case .dart:
          sheet(at.transform(path(glint(0, 0, 3.4, turn: 0, waist: 0.38))))
        case .child:
          small(10, pose.propWay * pose.facing, at)
        default:
          props(pose).fill()
        }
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
      context.saveGraphicsState()
      if pose.sink > 0 { NSRect(x: 0, y: 0, width: size.width, height: 18.9).clip() }
      if pose.folded >= 0.5 {
        let k = 1.3 * pose.folded - 0.3
        let at = spot(pose.formX, pose.formY, turn: pose.formTurn, size: k)
        switch pose.form {
        case .star:
          sheet(at.transform(path(glint(0, 0, 9.7, turn: 0, waist: 0.4))))
          for i in 0..<4 {
            let angle = (CGFloat(i) / 4 + 0.125) * 2 * .pi
            line([(0, 0), (4 * sin(angle), -4 * cos(angle))], 1.1, at)
          }
          blot(circle(0, 0, 1.5, at))
        case .plane:
          at.scaleX(by: pose.facing, yBy: 1)
          sheet(at.transform(path([(8.4, 0), (-7, -5), (-4, 0.4), (-5.4, 4.6)])))
          line([(7.6, 0.1), (-4, 0.4)], 1.1, at)
        case .crane:
          at.scaleX(by: pose.facing, yBy: 1)
          let beat = cos(pose.formWay * 2 * .pi)
          sheet(
            at.transform(
              path([
                (-11, -3.4), (-3.2, 0.8), (3, 0.8), (6.8, -6.4), (11, -4), (8.2, -4), (2.6, 4.6),
                (0, 6.4), (-2.6, 4.8),
              ])))
          sheet(at.transform(path([(-3.6, 1.6), (-0.6, 0.4 - 8 * beat), (3.4, 1.4)])))
        case .ball:
          sheet(
            at.transform(
              path(
                crumple.enumerated().map {
                  let angle = CGFloat($0.offset) / CGFloat(crumple.count) * 2 * .pi
                  return ($0.element * cos(angle), $0.element * sin(angle))
                })))
          line([(-4.5, -3), (-0.5, -1), (1, -5)], 1.1, at)
          line([(-0.5, -1), (-2, 3.6), (-5.4, 3)], 1.1, at)
          line([(2.4, 4.8), (2, 1), (5.8, -0.8)], 1.1, at)
        case .log:
          let bark = NSBezierPath(
            roundedRect: NSRect(x: -12, y: -5, width: 24, height: 10), xRadius: 3, yRadius: 4)
          sheet(at.transform(path([(-4, -2), (-6, -7.4), (-3.6, -8), (-0.4, -2)])))
          context.compositingOperation = .destinationOut
          if !darkBar { at.transform(bark).fill() }
          context.compositingOperation = .sourceOver
          let log = at.transform(bark)
          log.lineWidth = 1.3
          if darkBar { log.fill() } else { log.stroke() }
          let end = NSBezierPath(ovalIn: NSRect(x: 6, y: -4.2, width: 5, height: 8.4))
          context.compositingOperation = ink
          let ring = at.transform(end)
          ring.lineWidth = 0.9
          ring.stroke()
          circle(8.5, 0, 1, at).fill()
          line([(-9, -1.6), (-2, -1.6)], 1.1, at)
          line([(-6, 1.6), (3.4, 1.6)], 1.1, at)
        case .trio:
          for p in trio(pose.formWay) { small(9.6, 0, spot(pose.facing * p.x * k, p.y)) }
        case .boat:
          sheet(at.transform(path([(-4.6, 1.6), (0, -8), (4.6, 1.6)])))
          sheet(
            at.transform(
              path([(-12, -2.8), (-4.4, 1.4), (4.4, 1.4), (12, -2.8), (6.6, 5), (-6.6, 5)])))
          let sea = NSBezierPath()
          for i in 0...60 {
            let x = (CGFloat(i) / 2 - 15) * k
            let y = 6.3 + sin((x / 7.5 + pose.facing * pose.formWay) * 2 * .pi)
            let p = NSPoint(x: size.width / 2 + x, y: size.height / 2 + y)
            if i == 0 { sea.move(to: p) } else { sea.line(to: p) }
          }
          sea.lineCapStyle = .round
          context.compositingOperation = .destinationOut
          sea.lineWidth = 3.6
          sea.stroke()
          context.compositingOperation = .sourceOver
          sea.lineWidth = 1.4
          sea.stroke()
        case .battery:
          // As the one along the bar has it, whichever side the time is.
          func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat)
            -> NSBezierPath
          {
            at.transform(
              NSBezierPath(
                roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r))
          }
          context.compositingOperation = .sourceOver
          let shell = box(-12, -6, 23.6, 12, 3.6)
          shell.lineWidth = 1.2
          shell.stroke()
          box(12.8, -2, 1.7, 4, 0.85).fill()
          // Its eyes are dark: cut out of the charge, or with that run down.
          let charge = 19.6 * (darkBar ? 1 : 1 - pose.formWay)
          if charge > 0.5 { box(-10, -4, charge, 8, min(2, charge / 2)).fill() }
          guard pose.formWay > 0.05 else { break }
          for side in [-1, 1] as [CGFloat] {
            let high = 2 * pose.formWay
            blot(
              at.transform(
                NSBezierPath(
                  ovalIn: NSRect(
                    x: side * 4.2 - 2.2 + 1.4 * pose.look, y: 0.4 - high, width: 4, height: 2 * high
                  ))))
            line(
              [(side * 6.8 + pose.look, -2.6), (side * 2 + pose.look, -1.3)], 1.1 * pose.formWay, at
            )
          }
        case .runner:
          let p = lap(pose.formWay)
          let near = (k - 0.35) / 0.65
          small(
            10.2, pose.facing,
            spot(pose.facing * p.x * near, p.y * near, turn: pose.facing * p.turn))
        }
      } else if pose.split > 0 {
        for half in [-1, 1] as [CGFloat] {
          context.saveGraphicsState()
          let apart = NSAffineTransform()
          apart.translateX(by: half * pose.split * 1.5, yBy: -half * pose.split * 1.2)
          apart.concat()
          let (near, far) = (darkBar ? half * 13 : 0, half * 900)
          stage.transform(
            path([(454 + near, -14), (216 + near, 674), (335 + far, 674), (335 + far, -14)])
          ).addClip()
          envelope()
          if !darkBar { slice(2.7, 1) }
          context.restoreGraphicsState()
        }
      } else {
        context.saveGraphicsState()
        envelope()
        if pose.blade > 0 { slice(1.5, pose.blade) }
        context.restoreGraphicsState()
        if pose.prop == .letter, pose.propSize > 0, !edgeOn, around > 0 { letter() }
      }
      context.restoreGraphicsState()

      if !pose.prop.isBehind, pose.propSize > 0.12 {
        switch pose.prop {
        case .smoke:
          for p in smoke where p.r * pose.propSize > 2.6 {
            sheet(
              circle(
                0, 0, p.r * pose.propSize,
                spot(
                  p.x * pose.propWay, p.y * pose.propWay + 22 * max(0, pose.propWay - 1))))
          }
        case .slot:
          context.compositingOperation = .sourceOver
          let w = 16 * pose.propSize
          NSBezierPath(
            roundedRect: NSRect(x: size.width / 2 - w, y: 19.7, width: 2 * w, height: 1.8),
            xRadius: 0.9, yRadius: 0.9
          ).fill()
        default:
          break
        }
      }
      context.restoreGraphicsState()
      return true
    }
    image.isTemplate = true
    return image
  }

  /// A round eye, flattened to a line as it shuts, that can bend into a smile.
  private static func eye(x: CGFloat, open: CGFloat, _ pose: Pose) -> NSBezierPath {
    let radius = 34.5 * pose.eyes
    let smile = max(0, -open)
    let open = min(1, max(0, open))
    let y = 287 + 90 * (1 - pose.rise) + 6 * (1 - open)
    let half = 9 + (radius - 9) * open + 3 * smile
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
    if pose.prop == .sparks {
      let shape = NSBezierPath()
      for x in [-10.5, 0, 10.5] as [CGFloat] {
        shape.append(
          path(
            glint(middle.x + x, middle.y - 1 - 6.7 * out, 2.9 * size, turn: (out - 1) / 8)))
      }
      return shape
    }
    let (x, y) = (middle.x + 4 + 5 * out, middle.y - 2 - 5.8 * out)
    let (w, h, bar) = (2.2 * size, 2.5 * size, 1.15 * size)
    return path([
      (x - w, y - h), (x + w, y - h), (x + w, y - h + bar), (x - w + 1.4 * bar, y + h - bar),
      (x + w, y + h - bar), (x + w, y + h), (x - w, y + h), (x - w, y + h - bar),
      (x + w - 1.4 * bar, y - h + bar), (x - w, y - h + bar),
    ])
  }

  /// A star of four points.
  private static func glint(
    _ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, turn: CGFloat, waist: CGFloat = 0.345
  ) -> Points {
    (0..<8).map {
      let angle = (CGFloat($0) / 8 + turn) * 2 * .pi
      let r = $0 % 2 == 0 ? radius : radius * waist
      return (x + r * sin(angle), y - r * cos(angle))
    }
  }

  private static func circle(
    _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ at: NSAffineTransform = NSAffineTransform()
  ) -> NSBezierPath {
    at.transform(NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)))
  }

  private static let crumple: [CGFloat] = [8, 6.6, 8.2, 7, 8.4, 7.4, 6.6, 8.2, 7, 8.3, 6.8, 7.8]
  private static let smoke: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [
    (-11, 3.8, 4.6), (11, 3.8, 4.6), (-11, -3.8, 4.8), (11, -3.8, 4.8), (-4.6, 3.6, 5.2),
    (4.6, 3.6, 5.2), (0, -2.4, 6.2),
  ]

  /// Three cups and a ball: after each whole number, two of them have swapped.
  private static func trio(_ way: CGFloat) -> [(x: CGFloat, y: CGFloat)] {
    var order = [0, 1, 2]
    let swaps = [(0, 2), (1, 2), (0, 1), (0, 2)]
    let done = min(swaps.count, max(0, Int(way)))
    for (a, b) in swaps.prefix(done) { order.swapAt(a, b) }
    var places = order.map { (x: CGFloat($0 - 1) * 11, y: CGFloat(0)) }
    if done < swaps.count {
      let t = way - CGFloat(done)
      let (a, b) = swaps[done]
      let (from, to) = (places[a].x, places[b].x)
      places[a] = (from + (to - from) * t, 5.5 * sin(.pi * t))
      places[b] = (to + (from - to) * t, -5.5 * sin(.pi * t))
    }
    return places
  }

  /// Once round the inside of the box, feet to the wall: the floor, up and over
  /// the ceiling, and down again.
  private static func lap(_ way: CGFloat) -> (x: CGFloat, y: CGFloat, turn: CGFloat) {
    let (flat, r) = (5.9, 5.4) as (CGFloat, CGFloat)
    let bend = .pi * r
    var left = min(1, max(0, way)) * (4 * flat + 2 * bend)
    if left < flat { return (left, -r, 0) }
    left -= flat
    if left < bend { return (flat + r * sin(left / r), -r * cos(left / r), -left / bend / 2) }
    left -= bend
    if left < 2 * flat { return (flat - left, r, -0.5) }
    left -= 2 * flat
    if left < bend { return (-flat - r * sin(left / r), r * cos(left / r), -0.5 - left / bend / 2) }
    return (left - bend - flat, -r, -1)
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
    let high = hypot(corners[3].x - corners[0].x, corners[3].y - corners[0].y)
    let wide = hypot(corners[1].x - corners[0].x, corners[1].y - corners[0].y)
    let radius = min(0.89, high / 2, wide / 2)
    for i in 0..<4 { path.appendArc(from: corners[i], to: corners[(i + 1) % 4], radius: radius) }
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
    NSRect(x: 474, y: 238, width: 64, height: 74), NSRect(x: 215, y: 333, width: 190, height: 25),
    NSRect(x: 215, y: 382, width: 140, height: 25),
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
