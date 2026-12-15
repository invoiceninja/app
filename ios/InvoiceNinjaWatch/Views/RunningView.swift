import SwiftUI

/// One timer running: the ninja with Today, the session clock, the task (two
/// lines) and its client, Task of its estimate; Switch and Stop. Under the
/// crown, Stopped earlier? first, then Switch to. For the first 10 seconds
/// of a start made here (30 with VoiceOver) the left button is Wrong task?
/// and Stop is Cancel; the positions never move (D12). Double Tap is Stop
/// once the timer has run 5 s (D10).
struct RunningView: View {
  let model: RunningModel
  @EnvironmentObject private var store: WatchStore
  @Environment(\.isLuminanceReduced) private var dim
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let t = model.timer
    let now = store.now
    let w = store.words
    ScrollView {
      VStack(alignment: .leading, spacing: 4) {
        RunningHero(timer: t, today: model.today, showCompany: model.showCompany)
        if model.startStatus == .waiting {
          StatusBox(status: .waiting, words: w)
        }
        TaskLine(timer: t, words: w, format: store.format, now: now)
        buttons(t, now: now)
        if model.wrongTaskUntil == nil {
          NavigationLink {
            TimePickerView(mode: .stopAt(t))
          } label: {
            VStack(alignment: .leading, spacing: 2) {
              Label(w.own("stopped_earlier"), systemImage: "clock.arrow.circlepath").font(.body.weight(.semibold))
              Text(verbatim: w.own("pick_time")).font(.footnote).foregroundStyle(.secondary)
            }
          }
          .rowButtonShape()
          .accessibilityHint(Text(verbatim: w.own("pick_time")))
          if !model.switchRows.isEmpty {
            SwitchRows(from: t, rows: model.switchRows)
          }
        }
        WaitingLine(count: model.waiting, words: w)
      }
    }
  }

  @ViewBuilder
  private func buttons(_ t: RunningTimer, now: Int64) -> some View {
    let w = store.words
    let window = model.wrongTaskUntil
    let name = t.title.isEmpty ? w.phone("timer_running") : t.title
    let left = Group {
      if window != nil {
        NavigationLink {
          PickTaskView(purpose: .wrongTask(t))
        } label: {
          Text(verbatim: w.own("wrong_task")).frame(maxWidth: .infinity, minHeight: 44)
        }
        .tint(WatchPalette.neutral)
      } else {
        NavigationLink {
          PickTaskView(purpose: .switchFrom(t))
        } label: {
          Label(w.own("switch"), systemImage: "arrow.left.arrow.right").frame(maxWidth: .infinity, minHeight: 44)
        }
        .tint(WatchPalette.neutral)
        .accessibilityLabel(Text(verbatim: w.own("switch_task")))
      }
    }
    .buttonStyle(.borderedProminent)
    .opacity(dim ? 0.4 : 1)
    let right = Group {
      if let until = window {
        Button {
          store.cancelStart(t)
        } label: {
          CancelLabel(text: w.own("cancel"), until: until, length: until - (t.startedHereAt ?? until))
        }
        .accessibilityLabel(Text(verbatim: w.own("cancel_start", ["task": name])))
      } else if t.canStop {
        Button {
          store.stop(t)
        } label: {
          Label(w.phone("stop"), systemImage: "stop.fill").frame(maxWidth: .infinity, minHeight: 44)
        }
        .handGestureShortcut(.primaryAction, isEnabled: now >= model.doubleTapFrom)
        .accessibilityLabel(Text(verbatim: w.own("stop_task", ["task": name])))
      }
    }
    .buttonStyle(.borderedProminent)
    .tint(WatchPalette.stop)
    .foregroundStyle(.white)
    .opacity(dim ? 0.4 : 1)
    if typeSize.isAccessibilitySize {
      // Stop first and full width; Switch under it.
      VStack(spacing: 6) {
        right
        left
      }
    } else {
      HStack(spacing: 6) {
        left
        right
      }
    }
  }
}

/// The draining ring of Cancel: the window as it runs out.
struct CancelLabel: View {
  let text: String
  let until: Int64
  let length: Int64

  var body: some View {
    HStack(spacing: 4) {
      let end = Date(ms: until)
      ProgressView(
        timerInterval: end.addingTimeInterval(-TimeInterval(max(1, length)) / 1000)...end, countsDown: true,
        label: { EmptyView() }, currentValueLabel: { EmptyView() }
      )
      .progressViewStyle(.circular)
      .frame(width: 16, height: 16)
      .tint(.white)
      Text(verbatim: text)
    }
    .frame(maxWidth: .infinity, minHeight: 44)
  }
}

