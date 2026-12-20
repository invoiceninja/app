import SwiftUI

/// Nothing running (DECISIONS § H), with Just stopped (§ J) as page 0 above
/// it for the 15-minute Undo window of a stop made on this watch: opened
/// within a minute of the stop the app shows page 0, later page 1 (D53).
struct IdlePages: View {
  let model: IdleModel
  var paged = true
  @EnvironmentObject private var store: WatchStore
  @Environment(\.scenePhase) private var phase
  @Environment(\.dynamicTypeSize) private var type
  @State private var page = 0

  var body: some View {
    if let stopped = model.stopped, paged {
      TabView(selection: $page) {
        JustStoppedPage(model: stopped, ownBar: false).tag(0)
        NothingRunningPage(model: model).tag(1)
      }
      .tabViewStyle(.verticalPage)
      // On the TabView, not its page: a page's toolbar draws every button as
      // a circle and cuts Undo's word (RunningPages).
      .toolbar {
        ToolbarItemGroup(placement: .bottomBar) {
          if page == 0 && !type.stacksCorners {
            StoppedCorner(model: stopped, side: .leading)
            Spacer()
            StoppedCorner(model: stopped, side: .trailing)
          }
        }
      }
      .onAppear { page = openingPage(stopped) }
      .onChange(of: phase) { _, now in if now == .active { page = openingPage(stopped) } }
    } else if let stopped = model.stopped {
      JustStoppedPage(model: stopped)
    } else {
      NothingRunningPage(model: model)
    }
  }

  private func openingPage(_ s: StoppedModel) -> Int {
    store.now - (s.undoUntil - WatchEngine.undoWindow) < 60_000 ? 0 : 1
  }
}

/// The seal, the frozen clock in white, what stopped and when (D49 to D54);
/// Change end time and Undo in the corners.
struct JustStoppedPage: View {
  let model: StoppedModel
  /// Draws its own corner buttons: false inside IdlePages' TabView.
  var ownBar = true
  @EnvironmentObject private var store: WatchStore
  @Environment(\.wristDim) private var dim
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.wristWidth) private var width

  private var single: StoppedRow? { model.rows.count == 1 ? model.rows.first : nil }

  var body: some View {
    let w = store.words
    let status = StatusWords(status: model.status, words: w)
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if let row = single {
          VStack(alignment: .leading, spacing: 0) {
            FrozenClock(seconds: row.seconds, size: WristMetrics.clock(width)).padding(.top, -6)
            Text(verbatim: row.title.isEmpty || dim ? w.own("stopped_title") : row.title)
              .font(.headline).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Text(verbatim: store.format.range(row.stop.ref.runningSince, row.stop.stopAt))
              .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
              .environment(\.layoutDirection, .leftToRight)
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text(verbatim: spoken(row)))
        } else {
          Text(verbatim: model.rows.count == 2 ? w.own("both_stopped") : w.own("count_stopped", ["count": "\(model.rows.count)"]))
            .font(.headline).fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 4)
          ForEach(model.rows) { row in
            HStack(alignment: .firstTextBaseline) {
              // A stopped timer, by its name (redacted in Always-On), else
              // "Stopped" (review U7).
              Text(verbatim: row.title.isEmpty ? w.own("stopped_title") : row.title).lineLimit(2)
                .wristName()
              Spacer(minLength: 4)
              Text(verbatim: store.format.duration(row.seconds)).monospacedDigit().fixedSize()
            }
            .font(.footnote)
          }
        }
        CornerLine(text: Text(verbatim: status.short), icon: model.status == .saved ? nil : status.icon, tint: status.tint)
        if type.stacksCorners {
          VStack(spacing: 6) {
            StoppedCorner(model: model, side: .trailing, stacked: true)
            StoppedCorner(model: model, side: .leading, stacked: true)
          }
          .padding(.top, 8)
        }
      }
      .wristPage()
    }
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        CornerState(
          pose: .stamped, texts: [(Text(verbatim: status.short), status.short)],
          // The seal says stopped; no ✓ beside "Saved" (review).
          icon: model.status == .saved ? nil : status.icon, tint: status.tint,
          spoken: status.long)
      }
      if ownBar && !type.stacksCorners {
        ToolbarItemGroup(placement: .bottomBar) {
          StoppedCorner(model: model, side: .leading)
          Spacer()
          StoppedCorner(model: model, side: .trailing)
        }
      }
    }
  }

  private func spoken(_ row: StoppedRow) -> String {
    let w = store.words
    let f = store.format
    let name = row.title.isEmpty ? w.own("stopped_title") : row.title
    return [name, f.spoken(row.seconds), f.range(row.stop.ref.runningSince, row.stop.stopAt)]
      .joined(separator: ", ")
  }

}

