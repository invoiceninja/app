import SwiftUI
import WidgetKit

/// The complication families (DECISIONS § Q): drawn by the widget extension,
/// and by the app's tests at every state.
enum FaceFamily: String, CaseIterable {
  case circular, corner, rectangular, inline
}

/// One complication or the Smart Stack card for a [FaceState]
/// (docs/watch-apps.md § Apple Watch app). The face is the most public
/// screen: a task's name only with Show names (`FaceState.name` is empty
/// otherwise), only on the rectangular card, never in Always-On; state is in
/// the glyph's shape and in words, never only colour. The glyph is the
/// outlined logo in full colour and the one-colour cut-out on a tinted face
/// or in Always-On (`WatchNinja`). Nothing on a face moves (D79).
struct FaceView: View {
  let state: FaceState
  let family: FaceFamily
  /// Always-On: minutes only, no names, nothing that moves.
  var dim = false
  /// The moment this face is drawn for: its timeline entry's date. The
  /// minutes are then fixed text (the timeline has an entry a minute while a
  /// timer runs, FaceProvider), which a face can fit: ticking text can't be
  /// scaled or measured (review U8). Nil: ticking system text.
  var at: Date? = nil

  var body: some View {
    Group {
      switch family {
      case .circular: circular
      case .corner: corner
      case .rectangular: rectangular
      case .inline: inline
      }
    }
    .environment(\.isLuminanceReduced, dim)
  }

  private var since: Date? { state.since.map { Date(ms: $0) } }
  private var running: Bool { state.kind == .running || state.kind == .stillOnIt || state.kind == .several }
  private var still: Bool { state.kind == .stillOnIt }

  private var pose: NinjaBeat {
    switch state.kind {
    case .running, .several: .awake
    case .stillOnIt: .wary
    case .stopped: .stamped
    case .idle, .none: .doze
    }
  }

  private var tint: Color { still ? WatchPalette.amber : WatchPalette.running }

  private var estimate: (start: Date, seconds: Int)? {
    guard state.kind == .running, let start = state.taskStart, let est = state.estimate, est > 0 else { return nil }
    return (Date(ms: start), est)
  }

  // MARK: Circular (D72)

