import SwiftUI
import WatchKit

/// The pieces every screen shares. Secondary text uses the system styles and
/// never goes below `.footnote` (DESIGN.md § Text sizes), so it scales with
/// Dynamic Type.

/// The session clock: seconds ticking while the screen is on (system text,
/// no app frames); "1h 24m" in Always-On, never "1:24".
struct SessionClock: View {
  let since: Date
  var color: Color = WatchPalette.running
  /// 40 pt at 45 mm and up, 36 on the smaller screens (DESIGN.md: 46 / 40);
  /// it scales down to fit either way.
  var size: CGFloat = WKInterfaceDevice.current().screenBounds.width >= 198 ? 40 : 36
  @Environment(\.isLuminanceReduced) private var dim

  var body: some View {
    Group {
      if dim {
        MinutesText(since: since)
      } else {
        Text(timerInterval: since...since.addingTimeInterval(400 * 3600), countsDown: false)
      }
    }
    .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
    .foregroundStyle(color)
    .lineLimit(1)
    .minimumScaleFactor(0.5)
    .accessibilityHidden(true)
  }
}

/// "1h 24m", ticking by the minute.
struct MinutesText: View {
  let since: Date

  var body: some View { Self.text(since).monospacedDigit() }

  static func text(_ since: Date) -> Text {
    Text(.durationOffset(to: since), format: FaceView.minutesFormat)
  }
}

/// A full-width button of the wrist's three kinds (D19).
struct WristButton: View {
  enum Kind { case stop, neutral, running }

  let title: String
  var symbol: String? = nil
  var kind: Kind = .neutral
  var enabled = true
  let action: () -> Void
  @Environment(\.isLuminanceReduced) private var dim

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        if let symbol { Image(systemName: symbol).imageScale(.small) }
        Text(verbatim: title).lineLimit(2).minimumScaleFactor(0.8)
      }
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

/// Where the change is, in its own box: Saved to Invoice Ninja, Waiting for
/// iPhone, On iPhone · syncs online, Syncs when Invoice Ninja opens on iPhone.
struct StatusBox: View {
  let status: TimeStatus
  let words: WatchWords

  var body: some View {
    Label {
      Text(verbatim: text).font(.footnote).fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(systemName: symbol).font(.footnote)
    }
    .foregroundStyle(status == .notRecorded ? WatchPalette.amber : .secondary)
    .padding(.horizontal, 8)
    .padding(.vertical, 4)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 8).fill(WatchPalette.card))
    .accessibilityElement(children: .combine)
  }

  private var text: String {
    switch status {
    case .saved: words.own("status_saved")
    case .waiting: words.own("status_waiting")
    case .onPhone: words.own("status_on_phone")
    case .opens: words.own("status_opens")
    case .notRecorded: words.own("status_not_recorded")
    case .elsewhere: words.phone("timer_stopped_elsewhere")
    }
  }

  private var symbol: String {
    switch status {
    case .saved: "checkmark"
    case .waiting: "iphone.slash"
    case .onPhone: "wifi.slash"
    case .opens: "iphone"
    case .notRecorded: "exclamationmark.triangle"
    case .elsewhere: "arrow.triangle.2.circlepath"
    }
  }
}

/// "2 changes waiting for iPhone", while any are.
struct WaitingLine: View {
  let count: Int
  let words: WatchWords

  var body: some View {
    if count > 0 {
      Label {
        Text(verbatim: count == 1 ? words.own("change_waiting") : words.own("changes_waiting", ["count": "\(count)"]))
      } icon: {
        Image(systemName: "iphone.slash")
      }
      .font(.footnote)
      .foregroundStyle(.secondary)
    }
  }
}

/// "Task 2h 31m of 3h est." with its bar, ticking by the minute; over the
/// estimate the bar is full and the line says how far over (never amber).
struct TaskLine: View {
  let timer: RunningTimer
  let words: WatchWords
  let format: WatchFormat
  let now: Int64