/// Just stopped's corner buttons (D51): Change end time on the leading side
/// (one stop only), Undo on the trailing one; stacked in the content at the
/// accessibility sizes.
struct StoppedCorner: View {
  enum Side { case leading, trailing }

  let model: StoppedModel
  let side: Side
  var stacked = false
  @EnvironmentObject private var store: WatchStore
  @Environment(\.wristDim) private var dim
  @Environment(\.wristWidth) private var width

  private var single: StoppedRow? { model.rows.count == 1 ? model.rows.first : nil }

  var body: some View {
    switch side {
    case .leading: if let row = single { changeEnd(row, stacked: stacked) }
    case .trailing: undo
    }
  }

  private var undoTitle: String {
    let w = store.words
    switch model.rows.count {
    case 1: return w.phone("timer_undo_stop")
    case 2: return w.own("undo_stop_both")
    default: return w.own("undo_stop_all")
    }
  }

  /// Undo's room: beside Change end time's circle it keeps 6 pt clear of
  /// it at its full size (the toolbar doesn't scale a label down), else it
  /// is its icon (review round 3: German "Rückgängig").
  static func undoRoom(_ width: CGFloat) -> CGFloat {
    CornerFit.bar(width) - CornerFit.circle - CornerFit.gap - 6
  }

  static func undoBudget(_ width: CGFloat, besideCircle: Bool) -> CGFloat {
    // CornerLabel takes a label scaled to 0.85 as fitting: none here.
    besideCircle ? undoRoom(width) * 0.85 : CornerFit.bar(width)
  }

  /// Undo shows when the seal lands (300 ms; at once with Reduce Motion),
  /// at half strength until 800 ms, then takes taps (D52).
  private var undo: some View {
    UndoButton(
      title: undoTitle, from: model.undoFrom, now: store.now, stacked: stacked,
      budget: Self.undoBudget(width, besideCircle: single != nil)
    ) {
      store.undoStop(group: model.group)
    }
  }

  @ViewBuilder
  private func changeEnd(_ row: StoppedRow, stacked: Bool) -> some View {
    let w = store.words
    NavigationLink {
      TimePickerView(
        mode: .changeEnd(group: model.group, since: row.stop.ref.runningSince, end: row.stop.stopAt))
    } label: {
      if stacked {
        Label(w.own("change_end_time"), systemImage: "clock.arrow.circlepath")
          .multilineTextAlignment(.leading)
          .frame(maxWidth: .infinity, minHeight: 44)
      } else {
        Image(systemName: "clock.arrow.circlepath")
      }
    }
    .modifier(StackedStyle(stacked: stacked))
    .accessibilityLabel(Text(verbatim: w.own("change_end_time")))
    .opacity(dim ? 0.4 : 1)
  }
}

/// Undo: shown 300 ms after the Stop (D52), half strength and deaf to taps
/// until 800 ms, so a second press can't flip the stop back. Never a Double
/// Tap target.
struct UndoButton: View {
  let title: String
  let from: Int64
  let now: Int64
  var stacked = false
  var budget: CGFloat = .infinity
  let action: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.wristDim) private var dim
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    let shows = from - WatchEngine.undoGuard + (reduceMotion ? 0 : 300)
    TimelineView(.explicit([Date(), Date(ms: shows), Date(ms: from)])) { context in
      let at = max(context.date.ms, now)
      let ready = at >= from
      Group {
        if stacked {
          WristButton(title: title, symbol: "arrow.uturn.backward", enabled: ready, action: action)
        } else {
          Button(action: action) {
            CornerLabel(title: store.words.phone("undo"), icon: "arrow.uturn.backward", budget: budget)
          }
          .buttonStyle(CornerPillStyle())
          .disabled(!ready)
          .opacity(dim ? 0.4 : (ready ? 1 : 0.5))
        }
      }
      .opacity(at >= shows ? 1 : 0)
      .accessibilityLabel(Text(verbatim: title))
    }
  }
}

