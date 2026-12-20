import SwiftUI
import UIKit
import WatchKit

// The pieces every screen shares (DECISIONS § A). Secondary text uses the
// system styles and never goes below `.footnote`, so it scales with Dynamic
// Type; our own words never truncate (D4, D6): each falls back through
// ViewThatFits, and only a task's, client's or pin's name may end in "…".

/// The screen's width, which sizes the clock and the ninja (D8, D14). The
/// device's by default; the render tests set it for each case size.
private struct WristWidthKey: EnvironmentKey {
  static var defaultValue: CGFloat { WKInterfaceDevice.current().screenBounds.width }
}

extension EnvironmentValues {
  var wristWidth: CGFloat {
    get { self[WristWidthKey.self] }
    set { self[WristWidthKey.self] = newValue }
  }
}

/// Sizes by screen class (D8): small < 190 pt (40, 41, 42 mm), large from 190.
enum WristMetrics {
  /// The hero clock: round(width × 0.30) (D14): 53 / 59 / 62 pt at 41 / 45 / 49 mm.
  static func clock(_ width: CGFloat) -> CGFloat { (width * 0.30).rounded() }
  /// Still on it?'s amber clock: round(width × 0.26) (D27).
  static func stillClock(_ width: CGFloat) -> CGFloat { (width * 0.26).rounded() }
  static func cornerNinja(_ width: CGFloat) -> CGFloat { width < 190 ? 24 : 28 }
  static func messageNinja(_ width: CGFloat) -> CGFloat { width < 190 ? 48 : 56 }
}

extension DynamicTypeSize {
  /// From xxLarge the corner buttons move into the content, stacked (D5).
  var stacksCorners: Bool { self >= .xxLarge }
}

// MARK: - Clocks

/// The session clock (D14): seconds ticking while the screen is on (system
/// text, no app frames), "1h 24m" in Always-On, never truncated: it scales
/// down to half and keeps its height. Always left to right (D2).
struct SessionClock: View {
  let since: Date
  var color: Color = WatchPalette.running
  var size: CGFloat
  @Environment(\.wristDim) private var dim

  var body: some View {
    Group {
      if dim {
        MinutesText(since: since)
      } else {
        Text(timerInterval: since...since.addingTimeInterval(400 * 3600), countsDown: false)
      }
    }
    .font(.system(size: size, weight: dim ? .medium : .semibold, design: .rounded).monospacedDigit())
    .foregroundStyle(color)
    .lineLimit(1)
    .minimumScaleFactor(0.5)
    .fixedSize(horizontal: false, vertical: true)
    .environment(\.layoutDirection, .leftToRight)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityHidden(true)
  }
}

/// A stopped session's frozen clock: the running clock's font, size and
/// place, in white (D49). "1h 24m" in Always-On.
struct FrozenClock: View {
  let seconds: Int
  var size: CGFloat
  @Environment(\.wristDim) private var dim
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    Text(verbatim: dim ? store.format.duration(seconds) : store.format.clock(seconds))
      .font(.system(size: size, weight: dim ? .medium : .semibold, design: .rounded).monospacedDigit())
      .foregroundStyle(.primary)
      .lineLimit(1)
      .minimumScaleFactor(0.5)
      .fixedSize(horizontal: false, vertical: true)
      .environment(\.layoutDirection, .leftToRight)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityHidden(true)
  }
}

/// "1h 24m", ticking by the minute, floored (D9).
struct MinutesText: View {
  let since: Date

  var body: some View { Self.text(since).monospacedDigit() }

  static func text(_ since: Date) -> Text {
    Text(.durationOffset(to: since), format: FaceView.minutesFormat)
  }
}

/// "Today 2h 51m" as text: ticking with timers running (by the minute).
func todayText(_ label: String, today: Int, now: Int64, ticking: Bool, format: WatchFormat) -> Text {
  ticking
    ? Text("\(label) \(MinutesText.text(Date(ms: now - Int64(today) * 1000)))")
    : Text(verbatim: "\(label) \(format.duration(today))")
}

