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
    let showsSince = still || !named
    // "Still on it?" where the corner can't hold it (German): in amber, in
    // place of the start time, which the amber clock already counts from.
    let stillInBody = still && !type.stacksCorners && !CornerState.holds(w.phone("timer_still_on_it"), width: width)
    return VStack(alignment: .leading, spacing: 0) {
      SessionClock(
        since: Date(ms: t.since), color: still ? WatchPalette.amber : WatchPalette.running,
        size: still ? WristMetrics.stillClock(width) : WristMetrics.clock(width)
      )
      // The rounded digits' line box carries much more than they draw: a
      // trimmed one keeps 41 mm to one screen, with its page dots (U17).
      .padding(.top, -6)
      .padding(.bottom, -((still ? WristMetrics.stillClock(width) : WristMetrics.clock(width)) * 0.12).rounded())
      Text(verbatim: named ? t.title : w.phone("timer_running"))
        .font(.headline)
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
      if stillInBody {
        Text(verbatim: w.phone("timer_still_on_it")).font(.footnote.weight(.semibold))
          .foregroundStyle(WatchPalette.amber).lineLimit(1)
      } else if showsSince {
        sinceLine
      } else if !t.client.isEmpty {
        // Two lines before "…" (rule 4), but one in the 41 mm Always-On hero.
        Text(verbatim: t.client).font(.footnote).foregroundStyle(.secondary)
          .lineLimit(dim && width < 180 ? 1 : 2).fixedSize(horizontal: false, vertical: true)
      }
      // The task's time, when the bottom bar has no room for it (review U9).
      if !first10 && !still
        && !EstimateCentre.wordsFit(t, words: w, format: store.format, now: store.now, width: width)
      {
        EstimateCentre.words(t, words: w, format: store.format)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spoken))
  }

  /// "Since yesterday 10:33 PM", else "Since 10:33 PM", else the time
  /// alone: never cut (review U18).
  private var sinceLine: some View {
    let f = store.format
    let w = store.words
    let time = f.time(t.since)
    let plain = WatchFormat.fill(w.phone("timer_since"), ["time": time])
    return ViewThatFits(in: .horizontal) {
      Text(verbatim: sinceText).fixedSize()
      Text(verbatim: plain).fixedSize()
      Text(verbatim: time).lineLimit(1).minimumScaleFactor(0.8)
    }
    .font(.footnote).foregroundStyle(.secondary)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var sinceText: String {
    let f = store.format
    return WatchFormat.fill(
      store.words.phone(f.beforeToday(t.since, now: store.now) ? "timer_since_yesterday" : "timer_since"),
      ["time": f.time(t.since)])
  }

  private var name: String { t.title.isEmpty ? store.words.phone("timer_running") : t.title }

  private var spoken: String {
    Self.spoken(t, still: still, first10: first10, words: store.words, format: store.format, now: store.now, width: width)
  }

  /// The hero, read once: the name, the session in words, the start, the
  /// client, and the task's time when it is drawn here rather than under
  /// the bar (review round 3, F8).
  static func spoken(
    _ t: RunningTimer, still: Bool, first10: Bool, words w: WatchWords, format f: WatchFormat, now: Int64,
    width: CGFloat
  ) -> String {
    let name = t.title.isEmpty ? w.phone("timer_running") : t.title
    let since = WatchFormat.fill(
      w.phone(f.beforeToday(t.since, now: now) ? "timer_since_yesterday" : "timer_since"), ["time": f.time(t.since)])
    var parts = [name, f.spoken(Int(max(0, now - t.since) / 1000)), since]
    if still { parts.insert(w.phone("timer_still_on_it"), at: 0) }
    if !t.client.isEmpty && !still { parts.append(t.client) }
    if !first10 && !still && (t.estimate != nil || t.workedSoFar > 0)
      && !EstimateCentre.wordsFit(t, words: w, format: f, now: now, width: width)
    {
      parts.append(EstimateCentre.spoken(t, words: w, format: f, now: now))
    }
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
        spoken: "\(w.phone("today")) \(f.spoken(model.today))")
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
  private var spokenBills: String { store.format.spoken(Int(max(0, store.now - t.since) / 1000)) }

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
  private var spokenBills: String { store.format.spoken(Int(max(0, store.now - t.since) / 1000)) }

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
    // With room to spare: the toolbar's own spacing is more than it shows.
    return stop + keep + 2 * CornerFit.gap + 8 <= bar ? stop : CornerFit.circle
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
      .buttonStyle(CornerPillStyle())
      .opacity(dim ? 0.4 : 1)
    } else if still {
      Button {
        store.keepGoing(t)
      } label: {
        CornerLabel(title: w.phone("timer_keep_going"), budget: leadingBudget)
      }
      .buttonStyle(CornerPillStyle())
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
        .buttonStyle(CornerPillStyle(fill: WatchPalette.stop))
        .handGestureShortcut(.primaryAction)
        .accessibilityLabel(Text(verbatim: w.own("stop_now_bills", ["duration": spokenBills])))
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
          Text(verbatim: still ? w.own("stop_now_bills", ["duration": spokenBills]) : w.own("stop_task", ["task": name])))
        .opacity(dim ? 0.4 : 1)
      }
    }
  }
}

