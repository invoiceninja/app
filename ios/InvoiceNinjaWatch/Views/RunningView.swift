import SwiftUI

/// One timer running (DECISIONS § B to F): page 0 of a vertical TabView, with
/// Stopped earlier? and Switch to under the crown once the first seconds of
/// a start made here are over. Still on it? is the same page in amber, with
/// the same crown pages.
struct RunningPages: View {
  let model: RunningModel
  var still = false
  /// The render tests draw the pages one by one (ImageRenderer can't draw a
  /// TabView's platform view).
  var paged = true
  @State private var page = 0

  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    if model.wrongTaskUntil != nil || !paged {
      RunningPage(model: model, still: still, ownBar: true)
    } else {
      TabView(selection: $page) {
        RunningPage(model: model, still: still, ownBar: false).tag(0)
        StoppedEarlierPage(timer: model.timer).tag(1)
        SwitchToList(from: model.timer).tag(2)
      }
      .tabViewStyle(.verticalPage)
      // Page 0's corner buttons, on the TabView: a toolbar inside a page of
      // a vertical TabView draws every button as a circle, so a label is
      // cut ("K…"; watchOS 26.4 Simulator, docs/upstream-workarounds.md).
      .toolbar {
        ToolbarItemGroup(placement: .bottomBar) {
          if page == 0 && !type.stacksCorners {
            RunningCorner(model: model, still: still, side: .leading)
            Spacer()
            if !still { EstimateCentre(timer: model.timer) }
            Spacer()
            RunningCorner(model: model, still: still, side: .trailing)
          }
        }
      }
    }
  }
}