  @ViewBuilder
  private var circular: some View {
    ZStack {
      AccessoryWidgetBackground()
      if let e = estimate {
        ring(e).progressViewStyle(.circular).tint(WatchPalette.running).widgetAccentable()
      } else if still {
        Circle().stroke(WatchPalette.amber, lineWidth: 4).padding(2).widgetAccentable()
      }
      GeometryReader { g in
      VStack(spacing: 0) {
        glyph(17)
        switch state.kind {
        case .running, .stillOnIt:
          if let since {
            // Inside the ring where the minutes sit, below the middle: about
            // 0.74 of the face's diameter (the 5 pt inset added back), "1h
            // 30m", else the hours (D72).
            circularMinutes(since, chord: (min(g.size.width, g.size.height) + 10) * 0.74)
              .foregroundStyle(tint)
              .widgetAccentable()
          }
        case .several:
          Text(verbatim: "×\(state.count)").font(.system(size: 12, weight: .bold, design: .rounded))
        case .stopped:
          Text(verbatim: WatchFormat().duration(state.stoppedSeconds ?? 0))
            .font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            .lineLimit(1).minimumScaleFactor(0.6)
        case .idle:
          Image(systemName: "play.fill").font(.system(size: 12, weight: .bold))
            .foregroundStyle(WatchPalette.running).widgetAccentable()
        case .none:
          EmptyView()
        }
      }
      .frame(width: g.size.width, height: g.size.height)
      }
      .padding(5)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spoken))
  }

  @ViewBuilder
  private func circularMinutes(_ since: Date, chord: CGFloat) -> some View {
    let font = Font.system(size: 9.5, weight: .bold, design: .rounded)
    if let at {
      let seconds = Int(max(0, at.timeIntervalSince(since)))
      ViewThatFits(in: .horizontal) {
        Text(verbatim: WatchFormat().duration(seconds)).font(font).fixedSize()
        Text(verbatim: WatchFormat().hours(seconds)).font(font).fixedSize()
      }
      .monospacedDigit()
      .frame(maxWidth: chord)
    } else {
      // Ticking text keeps its width whatever the scale: smaller, to fit.
      minutes(since).font(.system(size: 10, weight: .bold, design: .rounded)).frame(maxWidth: chord)
    }
  }

  // MARK: Corner (D73)

  @ViewBuilder
  private var corner: some View {
    glyph(24)
      .widgetLabel {
        switch state.kind {
        case .running:
          if let since {
            if let e = estimate {
              ring(e, label: minutes(since)).tint(WatchPalette.running)
            } else {
              minutes(since)
            }
          }
        case .stillOnIt:
          if let since {
            ProgressView(value: 1, label: { EmptyView() }, currentValueLabel: { minutes(since) })
              .tint(WatchPalette.amber)
          }
        case .several:
          if let since {
            Text("×\(state.count) · \(tick(since))")
          }
        case .stopped:
          Text(verbatim: WatchFormat().duration(state.stoppedSeconds ?? 0))
        case .idle:
          Text(verbatim: "\(state.label("today")) \(WatchFormat().duration(state.todaySeconds))")
        case .none:
          EmptyView()
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(verbatim: spoken))
  }

  // MARK: Rectangular, and the Smart Stack card (D74)

  @ViewBuilder
  private var rectangular: some View {
    HStack(spacing: 8) {
      ZStack {
        Circle().stroke(Color.white.opacity(0.2), lineWidth: 4)
        if let e = estimate {
          ring(e).progressViewStyle(.circular).tint(WatchPalette.running).widgetAccentable()
        } else if still {
          Circle().stroke(WatchPalette.amber, lineWidth: 4).widgetAccentable()
        } else if state.kind == .stopped {
          Circle().stroke(Color.gray, lineWidth: 4)
        }
        glyph(22)
      }
      .frame(width: 44, height: 44)
      VStack(alignment: .leading, spacing: 0) {
        lines
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spoken))
  }

  @ViewBuilder
  private var lines: some View {
    let f = WatchFormat()
    switch state.kind {
    case .running, .stillOnIt, .several:
      if let since { bigClock(since) }
      Group {
        if still {
          Text(verbatim: state.label("timer_still_on_it")).foregroundStyle(WatchPalette.amber).widgetAccentable()
        } else if state.kind == .several {
          Text(verbatim: WatchFormat.fill(state.label("timers_count"), ["count": "\(state.count)"]))
        } else {
          Text(verbatim: !dim && !state.name.isEmpty ? state.name : state.label("timer_running"))
            .privacySensitive(!state.name.isEmpty)
        }
      }
      .font(.system(size: 14, weight: .semibold))
      .lineLimit(1)
      Group {
        if state.kind == .several, let other = state.otherSince {
          let parts = WatchFormat.fill(state.label("more_timers"), ["count": "\(max(1, state.count - 1))"])
            .components(separatedBy: ":duration")
          Text("\(parts.first ?? "")\(tick(Date(ms: other)))\(parts.dropFirst().joined())")
        } else if state.waiting > 0 {
          Text(verbatim: state.label("status_waiting"))
        } else {
          today
        }
      }
      .font(.system(size: 13))
      .foregroundStyle(.secondary)
      .lineLimit(1)
    case .stopped:
      Text(verbatim: WatchFormat.fill(state.label("timer_stopped_at"), ["time": f.time(state.stoppedAt ?? state.asOf)]))
        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
      Text(verbatim: dim ? f.duration(state.stoppedSeconds ?? 0) : f.clock(state.stoppedSeconds ?? 0))
        .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
        .lineLimit(1).minimumScaleFactor(0.6)
      Group {
        if state.waiting > 0 { Text(verbatim: state.label("status_waiting")) } else { today }
      }
      .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
    case .idle:
      Text(verbatim: state.label("nothing_running"))
        .font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
      today.font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
      Text(verbatim: state.label("tap_to_start"))
        .font(.system(size: 13)).foregroundStyle(WatchPalette.running).lineLimit(1).widgetAccentable()
    case .none:
      Text(verbatim: state.label("app_name")).font(.system(size: 15, weight: .semibold)).lineLimit(1)
    }
  }

  private func bigClock(_ since: Date) -> some View {
    Group {
      if dim {
        minutes(since)
      } else {
        Text(timerInterval: since...since.addingTimeInterval(400 * 3600), countsDown: false)
      }
    }
    .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
    .foregroundStyle(tint)
    .lineLimit(1)
    .minimumScaleFactor(0.6)
    .widgetAccentable()
  }

  /// "Today 2h 51m": counting up with exactly one timer, else as written.
  private var today: Text {
    if let from = state.todayFrom {
      return Text("\(state.label("today")) \(tick(Date(ms: from)))")
    }
    return Text(verbatim: "\(state.label("today")) \(WatchFormat().duration(state.todaySeconds))")
  }

  // MARK: Inline (D75): one line, never a name.

  private var inline: some View {
    Group {
      switch state.kind {
      case .running:
        if let since {
          // Today goes before anything is cut.
          ViewThatFits(in: .horizontal) {
            Text("\(Image(systemName: "timer")) \(tick(since)) · \(today)")
            Text("\(Image(systemName: "timer")) \(tick(since))")
          }
        }
      case .stillOnIt:
        if let since {
          Text("\(state.label("timer_still_on_it")) · \(tick(since))")
        }
      case .several:
        if let since {
          Text("\(WatchFormat.fill(state.label("timers_count"), ["count": "\(state.count)"])) · \(tick(since))")
        }
      case .stopped:
        Text("\(Image(systemName: "checkmark")) \(WatchFormat.fill(state.label("stopped_row"), ["duration": WatchFormat().duration(state.stoppedSeconds ?? 0)]))")
      case .idle:
        Text(verbatim: "\(state.label("today")) \(WatchFormat().duration(state.todaySeconds))")
      case .none:
        Text(verbatim: state.label("app_name"))
      }
    }
    .accessibilityLabel(Text(verbatim: spoken))
  }

  // MARK: Parts

  /// "1h 24m", floored, never zero-padded (D9), in every language: a Text
  /// sets its format's locale to the environment's, so the style keeps its own.
  static let minutesFormat = PinnedDuration(base: WatchFormat.durationStyle)

  static func ticking(_ from: Date) -> Text {
    Text(.durationOffset(to: from), format: minutesFormat)
  }

  /// "1h 24m" since [from]: fixed text as of the entry's moment, else ticking.
  private func tick(_ from: Date) -> Text {
    guard let at else { return Self.ticking(from) }
    return Text(verbatim: WatchFormat().duration(Int(max(0, at.timeIntervalSince(from)))))
  }

  /// "1h 24m", as of the entry or ticking by the minute.
  private func minutes(_ since: Date) -> some View {
    tick(since)
      .monospacedDigit()
      .lineLimit(1)
      .minimumScaleFactor(0.7)
  }

  /// The task against its estimate, from its first worked second; full once
  /// over, with no colour change (D76).
  private func ring<L: View>(_ e: (start: Date, seconds: Int), label: L = EmptyView()) -> some View {
    ProgressView(
      timerInterval: e.start...max(e.start.addingTimeInterval(TimeInterval(e.seconds)), e.start.addingTimeInterval(1)),
      countsDown: false, label: { EmptyView() }, currentValueLabel: { label })
  }

  private func glyph(_ width: CGFloat) -> some View {
    WatchNinja(pose: pose, width: width, badge: still ? "?" : nil).widgetAccentable()
  }

  /// One hero for VoiceOver: what the face says, in words.
  private var spoken: String {
    let f = WatchFormat()
    switch state.kind {
    case .running, .several, .stillOnIt:
      let words = still ? state.label("timer_still_on_it") : state.label("timer_running")
      // Since, not a duration: a face may be read long after it was written.
      let session = since.map { WatchFormat.fill(state.label("timer_since"), ["time": f.time($0.ms)]) } ?? ""
      return [words, session, dim || family != .rectangular ? "" : state.name].filter { !$0.isEmpty }
        .joined(separator: ", ")
    case .stopped:
      return WatchFormat.fill(state.label("timer_stopped_at"), ["time": f.time(state.stoppedAt ?? state.asOf)])
    case .idle:
      return "\(state.label("nothing_running")), \(state.label("today")) \(f.duration(state.todaySeconds))"
    case .none:
      return state.label("app_name")
    }
  }
}

/// A duration format a Text can't re-localize: "1h 27m" in every language, as
/// the phone app's timer panel writes it (review). SwiftUI hands a Text's
/// format the environment's locale through `locale(_:)`; this one keeps its
/// own.
struct PinnedDuration: DiscreteFormatStyle {
  var base: Duration.UnitsFormatStyle

  func format(_ value: Duration) -> String { base.format(value) }
  func locale(_ locale: Locale) -> PinnedDuration { self }
  func discreteInput(before input: Duration) -> Duration? { base.discreteInput(before: input) }
  func discreteInput(after input: Duration) -> Duration? { base.discreteInput(after: input) }
}
