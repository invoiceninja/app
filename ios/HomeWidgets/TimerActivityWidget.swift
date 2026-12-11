#if os(iOS)
  import ActivityKit
  import AppIntents
  import SwiftUI
  import WidgetKit

  // The Live Activity's look (docs/timer-everywhere.md; the boards in
  // ~/.claude/plans/timer-everywhere-design/png): the Lock Screen card (also
  // StandBy, drawn at 2×, and the banner), the Island's compact, minimal and
  // expanded views, and the small view the watch's Smart Stack and CarPlay
  // show. Extension-only. Every view takes the still path (`ninjaStill`): a
  // change is a clean cut, never the system's default cross-fade.

  @available(iOS 17.0, *)
  func timerActivityConfiguration() -> some WidgetConfiguration {
    ActivityConfiguration(for: TimerActivityAttributes.self) { context in
      TimerActivityCard(face: TimerFace(context))
    } dynamicIsland: { context in
      let face = TimerFace(context)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          NinjaView(pose: face.pose, width: 34, badge: face.badge, moving: face.moving, cue: face.cue)
            .padding(.leading, 6)
            .padding(.top, 6)
        }
        DynamicIslandExpandedRegion(.trailing) {
          face.todayText
            .font(.system(size: 13, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.trailing, 6)
            .padding(.top, 6)
        }
        DynamicIslandExpandedRegion(.bottom) {
          TimerExpandedBody(face: face).padding(.horizontal, 6).padding(.bottom, 8)
        }
      } compactLeading: {
        NinjaView(pose: face.pose, width: 24, badge: face.badge, moving: face.moving, cue: face.cue)
          .padding(.leading, 2)
      } compactTrailing: {
        if let row = face.primary {
          TimerClock(row: row, size: 15, color: face.clockColor(dark: true))
            .frame(maxWidth: 66)
        }
      } minimal: {
        TimerMinimal(face: face)
      }
      .widgetURL(face.url)
      .keylineTint(WidgetColor.brand)
    }
  }

  /// On iOS 18 also offered to the watch's Smart Stack and CarPlay, which
  /// show the `.small` view.
  @available(iOS 17.0, *)
  struct TimerLiveActivity: Widget {
    var body: some WidgetConfiguration { timerActivityConfiguration().smallWhereAvailable() }
  }

  extension WidgetConfiguration {
    /// `.small` from iOS 18 (SE-0360: an opaque result may differ by
    /// availability).
    func smallWhereAvailable() -> some WidgetConfiguration {
      if #available(iOS 18.0, *) {
        return supplementalActivityFamilies([.small])
      } else {
        return self
      }
    }
  }

  // MARK: - What the views agree on

  @available(iOS 17.0, *)
  struct TimerFace {
    typealias Row = TimerActivityState.Row

    enum Mode {
      case running(Row)
      case many([Row])
      case asking(Row)
      case summary(Row)
    }

    let state: TimerActivityState
    let userId: String
    let mode: Mode

    init(_ context: ActivityViewContext<TimerActivityAttributes>) {
      self.init(state: context.state, userId: context.attributes.userId, isStale: context.isStale)
    }

    init(state: TimerActivityState, userId: String, isStale: Bool) {
      self.state = state
      self.userId = userId
      let running = state.running
      if running.isEmpty {
        mode = .summary(state.rows.last ?? Self.nothing)
      } else if let ask = state.askingRow,
        isStale || (ask.stillOnItAt.map { $0 <= state.asOf } ?? false)
      {
        // At staleDate the system re-renders with no code running: a cut to
        // the question.
        mode = .asking(ask)
      } else if state.rows.count >= 2 {
        mode = .many(state.rows)
      } else {
        mode = .running(running[0])
      }
    }

    /// Never drawn: a state always has a row (`TimerActivityState.make`).
    private static let nothing = Row(
      companyId: "", taskId: "", title: "", subtitle: "", company: "", since: .distantPast,
      taskStart: .distantPast, estimate: nil, canStop: false, inForm: false, stillOnItAt: nil,
      stoppedAt: .distantPast, frozenAt: .distantPast, sync: nil)

    /// The row the compact clock and the card's tap are about.
    var primary: Row? {
      switch mode {
      case .running(let r), .asking(let r), .summary(let r): r
      case .many(let rows): rows.first(where: \.running) ?? rows.first
      }
    }

    /// The state's own picture (MOTION.md rule 5): what every view that
    /// never moves draws, and what a move ends on.
    var picture: NinjaBeat {
      switch mode {
      case .running, .many: .awake
      case .asking: .wary
      case .summary: .stamped
      }
    }

    /// The pose this update draws: the state's picture, or a pose a move's
    /// update holds (a start's opening pose; a stop's upright wink or breath
    /// out). Several timers never move, and "Still on it?" is always
    /// a cut (no code runs at its staleDate).
    var pose: NinjaBeat {
      switch mode {
      case .many, .asking: picture
      case .running, .summary: state.beat.flatMap { $0.held ? $0 : nil } ?? picture
      }
    }

    /// Whether this update animates: a move's update, with Animate the Icon
    /// on (`animate`, which the app has already folded Reduce Motion into);
    /// the view checks Reduce Motion again.
    var moving: Bool {
      switch mode {
      case .many, .asking: false
      case .running, .summary: state.moving == true && state.animate
      }
    }

    /// The move the state carries, and its update (a new one plays it).
    var cue: NinjaCue {
      switch mode {
      case .many, .asking: .none
      case .running, .summary: NinjaCue(move: state.move, id: state.cue ?? 0)
      }
    }

    var badge: String? {
      switch mode {
      case .asking: "?"
      case .summary: nil
      default: state.runningCount >= 2 ? "\(state.runningCount)" : nil
      }
    }

    func clockColor(dark: Bool) -> Color {
      switch mode {
      case .asking: NinjaView.amber
      case .summary: TimerColors.frozen(dark)
      default: WidgetColor.brand
      }
    }

    var url: URL {
      switch mode {
      case .many: WidgetLink.url("/tasks", company: primary?.companyId ?? "")
      default:
        primary.map { WidgetLink.url(WidgetLink.taskRoute($0.taskId), company: $0.companyId) }
          ?? WidgetLink.app
      }
    }

    func label(_ key: String) -> String { state.label(key) }

    func since(_ row: Row) -> String { TimerActivityText.since(row.since, state) }

    /// Title and subtitle where names may show: the Island (unlocked), unless
    /// App Lock is on.
    func names(_ row: Row, lockScreen: Bool) -> (String, String) {
      let show = (lockScreen ? state.lockScreenNames : state.names) && !row.title.isEmpty
      if show { return (row.title, row.subtitle.isEmpty ? since(row) : row.subtitle) }
      return (label("timer_running"), since(row))
    }

    /// A row among several: its name, or — names hidden — its company (only
    /// to tell them apart) and when it started.
    func rowNames(_ row: Row, lockScreen: Bool) -> (String, String?) {
      let show = (lockScreen ? state.lockScreenNames : state.names) && !row.title.isEmpty
      if show {
        let sub = [row.subtitle, row.company].filter { !$0.isEmpty }.joined(separator: " · ")
        return (row.title, sub.isEmpty ? since(row) : sub)
      }
      return row.company.isEmpty ? (since(row), nil) : (row.company, since(row))
    }

    // MARK: Minutes

    static func minutes(_ seconds: Int) -> String {
      Duration.seconds(max(0, seconds)).formatted(
        .units(allowed: [.hours, .minutes], width: .narrow, fractionalPart: .hide(rounded: .down)))
    }

    /// "2h 31m" ticking by the minute from [start] (iOS 18; nothing before).
    ///
    /// A ticking Text is laid out as wide as anything it could ever show, so
    /// on its own it shoves the rest of the line (or the whole card) off
    /// screen. It is sized instead by a hidden copy of the widest value this
    /// hour can reach ("2h 59m") and drawn over it, from the leading edge.
    @ViewBuilder
    static func ticking(from start: Date, asOf: Date = Date()) -> some View {
      if #available(iOS 18.0, *) {
        let hours = max(0, Int(asOf.timeIntervalSince(start))) / 3600
        Text(verbatim: minutes(hours * 3600 + 59 * 60))
          .hidden()
          .overlay(alignment: .leading) {
            Text(
              .durationOffset(to: start),
              format: .units(
                allowed: [.hours, .minutes], width: .narrow, fractionalPart: .hide(rounded: .down))
            )
            .lineLimit(1)
            .minimumScaleFactor(0.8)
          }
      }
    }

    /// "Today 5h 42m": ticking with one timer (iOS 18), as of the last update
    /// with several, frozen on a summary; gone once the day is over.
    @ViewBuilder
    var todayText: some View {
      if state.day == WidgetText.iso(Date()) {
        let frozen = summaryToday
        if let frozen {
          Text(verbatim: "\(label("today")) \(Self.minutes(frozen))").ninjaStill(state)
        } else if let start = state.todayStart {
          if #available(iOS 18.0, *) {
            HStack(spacing: 4) {
              Text(verbatim: label("today"))
              Self.ticking(from: start)
            }
            .ninjaStill(state)
          }
        } else if let value = state.todayValue {
          if #available(iOS 18.0, *) {
            Text(verbatim: "\(label("today")) \(Self.minutes(value))").ninjaStill(state)
          }
        }
      }
    }

    private var summaryToday: Int? {
      guard case .summary(let row) = mode, let frozen = row.frozenAt else { return nil }
      if let start = state.todayStart { return Int(frozen.timeIntervalSince(start)) }
      if let value = state.todayValue { return value + Int(frozen.timeIntervalSince(state.asOf)) }
      return nil
    }
  }

  enum TimerColors {
    static func background(_ dark: Bool) -> Color {
      dark ? Color(red: 0.11, green: 0.10, blue: 0.09) : Color(red: 0.97, green: 0.96, blue: 0.94)
    }
    static func primary(_ dark: Bool) -> Color {
      dark ? Color(red: 0.97, green: 0.96, blue: 0.94) : Color(red: 0.10, green: 0.10, blue: 0.10)
    }
    static func frozen(_ dark: Bool) -> Color {
      dark ? Color(red: 0.80, green: 0.78, blue: 0.75) : Color(red: 0.35, green: 0.34, blue: 0.32)
    }
    /// The Stop label is #F27A6E on dark (5.6:1).
    static func stopInk(_ dark: Bool) -> Color {
      dark ? Color(red: 0.95, green: 0.48, blue: 0.43) : Color(red: 0.76, green: 0.19, blue: 0.15)
    }
    static func stopFill(_ dark: Bool) -> Color {
      dark ? Color(red: 0.29, green: 0.13, blue: 0.11) : Color(red: 0.99, green: 0.89, blue: 0.88)
    }
    static func buttonFill(_ dark: Bool) -> Color {
      dark ? Color(red: 0.19, green: 0.20, blue: 0.22) : Color(red: 0.90, green: 0.89, blue: 0.87)
    }
  }

  // MARK: - Pieces

  /// Where the Lock Screen card's one ninja is drawn (`TimerCardBody`): its
  /// size, and nothing else.
  struct NinjaSlot: View {
    let width: CGFloat

    var body: some View {
      Color.clear.frame(width: width, height: width * 247.7 / 478)
    }
  }

  /// This session: the one clock that ticks seconds, frozen once stopped.
  @available(iOS 17.0, *)
  struct TimerClock: View {
    let row: TimerActivityState.Row
    let size: CGFloat
    let color: Color
    var alignment: TextAlignment = .trailing

    static let longest: TimeInterval = 99 * 3600 + 59 * 60 + 59

    var body: some View {
      Group {
        if let frozen = row.frozenAt, frozen >= row.since {
          Text(timerInterval: row.since...frozen, pauseTime: frozen, countsDown: false)
        } else {
          // Not to distantFuture: a timer Text is laid out as wide as the
          // longest value its range allows, which pushed the Island's text
          // off its edge. 99:59:59 is past iOS's 8 + 4 hours anyway.
          Text(timerInterval: row.since...row.since.addingTimeInterval(Self.longest), countsDown: false)
        }
      }
      .font(.system(size: size, weight: .semibold).monospacedDigit())
      .foregroundStyle(color)
      .multilineTextAlignment(alignment)
      .lineLimit(1)
      .minimumScaleFactor(0.6)
      .ninjaStill(row)
    }
  }

  /// "Task 2h 31m of 3h est." with the estimate's bar; the minutes tick on
  /// iOS 18 (only the bar on 17, which can't tick a minute).
  @available(iOS 17.0, *)
  struct TimerTaskLine: View {
    let face: TimerFace
    let row: TimerActivityState.Row
    var dim = false

    var body: some View {
      HStack(spacing: 8) {
        if let est = row.estimate, !dim {
          bar(est).frame(maxWidth: .infinity, maxHeight: 4)
        } else {
          Spacer(minLength: 0)
        }
        words.font(.system(size: 12, weight: .regular).monospacedDigit())
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .layoutPriority(1)
      }
      .ninjaStill(row)
    }

    @ViewBuilder
    private func bar(_ est: Int) -> some View {
      let end = row.taskStart.addingTimeInterval(TimeInterval(est))
      if let frozen = row.frozenAt {
        ProgressView(value: min(1, max(0, frozen.timeIntervalSince(row.taskStart) / Double(est))))
          .progressViewStyle(.linear).tint(WidgetColor.brand)
      } else {
        ProgressView(
          timerInterval: row.taskStart...max(end, row.taskStart.addingTimeInterval(1)),
          countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() }
        )
        .progressViewStyle(.linear).tint(WidgetColor.brand)
      }
    }

    @ViewBuilder
    private var words: some View {
      if #available(iOS 18.0, *) {
        let estimate = row.estimate.map(TimerFace.minutes)
        let template =
          estimate == nil ? "\(face.label("task")) :worked" : face.label("timer_task_of_estimate")
        let parts = template.components(separatedBy: ":worked")
        let before = parts.first ?? ""
        let after = WidgetText.fill(parts.dropFirst().joined(separator: ""), ["estimate": estimate ?? ""])
        HStack(spacing: 0) {
          Text(verbatim: before)
          worked.bold()
          Text(verbatim: after)
        }
      }
    }

    @ViewBuilder
    private var worked: some View {
      if let frozen = row.frozenAt {
        Text(verbatim: TimerFace.minutes(Int(frozen.timeIntervalSince(row.taskStart))))
      } else {
        TimerFace.ticking(from: row.taskStart)
      }
    }
  }

  @available(iOS 17.0, *)
  struct TimerButtonLabel: View {
    let text: String
    let symbol: String?
    let ink: Color
    let fill: Color
    var height: CGFloat = 44
    var square = false

    var body: some View {
      HStack(spacing: 6) {
        if let symbol { Image(systemName: symbol).font(.system(size: square ? 13 : 11, weight: .bold)) }
        if !square { Text(verbatim: text).lineLimit(1).minimumScaleFactor(0.8) }
      }
      .font(.system(size: 15, weight: .semibold))
      .foregroundStyle(ink)
      .frame(maxWidth: square ? nil : .infinity, minHeight: height)
      .frame(width: square ? height : nil)
      .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
      .accessibilityLabel(text)
      .ninjaStill(text)
    }
  }

  /// Stop, or — the task open in its form, which holds the timer as a draft
  /// until Save — Open task.
  @available(iOS 17.0, *)
  struct TimerRowAction: View {
    let face: TimerFace
    let row: TimerActivityState.Row
    let dark: Bool
    var square = false
    var stopKey = "stop"
    var height: CGFloat = 44

    var body: some View {
      if !row.running {
        TimerButtonLabel(
          text: WidgetText.fill(
            face.label("timer_stopped_at"),
            ["time": (row.stoppedAt ?? Date()).formatted(date: .omitted, time: .shortened)]),
          symbol: "checkmark", ink: .white,
          fill: NinjaView.green, height: 40, square: true)
      } else if row.inForm || !row.canStop {
        Link(destination: WidgetLink.url(WidgetLink.taskRoute(row.taskId), company: row.companyId)) {
          TimerButtonLabel(
            text: face.label("timer_open_task"), symbol: "arrow.up.forward.square",
            ink: TimerColors.primary(dark), fill: TimerColors.buttonFill(dark),
            height: square ? 40 : height, square: square)
        }
      } else {
        Button(intent: TimerActivityStopIntent(userId: face.userId, row: row)) {
          TimerButtonLabel(
            text: face.label(stopKey), symbol: "stop.fill", ink: TimerColors.stopInk(dark),
            fill: TimerColors.stopFill(dark), height: square ? 40 : height, square: square)
        }
        .buttonStyle(.plain)
      }
    }
  }

  // MARK: - The Lock Screen card

  @available(iOS 17.0, *)
  struct TimerActivityCard: View {
    let face: TimerFace
    @Environment(\.colorScheme) private var scheme

    var body: some View {
      let dark = scheme == .dark
      Group {
        if #available(iOS 18.0, *) {
          TimerFamilySwitch(face: face, dark: dark)
        } else {
          TimerCardBody(face: face, dark: dark)
        }
      }
      .foregroundStyle(TimerColors.primary(dark))
      .activityBackgroundTint(TimerColors.background(dark))
      .activitySystemActionForegroundColor(TimerColors.primary(dark))
      .environment(\.layoutDirection, face.state.rtl ? .rightToLeft : .leftToRight)
      .widgetURL(face.url)
    }
  }

  /// The watch's Smart Stack and CarPlay get the small view: view-only, no
  /// Stop (decision D5), names as on the Lock Screen.
  @available(iOS 18.0, *)
  struct TimerFamilySwitch: View {
    let face: TimerFace
    let dark: Bool
    @Environment(\.activityFamily) private var family

    var body: some View {
      switch family {
      case .small: TimerSmall(face: face, dark: dark)
      default: TimerCardBody(face: face, dark: dark)
      }
    }
  }

  @available(iOS 17.0, *)
  struct TimerSmall: View {
    let face: TimerFace
    let dark: Bool

    var body: some View {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          // The watch and CarPlay: nothing moves there.
          NinjaView(pose: face.picture, width: 20, badge: face.badge)
          if let row = face.primary {
            Text(verbatim: caption(row))
              .font(.system(size: 13, weight: .medium))
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .ninjaStill(face.state)
          }
        }
        if let row = face.primary {
          TimerClock(row: row, size: 26, color: face.clockColor(dark: dark), alignment: .leading)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(10)
    }

    private func caption(_ row: TimerActivityState.Row) -> String {
      switch face.mode {
      case .summary(let r):
        r.elsewhere
          ? face.label("timer_stopped_elsewhere")
          : WidgetText.fill(
            face.label("timer_stopped_at"),
            ["time": (r.stoppedAt ?? Date()).formatted(date: .omitted, time: .shortened)])
      case .asking: face.label("timer_still_on_it")
      default:
        face.state.lockScreenNames && !row.title.isEmpty ? row.title : face.since(row)
      }
    }
  }

  @available(iOS 17.0, *)
  struct TimerCardBody: View {
    let face: TimerFace
    let dark: Bool
    @Environment(\.isLuminanceReduced) private var dim

    var body: some View {
      Group {
        // A change of card is a cut, never the system's cross-fade of one
        // card into the next (the ninja over them is what moves).
        switch face.mode {
        case .running(let row): running(row).transition(.identity)
        case .many(let rows): many(rows).transition(.identity)
        case .asking(let row):
          TimerAsking(face: face, row: row, dark: dark, dim: dim).transition(.identity)
        case .summary(let row):
          TimerSummary(face: face, row: row, dark: dark, ninja: 34, clock: 40)
            .transition(.identity)
        }
      }
      // One ninja for the running card, the question and the summary, drawn
      // over the slot each leaves for it: the same view across the cards, so
      // a move (a wink, then the stamp) animates from card to card instead
      // of cutting. The card for several timers draws its own, smaller one.
      .overlay(alignment: .topLeading) {
        NinjaView(pose: face.pose, width: 34, badge: face.badge, moving: face.moving, cue: face.cue)
          .padding(.top, 3)
          .opacity(isMany ? 0 : 1)
          .ninjaStill(isMany)
      }
      .padding(14)
    }

    private var isMany: Bool {
      if case .many = face.mode { return true }
      return false
    }

    private func running(_ row: TimerActivityState.Row) -> some View {
      let (title, subtitle) = face.names(row, lockScreen: true)
      return VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .top, spacing: 10) {
          NinjaSlot(width: 34).padding(.top, 3)
          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
              .privacySensitive(face.state.lockScreenNames)
            Text(verbatim: subtitle).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
              .privacySensitive(face.state.lockScreenNames)
          }
          .ninjaStill(face.state)
          Spacer(minLength: 6)
          face.todayText.font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
        }
        HStack(alignment: .center, spacing: 12) {
          TimerClock(
            row: row, size: 40, color: dim ? TimerColors.frozen(dark) : face.clockColor(dark: dark),
            alignment: .leading)
          Spacer(minLength: 0)
          if !dim {
            TimerRowAction(face: face, row: row, dark: dark).frame(width: 112)
          }
        }
        if !dim { TimerTaskLine(face: face, row: row) }
      }
    }

    private func many(_ rows: [TimerActivityState.Row]) -> some View {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          NinjaView(pose: face.picture, width: 26, badge: face.badge)
          Text(
            verbatim: WidgetText.fill(
              face.label("timer_running_count"), ["count": "\(face.state.runningCount)"])
          )
          .font(.system(size: 15, weight: .semibold))
          .ninjaStill(face.state)
          Spacer(minLength: 6)
          face.todayText.font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
        }
        ForEach(Array(rows.prefix(2).enumerated()), id: \.offset) { _, row in
          TimerManyRow(face: face, row: row, dark: dark, lockScreen: true, dim: dim)
        }
      }
    }
  }

  @available(iOS 17.0, *)
  struct TimerManyRow: View {
    let face: TimerFace
    let row: TimerActivityState.Row
    let dark: Bool
    let lockScreen: Bool
    var dim = false

    var body: some View {
      let (title, subtitle) = face.rowNames(row, lockScreen: lockScreen)
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
          if let subtitle {
            Text(verbatim: subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
          }
        }
        .privacySensitive(lockScreen && face.state.lockScreenNames)
        .ninjaStill(row)
        Spacer(minLength: 6)
        TimerClock(
          row: row, size: 24,
          color: row.running && !dim ? WidgetColor.brand : TimerColors.frozen(dark))
        if !dim {
          TimerRowAction(face: face, row: row, dark: dark, square: true)
        }
      }
    }
  }

  /// "Still on it?": a cut at staleDate, with no code running. It never
  /// decides for the user.
  @available(iOS 17.0, *)
  struct TimerAsking: View {
    let face: TimerFace
    let row: TimerActivityState.Row
    let dark: Bool
    var dim = false
    /// In the expanded Island: its leading region has the ninja already,
    /// and there is less height.
    var island = false

    var body: some View {
      VStack(alignment: .leading, spacing: island ? 4 : 8) {
        HStack(alignment: .top, spacing: 10) {
          if !island { NinjaSlot(width: 34).padding(.top, 3) }
          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: face.label("timer_still_on_it")).font(.system(size: 15, weight: .semibold))
            HStack(spacing: 4) {
              TimerClock(row: row, size: 13, color: NinjaView.amber, alignment: .leading)
                .frame(width: 56, alignment: .leading)
              Text(verbatim: face.since(row)).font(.system(size: 13)).foregroundStyle(.secondary)
                .lineLimit(1)
            }
          }
          .ninjaStill(face.state)
          Spacer(minLength: 0)
        }
        if !dim {
          HStack(spacing: 10) {
            TimerRowAction(
              face: face, row: row, dark: dark, stopKey: "timer_stop_now", height: island ? 36 : 44)
            Button(intent: TimerActivityKeepGoingIntent(userId: face.userId, row: row)) {
              TimerButtonLabel(
                text: face.label("timer_keep_going"), symbol: nil,
                ink: TimerColors.primary(dark), fill: TimerColors.buttonFill(dark),
                height: island ? 36 : 44)
            }
            .buttonStyle(.plain)
          }
          Link(destination: WidgetLink.url(WidgetLink.taskRoute(row.taskId), company: row.companyId)) {
            Text(verbatim: "\(face.label("timer_stopped_earlier")) ›")
              .font(.system(size: 12))
              .foregroundStyle(.secondary)
          }
          .ninjaStill(face.state)
        }
      }
    }
  }

  /// The stopped summary: the ninja's stamped back, the clock frozen, and
  /// whether the app has the Stop yet. The card's tap opens the task (Undo
  /// Stop and Resume live there too); Undo is also here for the window.
  @available(iOS 17.0, *)
  struct TimerSummary: View {
    let face: TimerFace
    let row: TimerActivityState.Row
    let dark: Bool
    let ninja: CGFloat
    let clock: CGFloat

    var body: some View {
      let stoppedAt = row.stoppedAt ?? row.frozenAt ?? Date()
      VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .top, spacing: 10) {
          if ninja > 0 { NinjaSlot(width: ninja).padding(.top, 3) }
          VStack(alignment: .leading, spacing: 1) {
            Text(
              verbatim: row.elsewhere
                ? face.label("timer_stopped_elsewhere")
                : WidgetText.fill(
                  face.label("timer_stopped_at"),
                  ["time": stoppedAt.formatted(date: .omitted, time: .shortened)])
            )
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(1)
            Text(verbatim: row.elsewhere ? face.since(row) : face.label("timer_tap_to_undo"))
              .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
          }
          .ninjaStill(face.state)
          Spacer(minLength: 0)
        }
        HStack(alignment: .center, spacing: 12) {
          TimerClock(row: row, size: clock, color: TimerColors.frozen(dark), alignment: .leading)
          Spacer(minLength: 0)
          if !row.elsewhere, row.stoppedAt != nil {
            Button(intent: TimerActivityUndoStopIntent(userId: face.userId, row: row)) {
              TimerButtonLabel(
                text: face.label("timer_undo_stop"), symbol: "arrow.uturn.backward",
                ink: TimerColors.primary(dark), fill: TimerColors.buttonFill(dark))
            }
            .buttonStyle(.plain)
            .frame(width: 112)
          }
        }
        HStack(spacing: 6) {
          syncLine.font(.system(size: 12)).foregroundStyle(.secondary)
          Spacer(minLength: 6)
          face.todayText.font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
        }
        .ninjaStill(face.state)
      }
    }

    @ViewBuilder
    private var syncLine: some View {
      switch row.sync {
      case .syncing:
        Label(face.label("syncing"), systemImage: "arrow.triangle.2.circlepath")
      case .offline:
        Label(face.label("timer_syncs_when_online"), systemImage: "icloud.slash")
      default:
        EmptyView()
      }
    }
  }

  // MARK: - The Island

  @available(iOS 17.0, *)
  struct TimerExpandedBody: View {
    let face: TimerFace

    var body: some View {
      Group {
        switch face.mode {
        case .running(let row): running(row).transition(.identity)
        case .many(let rows):
          VStack(spacing: 6) {
            ForEach(Array(rows.prefix(3).enumerated()), id: \.offset) { _, row in
              TimerManyRow(face: face, row: row, dark: true, lockScreen: false)
            }
          }
          .transition(.identity)
        case .asking(let row):
          TimerAsking(face: face, row: row, dark: true, island: true).transition(.identity)
        case .summary(let row):
          TimerSummary(face: face, row: row, dark: true, ninja: 0, clock: 34).transition(.identity)
        }
      }
      .foregroundStyle(.white)
      .environment(\.layoutDirection, face.state.rtl ? .rightToLeft : .leftToRight)
    }

    private func running(_ row: TimerActivityState.Row) -> some View {
      let (title, subtitle) = face.names(row, lockScreen: false)
      return VStack(alignment: .leading, spacing: 3) {
        HStack(alignment: .center, spacing: 8) {
          VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            Text(verbatim: subtitle).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
          }
          .ninjaStill(face.state)
          Spacer(minLength: 6)
          TimerClock(row: row, size: 30, color: WidgetColor.brand)
            .frame(width: 140, alignment: .trailing)
        }
        TimerTaskLine(face: face, row: row)
        HStack(spacing: 10) {
          // Switch… opens the app: a switch is a start, and its questions
          // (a booking to claim) live there.
          Link(destination: WidgetLink.url("/tasks", company: row.companyId)) {
            TimerButtonLabel(
              text: face.label("timer_switch"), symbol: "arrow.left.arrow.right",
              ink: .white, fill: TimerColors.buttonFill(true), height: 36)
          }
          TimerRowAction(face: face, row: row, dark: true, height: 36)
        }
      }
    }
  }

  /// Minimal (sharing the Island): the ninja, inside the estimate's ring
  /// when the task has one.
  @available(iOS 17.0, *)
  struct TimerMinimal: View {
    let face: TimerFace

    var body: some View {
      if let row = face.primary, row.running, let est = row.estimate {
        ZStack {
          ProgressView(
            timerInterval: row.taskStart...max(
              row.taskStart.addingTimeInterval(TimeInterval(est)),
              row.taskStart.addingTimeInterval(1)),
            countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() }
          )
          .progressViewStyle(.circular)
          .tint(WidgetColor.brand)
          NinjaView(pose: face.picture, width: 13)
        }
        .ninjaStill(face.state)
      } else {
        NinjaView(pose: face.picture, width: 18, badge: face.badge)
      }
    }
  }
#endif