/// Page 0 (D13 to D29): the corner state, the clock, the task and its second
/// line; the corner buttons below. In the first 10 s of a start made here:
/// Wrong task? and Cancel. Still on it?: Keep going and Stop.
struct RunningPage: View {
  let model: RunningModel
  var still = false
  /// Draws its own corner buttons: false inside the TabView, which draws
  /// them (RunningPages).
  var ownBar = true
  @EnvironmentObject private var store: WatchStore
  @Environment(\.wristDim) private var dim
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.wristWidth) private var width

  private var t: RunningTimer { model.timer }

  private var first10: Bool { model.wrongTaskUntil != nil }
  private var waiting: Bool { model.waiting > 0 || model.startStatus == .waiting }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        hero
        cornerLine
        if type.stacksCorners {
          stacked.padding(.top, 8)
        }
      }
      .wristPage()
    }
    .toolbar {
      ToolbarItem(placement: .topBarLeading) { corner }
      if ownBar && !type.stacksCorners {
        ToolbarItemGroup(placement: .bottomBar) {
          RunningCorner(model: model, still: still, side: .leading)
          Spacer()
          if !first10 && !still { EstimateCentre(timer: t) }
          Spacer()
          RunningCorner(model: model, still: still, side: .trailing)
        }
      }
    }
  }

  /// The clock, the task and its second line: one VoiceOver element, read
  /// once, never the ticking seconds.
  private var hero: some View {
    let w = store.words
    let named = !t.title.isEmpty && !dim
    let second = still || !named ? sinceText : t.client
    return VStack(alignment: .leading, spacing: 0) {
      SessionClock(
        since: Date(ms: t.since), color: still ? WatchPalette.amber : WatchPalette.running,
        size: still ? WristMetrics.stillClock(width) : WristMetrics.clock(width)
      )
      .padding(.top, -6)
      Text(verbatim: named ? t.title : w.phone("timer_running"))
        .font(.headline)
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
      if !second.isEmpty {
        Text(verbatim: second).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spoken))
  }

  private var sinceText: String {
    let f = store.format
    return WatchFormat.fill(
      store.words.phone(f.beforeToday(t.since, now: store.now) ? "timer_since_yesterday" : "timer_since"),
      ["time": f.time(t.since)])
  }

  private var name: String { t.title.isEmpty ? store.words.phone("timer_running") : t.title }

  private var spoken: String {
    let w = store.words
    let session = store.format.duration(Int(max(0, store.now - t.since) / 1000))
    var parts = [name, session, sinceText]
    if still { parts.insert(w.phone("timer_still_on_it"), at: 0) }
    if !t.client.isEmpty && !still { parts.append(t.client) }
    return parts.joined(separator: ", ")
  }

  // MARK: The corner (D15)

  @ViewBuilder
  private var corner: some View {
    let w = store.words
    let f = store.format
    if still {
      CornerState(
        pose: .wary, texts: [(Text(verbatim: w.phone("timer_still_on_it")), w.phone("timer_still_on_it"))],
        tint: WatchPalette.amber,
        spoken: w.phone("timer_still_on_it"))
    } else if waiting {
      CornerState(
        pose: .awake, texts: [(Text(verbatim: w.own("corner_waiting")), w.own("corner_waiting"))], icon: "iphone.slash",
        spoken: waitingText(max(1, model.waiting), w))
    } else {
      CornerState(
        pose: .awake,
        texts: [
          (
            todayText(w.phone("today"), today: model.today, now: store.now, ticking: true, format: f),
            "\(w.phone("today")) \(f.duration(model.today + 60))"
          ),
          (todayDuration(today: model.today, now: store.now, ticking: true, format: f), f.duration(model.today + 60)),
        ],
        spoken: "\(w.phone("today")) \(f.duration(model.today))")
    }
  }

  @ViewBuilder
  private var cornerLine: some View {
    let w = store.words
    let f = store.format
    if still {
      CornerLine(text: Text(verbatim: w.phone("timer_still_on_it")), tint: WatchPalette.amber)
    } else if waiting {
      CornerLine(text: Text(verbatim: waitingText(max(1, model.waiting), w)), icon: "iphone.slash")
    } else {
      CornerLine(text: todayText(w.phone("today"), today: model.today, now: store.now, ticking: true, format: f))
    }
  }

  private var bills: String { store.format.duration(Int(max(0, store.now - t.since) / 1000)) }

  /// The corner buttons in the content at the accessibility sizes (D5):
  /// primary or destructive first.
  @ViewBuilder
  private var stacked: some View {
    let w = store.words
    VStack(spacing: 6) {
      if model.wrongTaskUntil != nil {
        WristButton(title: w.own("cancel"), symbol: "xmark") { store.cancelStart(t) }
          .accessibilityLabel(Text(verbatim: w.own("cancel_start", ["task": name])))
        NavigationLink {
          PickTaskView(purpose: .wrongTask(t))
        } label: {
          Text(verbatim: w.own("wrong_task")).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(WatchPalette.neutral)
      } else {
        if t.canStop {
          WristButton(
            title: still ? w.own("stop_now_bills", ["duration": bills]) : w.phone("stop"),
            symbol: "stop.fill", kind: .stop
          ) { store.stop(t) }
          .handGestureShortcut(.primaryAction, isEnabled: still || store.now >= model.doubleTapFrom)
        }
        if still {
          WristButton(title: w.phone("timer_keep_going"), symbol: "checkmark") { store.keepGoing(t) }
        } else {
          NavigationLink {
            SwitchToList(from: t)
          } label: {
            Label(w.own("switch"), systemImage: "arrow.left.arrow.right")
              .frame(maxWidth: .infinity, minHeight: 44)
          }
          .buttonStyle(.borderedProminent)
          .tint(WatchPalette.neutral)
          .accessibilityLabel(Text(verbatim: w.own("switch_task")))
        }
      }
    }
  }
}

/// One of Running's corner buttons (D16, D22, D28): Switch or Wrong task? or
/// Keep going on the leading side; Stop or Cancel on the trailing one.
struct RunningCorner: View {
  enum Side { case leading, trailing }

  let model: RunningModel
  var still = false
  let side: Side
  @EnvironmentObject private var store: WatchStore
  @Environment(\.wristDim) private var dim
  @Environment(\.wristWidth) private var width

  private var t: RunningTimer { model.timer }
  private var first10: Bool { model.wrongTaskUntil != nil }
  private var name: String { t.title.isEmpty ? store.words.phone("timer_running") : t.title }
  private var bills: String { store.format.duration(Int(max(0, store.now - t.since) / 1000)) }

  var body: some View {
    switch side {
    case .leading: leading
    case .trailing: trailing
    }
  }