/// Nothing running (D42 to D45): "Nothing running", then a booking under way,
/// the pins under "Pinned", the rest under "Recent" (only with pins); under
/// App Lock, the one Resume last task.
struct NothingRunningPage: View {
  let model: IdleModel
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    let w = store.words
    let f = store.format
    ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        Text(verbatim: w.own("nothing_running")).font(.title3.weight(.semibold))
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isHeader)
        CornerLine(text: todayText(w.phone("today"), today: model.today, now: store.now, ticking: false, format: f))
        if let asOf = model.asOf {
          Text(verbatim: w.own("as_of", ["time": f.dayTime(asOf, now: store.now)]))
            .font(.footnote).foregroundStyle(.secondary)
        }
        if let heading = model.heading {
          Text(verbatim: heading).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(model.cards) { card in
          StoppedCard(row: card)
        }
        StartSections(model: model, purpose: .start)
        if (model.rows.isEmpty && model.pins.isEmpty) || model.asOf != nil {
          Text(verbatim: w.own("open_phone_to_start")).font(.footnote).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        WaitingLine(count: model.waiting, words: w)
      }
      .wristPage()
    }
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        CornerState(
          pose: .doze,
          texts: [
            (
              todayText(w.phone("today"), today: model.today, now: store.now, ticking: false, format: f),
              "\(w.phone("today")) \(f.duration(model.today))"
            ),
            (Text(verbatim: f.duration(model.today)), f.duration(model.today)),
          ],
          spoken: "\(w.phone("today")) \(f.spoken(model.today))")
      }
    }
  }
}

/// The start rows in their sections (D43): a booking under way, "Pinned",
/// "Recent" (headed only when there are pins). Nothing running and Wrong
/// task? share them.
struct StartSections: View {
  let model: IdleModel
  let purpose: StartPurpose
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    let w = store.words
    if model.locked {
      ForEach(model.rows) { StartRowButton(row: $0, purpose: purpose, locked: true) }
    } else {
      ForEach(model.underWay) { StartRowButton(row: $0, purpose: purpose) }
      if !model.pins.isEmpty {
        header(w.own("pinned"))
        ForEach(model.pins) { StartRowButton(row: $0, purpose: purpose) }
        if !model.recent.isEmpty { header(w.own("recent")) }
      }
      ForEach(model.recent) { StartRowButton(row: $0, purpose: purpose) }
    }
  }

  private func header(_ text: String) -> some View {
    Text(verbatim: text).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
      .padding(.top, 4)
      .accessibilityAddTraits(.isHeader)
  }
}

/// What a start row is for.
enum StartPurpose {
  case start
  case switchFrom(RunningTimer)
  case wrongTask(RunningTimer)
}

/// A start row (D39, D40): the whole row is the target, its cue a 30 pt
/// circle. A booked job opens its answers; a row only the iPhone can plan
/// says so.
struct StartRowButton: View {
  let row: StartRow
  let purpose: StartPurpose
  var locked = false
  /// Switched at… chosen in Switch to.
  var switchAt: Int64? = nil
  @EnvironmentObject private var store: WatchStore
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let w = store.words
    switch row.kind {
    case .quick:
      Button {
        act(nil)
      } label: {
        RowLabel(row: row, locked: locked, cue: cue)
      }
      .buttonStyle(CardButtonStyle())
      .accessibilityLabel(Text(verbatim: w.own("start_task", ["task": name])))
    case .booked:
      NavigationLink {
        BookedQuestionView(row: row, purpose: purpose, switchAt: switchAt)
      } label: {
        RowLabel(row: row, locked: locked, cue: cue)
      }
      .buttonStyle(CardButtonStyle())
    case .phone:
      NavigationLink {
        MessageView(title: name, message: w.own("needs_phone_body"), pose: .doze)
      } label: {
        RowLabel(row: row, locked: locked, cue: "iphone", phone: true)
      }
      .buttonStyle(CardButtonStyle())
    }
  }

  private var name: String {
    locked || row.recent.title.isEmpty ? store.words.own("resume_last_task") : row.recent.title
  }

  private var cue: String {
    if case .switchFrom = purpose { return "arrow.left.arrow.right" }
    return "play.fill"
  }

  private func act(_ answer: WatchProjection.Answer?) {
    switch purpose {
    case .start: store.start(row, answer: answer)
    case .switchFrom(let t): store.switchTo(from: t, row: row, answer: answer, switchAt: switchAt)
    case .wrongTask(let t):
      if !store.wrongTask(t, pick: row, answer: answer) { store.hint = store.words.own("too_late_to_swap") }
    }
    dismiss()
  }
}

/// A row's words (D39): the title (two lines), a booked job's times with a
/// calendar, the client; under App Lock, Resume last task with its company
/// and when it stopped. The cue (D40): blue ▶ or ⇄, or the iPhone.
struct RowLabel: View {
  let row: StartRow
  var locked = false
  let cue: String
  var phone = false
  @EnvironmentObject private var store: WatchStore
  @Environment(\.wristDim) private var dim