/// Just the duration of Today, the corner's shorter fallback (D15).
func todayDuration(today: Int, now: Int64, ticking: Bool, format: WatchFormat) -> Text {
  ticking ? MinutesText.text(Date(ms: now - Int64(today) * 1000)) : Text(verbatim: format.duration(today))
}

// MARK: - The corner

/// The top-leading corner (D15, D50): the ninja in the pose of the state, and
/// a short word that falls back to a shorter one, then to the icon, then to
/// nothing. Which one fits is measured against the room the system time
/// leaves (the toolbar would let a word run under the time). Under the
/// accessibility sizes only the ninja stays here; the word goes under the
/// hero (D5).
struct CornerState: View {
  let pose: NinjaBeat
  /// Longest first, each with the plain string it measures as.
  var texts: [(Text, String)] = []
  var icon: String? = nil
  var tint: Color = .secondary
  var spoken: String = ""
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.wristWidth) private var width

  /// The room right of the ninja and left of the system time.
  private var room: CGFloat {
    CornerFit.bar(width) - CornerFit.systemTime - WristMetrics.cornerNinja(width) - 5
  }

  var body: some View {
    let iconWidth: CGFloat = icon == nil ? 0 : CornerFit.width("M", .footnote, weight: .medium) + 3
    let fit = texts.firstIndex { CornerFit.width($0.1, .footnote, weight: .medium) + iconWidth <= room }
    HStack(spacing: 5) {
      CornerGlyph(pose: pose)
      if !type.stacksCorners {
        if let fit {
          line(texts[fit].0)
        } else if let icon {
          Image(systemName: icon).font(.footnote.weight(.medium)).foregroundStyle(tint)
        }
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spoken))
  }

  private func line(_ text: Text) -> some View {
    HStack(spacing: 3) {
      if let icon { Image(systemName: icon) }
      text
    }
    .font(.footnote.weight(.medium))
    .monospacedDigit()
    .foregroundStyle(tint)
    .lineLimit(1)
  }
}

/// The corner's word under the hero at the accessibility sizes (D5).
struct CornerLine: View {
  let text: Text
  var icon: String? = nil
  var tint: Color = .secondary
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    if type.stacksCorners {
      HStack(alignment: .firstTextBaseline, spacing: 3) {
        if let icon { Image(systemName: icon) }
        text
      }
      .font(.footnote)
      .foregroundStyle(tint)
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityHidden(true)
    }
  }
}

/// The ninja in the corner: its own tap area (the salute, D87), and the move
/// into its pose when one was just made (D77, D78).
struct CornerGlyph: View {
  let pose: NinjaBeat
  @EnvironmentObject private var store: WatchStore
  @Environment(\.wristWidth) private var width

  var body: some View {
    let w = WristMetrics.cornerNinja(width)
    MovingNinja(pose: pose, width: w, move: store.move)
      .frame(width: w + 6, height: w * 0.62 + 6)
      .contentShape(Rectangle().inset(by: -10))
      .onTapGesture { store.salute() }
      .accessibilityHidden(true)
  }
}