  /// What each labelled corner button may take (D4, D84): Stop keeps its
  /// word only while Keep going fits on one line beside it, else it is the
  /// icon alone; then Keep going wraps if it must. Wrong task? has all but
  /// Cancel's circle.
  private var stopWidth: CGFloat {
    let bar = CornerFit.bar(width)
    let w = store.words
    let stop = CornerFit.labelled(w.phone("stop"), icon: true)
    let keep = CornerFit.labelled(w.phone("timer_keep_going"), icon: false)
    return stop + keep + CornerFit.gap <= bar ? stop : CornerFit.circle
  }

  private var leadingBudget: CGFloat {
    CornerFit.bar(width) - (t.canStop || first10 ? (still ? stopWidth : CornerFit.circle) + CornerFit.gap : 0)
  }
  @ViewBuilder
  private var leading: some View {
    let w = store.words
    if first10 {
      NavigationLink {
        PickTaskView(purpose: .wrongTask(t))
      } label: {
        CornerLabel(title: w.own("wrong_task"), budget: leadingBudget)
      }
      .opacity(dim ? 0.4 : 1)
    } else if still {
      Button {
        store.keepGoing(t)
      } label: {
        CornerLabel(title: w.phone("timer_keep_going"), budget: leadingBudget)
      }
      .opacity(dim ? 0.4 : 1)
    } else {
      NavigationLink {
        SwitchToList(from: t)
      } label: {
        Image(systemName: "arrow.left.arrow.right")
      }
      .accessibilityLabel(Text(verbatim: w.own("switch_task")))
      .opacity(dim ? 0.4 : 1)
    }
  }

  @ViewBuilder
  private var trailing: some View {
    let w = store.words
    if let until = model.wrongTaskUntil {
      Button {
        store.cancelStart(t)
      } label: {
        CancelRing(until: until, length: until - (t.startedHereAt ?? until))
      }
      .accessibilityLabel(Text(verbatim: w.own("cancel_start", ["task": name])))
      .opacity(dim ? 0.4 : 1)
    } else if t.canStop {
      if still && stopWidth > CornerFit.circle {
        Button {
          store.stop(t)
        } label: {
          CornerLabel(title: w.phone("stop"), icon: "stop.fill", budget: stopWidth)
        }
        .buttonStyle(.borderedProminent)
        .tint(WatchPalette.stop)
        .foregroundStyle(.white)
        .handGestureShortcut(.primaryAction)
        .accessibilityLabel(Text(verbatim: w.own("stop_now_bills", ["duration": bills])))
        .opacity(dim ? 0.4 : 1)
      } else {
        Button {
          store.stop(t)
        } label: {
          Image(systemName: "stop.fill").foregroundStyle(.white)
        }
        .tint(WatchPalette.stop)
        .handGestureShortcut(.primaryAction, isEnabled: still || store.now >= model.doubleTapFrom)
        .accessibilityLabel(
          Text(verbatim: still ? w.own("stop_now_bills", ["duration": bills]) : w.own("stop_task", ["task": name])))
        .opacity(dim ? 0.4 : 1)
      }
    }
  }
}

