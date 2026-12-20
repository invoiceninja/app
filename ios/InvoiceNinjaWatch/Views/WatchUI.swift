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
  /// The page's side margin, as the system's (12 / 13 / 14 pt at 41 / 45 /
  /// 49 mm).
  static func margin(_ width: CGFloat) -> CGFloat { (width * 0.068).rounded() }
  /// How far a card reaches past the margin: to 3 pt from the edge.
  static func cardBleed(_ width: CGFloat) -> CGFloat { max(0, margin(width) - 3) }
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
  /// The page's direction: the digits run left to right, but the clock sits
  /// at the leading edge, the right in Arabic (D2).
  @Environment(\.layoutDirection) private var direction

  var body: some View {
    Group {
      if direction == .rightToLeft {
        // A ticking Text fills its frame and draws from the left whatever its
        // alignment, so here it takes its own width, the largest of these
        // sizes that fits, and sits at the right (review U15).
        ViewThatFits(in: .horizontal) {
          ForEach([1.0, 0.9, 0.8, 0.7, 0.6, 0.5] as [CGFloat], id: \.self) { k in
            clock.font(font(size * k)).fixedSize()
          }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
      } else {
        clock.font(font(size))
          .minimumScaleFactor(0.5)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .foregroundStyle(color)
    .lineLimit(1)
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityHidden(true)
  }

  @ViewBuilder
  private var clock: some View {
    if dim {
      MinutesText(since: since)
    } else {
      Text(timerInterval: since...since.addingTimeInterval(400 * 3600), countsDown: false)
    }
  }

  private func font(_ size: CGFloat) -> Font {
    .system(size: size, weight: dim ? .medium : .semibold, design: .rounded).monospacedDigit()
  }
}

/// A stopped session's frozen clock: the running clock's font, size and
/// place, in white (D49). "1h 24m" in Always-On.
struct FrozenClock: View {
  let seconds: Int
  var size: CGFloat
  @Environment(\.wristDim) private var dim
  @Environment(\.layoutDirection) private var direction
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    Text(verbatim: dim ? store.format.duration(seconds) : store.format.clock(seconds))
      .font(.system(size: size, weight: dim ? .medium : .semibold, design: .rounded).monospacedDigit())
      .foregroundStyle(.primary)
      .lineLimit(1)
      .minimumScaleFactor(0.5)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: direction == .rightToLeft ? .trailing : .leading)
      .environment(\.layoutDirection, .leftToRight)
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

  /// The room beside the ninja, short of the system time with a 6 pt gap
  /// (review U11).
  private var room: CGFloat { Self.room(width) }

  static func room(_ width: CGFloat) -> CGFloat {
    // The glyph's frame is 6 pt wider than the ninja (CornerGlyph).
    CornerFit.bar(width) - CornerFit.systemTime(width) - 6 - (WristMetrics.cornerNinja(width) + 6) - 5
  }

  /// Whether [text] shows in the corner at all (with no icon).
  static func holds(_ text: String, width: CGFloat) -> Bool {
    CornerFit.width(text, .footnote, weight: .medium, digits: true) <= room(width)
  }

  var body: some View {
    let iconWidth: CGFloat = icon == nil ? 0 : CornerFit.width("M", .footnote, weight: .medium) + 3
    // As drawn: medium, with monospaced digits.
    let fits = { (text: String, withIcon: Bool) in
      CornerFit.width(text, .footnote, weight: .medium, digits: true) + (withIcon ? iconWidth : 0) <= room
    }
    // Each word with its icon, then the word alone, then the icon.
    let withIcon = texts.firstIndex { fits($0.1, true) }
    let alone = icon == nil ? nil : texts.firstIndex { fits($0.1, false) }
    HStack(spacing: 5) {
      CornerGlyph(pose: pose)
      if !type.stacksCorners {
        if let withIcon {
          line(texts[withIcon].0, icon: icon)
        } else if let alone {
          line(texts[alone].0, icon: nil)
        } else if let icon {
          Image(systemName: icon).font(.footnote.weight(.medium)).foregroundStyle(tint)
        }
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spoken))
  }

  private func line(_ text: Text, icon: String?) -> some View {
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
  /// labelled one (CornerPillStyle) its text plus 24 pt, plus 16 for an icon.
  static let circle: CGFloat = 36

  /// The system time in the top corner at its widest ("88:88"), in the
  /// system's size for this screen.
  static func systemTime(_ width: CGFloat) -> CGFloat {
    let font = UIFont.monospacedDigitSystemFont(ofSize: (width * 0.085).rounded(), weight: .semibold)
    return ceil(("88:88" as NSString).size(withAttributes: [.font: font]).width)
  }
  static let gap: CGFloat = 8
  /// A labelled button's insets, and an icon with its spacing.
  static let insets: CGFloat = 24
  static let icon: CGFloat = 16

  /// [text] in the labels' font (footnote, semibold, at the Dynamic Type
  /// size the app runs at).
  static func textWidth(_ text: String) -> CGFloat {
    let size = UIFont.preferredFont(forTextStyle: .footnote).pointSize
    let font = UIFont.systemFont(ofSize: size, weight: .semibold)
    return ceil((text as NSString).size(withAttributes: [.font: font]).width)
  }

  /// [text] in [style] (regular unless [weight]).
  static func width(
    _ text: String, _ style: UIFont.TextStyle, weight: UIFont.Weight = .regular, digits: Bool = false
  ) -> CGFloat {
    let size = UIFont.preferredFont(forTextStyle: style).pointSize
    let font = digits
      ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight)
    return ceil((text as NSString).size(withAttributes: [.font: font]).width)
  }

  /// A labelled button's width on one line.
  static func labelled(_ text: String, icon: Bool) -> CGFloat {
    textWidth(text) + insets + (icon ? Self.icon : 0)
  }

  /// The width [text] takes on two balanced lines, at most [budget] less the
  /// insets: never wider than it needs, so it leaves its neighbour room.
  static func twoLines(_ text: String, in budget: CGFloat) -> CGFloat {
    let font = UIFont.systemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .semibold)
    func w(_ s: String) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: font]).width) }
    let widest = text.split(separator: " ").map { w(String($0)) }.max() ?? 0
    let half = ceil(w(text) / 2) + 8
    return max(30, min(max(widest, half), budget - insets))
  }

  /// Whether [text] fits on one line in [budget].
  static func fits(_ text: String, icon: Bool, in budget: CGFloat) -> Bool {
    labelled(text, icon: icon) <= budget
  }
}

