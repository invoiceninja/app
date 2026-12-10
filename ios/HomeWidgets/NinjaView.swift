#if os(iOS)
  import SwiftUI

  // The logo's envelope and the ninja in it, at the logo's own proportions,
  // from NinjaMenuBarIcon.swift's traced 666 × 666 points (macos/Runner). Every
  // part that will move is a built-in transform (docs/timer-everywhere.md: a
  // Live Activity animates built-in modifiers, not a custom Shape): the flap
  // is a scale at its hinge, the eyes are capsules, the stamped back is a
  // second face turned with rotation3DEffect. For now each state has one still
  // pose; the moves come later.

  enum NinjaPose: Hashable {
    /// No timer: the logo with its eyes shut.
    case doze
    /// Running: the logo, its brow.
    case awake
    /// "Still on it?": a sidelong, half-shut look.
    case wary
    /// Stopped: turned over onto its own green, stamped back.
    case stamped
  }

  private typealias LogoPoints = [(CGFloat, CGFloat)]

  private enum Logo {
    /// The envelope's body in logo units.
    static let body = CGRect(x: 96, y: 205.7, width: 478, height: 247.7)
    static let shut: LogoPoints = [
      (100, 205.7), (145, 238.5), (161, 251.3), (211, 283.7), (264.5, 317.5), (277, 325.3),
      (299, 338.3), (306, 339), (324, 335.5), (335, 335.3), (354, 338.5), (364, 338.5),
      (377, 332.4), (400, 317), (452, 284), (503, 251.3), (520, 238.2), (564, 205.7),
    ]
    static let panels: [LogoPoints] = [
      [(96, 234), (253, 334.7), (271, 347.8), (273.5, 353), (96, 434)],
      [(574, 234), (412, 334.7), (395, 347.4), (391.3, 353), (574, 434)],
      [
        (104, 453.4), (165, 423.7), (262, 380.8), (307, 362.8), (323, 357.6), (341, 357.6),
        (357, 362.8), (402, 380.8), (499, 423.7), (565, 453.4),
      ],
    ]
    /// Shut flap → the logo's brow: its depth at the middle goes 132.6 → 61.7.
    static let browScale: CGFloat = 61.7 / 132.6
    static let eyeCentres: [CGFloat] = [244.2, 419.8]
    static let eyeY: CGFloat = 287
    static let eyeRadius: CGFloat = 34.5
    static let tick: LogoPoints = [(250, 335), (310, 390), (430, 260)]
    /// The dark lines between the pieces of paper.
    static let gap: CGFloat = 20
  }

  /// A polygon in logo units, drawn into the body's rect.
  private struct LogoShape: Shape {
    let points: LogoPoints
    var closed = true

    func path(in rect: CGRect) -> Path {
      var p = Path()
      for (i, pt) in points.enumerated() {
        let x = rect.minX + (pt.0 - Logo.body.minX) / Logo.body.width * rect.width
        let y = rect.minY + (pt.1 - Logo.body.minY) / Logo.body.height * rect.height
        if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
      }
      if closed { p.closeSubpath() }
      return p
    }
  }

  extension View {
    /// The still path (motion off, and for now always): a state change is a
    /// clean cut. Every view needs it — one without still animates with the
    /// system's default, text blurring (spike finding 2).
    func ninjaStill<V: Equatable>(_ value: V) -> some View {
      transition(.identity).contentTransition(.identity).animation(nil, value: value)
    }
  }

  struct NinjaView: View {
    let pose: NinjaPose
    /// The envelope's width in points.
    let width: CGFloat
    /// A small badge at the top corner: "?" when wary, a count of timers.
    var badge: String? = nil
    var paper = Color(red: 0.96, green: 0.95, blue: 0.93)

    static let amber = Color(red: 0.95, green: 0.66, blue: 0.19)
    static let green = Color(red: 0.13, green: 0.62, blue: 0.36)
    private let ink = Color(red: 0.07, green: 0.07, blue: 0.07)

    var body: some View {
      let h = width * Logo.body.height / Logo.body.width
      let u = width / Logo.body.width
      ZStack {
        front(u: u)
          .rotation3DEffect(.degrees(pose == .stamped ? 90 : 0), axis: (0, 1, 0), perspective: 0.6)
          .opacity(pose == .stamped ? 0 : 1)
          .ninjaStill(pose)
        back(u: u)
          .rotation3DEffect(.degrees(pose == .stamped ? 0 : -90), axis: (0, 1, 0), perspective: 0.6)
          .opacity(pose == .stamped ? 1 : 0)
          .ninjaStill(pose)
      }
      .frame(width: width, height: h)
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

    private var tint: Color { pose == .wary ? Self.amber : paper }

    private var flap: CGFloat {
      switch pose {
      case .doze: 0.85
      case .wary: 1.2
      default: 1
      }
    }

    private func front(u: CGFloat) -> some View {
      let face = LogoShape(points: Logo.shut)
      let g = Logo.gap * u
      // The flap, hinged on the top edge: 1 shut, the brow at browScale. Past
      // the brow it is lifted a little more; a scale never goes through zero.
      let k = max(0.001, 1 - (1 - Logo.browScale) * flap)
      return ZStack {
        Rectangle().fill(ink)
        ForEach(0..<3, id: \.self) { i in
          LogoShape(points: Logo.panels[i]).fill(tint)
            .overlay(LogoShape(points: Logo.panels[i]).stroke(ink, lineWidth: g))
        }
        face.fill(tint).overlay(face.stroke(ink, lineWidth: g))
        ZStack {
          eye(x: Logo.eyeCentres[0], u: u)
          eye(x: Logo.eyeCentres[1], u: u)
        }
        .mask(face)
        face.fill(tint)
          .overlay(face.stroke(ink, lineWidth: g))
          .scaleEffect(x: 1, y: k, anchor: .top)
          .ninjaStill(pose)
      }
    }

    /// Open, shut (a bar), or half-shut and looking aside.
    private func eye(x: CGFloat, u: CGFloat) -> some View {
      let open: CGFloat =
        switch pose {
        case .doze: 0
        case .wary: 0.4
        default: 1
        }
      let look: CGFloat = pose == .wary ? 1 : 0
      let d = Logo.eyeRadius * 2 * u
      let shut: CGFloat = 18 / 69
      let y = Logo.eyeY + 6 * (1 - open)
      return Capsule()
        .fill(ink)
        .frame(width: d, height: d)
        .scaleEffect(x: 1, y: shut + (1 - shut) * open)
        .position(x: (x - Logo.body.minX + look * 24) * u, y: (y - Logo.body.minY) * u)
        .ninjaStill(pose)
    }

    /// Its own back, green from its first frame, stamped.
    private func back(u: CGFloat) -> some View {
      ZStack {
        RoundedRectangle(cornerRadius: 8 * u).fill(Self.green)
        LogoShape(points: Logo.tick, closed: false)
          .stroke(Color.white, style: StrokeStyle(lineWidth: 46 * u, lineCap: .round, lineJoin: .round))
      }
    }
  }
#endif