/// A ninja that plays the store's last move into [pose] when it shows up
/// within a second of it (DECISIONS § R): the stop's wink, flap and seal;
/// the start's doze, eyes and brow; Keep going's amber to blue; the salute.
/// Reduce Motion: a cross-fade; Always-On: nothing moves.
struct MovingNinja: View {
  let pose: NinjaBeat
  let width: CGFloat
  var move: WristMove?

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.wristDim) private var dim
  @State private var shown: NinjaBeat?
  @State private var moving = false
  @State private var cue = NinjaCue.none
  @State private var played = 0

  var body: some View {
    let current = shown ?? pose
    WatchNinja(
      pose: current, width: width, badge: current == .wary ? "?" : nil, moving: moving && !dim, cue: cue
    )
    .id(current == .stamped ? 1 : 0)
    .transition(.opacity)
    .onAppear { play(move) }
    .onChange(of: move) { _, m in play(m) }
  }

  private func play(_ m: WristMove?) {
    guard let m, m.id != played, Date().timeIntervalSince(m.at) < 1 else { return }
    played = m.id
    guard !dim else { return }
    switch m.kind {
    case .stop where pose == .stamped:
      if reduceMotion {
        shown = .awake
        after(0.01) { withAnimation(.easeInOut(duration: 0.2)) { shown = nil } }
        return
      }
      // 80 ms the wink, 80 to 220 the flap shuts, then the seal lands.
      moving = false
      shown = .awake
      after(0.08) { shown = .wink }
      after(0.09) {
        moving = true
        shown = .doze
      }
      after(0.22) { shown = nil }
      after(0.7) { moving = false }
    case .start where pose == .awake:
      if reduceMotion {
        shown = .doze
        after(0.01) { withAnimation(.easeInOut(duration: 0.15)) { shown = nil } }
        return
      }
      // Doze, the eyes open at 120 ms, the brow up at 300.
      moving = false
      shown = .doze
      after(0.01) { moving = true }
      after(0.12) { shown = .crouch }
      after(0.3) { shown = nil }
      after(0.8) { moving = false }
    case .salute where pose == .awake || pose == .doze:
      guard !reduceMotion else { return }
      moving = true
      cue = NinjaCue(move: .salute, id: m.id)
      shown = .crouch
      after(0.05) { shown = nil }
      after(0.8) { moving = false }
    case .keepGoing where pose == .awake:
      shown = .wary
      after(0.01) { withAnimation(.easeInOut(duration: reduceMotion ? 0 : 0.2)) { shown = nil } }
    default:
      break
    }
  }

  private func after(_ seconds: Double, _ body: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: body)
  }
}

// MARK: - Buttons

/// How much of the bottom bar a corner button may take (D4). The toolbar
/// proposes each item less than it could have, so a label is measured
/// against the room the screen really leaves, in the text's own font.
enum CornerFit {
  /// The bottom bar's width on a screen [width] pt wide.
  static func bar(_ width: CGFloat) -> CGFloat { width - 2 * (width * 0.06).rounded() }

  /// A round corner button (an icon alone) and the gap between two.
  /// Measured on the watchOS 26 Simulator at 41 and 45 mm: a round toolbar
  /// button draws about 34 pt wide (its hit region is the system's), a
  /// labelled one its text plus about 16 pt, plus 12 for an icon.
  static let circle: CGFloat = 36
  /// The system time in the top corner ("10:09"), with its gap.
  static let systemTime: CGFloat = 46
  static let gap: CGFloat = 8
  /// A labelled button's insets, and an icon with its spacing.
  static let insets: CGFloat = 16
  static let icon: CGFloat = 12

  /// [text] in the labels' font (footnote, semibold, at the Dynamic Type
  /// size the app runs at).
  static func textWidth(_ text: String) -> CGFloat {
    let size = UIFont.preferredFont(forTextStyle: .footnote).pointSize
    let font = UIFont.systemFont(ofSize: size, weight: .semibold)
    return ceil((text as NSString).size(withAttributes: [.font: font]).width)
  }

  /// [text] in [style] (regular unless [weight]).
  static func width(_ text: String, _ style: UIFont.TextStyle, weight: UIFont.Weight = .regular) -> CGFloat {
    let font = UIFont.systemFont(ofSize: UIFont.preferredFont(forTextStyle: style).pointSize, weight: weight)
    return ceil((text as NSString).size(withAttributes: [.font: font]).width)
  }

  /// A labelled button's width on one line.
  static func labelled(_ text: String, icon: Bool) -> CGFloat {
    textWidth(text) + insets + (icon ? Self.icon : 0)
  }

  /// Whether [text] fits on one line in [budget].
  static func fits(_ text: String, icon: Bool, in budget: CGFloat) -> Bool {
    labelled(text, icon: icon) <= budget
  }
}

/// A labelled corner button's text (D4): footnote semibold, never truncated.
/// With an icon it falls back to the icon alone when the word won't fit in
/// [budget]; without one it wraps to two lines.
struct CornerLabel: View {
  let title: String
  var icon: String? = nil
  /// The width this button may take.
  var budget: CGFloat = .infinity

