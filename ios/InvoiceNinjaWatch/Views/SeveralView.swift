import SwiftUI

/// Several timers (DECISIONS § L): a card each, newest first, with a 30 pt
/// clock, the task (two lines) and what tells it apart (the company when the
/// companies differ, else the client), and a 40 pt red Stop in a 44 pt
/// target. A card stopped here stays in place with the seal and its own
/// Undo. Then Stop both / Stop all, Today and the waiting line; the crown
/// scrolls, there are no pages; Double Tap does nothing here.
struct SeveralView: View {
  let model: SeveralModel
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    let w = store.words
    let f = store.format
    let count = model.timers.count
    let label = count == 1 ? w.own("one_timer") : w.own("timers_count", ["count": "\(count)"])
    ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        CornerLine(text: Text(verbatim: label))
        // Every card where it was, running or stopped (review U12): a stop
        // never slides the next card's Stop under the finger.
        ForEach(model.items) { item in
          switch item {
          case .running(let t): SeveralCard(timer: t, showCompany: model.showCompany)
          case .stopped(let row): StoppedCard(row: row)
          }
        }
        if model.timers.filter(\.canStop).count > 1 {
          WristButton(
            title: count == 2 ? w.own("stop_both") : w.phone("stop_all"),
            symbol: "stop.fill", kind: .stop
          ) {
            store.stopAll(model.timers)
          }
        }
        Text(verbatim: "\(w.phone("today")) \(f.duration(model.today))")
          .font(.footnote).foregroundStyle(.secondary)
        WaitingLine(count: model.waiting, words: w)
      }
      .wristPage()
    }
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        CornerState(pose: .awake, texts: [(Text(verbatim: label), label)], spoken: label)
      }
    }
  }
}

/// One running timer's card (D58, D59, D61).
struct SeveralCard: View {
  let timer: RunningTimer
  let showCompany: Bool
  @EnvironmentObject private var store: WatchStore
  @Environment(\.wristDim) private var dim

  var body: some View {
    let w = store.words
    let t = timer
    let still = t.stillOnItAt.map { $0 <= store.now } ?? false
    let name = t.title.isEmpty ? w.phone("timer_running") : t.title
    let since = WatchFormat.fill(w.phone("timer_since"), ["time": store.format.time(t.since)])
    let tell = showCompany ? t.company : (dim || t.title.isEmpty ? since : t.client)
    HStack(alignment: .center, spacing: 6) {
      VStack(alignment: .leading, spacing: 0) {
        SessionClock(since: Date(ms: t.since), color: still ? WatchPalette.amber : WatchPalette.running, size: 30)
        Text(verbatim: dim ? w.phone("timer_running") : name).font(.headline).lineLimit(2)
        if still {
          Text(verbatim: w.phone("timer_still_on_it")).font(.footnote).foregroundStyle(WatchPalette.amber)
        } else if !tell.isEmpty {
          Text(verbatim: tell).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(NameUnlessCompany(company: showCompany || dim || t.title.isEmpty))
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(
        Text(verbatim: [name, store.format.spoken(Int((store.now - t.since) / 1000)), still ? w.phone("timer_still_on_it") : tell]
          .filter { !$0.isEmpty }.joined(separator: ", ")))
      Spacer(minLength: 0)
      if t.canStop {
        Button {
          store.stop(t, fromSeveral: true)
        } label: {
          ZStack {
            Circle().fill(WatchPalette.stop).frame(width: 40, height: 40)
            Image(systemName: "stop.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
          }
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(dim ? 0.4 : 1)
        .accessibilityLabel(Text(verbatim: w.own("stop_task", ["task": name])))
      }
    }
    .cardFill()
  }
}

/// A company name stays visible in Always-On (D10), and so does "Since";
/// a client is a name.
private struct NameUnlessCompany: ViewModifier {
  let company: Bool

  func body(content: Content) -> some View {
    if company { content } else { content.wristName() }
  }
}

/// A timer stopped from the several-timers screen (D60): the seal, its name
/// in full, then "Stopped · 12m" and its own Undo (from 800 ms, for 15
/// minutes).
struct StoppedCard: View {
  let row: StoppedRow
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    let w = store.words
    VStack(alignment: .leading, spacing: 2) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        WatchNinja(pose: .stamped, width: 20).accessibilityHidden(true)
        Text(verbatim: row.title.isEmpty ? w.phone("timer_running") : row.title).font(.headline)
          .fixedSize(horizontal: false, vertical: true)
          .wristName()
      }
      // "Stopped · 24m" and Undo side by side while both fit whole, else
      // Undo goes under it (German: "Angehalten · 24m").
      let words = Text(verbatim: w.own("stopped_row", ["duration": store.format.duration(row.seconds)])
        .replacingOccurrences(of: " · ", with: "\u{00A0}· "))
        .font(.footnote).foregroundStyle(.secondary)
      let undo = UndoButton(title: w.phone("timer_undo_stop"), from: row.undoFrom, now: store.now) {
        store.undoStop(group: row.stop.group)
      }
      ViewThatFits(in: .horizontal) {
        HStack {
          words.fixedSize()
          Spacer(minLength: 4)
          undo.fixedSize()
        }
        VStack(alignment: .leading, spacing: 6) {
          words.fixedSize(horizontal: false, vertical: true)
          undo
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .cardFill()
  }
}
