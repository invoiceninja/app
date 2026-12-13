import SwiftUI
import WidgetKit

/// The complication families (DESIGN.md § Complications): drawn by the widget
/// extension, and by the app's tests at every state.
enum FaceFamily: String, CaseIterable {
  case circular, corner, rectangular, inline
}

/// One complication or the Smart Stack card for a [FaceState] (docs/watch-apps.md
/// § Apple Watch app). The face is the most public screen: a task's name only
/// with Show names (`FaceState.name` is empty otherwise), never in
/// Always-On; state is in the glyph's shape and in words, never only colour.
struct FaceView: View {
  let state: FaceState
  let family: FaceFamily
  /// Always-On: minutes only, no names, nothing that moves.
  var dim = false

  var body: some View {
    switch family {
    case .circular: circular
    case .corner: corner
    case .rectangular: rectangular
    case .inline: inline
    }
  }

  private var since: Date? { state.since.map { Date(ms: $0) } }

  private var pose: NinjaBeat {
    switch state.kind {
    case .running, .several: .awake
    case .stillOnIt: .wary
    case .stopped: .stamped
    case .idle, .none: .doze
    }
  }

  private var tint: Color {
    switch state.kind {
    case .stillOnIt: WatchPalette.amber
    case .stopped: .secondary
    default: WatchPalette.running
    }
  }

  // MARK: Circular: the glyph, "1h 24m", the ring = Task of its estimate.