  var body: some View {
    let w = store.words
    let f = store.format
    HStack(alignment: .center, spacing: 8) {
      VStack(alignment: .leading, spacing: 1) {
        if locked || row.recent.title.isEmpty {
          Text(verbatim: w.own("resume_last_task")).font(.headline)
            .fixedSize(horizontal: false, vertical: true)
          let company = store.engine.projection?.companyName(row.recent.companyId) ?? ""
          let stopped = row.recent.lastWorked.map { w.own("stopped_time", ["time": f.dayTime($0, now: store.now)]) } ?? ""
          // Never a line break before the "·" (review).
          Text(verbatim: [company, stopped].filter { !$0.isEmpty }.joined(separator: "\u{00A0}· "))
            .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
          Text(verbatim: row.recent.title).font(.headline).lineLimit(2).wristName()
          if let b = row.recent.booking {
            Label {
              Text(verbatim: f.range(b.start, b.end)).environment(\.layoutDirection, .leftToRight)
            } icon: {
              Image(systemName: "calendar")
            }
            .font(.footnote).foregroundStyle(.secondary)
            .lineLimit(2).minimumScaleFactor(0.85)
            .accessibilityLabel(Text(verbatim: w.phone("booked_from_to", ["start": f.time(b.start), "end": f.time(b.end)])))
          }
          if !row.recent.client.isEmpty {
            Text(verbatim: row.recent.client).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
              .fixedSize(horizontal: false, vertical: true)
              .wristName()
          }
        }
        if phone {
          Text(verbatim: w.own("needs_phone")).font(.footnote).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer(minLength: 0)
      RowCue(symbol: cue, phone: phone)
    }
    .multilineTextAlignment(.leading)
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
  }
}

/// A row's cue (D40): a 30 pt circle, blue for a start or a switch, faint
/// for the iPhone; at half strength in Always-On. Not a target: the row is.
struct RowCue: View {
  let symbol: String
  var phone = false
  @Environment(\.wristDim) private var dim

  var body: some View {
    ZStack {
      Circle().fill(phone ? Color.white.opacity(0.15) : WatchPalette.running)
      Image(systemName: symbol).font(.system(size: 13, weight: .bold))
        .foregroundStyle(phone ? Color.white : Color.black)
    }
    .frame(width: 30, height: 30)
    .opacity(dim ? 0.5 : 1)
    .accessibilityHidden(true)
  }
}

/// A booked job (D62, D63): its times and strip, then the answers the phone
/// planned in advance. Both while the booking is under way; only Start now
/// for one later today. A tap starts it at once, phone or no phone.
struct BookedQuestionView: View {
  let row: StartRow
  let purpose: StartPurpose
  var switchAt: Int64? = nil
  @EnvironmentObject private var store: WatchStore
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let w = store.words
    let f = store.format
    let answers: [WatchProjection.Answer] = {
      if case .booked(let a) = row.kind { return a }
      return []
    }()
    let name = row.recent.title.isEmpty ? w.own("resume_last_task") : row.recent.title
    ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        Text(verbatim: name).font(.headline).lineLimit(3).accessibilityAddTraits(.isHeader).wristName()
        if let b = row.recent.booking {
          Text(verbatim: w.phone("booked_from_to", ["start": f.time(b.start), "end": f.time(b.end)]))
            .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          BookingStrip(booking: b, now: switchAt ?? store.now)
        }
        ForEach(answers, id: \.answer) { a in
          Button {
            act(a)
          } label: {
            HStack(spacing: 8) {
              VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title(a, alone: answers.count == 1)).font(.headline)
                  .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: detail(a, alone: answers.count == 1)).font(.footnote).foregroundStyle(.secondary)
                  .fixedSize(horizontal: false, vertical: true)
              }
              .multilineTextAlignment(.leading)
              Spacer(minLength: 0)
              RowCue(symbol: cue)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          }
          .buttonStyle(CardButtonStyle())
          .accessibilityLabel(
            Text(verbatim: a.answer == "booking" ? w.own("start_task_from_booking", ["task": name]) : w.own("start_task", ["task": name])))
        }
        if answers.count == 1, answers[0].answer == "now", let b = row.recent.booking {
          Text(verbatim: w.own("booking_stays", ["duration": f.duration(Int((b.end - b.start) / 1000))]))
            .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
      }
      .wristPage()
    }
  }

  private var cue: String {
    if case .switchFrom = purpose { return "arrow.left.arrow.right" }
    return "play.fill"
  }

  private func title(_ a: WatchProjection.Answer, alone: Bool) -> String {
    let w = store.words
    if a.answer == "booking" { return w.phone("start_from_booking") }
    return alone ? w.own("start_now") : w.phone("start_from_now")
  }

  private func detail(_ a: WatchProjection.Answer, alone: Bool) -> String {
    let w = store.words
    let f = store.format
    let at = switchAt ?? store.now
    if a.answer == "booking" {
      let start = a.startAt ?? row.recent.booking?.start ?? at
      let since = WatchFormat.fill(w.phone("timer_since"), ["time": f.time(start)])
      let bills = w.own("bills", ["duration": f.duration(Int(max(0, at - start) / 1000))])
      // Two lines, never a break before the "·" (review).
      return "\(since)\n\(bills)"
    }
    if alone, let b = row.recent.booking { return w.own("moves_booking", ["time": f.time(b.start)]) }
    return w.own("starts_at", ["time": f.time(at)])
  }

  private func act(_ a: WatchProjection.Answer) {
    switch purpose {
    case .start: store.start(row, answer: a)
    case .switchFrom(let t): store.switchTo(from: t, row: row, answer: a, switchAt: switchAt)
    case .wrongTask(let t):
      if !store.wrongTask(t, pick: row, answer: a) { store.hint = store.words.own("too_late_to_swap") }
    }
    dismiss()
  }
}