/// The top of a running screen: the ninja and Today, the clock, the task.
/// One VoiceOver element, read once a minute, never the ticking seconds.
struct RunningHero: View {
  let timer: RunningTimer
  let today: Int
  var showCompany = false
  var pose: NinjaBeat = .awake
  var clockColor: Color = WatchPalette.running
  @EnvironmentObject private var store: WatchStore
  @Environment(\.isLuminanceReduced) private var dim

  var body: some View {
    let w = store.words
    let f = store.format
    let now = store.now
    let since = Date(ms: timer.since)
    let sinceText = WatchFormat.fill(
      w.phone(f.beforeToday(timer.since, now: now) ? "timer_since_yesterday" : "timer_since"),
      ["time": f.time(timer.since)])
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        NinjaHero(pose: pose, width: 28, badge: pose == .wary ? "?" : nil)
        TodayText(today: today, now: now, ticking: true)
      }
      SessionClock(since: since, color: clockColor)
      if timer.title.isEmpty || dim {
        // App Lock (or Always-On): no names anywhere.
        Text(verbatim: w.phone("timer_running")).font(.headline)
        Text(verbatim: sinceText).font(.footnote).foregroundStyle(.secondary)
      } else {
        Text(verbatim: timer.title).font(.headline).lineLimit(2)
        let second = [showCompany ? timer.company : "", timer.client].filter { !$0.isEmpty }.joined(separator: " · ")
        if !second.isEmpty {
          Text(verbatim: second).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spoken(sinceText: sinceText, now: now)))
  }

  private func spoken(sinceText: String, now: Int64) -> String {
    let w = store.words
    let f = store.format
    let session = f.duration(Int((now - timer.since) / 1000))
    let name = timer.title.isEmpty ? w.phone("timer_running") : timer.title
    return [name, session, sinceText, "\(w.phone("today")) \(f.duration(today))"].joined(separator: ", ")
  }
}

/// "Today 2h 51m": ticking with timers running (by the minute).
struct TodayText: View {
  let today: Int
  let now: Int64
  var ticking = false
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    let label = store.words.phone("today")
    Group {
      if ticking {
        Text("\(label) \(MinutesText.text(Date(ms: now - Int64(today) * 1000)))")
      } else {
        Text(verbatim: "\(label) \(store.format.duration(today))")
      }
    }
    .font(.footnote)
    .foregroundStyle(.secondary)
    .lineLimit(1)
  }
}

/// Switch to: "Then stops …", the Now chip (Switched at…), and the rows.
struct SwitchRows: View {
  let from: RunningTimer
  let rows: [StartRow]
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    let w = store.words
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(verbatim: w.own("switch_to")).font(.footnote.weight(.semibold))
          .accessibilityAddTraits(.isHeader)
        Spacer()
        NavigationLink {
          PickTaskView(purpose: .switchFrom(from), pickTime: true)
        } label: {
          Label(w.own("switch_now"), systemImage: "clock").font(.footnote)
        }
        .buttonStyle(.bordered)
        .fixedSize()
      }
      ForEach(rows) { row in
        StartRowButton(row: row, purpose: .switchFrom(from))
      }
    }
  }
}

/// Still on it?: stacked full width, Stop now says what it bills; Double Tap
/// is Stop now.
struct StillOnItView: View {
  let model: RunningModel
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    let t = model.timer
    let w = store.words
    let f = store.format
    let bills = f.duration(Int((store.now - t.since) / 1000))
    ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        Text(verbatim: w.phone("timer_still_on_it")).font(.headline).foregroundStyle(WatchPalette.amber)
          .accessibilityAddTraits(.isHeader)
        RunningHero(timer: t, today: model.today, showCompany: model.showCompany, pose: .wary, clockColor: WatchPalette.amber)
        if t.canStop {
          Button {
            store.stop(t)
          } label: {
            Label(w.own("stop_now_bills", ["duration": bills]), systemImage: "stop.fill")
              .frame(maxWidth: .infinity, minHeight: 44)
          }
          .buttonStyle(.borderedProminent)
          .tint(WatchPalette.stop)
          .foregroundStyle(.white)
          .handGestureShortcut(.primaryAction)
          NavigationLink {
            TimePickerView(mode: .stopAt(t))
          } label: {
            Label(w.own("stopped_at_button"), systemImage: "clock").frame(maxWidth: .infinity, minHeight: 44)
          }
          .buttonStyle(.borderedProminent)
          .tint(WatchPalette.neutral)
        }
        WristButton(title: w.phone("timer_keep_going")) { store.keepGoing(t) }
        WaitingLine(count: model.waiting, words: w)
      }
    }
  }
}