/// Crown page 1 (D30 to D33): four choices (15 and 30 minutes ago, the top of
/// the hour, an hour ago), each one tap to stop there, then Pick a time.
struct StoppedEarlierPage: View {
  let timer: RunningTimer
  @EnvironmentObject private var store: WatchStore
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.wristWidth) private var width
  @State private var opened: Int64?

  var body: some View {
    let w = store.words
    let now = opened ?? store.now
    let choices = store.format.stopChoices(since: timer.since, now: now)
    ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        Text(verbatim: w.own("stopped_earlier")).font(.headline)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isHeader)
        Text(verbatim: w.own("stop_at_finished")).font(.footnote).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        if !choices.isEmpty && timer.canStop {
          if twoColumns(choices, now: now) {
            grid(choices, now: now)
          } else {
            column(choices, now: now)
          }
        }
        if timer.canStop {
          NavigationLink {
            TimePickerView(mode: .stopAt(timer))
          } label: {
            Label(w.own("pick_a_time"), systemImage: "digitalcrown.arrow.clockwise")
              .multilineTextAlignment(.leading)
              .frame(maxWidth: .infinity, minHeight: 44)
          }
          .buttonStyle(.borderedProminent)
          .tint(WatchPalette.neutral)
        }
      }
      .wristPage()
    }
    .onAppear { if opened == nil { opened = store.now } }
  }

  /// Two columns while every label fits its cell (scaled to 0.8 at
  /// most), else one (D33): "vor 15 Min." doesn't fit a 41 mm cell. Measured,
  /// as a button proposes its label all the room there is.
  private func twoColumns(_ choices: [StopChoice], now: Int64) -> Bool {
    guard !type.stacksCorners else { return false }
    let cell = (CornerFit.bar(width) - 6) / 2
    let inner = cell - 14
    return choices.allSatisfy { c in
      // The time, a little scaled at most; what it bills on two lines at
      // most, no word of it broken ("Berech-net").
      let bills = billsText(c)
      let words = bills.split(separator: " ").map { CornerFit.width(String($0), .footnote) }
      return CornerFit.width(label(c, now: now), .body, weight: .semibold) * 0.8 <= inner
        && (words.max() ?? 0) <= inner && CornerFit.width(bills, .footnote) <= inner * 1.8
    }
  }

  private func billsText(_ c: StopChoice) -> String {
    store.words.own("bills", ["duration": store.format.duration(Int((c.at - timer.since) / 1000))])
  }

  private func label(_ c: StopChoice, now: Int64) -> String {
    let f = store.format
    return c.top ? f.time(c.at) : store.words.own("ago", ["duration": f.duration(Int((now - c.at) / 1000))])
  }

  private func grid(_ choices: [StopChoice], now: Int64) -> some View {
    VStack(spacing: 6) {
      ForEach(Array(stride(from: 0, to: choices.count, by: 2)), id: \.self) { i in
        HStack(spacing: 6) {
          cell(choices[i], now: now)
          if i + 1 < choices.count { cell(choices[i + 1], now: now) } else { Color.clear.frame(maxWidth: .infinity) }
        }
      }
    }
  }

  private func column(_ choices: [StopChoice], now: Int64) -> some View {
    VStack(spacing: 6) {
      ForEach(choices, id: \.at) { cell($0, now: now) }
    }
  }

  private func cell(_ c: StopChoice, now: Int64) -> some View {
    let w = store.words
    let f = store.format
    let label = label(c, now: now)
    let bills = billsText(c)
    return Button {
      store.stop(timer, stopAt: c.at)
    } label: {
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: label).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        Text(verbatim: bills).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
      }
      .multilineTextAlignment(.leading)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .rowButtonShape()
    .frame(maxWidth: .infinity)
    .accessibilityLabel(Text(verbatim: "\(w.own("stop_at", ["time": f.time(c.at)])), \(bills)"))
  }
}

/// Crown page 2, and the list Switch pushes (D34 to D37): "Then stops …",
/// the active company's start rows with ⇄, and Switched at in the corner.
/// Never the pins: a switch has no pin.
struct SwitchToList: View {
  let from: RunningTimer
  @EnvironmentObject private var store: WatchStore
  @State private var switchAt: Int64?

  var body: some View {
    let w = store.words
    let f = store.format
    let rows = store.engine.startRows(now: store.now)
    let fromName = from.title.isEmpty ? w.own("this_timer") : from.title
    ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        Text(
          verbatim: switchAt.map {
            w.own("switch_summary", ["from": fromName, "time": f.time($0), "to": w.own("the_new_task")])
          } ?? w.own("then_stops", ["task": fromName])
        )
        .wristName()
        .font(.footnote).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        if rows.isEmpty {
          Text(verbatim: w.own("open_phone_to_start")).font(.footnote).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(rows) { row in
          StartRowButton(row: row, purpose: .switchFrom(from), switchAt: switchAt)
        }
      }
      .wristPage()
    }
    .navigationTitle(Text(verbatim: w.own("switch_to")))
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        NavigationLink {
          TimePickerView(mode: .switchAt(from, chosen: $switchAt))
        } label: {
          Image(systemName: "clock.arrow.circlepath")
            .foregroundStyle(switchAt == nil ? Color.primary : WatchPalette.running)
        }
        .accessibilityLabel(Text(verbatim: w.own("switched_at")))
      }
    }
  }
}