/// Crown page 1 (D30 to D33): four choices (15 and 30 minutes ago, the top of
/// the hour, an hour ago), each one tap to stop there, then Pick a time. The
/// choices are worked out every minute while the page shows, and again at
/// the tap (review C2): a page left open never stops at a stale time.
struct StoppedEarlierPage: View {
  let timer: RunningTimer
  @EnvironmentObject private var store: WatchStore
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.wristWidth) private var width
  @Environment(\.wristDim) private var dim

  var body: some View {
    let w = store.words
    TimelineView(.everyMinute) { context in
      let now = max(context.date.ms, store.now)
      let choices = store.format.stopChoices(since: timer.since, now: now)
      ScrollView {
        VStack(alignment: .leading, spacing: 6) {
          Text(verbatim: w.own("stopped_earlier")).font(.headline)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
          Text(verbatim: w.own("stop_at_finished")).font(.footnote).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
          if !choices.isEmpty && timer.canStop {
            // The cards' full width (review U10).
            Group {
              if twoColumns(choices, now: now) {
                grid(choices, now: now)
              } else {
                VStack(spacing: 6) {
                  ForEach(choices, id: \.at) { cell($0, now: now, inner: cellInner(columns: 1)) }
                }
              }
            }
            .padding(.horizontal, -WristMetrics.cardBleed(width))
            .opacity(dim ? 0.4 : 1)
          }
          if timer.canStop {
            NavigationLink {
              TimePickerView(mode: .stopAt(timer))
            } label: {
              Label(w.own("pick_a_time"), systemImage: "digitalcrown.arrow.clockwise")
                .font(.body.weight(.semibold))
                .multilineTextAlignment(.leading)
                .frame(minHeight: 28)
            }
            .buttonStyle(CardButtonStyle(fill: WatchPalette.neutral))
            .opacity(dim ? 0.4 : 1)
          }
        }
        .wristPage()
      }
    }
  }

  /// The room inside a chip (10 pt each side), the chips reaching to 3 pt
  /// from the screen's edges, as the cards do.
  private func cellInner(columns: Int) -> CGFloat {
    let span = width - 6
    return (span - CGFloat(columns - 1) * 6) / CGFloat(columns) - 20
  }

  /// Two columns while every chip's time fits on a line (scaled to 0.8 at
  /// most) and what it bills fits on two lines with no word broken; else one
  /// (D33, "vor 15 Min." at 41 mm). Measured: a button proposes its label all
  /// the room there is.
  private func twoColumns(_ choices: [StopChoice], now: Int64) -> Bool {
    guard !type.stacksCorners else { return false }
    let inner = cellInner(columns: 2)
    return choices.allSatisfy { c in
      // The time and what it bills each on one line, scaled to 0.8 at most.
      return CornerFit.width(label(c, now: now), .body, weight: .semibold) * 0.8 <= inner
        && CornerFit.width(billsText(c), .footnote) * 0.8 <= inner
    }
  }

  private func label(_ c: StopChoice, now: Int64) -> String {
    let f = store.format
    return c.top ? f.time(c.at) : store.words.own("ago", ["duration": f.duration(Int((now - c.at) / 1000))])
  }

  /// "Bills 1h 14m", never broken between its words (review U10).
  private func billsText(_ c: StopChoice) -> String {
    store.words.own("bills", ["duration": store.format.duration(Int((c.at - timer.since) / 1000))])
      .replacingOccurrences(of: " ", with: "\u{00A0}")
  }

  /// Rows of two, each row one height; an odd last chip spans both (U4).
  private func grid(_ choices: [StopChoice], now: Int64) -> some View {
    let inner = cellInner(columns: 2)
    return VStack(spacing: 6) {
      ForEach(Array(stride(from: 0, to: choices.count, by: 2)), id: \.self) { i in
        if i + 1 < choices.count {
          HStack(spacing: 6) {
            cell(choices[i], now: now, inner: inner)
            cell(choices[i + 1], now: now, inner: inner)
          }
          .fixedSize(horizontal: false, vertical: true)
        } else {
          cell(choices[i], now: now, inner: cellInner(columns: 1))
        }
      }
    }
  }

  private func cell(_ c: StopChoice, now: Int64, inner: CGFloat) -> some View {
    let w = store.words
    let f = store.format
    let label = label(c, now: now)
    let bills = billsText(c)
    return Button {
      // Worked out again at the tap: "15m ago" from now, not from when the
      // page last drew (review C2).
      guard let at = f.current(c, since: timer.since, now: store.now) else { return }
      store.stop(timer, stopAt: at)
    } label: {
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: label).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        // One line, then a scaled line, then two lines.
        // As drawn, not predicted (U19): whole, then at 0.8, then scaled
        // to fit; never cut, never broken.
        ViewThatFits(in: .horizontal) {
          Text(verbatim: bills).font(.footnote).fixedSize()
          Text(verbatim: bills).font(.system(size: (UIFont.preferredFont(forTextStyle: .footnote).pointSize * 0.8).rounded()))
            .fixedSize()
          Text(verbatim: bills).font(.footnote).lineLimit(1).minimumScaleFactor(0.5)
        }
        .foregroundStyle(.secondary)
      }
      .multilineTextAlignment(.leading)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .buttonStyle(ChipButtonStyle())
    .accessibilityLabel(Text(verbatim:
      "\(w.own("stop_at", ["time": f.time(c.at)])), \(w.own("bills", ["duration": f.spoken(Int((c.at - timer.since) / 1000))]))"))
  }
}

