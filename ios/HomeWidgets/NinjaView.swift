#if os(iOS) || os(watchOS)
  import SwiftUI

  // The logo's envelope and the ninja in it, at the logo's own proportions,
  // from NinjaMenuBarIcon.swift's traced 666 × 666 points (macos/Runner): one
  // scale, `u` points per logo unit, for every part. Every part that moves is
  // a built-in transform (docs/timer-everywhere.md: a Live Activity animates
  // built-in modifiers; a custom Shape's interpolation isn't promised): the
  // flap is a positive scale at its hinge (never a scale through zero: it
  // cuts, spike 1e), the eyes are capsules, the
  // stamped back is a second face turned with rotation3DEffect, the stage is
  // scale / rotation / offset, and the sun is a view of its own. Nothing is
  // stroked: the traced pieces are the logo's paper exactly, so its dark lines
  // are the ink between them, at the logo's own weight (about 19 units), as
  // checked against the app icon in
  // ~/.claude/plans/timer-everywhere-design/logo-match.
  //
  // A move is ONE content-state update (NinjaCast.swift): each part of the
  // pose goes to its new place on the move's own spring and delay
  // (`NinjaBase`), each part on its own view (the stage, the brow and its
  // line, each eye's lids, the eyes' place, the sun), and an excursion is a
  // spring's own bounce past where the part is going. What is drawn once
  // they have played is the new pose, whatever the system drops or merges:
  // nothing is ever held off it. With `moving` false
  // (Animate the Icon off, Reduce Motion, Always-On, or an update that isn't
  // a move's) every part takes the still path: a clean cut.

  typealias NinjaLogoPoints = [(CGFloat, CGFloat)]

  enum NinjaLogo {
    /// The envelope's body in logo units.
    static let body = CGRect(x: 96, y: 205.7, width: 478, height: 247.7)
    static let shut: NinjaLogoPoints = [
      (100, 205.7), (145, 238.5), (161, 251.3), (211, 283.7), (264.5, 317.5), (277, 325.3),
      (299, 338.3), (306, 339), (324, 335.5), (335, 335.3), (354, 338.5), (364, 338.5),
      (377, 332.4), (400, 317), (452, 284), (503, 251.3), (520, 238.2), (564, 205.7),
    ]
    static let panels: [NinjaLogoPoints] = [
      [(96, 234), (253, 334.7), (271, 347.8), (273.5, 353), (96, 434)],
      [(574, 234), (412, 334.7), (395, 347.4), (391.3, 353), (574, 434)],
      [
        (104, 453.4), (165, 423.7), (262, 380.8), (307, 362.8), (323, 357.6), (341, 357.6),
        (357, 362.8), (402, 380.8), (499, 423.7), (565, 453.4),
      ],
    ]
    /// The flap's edge at the logo's brow, and the edge of the strip the eyes
    /// look out of: the dark line between them is the brow.
    static let brow: NinjaLogoPoints = [
      (100, 205.7), (123, 214.1), (188, 232.3), (281, 256.3), (320, 265.6), (332, 267.4),
      (344, 265.6), (383, 256.3), (476, 232.3), (541, 214.1), (564, 205.7),
    ]
    static let underBrow: NinjaLogoPoints = [
      (100, 205.7), (145, 238.5), (182, 248), (224.7, 262), (275, 275.7), (298, 283.6),
      (324, 286.6), (344, 286.4), (364, 283.6), (389, 275.7), (438.5, 262), (482, 248),
      (520, 238.2), (564, 205.7),
    ]
    /// The dark line's shape as drawn: the under-brow edge, with its two ends
    /// pushed 6 units out into the dark line beside them, so that it never
    /// shares an edge with the face (two antialiased edges on one line leave
    /// a pale hairline).
    static let underBrowInk: NinjaLogoPoints =
      [(96, 205.7), (96, 212), (141.5, 243.3)] + underBrow.dropFirst().dropLast()
      + [(523.5, 243), (574, 212), (574, 205.7)]
    /// Shut flap → the logo's brow: its depth at the middle goes 132.6 → 61.7.
    static let browScale: CGFloat = 61.7 / 132.6
    /// The brow's depth at the middle, and the dark line's under it.
    static let browDepth: CGFloat = 61.7
    static let browLine: CGFloat = 19.1
    /// Fitted to the app icon's eyes
    /// (~/.claude/plans/timer-everywhere-design/logo-match/COMPARISON.md).
    static let eyeCentres: [CGFloat] = [244.0, 418.8]
    static let eyeY: CGFloat = 288
    static let eyeRadius: CGFloat = 32.4
    static let tick: NinjaLogoPoints = [(250, 335), (310, 390), (430, 260)]
  }

  /// A polygon in logo units, drawn into the body's rect.
  struct NinjaLogoShape: Shape {
    let points: NinjaLogoPoints
    var closed = true

    func path(in rect: CGRect) -> Path {
      var p = Path()
      for (i, pt) in points.enumerated() {
        let x = rect.minX + (pt.0 - NinjaLogo.body.minX) / NinjaLogo.body.width * rect.width
        let y = rect.minY + (pt.1 - NinjaLogo.body.minY) / NinjaLogo.body.height * rect.height
        if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
      }
      if closed { p.closeSubpath() }
      return p
    }
  }

  /// The sun of the Mac's sunrise: a disc and eight rays.
  private struct Sun: Shape {
    func path(in rect: CGRect) -> Path {
      let c = CGPoint(x: rect.midX, y: rect.midY)
      let r = rect.width / 2
      var p = Path(ellipseIn: CGRect(x: c.x - r * 0.47, y: c.y - r * 0.47, width: r * 0.94, height: r * 0.94))
      for i in 0..<8 {
        let a = CGFloat(i) / 8 * 2 * .pi
        let at = { (radius: CGFloat, da: CGFloat) in
          CGPoint(x: c.x + radius * cos(a + da), y: c.y + radius * sin(a + da))
        }
        p.move(to: at(r * 0.7, -0.13))
        p.addLine(to: at(r, 0))
        p.addLine(to: at(r * 0.7, 0.13))
        p.closeSubpath()
      }
      return p
    }
  }

  extension View {
    /// The still path: a state change is a clean cut. Every view needs it —
    /// one without still animates with the system's default, text blurring
    /// (spike finding 2).
    func ninjaStill<V: Equatable>(_ value: V) -> some View {
      transition(.identity).contentTransition(.identity).animation(nil, value: value)
    }

    /// One moving part: [animation] when [moving], else the still path. The
    /// only way this file animates anything (`ninja_motion_still_path_test`).
    func ninjaMove<V: Equatable>(_ moving: Bool, _ animation: Animation?, value: V) -> some View {
      transition(.identity).contentTransition(.identity)
        .animation(moving ? animation : nil, value: value)
    }
  }

  extension NinjaCurve {
    var spring: Animation { .spring(duration: duration, bounce: bounce).delay(delay) }
  }

  /// Every number the drawing needs for one pose: the Mac's `Pose` fields.
  /// A move is the way from one of these to the next, so an opening pose is
  /// set where the move's springs want to start. Nothing leans: in the
  /// Simulator a stage turning from a lean to upright drew the whole move as
  /// a cut (docs/timer-everywhere.md § A move plays inside one update).
  struct NinjaFrame: Equatable {
    /// 0 shut, 1 the logo's brow, 1.3 raised.
    var flap: CGFloat = 1
    /// How far the eyes have come up out of the pocket.
    var rise: CGFloat = 1
    /// 1 open, 0 shut.
    var left: CGFloat = 1
    var right: CGFloat = 1
    /// Where they look: 1 is at the time.
    var look: CGFloat = 0
    /// Its height; the width gives way, so that it keeps its volume.
    var tall: CGFloat = 1
    var turned = false
    var amber = false
    /// The sun just showing behind it (sunrise's opening); else up, and gone.
    var sun = false

    init(_ beat: NinjaBeat) {
      switch beat {
      case .doze: flap = 0.85; left = 0; right = 0
      case .wary: flap = 1.2; look = 1; left = 0.4; right = 0.4; amber = true
      case .stamped: turned = true
      // Down in the pocket, the eyes half shut, ready to come up.
      case .asleep: flap = 0; rise = 0; tall = 0.84; left = 0.45; right = 0.45
      // Nodded off, deeper: sunk lower, the eyes nearly shut.
      case .nod: flap = 0; rise = 0; tall = 0.78; left = 0.3; right = 0.3
      case .dawn: flap = 0; rise = 0; tall = 0.8; left = 0.45; right = 0.45; sun = true
      case .crouch: tall = 0.84; flap = 0.7
      // Upright, so a stop never holds a lean.
      case .wink: flap = 1.3; right = 0; look = 0.8
      case .exhale: flap = 1.3; left = 0; right = 0; tall = 0.94
      // The running picture, and the old build's passing frames (never drawn).
      case .awake, .pop, .crack, .sunUp, .salute: break
      }
    }
  }

  struct NinjaView: View {
    let pose: NinjaBeat
    /// The envelope's width in points.
    let width: CGFloat
    /// A small badge at the top corner: "?" when wary, a count of timers.
    var badge: String? = nil
    /// This update animates.
    var moving = false
    /// The move the state carries and its update: a new one plays the move.
    var cue: NinjaCue = .none
    var paper = Color(red: 0.96, green: 0.95, blue: 0.93)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dim
    @Environment(\.colorScheme) private var scheme

    static let amber = Color(red: 0.95, green: 0.66, blue: 0.19)
    static let green = Color(red: 0.13, green: 0.62, blue: 0.36)
    private static let sunColor = Color(red: 1.0, green: 0.76, blue: 0.22)
    private let ink = Color.black

    /// What every animation fires on: a new pose, or a new move.
    struct Key: Equatable {
      var pose: NinjaBeat
      var cue: NinjaCue
    }

    /// The view checks again what the app checked before sending (MOTION.md
    /// rule 2): Reduce Motion, and Always-On's dim screen.
    private var animated: Bool { moving && !reduceMotion && !dim }

    var body: some View {
      let v = NinjaFrame(pose)
      let h = width * NinjaLogo.body.height / NinjaLogo.body.width
      let u = width / NinjaLogo.body.width
      let m = animated
      let key = Key(pose: pose, cue: cue)
      let base = cue.move?.base ?? NinjaBase()
      ZStack {
        sun(v, h: h, base: base, key: key)
        front(v, u: u, base: base, key: key)
          .rotation3DEffect(.degrees(v.turned ? 90 : 0), axis: (0, 1, 0), perspective: 0.6)
          .opacity(v.turned ? 0 : 1)
          .ninjaMove(m, .spring(duration: 0.3, bounce: 0), value: key)
        // Green and stamped from its first frame, so the white address side
        // never shows; the back comes round half a spring later, and the
        // stamp lands with the turn (FINAL-ANIMATION-REVIEW.md must-change 3).
        back(u: u)
          .scaleEffect(v.turned ? 1 : 1.4)
          .rotation3DEffect(.degrees(v.turned ? 0 : -90), axis: (0, 1, 0), perspective: 0.6)
          .opacity(v.turned ? 1 : 0)
          .ninjaMove(
            m, .spring(duration: 0.32, bounce: 0.25).delay(v.turned ? 0.15 : 0), value: key)
      }
      .frame(width: width, height: h)
      // The stage: tall keeps its volume. One transform on one curve: a Live
      // Activity draws the transforms on one view as one, so a second layer
      // here could never keep a timing of its own (docs/timer-everywhere.md
      // § A move plays inside one update).
      .scaleEffect(x: 1 / sqrt(v.tall), y: v.tall, anchor: .bottom)
      .ninjaMove(m, base.stage.spring, value: key)
      .overlay(alignment: .topTrailing) {
        if let badge {
          Text(verbatim: badge)
            .font(.system(size: max(7, width * 0.32), weight: .heavy).monospacedDigit())
            .foregroundStyle(pose == .wary ? ink : .white)
            .padding(.horizontal, width * 0.06)
            .frame(minWidth: width * 0.42, minHeight: width * 0.42)
            .background(
              RoundedRectangle(cornerRadius: width * 0.1)
                .fill(pose == .wary ? Self.amber : WidgetColor.brand))
            .offset(x: width * 0.16, y: -width * 0.12)
            .ninjaStill(badge)
        }
      }
      .accessibilityHidden(true)
    }

    private func sun(_ v: NinjaFrame, h: CGFloat, base: NinjaBase, key: Key) -> some View {
      let size = width * 0.5
      // Behind the envelope, to the left: just showing over its top edge,
      // then up (its place, a layout change), then gone.
      return Sun()
        .fill(Self.sunColor)
        .frame(width: size, height: size)
        .opacity(v.sun ? 1 : 0)
        .ninjaMove(animated, base.sunFade.spring, value: key)
        .position(x: width * 0.23, y: (v.sun ? 0.2 : -0.4) * h)
        .ninjaMove(animated, base.sun.spring, value: key)
    }

    private func front(_ v: NinjaFrame, u: CGFloat, base: NinjaBase, key: Key) -> some View {
      let face = NinjaLogoShape(points: NinjaLogo.shut)
      let tint = v.amber ? Self.amber : paper
      // The pieces of paper are the trace's own shapes, unstroked: the dark
      // lines of the logo are the ink showing between them.
      // The flap, hinged on the top edge: k is its depth against shut (1),
      // the brow at browScale, raised past it. The brow piece is drawn at
      // k / browScale of the traced brow, and the dark line under it scaled
      // to keep the logo's weight at the middle. Every scale is positive (a
      // scale through zero cuts: spike 1e).
      let k = 1 - (1 - NinjaLogo.browScale) * v.flap
      let s = max(0.001, k) / NinjaLogo.browScale
      // Capped: shut (s 2.15) the line would reach past the face into the side
      // panels at the corners; by 1.5 it is under the shut flap at the middle,
      // and in the dark lines beside the face at the flanks.
      let line = min(
        1.5, (NinjaLogo.browDepth * s + NinjaLogo.browLine) / (NinjaLogo.browDepth + NinjaLogo.browLine))
      return ZStack {
        Rectangle().fill(ink)
        ForEach(0..<3, id: \.self) { i in
          NinjaLogoShape(points: NinjaLogo.panels[i]).fill(tint)
        }
        face.fill(tint)
        // The eyes look out of the strip under the flap: masked to the face
        // grown half a line into the dark lines round it, never to its own
        // edge, which would leave a pale hairline there.
        ZStack {
          eye(v.left, x: NinjaLogo.eyeCentres[0], v, u: u, base: base, key: key)
          eye(v.right, x: NinjaLogo.eyeCentres[1], v, u: u, base: base, key: key)
        }
        .mask {
          ZStack {
            face.fill()
            face.stroke(lineWidth: NinjaLogo.browLine * u)
          }
        }
        NinjaLogoShape(points: NinjaLogo.underBrowInk).fill(ink)
          .scaleEffect(x: 1, y: line, anchor: .top)
          .ninjaMove(animated, base.flap.spring, value: key)
        NinjaLogoShape(points: NinjaLogo.brow).fill(tint)
          .scaleEffect(x: 1, y: s, anchor: .top)
          .ninjaMove(animated, base.flap.spring, value: key)
      }
      // On a light ground the paper would meet the card: there it sits on the
      // logo's own black, one line's weight all round, nothing inside thicker
      // (the owner's option K, logo-match/COMPARISON.md). The Island is always
      // dark.
      .background(
        Rectangle().fill(ink).padding(-NinjaLogo.browLine * u)
          .opacity(scheme == .light ? 1 : 0)
          .ninjaStill(scheme))
    }

    /// Open, shut (a bar), or between. Its lids are its one transform; its
    /// place (up out of the pocket, the look) is layout, so the two keep
    /// their own curves.
    private func eye(
      _ open: CGFloat, x: CGFloat, _ v: NinjaFrame, u: CGFloat, base: NinjaBase, key: Key
    ) -> some View {
      let o = min(1, max(0, open))
      let d = NinjaLogo.eyeRadius * 2 * u
      let shut: CGFloat = 18 / (NinjaLogo.eyeRadius * 2)
      // Down in the pocket (rise 0) it is wholly below the face's mask.
      let y = NinjaLogo.eyeY + 100 * (1 - v.rise) + 6 * (1 - o)
      let at = CGPoint(x: (x - NinjaLogo.body.minX + v.look * 24) * u, y: (y - NinjaLogo.body.minY) * u)
      return Capsule()
        .fill(ink)
        .frame(width: d, height: d)
        .scaleEffect(x: 1, y: shut + (1 - shut) * o)
        .ninjaMove(animated, base.lids.spring, value: key)
        .position(at)
        .ninjaMove(animated, base.eyes.spring, value: key)
    }

    /// Its own back, green from its first frame, stamped.
    private func back(u: CGFloat) -> some View {
      ZStack {
        RoundedRectangle(cornerRadius: 8 * u).fill(Self.green)
        NinjaLogoShape(points: NinjaLogo.tick, closed: false)
          .stroke(Color.white, style: StrokeStyle(lineWidth: 46 * u, lineCap: .round, lineJoin: .round))
      }
    }
  }
#endif