  var body: some View {
    let one = CornerFit.fits(title, icon: icon != nil, in: budget)
    Group {
      // The toolbar sizes each button to its label's ideal size: never a
      // fixed size here, or the label spills out of its button.
      if let icon {
        if one {
          Label(title, systemImage: icon).labelStyle(.titleAndIcon).lineLimit(1)
        } else {
          Image(systemName: icon)
        }
      } else if one {
        Text(verbatim: title).lineLimit(1)
      } else {
        Text(verbatim: title)
          .lineLimit(2)
          .minimumScaleFactor(0.85)
          .multilineTextAlignment(.leading)
      }
    }
    .font(.footnote.weight(.semibold))
    .accessibilityLabel(Text(verbatim: title))
  }
}

/// A full-width button in the content: the end of a scrolling screen (D3)
/// and the corner buttons stacked at the accessibility sizes (D5).
struct WristButton: View {
  enum Kind { case stop, neutral, running }

  let title: String
  var symbol: String? = nil
  var kind: Kind = .neutral
  var enabled = true
  let action: () -> Void
  @Environment(\.wristDim) private var dim

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        if let symbol { Image(systemName: symbol).imageScale(.small) }
        Text(verbatim: title).fixedSize(horizontal: false, vertical: true)
      }
      .multilineTextAlignment(.leading)
      .font(.body.weight(.semibold))
      .foregroundStyle(kind == .stop ? Color.white : Color.primary)
      .frame(maxWidth: .infinity, minHeight: 44)
    }
    .buttonStyle(.borderedProminent)
    .tint(fill)
    .disabled(!enabled)
    .opacity(dim ? 0.4 : (enabled ? 1 : 0.5))
  }

  private var fill: Color {
    switch kind {
    case .stop: WatchPalette.stop
    case .neutral: WatchPalette.neutral
    case .running: WatchPalette.running.opacity(0.35)
    }
  }
}

/// The draining ring of Cancel (D22): a white ring emptying over the window,
/// `xmark` inside; drawn full and still in Always-On (D24).
struct CancelRing: View {
  let until: Int64
  let length: Int64
  @Environment(\.wristDim) private var dim

  var body: some View {
    let end = Date(ms: until)
    ZStack {
      if dim {
        Circle().stroke(Color.white, lineWidth: 2.5)
      } else {
        ProgressView(
          timerInterval: end.addingTimeInterval(-TimeInterval(max(1, length)) / 1000)...end, countsDown: true,
          label: { EmptyView() }, currentValueLabel: { EmptyView() }
        )
        .progressViewStyle(.circular)
        .tint(.white)
      }
      Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
    }
    .frame(width: 30, height: 30)
  }
}

// MARK: - Status and lines

/// Where the change is, as the corner's short word (D50); VoiceOver reads the
/// long one.
struct StatusWords {
  let status: TimeStatus
  let words: WatchWords

  var icon: String {
    switch status {
    case .saved: "checkmark"
    case .waiting: "iphone.slash"
    case .opens: "iphone"
    case .onPhone: "wifi.slash"
    case .notRecorded: "exclamationmark.triangle"
    case .elsewhere: "arrow.triangle.2.circlepath"
    }
  }

  var short: String {
    switch status {
    case .saved: words.own("corner_saved")
    case .waiting: words.own("corner_waiting")
    case .opens: words.own("corner_on_iphone")
    case .onPhone: words.own("corner_syncs_online")
    case .notRecorded: words.own("status_not_recorded")
    case .elsewhere: words.phone("timer_stopped_elsewhere")
    }
  }

  var long: String {
    switch status {
    case .saved: words.own("status_saved")
    case .waiting: words.own("status_waiting")
    case .onPhone: words.own("status_on_phone")
    case .opens: words.own("status_opens")
    case .notRecorded: words.own("status_not_recorded")
    case .elsewhere: words.phone("timer_stopped_elsewhere")
    }
  }

  var tint: Color { status == .notRecorded ? WatchPalette.amber : .secondary }
}