/// The booking against now (D63): a 6 pt track from half an hour before the
/// earlier of now and the start to half an hour after the later of now and
/// the end; the booking in blue, now a white mark. Left to right in every
/// language; hidden from VoiceOver.
struct BookingStrip: View {
  let booking: WatchProjection.Booking
  let now: Int64
  @Environment(\.wristDim) private var dim

  var body: some View {
    let from = min(now, booking.start) - 1_800_000
    let to = max(now, booking.end) + 1_800_000
    GeometryReader { g in
      let w = g.size.width
      let x = { (t: Int64) in CGFloat(t - from) / CGFloat(max(1, to - from)) * w }
      ZStack(alignment: .leading) {
        Capsule().fill(Color.white.opacity(0.15)).frame(height: 6)
        Capsule().fill(WatchPalette.running.opacity(0.45))
          .frame(width: max(6, x(booking.end) - x(booking.start)), height: 6)
          .offset(x: x(booking.start))
        Capsule().fill(Color.white).frame(width: 2.5, height: 14).offset(x: x(now) - 1.25)
      }
      .frame(height: 14)
    }
    .frame(height: 14)
    .environment(\.layoutDirection, .leftToRight)
    .opacity(dim ? 0.5 : 1)
    .accessibilityHidden(true)
  }
}

/// The list Wrong task? pushes (D26): Nothing running's, pins included,
/// titled "Wrong task?". Past the phone's 35 s it says it is too late.
struct PickTaskView: View {
  let purpose: StartPurpose
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    if case .wrongTask(let t) = purpose {
      let deadline = store.engine.wrongTaskDeadline(t) ?? 0
      TimelineView(.explicit([Date(), Date(ms: deadline)])) { context in
        if max(context.date.ms, store.now) >= deadline {
          MessageView(title: store.words.own("wrong_task"), message: store.words.own("too_late_to_swap"), pose: .awake)
        } else {
          list
        }
      }
    } else {
      list
    }
  }

  private var list: some View {
    let w = store.words
    let model = IdleModel(
      rows: store.engine.startRows(now: store.now),
      pins: store.engine.namesShown(now: store.now) ? store.engine.pinRows(now: store.now) : [],
      today: 0, locked: !(store.engine.projection?.names ?? false), heading: nil, asOf: nil, waiting: 0)
    return ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        // The page's own headline, as Switch to's (review U1).
        Text(verbatim: w.own("wrong_task")).font(.headline)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isHeader)
        if model.rows.isEmpty && model.pins.isEmpty {
          Text(verbatim: w.own("open_phone_to_start")).font(.footnote).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        StartSections(model: model, purpose: purpose)
      }
      .wristPage()
    }
  }
}

/// A full-width neutral button when stacked in the content; in the toolbar,
/// the system's own round button (a bordered style there draws a tall
/// rectangle).
struct StackedStyle: ViewModifier {
  let stacked: Bool

  func body(content: Content) -> some View {
    if stacked {
      content.buttonStyle(.borderedProminent).tint(WatchPalette.neutral)
    } else {
      content
    }
  }
}
