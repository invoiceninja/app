import SwiftUI
import WidgetKit

// The watch's ninja in every appearance (docs/watch-apps.md § The watch's
// ninja is outlined in full colour and one colour cut out elsewhere):
//
// - full colour: the iPhone's NinjaView, always on the logo's own black, one
//   line's weight all round (its light-scheme outline), so on a light or
//   photo face it reads as the logo and not as a white block;
// - one colour (a tinted face's accented or vibrant rendering, and Always-On):
//   the paper is the shape and the ink between the pieces, the brow's line and
//   the eyes are cut out, so the tint draws the logo instead of a solid block;
// - stopped: the envelope shut under a green wax seal, never the turned-over
//   back the Live Activity plays.
//
// The pieces are the logo's traced points (NinjaLogo, NinjaView.swift).

/// The ninja for a pose, in the right appearance for where it is drawn.
struct WatchNinja: View {
  let pose: NinjaBeat
  let width: CGFloat
  var badge: String? = nil
  var moving = false
  var cue: NinjaCue = .none

  @Environment(\.widgetRenderingMode) private var rendering
  @Environment(\.wristDim) private var dim

  /// A tinted face (accented or vibrant), or Always-On.
  private var mono: Bool { dim || rendering != .fullColor }

  var body: some View {
    if pose == .stamped {
      if mono {
        // Wherever colour can't show, the seal alone (D71).
        Image(systemName: "checkmark.seal.fill")
          .font(.system(size: width * 0.5, weight: .bold))
          .foregroundStyle(dim ? AnyShapeStyle(Color.white.opacity(0.55)) : AnyShapeStyle(.foreground))
          .frame(width: width, height: width * NinjaLogo.body.height / NinjaLogo.body.width)
          .accessibilityHidden(true)
      } else {
        SealedEnvelope(width: width, landing: moving)
      }
    } else if mono {
      // One group, then its strength: the flap's line never shows through
      // the "?" (review).
      ZStack(alignment: .topTrailing) {
        NinjaMono(width: width, eyes: NinjaMono.eyes(for: pose))
        if let badge { MonoBadge(text: badge, width: width) }
      }
      .foregroundStyle(monoColour)
      .compositingGroup()
      .opacity(dim ? (pose == .wary ? 0.6 : 0.55) : 1)
    } else {
      NinjaView(pose: pose, width: width, badge: badge, moving: moving, cue: cue)
        .environment(\.colorScheme, .light)
    }
  }

  /// Always-On: white, amber when wary (at 0.55 / 0.6, D71); on a tinted
  /// face, the face's own colour.
  private var monoColour: AnyShapeStyle {
    guard dim else { return AnyShapeStyle(.foreground) }
    return pose == .wary ? AnyShapeStyle(WatchPalette.amber) : AnyShapeStyle(Color.white)
  }
}

/// The logo in one colour: its pieces filled, the ink between them, the
/// brow's line and the eyes cut out. Drawn in the foreground style, so a
/// tinted face's accent (or Always-On's dim) colours it.
struct NinjaMono: View {
  enum Eyes { case open, shut }

  let width: CGFloat
  var eyes: Eyes = .open

  static func eyes(for pose: NinjaBeat) -> Eyes {
    switch pose {
    case .doze, .asleep, .nod, .dawn, .exhale: .shut
    default: .open
    }
  }

  var body: some View {
    let body = NinjaLogo.body
    let h = width * body.height / body.width
    let u = width / body.width
    ZStack {
      ForEach(0..<3, id: \.self) { i in NinjaLogoShape(points: NinjaLogo.panels[i]).fill(.foreground) }
      NinjaLogoShape(points: NinjaLogo.shut).fill(.foreground)
      NinjaLogoShape(points: NinjaLogo.underBrowInk).fill(.black).blendMode(.destinationOut)
      NinjaLogoShape(points: NinjaLogo.brow).fill(.foreground)
      ForEach(0..<2, id: \.self) { i in
        let open = eyes == .open
        Capsule()
          .fill(.black)
          .frame(width: NinjaLogo.eyeRadius * 2 * u, height: (open ? NinjaLogo.eyeRadius * 2 : 18) * u)
          .position(
            x: (NinjaLogo.eyeCentres[i] - body.minX) * u,
            y: (NinjaLogo.eyeY + (open ? 0 : 6) - body.minY) * u)
          .blendMode(.destinationOut)
      }
    }
    .frame(width: width, height: h)
    .compositingGroup()
    .accessibilityHidden(true)
  }
}

/// The "?" (or a count) on the one-colour ninja: what it covers cleared,
/// then the badge's shape in the foreground colour with its text cut out.
private struct MonoBadge: View {
  let text: String
  let width: CGFloat

  var body: some View {
    let side = width * 0.42
    ZStack {
      RoundedRectangle(cornerRadius: width * 0.1).fill(.black).blendMode(.destinationOut)
        .padding(-max(1, width * 0.04))
      ZStack {
        RoundedRectangle(cornerRadius: width * 0.1).fill(.foreground)
        Text(verbatim: text)
          .font(.system(size: max(7, width * 0.32), weight: .heavy).monospacedDigit())
          .foregroundStyle(.black)
          .blendMode(.destinationOut)
      }
      .compositingGroup()
    }
    .frame(minWidth: side, minHeight: side)
    .fixedSize()
    .offset(x: width * 0.16, y: -width * 0.12)
  }
}

/// Stopped, in full colour: the envelope shut under a green wax seal with a
/// white tick, on the logo's own black. [landing]: the seal lands (past its
/// size and back) when it first shows, only with the screen fully on and
/// Reduce Motion off; otherwise it is simply there (D77).
struct SealedEnvelope: View {
  let width: CGFloat
  var landing = false

  static let green = Color(red: 0.13, green: 0.62, blue: 0.36)
  private static let paper = Color(red: 0.96, green: 0.95, blue: 0.93)

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.wristDim) private var dim
  @State private var landed = false

  private var animates: Bool { landing && !reduceMotion && !dim }

  var body: some View {
    let body = NinjaLogo.body
    let h = width * body.height / body.width
    let u = width / body.width
    let seal = width * 0.5
    ZStack {
      ZStack {
        Rectangle().fill(.black)
        ForEach(0..<3, id: \.self) { i in NinjaLogoShape(points: NinjaLogo.panels[i]).fill(Self.paper) }
        NinjaLogoShape(points: NinjaLogo.shut).fill(Self.paper)
      }
      // The logo's own black, one line's weight all round (as NinjaView on a
      // light ground).
      .background(Rectangle().fill(.black).padding(-NinjaLogo.browLine * u))
      Image(systemName: "checkmark.seal.fill")
        .font(.system(size: seal * 0.86, weight: .bold))
        .symbolRenderingMode(.palette)
        .foregroundStyle(.white, Self.green)
        .scaleEffect(animates && !landed ? 0.01 : 1)
        .offset(y: h * 0.06)
    }
    .frame(width: width, height: h)
    .accessibilityHidden(true)
    .onAppear {
      guard animates else { return }
      // 220 to 300 ms the seal lands past its size (about 1.35), and has
      // settled by 520 (motion.png).
      withAnimation(.spring(duration: 0.3, bounce: 0.5)) { landed = true }
    }
  }
}