/// A labelled corner button's text (D4): footnote semibold, never cut. One
/// line while it fits [budget], then one line a little scaled, then two
/// lines; with an icon, the icon alone once the word won't fit on a line.
struct CornerLabel: View {
  let title: String
  var icon: String? = nil
  /// The width this button may take.
  var budget: CGFloat = .infinity

  var body: some View {
    let one = CornerFit.fits(title, icon: icon != nil, in: budget)
    let scaled = CornerFit.fits(title, icon: icon != nil, in: budget / 0.85)
    Group {
      if let icon {
        if one || scaled {
          Label(title, systemImage: icon).labelStyle(.titleAndIcon).lineLimit(1).minimumScaleFactor(0.85)
        } else {
          Image(systemName: icon)
        }
      } else if one || scaled {
        Text(verbatim: title).lineLimit(1).minimumScaleFactor(0.85)
      } else {
        Text(verbatim: title)
          .lineLimit(2)
          .multilineTextAlignment(.leading)
          .frame(width: CornerFit.twoLines(title, in: budget), alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .font(.footnote.weight(.semibold))
    .accessibilityLabel(Text(verbatim: title))
  }
}

/// A labelled corner button (Wrong task?, Keep going, Undo, Stop with its
/// word; review U2): a rounded rectangle that grows with its label, at least
/// the height of the round corner buttons, its words never cut.
struct CornerPillStyle: ButtonStyle {
  var fill: Color = WatchPalette.neutral
  var ink: Color = .white

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .foregroundStyle(ink)
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .frame(minHeight: CornerFit.circle)
      .background(RoundedRectangle(cornerRadius: 12).fill(fill.opacity(configuration.isPressed ? 0.7 : 1)))
      .contentShape(RoundedRectangle(cornerRadius: 12))
  }
}

/// A card row (review U3): the whole card is the target, 10 pt by 8 pt
/// inside a 12 pt rounded fill that reaches to 3 pt from the screen's edge,
/// past the page's margin, so a name has the width the screen has.
struct CardButtonStyle: ButtonStyle {
  var fill: Color = WatchPalette.row

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .frame(maxWidth: .infinity, alignment: .leading)
      .cardFill(fill.opacity(configuration.isPressed ? 0.7 : 1))
      .contentShape(RoundedRectangle(cornerRadius: 12))
  }
}

/// The card's fill and its reach past the page margin.
private struct CardFill: ViewModifier {
  let fill: Color
  @Environment(\.wristWidth) private var width

  func body(content: Content) -> some View {
    content
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background(RoundedRectangle(cornerRadius: 12).fill(fill))
      .padding(.horizontal, -WristMetrics.cardBleed(width))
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

/// The draining ring of Cancel (D22): a thin white ring (2.5 pt) emptying
/// over the window, `xmark` inside; drawn full and still in Always-On (D24).
/// It draws its own frames, at 15 a second, for those 10 seconds only.
struct CancelRing: View {
  let until: Int64
  let length: Int64
  @Environment(\.wristDim) private var dim

  var body: some View {
    ZStack {
      if dim {
        ring(1)
      } else {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: false)) { context in
          let left = Double(until - context.date.ms) / Double(max(1, length))
          ring(min(1, max(0, left)))
        }
      }
      Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
    }
    .frame(width: 30, height: 30)
  }