  var body: some View {
    let taskStart = Date(ms: timer.taskStart)
    VStack(alignment: .leading, spacing: 2) {
      if let est = timer.estimate {
        ProgressView(
          timerInterval: taskStart...max(taskStart.addingTimeInterval(TimeInterval(est)), taskStart.addingTimeInterval(1)),
          countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() }
        )
        .progressViewStyle(.linear)
        .tint(WatchPalette.running)
        .accessibilityHidden(true)
      }
      ViewThatFits(in: .horizontal) {
        line.font(.footnote)
        EmptyView()
      }
      .foregroundStyle(.secondary)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spoken))
  }

  @ViewBuilder
  private var line: some View {
    let worked = Int(max(0, now - timer.taskStart) / 1000)
    let taskStart = Date(ms: timer.taskStart)
    if let est = timer.estimate {
      if worked > est {
        Text(verbatim: words.own("task_over", ["worked": format.duration(worked), "over": format.duration(worked - est)]))
      } else {
        let parts = words.phone("timer_task_of_estimate").components(separatedBy: ":worked")
        let after = WatchFormat.fill(parts.dropFirst().joined(), ["estimate": format.duration(est)])
        Text("\(parts.first ?? "")\(MinutesText.text(taskStart))\(after)")
          .lineLimit(1)
      }
    } else {
      Text("\(words.phone("task")) \(MinutesText.text(taskStart))").lineLimit(1)
    }
  }

  private var spoken: String {
    let worked = Int(max(0, now - timer.taskStart) / 1000)
    guard let est = timer.estimate else { return "\(words.phone("task")) \(format.duration(worked))" }
    return WatchFormat.fill(
      words.phone("timer_task_of_estimate"), ["worked": format.duration(worked), "estimate": format.duration(est)])
  }
}

/// The ninja for a screen: its own 44 pt tap area (the salute).
struct NinjaHero: View {
  let pose: NinjaBeat
  var width: CGFloat = 32
  var badge: String? = nil
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    let stage = store.stage
    // The stage's pose only while it is about this state's picture.
    let shown = stage.cue.move != nil && Self.family(stage.pose) == Self.family(pose) ? stage.pose : pose
    NinjaView(pose: shown, width: width, badge: badge, moving: stage.moving, cue: stage.cue)
      // Its own 44 pt tap area (the salute), without taking 44 pt of height
      // from the clock on a 41 mm screen.
      .frame(width: max(width, 44) - 14)
      .contentShape(Rectangle().inset(by: -7))
      .onTapGesture { store.salute() }
      .accessibilityHidden(true)
  }

  /// Poses that belong to one state's picture: a move into it, or it.
  private static func family(_ pose: NinjaBeat) -> Int {
    switch pose {
    case .stamped, .wink, .exhale: 2
    case .doze: 0
    case .wary: 3
    default: 1
    }
  }
}

/// A task's or a client's name: hidden in Always-On (DESIGN.md: never a name
/// on a dimmed screen), and marked privacy-sensitive for the system.
struct WristName: ViewModifier {
  @Environment(\.isLuminanceReduced) private var dim

  func body(content: Content) -> some View {
    content.privacySensitive().redacted(reason: dim ? .privacy : [])
  }
}

extension View {
  func wristName() -> some View { modifier(WristName()) }

  /// A row of two lines or more (a start row, a booked answer, Stopped
  /// earlier?): a rounded rectangle like watchOS's own list rows and the
  /// cards (radius 12), never the bordered style's default capsule, which
  /// makes a tall pill with the text against its curved ends. This platter
  /// brings its own insets (about 17 pt above and below, 14 pt at the sides),
  /// so a label adds none. A single-line button keeps the capsule: the
  /// full-width actions (`WristButton`, Stop, Undo, Change end time) and the
  /// chips, which would lose text size to the wider insets.
  func rowButtonShape() -> some View { buttonBorderShape(.roundedRectangle(radius: 12)) }
}

extension WatchStore {
  var words: WatchWords { engine.words }
  var format: WatchFormat { engine.format }
}
