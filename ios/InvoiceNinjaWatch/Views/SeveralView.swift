import SwiftUI

/// Several timers (D6): a card each with the clock, the task (two lines) and
/// what tells them apart (the company when they differ, else the client),
/// and a 44 pt Stop. A stopped card stays in place in two rows: its name in
/// full, then "Stopped · 12m" and Undo. Stop both / Stop all is the last
/// thing the crown reaches; Double Tap does nothing here.
struct SeveralView: View {
  let model: SeveralModel
  @EnvironmentObject private var store: WatchStore
  @Environment(\.isLuminanceReduced) private var dim

  var body: some View {
    let w = store.words
    let f = store.format
    let count = model.timers.count
    ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        TodayText(today: model.today, now: store.now)
        ForEach(model.timers) { t in
          card(t)
        }
        ForEach(model.stopped) { row in
          StoppedCard(row: row)
        }
        if model.timers.filter(\.canStop).count > 1 {
          WristButton(
            title: count == 2 ? w.own("stop_both") : w.phone("stop_all"),
            symbol: "stop.fill", kind: .stop
          ) {
            store.stopAll(model.timers)
          }
        }
        WaitingLine(count: model.waiting, words: w)
      }
    }
    .navigationTitle(
      Text(verbatim: count == 1 ? w.own("one_timer") : w.own("timers_count", ["count": "\(count)"])))
  }

  private func card(_ t: RunningTimer) -> some View {
    let w = store.words
    let name = t.title.isEmpty ? w.phone("timer_running") : t.title
    let tell = model.showCompany ? t.company : t.client
    let since = WatchFormat.fill(w.phone("timer_since"), ["time": store.format.time(t.since)])
    return HStack(alignment: .center, spacing: 6) {
      VStack(alignment: .leading, spacing: 1) {
        SessionClock(since: Date(ms: t.since), size: 26)
        Text(verbatim: dim ? w.phone("timer_running") : name).font(.body.weight(.semibold)).lineLimit(2)
        Text(verbatim: [tell, t.title.isEmpty ? since : ""].filter { !$0.isEmpty }.joined(separator: " · "))
          .wristName()
          .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(
        Text(verbatim: [name, store.format.duration(Int((store.now - t.since) / 1000)), tell].filter { !$0.isEmpty }.joined(separator: ", ")))
      Spacer(minLength: 0)
      if t.canStop {
        Button {
          store.stop(t, fromSeveral: true)
        } label: {
          Image(systemName: "stop.fill").frame(width: 44, height: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(WatchPalette.stop)
        .foregroundStyle(.white)
        .frame(width: 48)
        .opacity(dim ? 0.4 : 1)
        .accessibilityLabel(Text(verbatim: w.own("stop_task", ["task": name])))
      }
    }
    .padding(8)
    .background(RoundedRectangle(cornerRadius: 12).fill(WatchPalette.card))
  }
}

/// A timer stopped from the several-timers screen: its name in full, then
/// "Stopped · 12m" and its own Undo (from 800 ms, for 15 minutes).
struct StoppedCard: View {
  let row: StoppedRow
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    let w = store.words
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 4) {
        Image(systemName: "checkmark.square.fill").foregroundStyle(WatchPalette.green)
          .accessibilityHidden(true)
        Text(verbatim: row.title.isEmpty ? w.phone("timer_running") : row.title).font(.headline)
          .fixedSize(horizontal: false, vertical: true)
          .wristName()
      }
      HStack {
        Text(verbatim: w.own("stopped_row", ["duration": store.format.duration(row.seconds)]))
          .font(.footnote).foregroundStyle(.secondary)
        Spacer()
        UndoButton(title: w.phone("undo"), from: row.undoFrom, now: store.now) {
          store.undoStop(group: row.stop.group)
        }
        .fixedSize()
      }
    }
    .padding(8)
    .background(RoundedRectangle(cornerRadius: 12).fill(WatchPalette.card))
  }
}