  private func ring(_ fraction: Double) -> some View {
    Circle()
      .trim(from: 0, to: fraction)
      .stroke(Color.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
      .rotationEffect(.degrees(-90))
      .frame(width: 28, height: 28)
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
  @Environment(\.wristDim) private var dim

  var body: some View {
    let taskStart = Date(ms: timer.taskStart)
    let fits = Self.wordsFit(timer, words: store.words, format: store.format, now: store.now, width: width)
    Group {
      if let est = timer.estimate {
        VStack(spacing: 3) {
          bar(taskStart, est)
          if fits { Self.words(timer, words: store.words, format: store.format) }
        }
      } else if fits {
        Self.words(timer, words: store.words, format: store.format)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spoken))
    // Words that don't fit here are drawn, and read, with the hero
    // (RunningPage.spoken): the bar alone says nothing more.
    .accessibilityHidden(!fits)
  }

  /// The room between the two corner circles.
  static func room(_ width: CGFloat) -> CGFloat { CornerFit.bar(width) - 2 * CornerFit.circle - 3 * CornerFit.gap }

  /// Whether the words fit under the bar, decided from the widest they can
  /// be this hour ("2h 88m / 3h"), so they never come and go with the
  /// minutes (review U9). When they don't, the page shows them under the
  /// client instead.
  static func wordsFit(_ timer: RunningTimer, words: WatchWords, format: WatchFormat, now: Int64, width: CGFloat) -> Bool {
    let worked = Int(max(0, now - timer.taskStart) / 1000)
    let widest = "\(worked / 3600)h 88m"
    let text: String
    if let est = timer.estimate {
      text = "\(widest) / \(format.duration(est))"
    } else if timer.workedSoFar > 0 {
      // Alone between the circles it ran into Stop on the larger watches:
      // "Task 2h 24m" always goes under the client.
      return false
    } else {
      return true
    }
    // 6 pt clear of each circle: on screen the room is the space between the
    // two corner items, and the words are centred in it.
    return CornerFit.width(text, .footnote, digits: true) <= room(width) - 12
  }

  /// "2h 24m / 3h" (over the estimate too: "3h 12m / 3h"), or "Task 2h 24m";
  /// nothing for a task with no time before this session (D18).
  @ViewBuilder
  static func words(_ timer: RunningTimer, words: WatchWords, format: WatchFormat) -> some View {
    let taskStart = Date(ms: timer.taskStart)
    if let est = timer.estimate {
      Text("\(MinutesText.text(taskStart)) / \(format.duration(est))")
        .font(.footnote).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
        .environment(\.layoutDirection, .leftToRight)
    } else if timer.workedSoFar > 0 {
      Text("\(words.phone("task")) \(MinutesText.text(taskStart))")
        .font(.footnote).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
    }
  }

  private func bar(_ taskStart: Date, _ est: Int) -> some View {
    ProgressView(
      timerInterval: taskStart...max(taskStart.addingTimeInterval(TimeInterval(est)), taskStart.addingTimeInterval(1)),
      countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() }
    )
    .progressViewStyle(.linear)
    .tint(WatchPalette.running)
    .frame(width: 56)
    .opacity(dim ? 0.5 : 1)
  }

  private var spoken: String { Self.spoken(timer, words: store.words, format: store.format, now: store.now) }

  /// The task's time for VoiceOver, its durations in words (F9).
  static func spoken(_ timer: RunningTimer, words w: WatchWords, format f: WatchFormat, now: Int64) -> String {
    let worked = Int(max(0, now - timer.taskStart) / 1000)
    guard let est = timer.estimate else { return "\(w.phone("task")) \(f.spoken(worked))" }
    if worked > est {
      return w.own("task_over", ["worked": f.spoken(worked), "over": f.spoken(worked - est)])
    }
    return WatchFormat.fill(
      w.phone("timer_task_of_estimate"), ["worked": f.spoken(worked), "estimate": f.spoken(est)])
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

  /// A card's fill, 10 pt by 8 pt inside, reaching to 3 pt from the screen's
  /// edge (CardButtonStyle).
  func cardFill(_ fill: Color = WatchPalette.row) -> some View { modifier(CardFill(fill: fill)) }

  /// Every app screen: leading-aligned and full width, with the page margin
  /// (D1, D8), the system's own width, so a card can reach past it.
  func wristPage() -> some View { modifier(WristPage()) }
}

private struct WristPage: ViewModifier {
  @Environment(\.wristWidth) private var width

  func body(content: Content) -> some View {
    content.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, WristMetrics.margin(width))
  }
}

extension WatchStore {
  var words: WatchWords { engine.words }
  var format: WatchFormat { engine.format }
}