/// A Stopped earlier? chip: 10 pt inside a 12 pt rounded fill, its cell's
/// whole height.
private struct ChipButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .padding(10)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(
        RoundedRectangle(cornerRadius: 12).fill(WatchPalette.row.opacity(configuration.isPressed ? 0.7 : 1)))
      .contentShape(RoundedRectangle(cornerRadius: 12))
  }
}

/// Crown page 2, and the list Switch pushes (D34 to D37): "Switch to" as the
/// page's own headline (a title bar cut "Wechseln zu" at 41 mm; review U1),
/// "Then stops …", the active company's start rows with ⇄, and Switched at
/// in the corner. Never the pins: a switch has no pin.
struct SwitchToList: View {
  let from: RunningTimer
  @EnvironmentObject private var store: WatchStore
  @Environment(\.wristDim) private var dim
  @State private var switchAt: Int64?

  var body: some View {
    let w = store.words
    let f = store.format
    let rows = store.engine.startRows(now: store.now)
    let fromName = from.title.isEmpty ? w.own("this_timer") : from.title
    ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        Text(verbatim: w.own("switch_to")).font(.headline)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isHeader)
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
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        NavigationLink {
          TimePickerView(mode: .switchAt(from, chosen: $switchAt))
        } label: {
          Image(systemName: "clock.arrow.circlepath")
            .foregroundStyle(switchAt == nil ? Color.primary : WatchPalette.running)
        }
        .accessibilityLabel(Text(verbatim: w.own("switched_at")))
        .opacity(dim ? 0.4 : 1)
      }
    }
  }
}