/// "2 changes waiting for iPhone", while any are.
struct WaitingLine: View {
  let count: Int
  let words: WatchWords

  var body: some View {
    if count > 0 {
      Label {
        Text(verbatim: waitingText(count, words)).fixedSize(horizontal: false, vertical: true)
      } icon: {
        Image(systemName: "iphone.slash")
      }
      .font(.footnote)
      .foregroundStyle(.secondary)
    }
  }
}

func waitingText(_ count: Int, _ words: WatchWords) -> String {
  count == 1 ? words.own("change_waiting") : words.own("changes_waiting", ["count": "\(count)"])
}

/// Running's centre slot (D17, D18): the estimate bar with "2h 24m / 3h"
/// under it (the bar alone when the words don't fit), or "Task 2h 24m"
/// without an estimate, or nothing when the task had no time before.
struct EstimateCentre: View {
  let timer: RunningTimer
  @EnvironmentObject private var store: WatchStore
  @Environment(\.wristWidth) private var width

  /// The room between the two corner circles.
  private var room: CGFloat { CornerFit.bar(width) - 2 * (CornerFit.circle + CornerFit.gap) }

  var body: some View {
    let w = store.words
    let f = store.format
    let taskStart = Date(ms: timer.taskStart)
    let worked = Int(max(0, store.now - timer.taskStart) / 1000)
    Group {
      if let est = timer.estimate {
        // "2h 24m / 3h" under the bar while it fits, else the bar alone. The
        // toolbar proposes less than it has, so the words are measured.
        let words = "\(f.duration(worked)) / \(f.duration(est))"
        VStack(spacing: 3) {
          bar(taskStart, est)
          if CornerFit.width(words, .footnote) <= room {
            Text("\(MinutesText.text(taskStart)) / \(f.duration(est))")
              .font(.footnote).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
              .environment(\.layoutDirection, .leftToRight)
          }
        }
      } else if timer.workedSoFar > 0, CornerFit.width("\(w.phone("task")) \(f.duration(worked))", .footnote) <= room {
        Text("\(w.phone("task")) \(MinutesText.text(taskStart))")
          .font(.footnote).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spoken))
  }

  private func bar(_ taskStart: Date, _ est: Int) -> some View {
    ProgressView(
      timerInterval: taskStart...max(taskStart.addingTimeInterval(TimeInterval(est)), taskStart.addingTimeInterval(1)),
      countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() }
    )
    .progressViewStyle(.linear)
    .tint(WatchPalette.running)
    .frame(width: 56)
  }

  private var spoken: String {
    let w = store.words
    let f = store.format
    let worked = Int(max(0, store.now - timer.taskStart) / 1000)
    guard let est = timer.estimate else { return "\(w.phone("task")) \(f.duration(worked))" }
    if worked > est {
      return w.own("task_over", ["worked": f.duration(worked), "over": f.duration(worked - est)])
    }
    return WatchFormat.fill(
      w.phone("timer_task_of_estimate"), ["worked": f.duration(worked), "estimate": f.duration(est)])
  }
}

/// A task's or a client's name: hidden in Always-On (D10: never a name on a
/// dimmed screen), and marked privacy-sensitive for the system.
struct WristName: ViewModifier {
  @Environment(\.wristDim) private var dim

  func body(content: Content) -> some View {
    content.privacySensitive().redacted(reason: dim ? .privacy : [])
  }
}

extension View {
  func wristName() -> some View { modifier(WristName()) }

  /// A row of two lines or more: a rounded rectangle like watchOS's own list
  /// rows (radius 12), never the bordered style's default capsule.
  func rowButtonShape() -> some View { buttonBorderShape(.roundedRectangle(radius: 12)) }

  /// Every app screen: leading-aligned and full width, with the system's
  /// margins (D1, D8).
  func wristPage() -> some View {
    frame(maxWidth: .infinity, alignment: .leading).scenePadding(.horizontal)
  }
}

extension WatchStore {
  var words: WatchWords { engine.words }
  var format: WatchFormat { engine.format }
}