  @ViewBuilder
  private var circular: some View {
    ZStack {
      AccessoryWidgetBackground()
      if since != nil, state.kind == .running || state.kind == .stillOnIt,
        let start = state.taskStart, let est = state.estimate, est > 0
      {
        let taskStart = Date(ms: start)
        ProgressView(
          timerInterval: taskStart...max(taskStart.addingTimeInterval(TimeInterval(est)), taskStart.addingTimeInterval(1)),
          countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() }
        )
        .progressViewStyle(.circular)
        .tint(state.kind == .stillOnIt ? WatchPalette.amber : WatchPalette.running)
        .widgetAccentable()
        .accessibilityHidden(true)
      }
      VStack(spacing: 1) {
        glyph(width: 20)
        if state.kind == .several {
          Text(verbatim: "×\(state.count)").font(.system(size: 12, weight: .semibold))
        } else if let since, state.kind != .idle && state.kind != .none {
          minutes(since).font(.system(size: 10, weight: .semibold))
        } else if state.kind == .stopped, let s = state.stoppedSeconds {
          Text(verbatim: WatchFormat().duration(s)).font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
        }
      }
      .padding(4)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spoken))
  }

  // MARK: Corner: the ninja, the ring along the bezel, "1h 24m".

  @ViewBuilder
  private var corner: some View {
    glyph(width: 22)
      .widgetLabel {
        if let since, state.kind == .running || state.kind == .stillOnIt || state.kind == .several {
          if let start = state.taskStart, let est = state.estimate, est > 0, state.kind != .several {
            let taskStart = Date(ms: start)
            ProgressView(
              timerInterval: taskStart...max(taskStart.addingTimeInterval(TimeInterval(est)), taskStart.addingTimeInterval(1)),
              countsDown: false, label: { EmptyView() }, currentValueLabel: { minutes(since) })
            .tint(tint)
          } else {
            minutes(since)
          }
        } else if state.kind == .stopped {
          Text(verbatim: "✓")
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(verbatim: spoken))
  }

  // MARK: Rectangular (and the Smart Stack card)

  @ViewBuilder
  private var rectangular: some View {
    VStack(alignment: .leading, spacing: 1) {
      HStack(spacing: 4) {
        glyph(width: 16)
        Text(verbatim: heading.uppercased())
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(tint)
          .lineLimit(1)
          .widgetAccentable()
      }
      big
      footnote
        .font(.system(size: 13))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .privacySensitive(!state.name.isEmpty)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spoken))
  }

  @ViewBuilder
  private var big: some View {
    switch state.kind {
    case .running, .stillOnIt, .several:
      if let since {
        if dim {
          minutes(since).font(.system(size: 22, weight: .semibold).monospacedDigit())
            .foregroundStyle(tint)
        } else {
          Text(timerInterval: since...since.addingTimeInterval(400 * 3600), countsDown: false)
            .font(.system(size: 22, weight: .semibold).monospacedDigit())
            .foregroundStyle(tint)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
      }
    case .stopped:
      Text(verbatim: dim ? WatchFormat().duration(state.stoppedSeconds ?? 0) : WatchFormat().clock(state.stoppedSeconds ?? 0))
        .font(.system(size: 22, weight: .semibold).monospacedDigit())
        .foregroundStyle(.secondary)
    case .idle, .none:
      Text(verbatim: state.label("nothing_running"))
        .font(.system(size: 17, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
  }

  private var heading: String {
    let f = WatchFormat()
    switch state.kind {
    case .running:
      let s = since.map { WatchFormat.fill(state.label("timer_since"), ["time": f.time($0.ms)]) } ?? ""
      return "\(state.label("timer")) · \(s)"
    case .stillOnIt: return state.label("timer_still_on_it")
    case .several: return WatchFormat.fill(state.label("timers_count"), ["count": "\(state.count)"])
    case .stopped:
      return WatchFormat.fill(state.label("timer_stopped_at"), ["time": f.time(state.stoppedAt ?? state.asOf)])
    case .idle, .none: return state.label("timer")
    }
  }

  /// The line under the clock. Every figure in it ticks as system text (or
  /// is fixed), so a face written minutes ago still reads right and the app
  /// never reloads the complications only for the time.
  @ViewBuilder
  private var footnote: some View {
    let f = WatchFormat()
    switch state.kind {
    case .running:
      if !dim && !state.name.isEmpty {
        Text(verbatim: state.name)
      } else if let start = state.taskStart {
        Text("\(state.label("task")) \(Self.ticking(Date(ms: start))) · \(today)")
      } else {
        today
      }
    case .stillOnIt:
      Text(verbatim: since.map { WatchFormat.fill(state.label("timer_since"), ["time": f.time($0.ms)]) } ?? "")
    case .several:
      if let other = state.otherSince {
        let parts = WatchFormat.fill(state.label("more_timers"), ["count": "\(max(1, state.count - 1))"])
          .components(separatedBy: ":duration")
        Text("\(parts.first ?? "")\(Self.ticking(Date(ms: other)))\(parts.dropFirst().joined())")
      } else {
        today
      }
    case .stopped:
      if state.waiting > 0 { Text(verbatim: state.label("status_waiting")) } else { today }
    case .idle, .none:
      today
    }
  }

  /// "Today 2h 51m": counting up with exactly one timer, else as written.
  private var today: Text {
    if let from = state.todayFrom {
      return Text("\(state.label("today")) \(Self.ticking(Date(ms: from)))")
    }
    return Text(verbatim: "\(state.label("today")) \(WatchFormat().duration(state.todaySeconds))")
  }

  static func ticking(_ from: Date) -> Text {
    Text(.durationOffset(to: from), format: minutesFormat)
  }

  // MARK: Inline: minutes only, never a name.

  private var inline: some View {
    Group {
      switch state.kind {
      case .running, .several:
        if let since {
          let prefix = state.kind == .several
            ? WatchFormat.fill(state.label("timers_count"), ["count": "\(state.count)"]) : state.label("timer")
          Text("\(prefix) \(Text(.durationOffset(to: since), format: Self.minutesFormat))")
        }
      case .stillOnIt:
        Text(verbatim: state.label("timer_still_on_it"))
      case .stopped:
        Text(verbatim: WatchFormat.fill(state.label("stopped_duration"), ["duration": WatchFormat().duration(state.stoppedSeconds ?? 0)]))
      case .idle, .none:
        Text(verbatim: "\(state.label("today")) \(WatchFormat().duration(state.todaySeconds))")
      }
    }
    .accessibilityLabel(Text(verbatim: spoken))
  }

  // MARK: Parts

  static let minutesFormat = Duration.UnitsFormatStyle(
    allowedUnits: [.hours, .minutes], width: .narrow, fractionalPart: .hide(rounded: .down))

  /// "1h 24m" ticking by the minute (system text: no timeline entries).
  private func minutes(_ since: Date) -> some View {
    Text(.durationOffset(to: since), format: Self.minutesFormat)
      .monospacedDigit()
      .lineLimit(1)
      .minimumScaleFactor(0.7)
  }

  @ViewBuilder
  private func glyph(width: CGFloat) -> some View {
    if state.kind == .stopped && family == .circular {
      // At circular size the stopped state is the ✓ alone (N3).
      Image(systemName: "checkmark.square.fill")
        .font(.system(size: width * 0.8, weight: .bold))
        .foregroundStyle(WatchPalette.green)
        .widgetAccentable()
    } else {
      NinjaView(pose: pose, width: width, badge: state.kind == .stillOnIt ? "?" : nil)
        .widgetAccentable()
    }
  }

  /// One hero for VoiceOver: what the face says, in words.
  private var spoken: String {
    let f = WatchFormat()
    switch state.kind {
    case .running, .several, .stillOnIt:
      let words = state.kind == .stillOnIt ? state.label("timer_still_on_it") : state.label("timer_running")
      // Since, not a duration: a face may be read long after it was written.
      let session = since.map { WatchFormat.fill(state.label("timer_since"), ["time": f.time($0.ms)]) } ?? ""
      return [words, session, dim ? "" : state.name].filter { !$0.isEmpty }.joined(separator: ", ")
    case .stopped:
      return WatchFormat.fill(state.label("timer_stopped_at"), ["time": f.time(state.stoppedAt ?? state.asOf)])
    case .idle, .none:
      return "\(state.label("nothing_running")), \(state.label("today")) \(f.duration(state.todaySeconds))"
    }
  }
}
