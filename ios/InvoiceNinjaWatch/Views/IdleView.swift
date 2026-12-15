import SwiftUI

/// Nothing running: the stop on top while its Undo lasts, else the doze face
/// and Today; then the start list (D16: the active company's), a booked job
/// a row like any other.
struct IdleView: View {
  let model: IdleModel
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    let w = store.words
    let f = store.format
    ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        if let stopped = model.stopped {
          StoppedBlock(model: stopped)
        } else {
          HStack(spacing: 6) {
            NinjaHero(pose: .doze, width: 30)
            VStack(alignment: .leading, spacing: 0) {
              Text(verbatim: w.own("nothing_running")).font(.headline)
              if let asOf = model.asOf {
                Text(verbatim: w.own("as_of", ["time": f.dayTime(asOf, now: store.now)]))
                  .font(.footnote).foregroundStyle(.secondary)
              } else {
                TodayText(today: model.today, now: store.now)
              }
            }
          }
          .accessibilityElement(children: .combine)
        }
        ForEach(model.cards) { card in
          StoppedCard(row: card)
        }
        WaitingLine(count: model.waiting, words: w)
        if let heading = model.heading {
          Text(verbatim: heading).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
        }
        if model.rows.isEmpty || model.asOf != nil {
          Text(verbatim: w.own("open_phone_to_start")).font(.footnote).foregroundStyle(.secondary)
        }
        ForEach(model.rows) { row in
          StartRowButton(row: row, purpose: .start, locked: model.locked)
        }
      }
    }
    .navigationTitle(Text(verbatim: w.own("timer")))
  }
}

/// The stamped back, the frozen time, what stopped, where the time is; Undo
/// Stop from 800 ms (D13) for 15 minutes and Change end time under it.
/// After Stop both: each task with its time, one Undo.
struct StoppedBlock: View {
  let model: StoppedModel
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    let w = store.words
    let f = store.format
    let now = store.now
    VStack(alignment: .leading, spacing: 6) {
      if model.rows.count == 1, let row = model.rows.first {
        HStack {
          Spacer()
          NinjaHero(pose: .stamped, width: 30)
          Spacer()
        }
        Text(verbatim: f.clock(row.seconds))
          .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity)
          .minimumScaleFactor(0.5)
          .lineLimit(1)
        Text(verbatim: row.title.isEmpty ? w.phone("timer_running") : row.title)
          .wristName()
          .font(.headline).lineLimit(2).frame(maxWidth: .infinity)
          .multilineTextAlignment(.center)
        Text(verbatim: f.span(row.stop.ref.runningSince, row.stop.stopAt).components(separatedBy: " (").first ?? "")
          .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
      } else {
        HStack(spacing: 6) {
          NinjaHero(pose: .stamped, width: 26)
          Text(verbatim: model.rows.count == 2 ? w.own("both_stopped") : w.own("count_stopped", ["count": "\(model.rows.count)"]))
            .font(.headline)
        }
        ForEach(model.rows) { row in
          HStack {
            Text(verbatim: row.title.isEmpty ? w.phone("timer_running") : row.title).lineLimit(1)
              .wristName()
            Spacer()
            Text(verbatim: f.duration(row.seconds)).monospacedDigit()
          }
          .font(.footnote)
        }
      }
      StatusBox(status: model.status, words: w)
      UndoButton(
        title: model.rows.count == 1 ? w.phone("timer_undo_stop")
          : (model.rows.count == 2 ? w.own("undo_stop_both") : w.own("undo_stop_all")),
        from: model.undoFrom, now: now
      ) {
        store.undoStop(group: model.group)
      }
      if model.rows.count == 1, let row = model.rows.first {
        NavigationLink {
          TimePickerView(mode: .changeEnd(group: model.group, since: row.stop.ref.runningSince, stoppedAt: row.stop.stoppedAt))
        } label: {
          Label(w.own("change_end_time"), systemImage: "clock").frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(WatchPalette.neutral)
      }
    }
  }
}

/// Undo appears with the stamp but takes taps only from [from] (800 ms
/// after the Stop), so a second press can't flip the stop back. Never a
/// Double Tap target.
struct UndoButton: View {
  let title: String
  let from: Int64
  let now: Int64
  let action: () -> Void

  var body: some View {
    TimelineView(.explicit([Date(), Date(ms: from)])) { context in
      WristButton(
        title: title, symbol: "arrow.uturn.backward", enabled: max(context.date.ms, now) >= from, action: action)
    }
  }
}

/// What a start row is for.
enum StartPurpose {
  case start
  case switchFrom(RunningTimer)
  case wrongTask(RunningTimer)
}

/// A start row: the whole row is the target, ▶ a cue. A booked job opens its
/// answers; what only the iPhone can plan says so.
struct StartRowButton: View {
  let row: StartRow
  let purpose: StartPurpose
  var locked = false
  /// Switched at… chosen on the Now chip.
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
        RowLabel(row: row, locked: locked, symbol: symbol, cue: WatchPalette.running)
      }
      .rowButtonShape()
      .accessibilityLabel(Text(verbatim: w.own("start_task", ["task": name])))
    case .booked:
      NavigationLink {
        BookedQuestionView(row: row, purpose: purpose, switchAt: switchAt)
      } label: {
        RowLabel(row: row, locked: locked, symbol: symbol, cue: WatchPalette.running)
      }
      .rowButtonShape()
    case .phone:
      NavigationLink {
        MessageView(title: name, message: w.own("needs_phone_body"), pose: .doze)
      } label: {
        RowLabel(row: row, locked: locked, symbol: "iphone", cue: .secondary, note: w.own("needs_phone"))
      }
      .rowButtonShape()
    }
  }

  private var name: String {
    locked || row.recent.title.isEmpty ? store.words.own("resume_last_task") : row.recent.title
  }

  private var symbol: String {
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

struct RowLabel: View {
  let row: StartRow
  var locked = false
  let symbol: String
  let cue: Color
  var note: String? = nil
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    let w = store.words
    let f = store.format
    HStack(alignment: .center, spacing: 6) {
      VStack(alignment: .leading, spacing: 1) {
        if locked || row.recent.title.isEmpty {
          Text(verbatim: w.own("resume_last_task")).font(.body.weight(.semibold))
          let company = store.engine.projection?.companyName(row.recent.companyId) ?? ""
          let stopped = row.recent.lastWorked.map { w.own("stopped_time", ["time": f.dayTime($0, now: store.now)]) } ?? ""
          Text(verbatim: [company, stopped].filter { !$0.isEmpty }.joined(separator: " · "))
            .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
          Text(verbatim: row.recent.title).font(.body.weight(.semibold)).lineLimit(2).wristName()
          if !row.recent.client.isEmpty {
            Text(verbatim: row.recent.client).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
              .wristName()
          }
        }
        if let b = row.recent.booking {
          Text(verbatim: w.phone("booked_from_to", ["start": f.time(b.start), "end": f.time(b.end)]))
            .font(.footnote).foregroundStyle(.secondary)
        }
        if let note {
          Text(verbatim: note).font(.footnote).foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: 4)
      Image(systemName: symbol).foregroundStyle(cue).accessibilityHidden(true)
    }
    .multilineTextAlignment(.leading)
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
  }
}

/// A booked job asked on the wrist (D4): the answers the phone planned in
/// advance. Both while the booking is under way; only Start now for one later
/// today. A tap starts it at once, phone or no phone.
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
            .font(.footnote).foregroundStyle(.secondary)
        }
        ForEach(answers, id: \.answer) { a in
          Button {
            act(a)
          } label: {
            HStack {
              Image(systemName: "play.fill").foregroundStyle(WatchPalette.running).accessibilityHidden(true)
              VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title(a, alone: answers.count == 1)).font(.body.weight(.semibold))
                Text(verbatim: detail(a, alone: answers.count == 1)).font(.footnote).foregroundStyle(.secondary)
              }
              Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          }
          .rowButtonShape()
          .accessibilityLabel(
            Text(verbatim: a.answer == "booking" ? w.own("start_task_from_booking", ["task": name]) : w.own("start_task", ["task": name])))
        }
        if answers.count == 1, answers[0].answer == "now", let b = row.recent.booking {
          Text(verbatim: w.own("booking_stays", ["duration": f.duration(Int((b.end - b.start) / 1000))]))
            .font(.footnote).foregroundStyle(.secondary)
        }
      }
    }
  }

  private func title(_ a: WatchProjection.Answer, alone: Bool) -> String {
    let w = store.words
    if a.answer == "booking" { return w.phone("start_from_booking") }
    return alone ? w.own("start_now") : w.phone("start_from_now")
  }

  private func detail(_ a: WatchProjection.Answer, alone: Bool) -> String {
    let w = store.words
    let f = store.format
    if a.answer == "booking" {
      return WatchFormat.fill(w.phone("timer_since"), ["time": f.time(a.startAt ?? row.recent.booking?.start ?? store.now)])
    }
    if alone, let b = row.recent.booking { return w.own("moves_booking", ["time": f.time(b.start)]) }
    return w.own("starts_at", ["time": f.time(switchAt ?? store.now)])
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

/// The list a Switch or Wrong task? pushes (the crown reaches the same rows
/// on the running screen). [pickTime]: Switched at… first.
struct PickTaskView: View {
  let purpose: StartPurpose
  var pickTime = false
  @EnvironmentObject private var store: WatchStore
  @State private var switchAt: Int64?

  var body: some View {
    if case .wrongTask(let t) = purpose {
      // The phone takes the swap only in the first seconds after the start's
      // tap: past them the list says so instead of doing nothing.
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
    let rows = store.engine.startRows(now: store.now)
    return ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        if case .switchFrom(let t) = purpose {
          Text(verbatim: w.own("then_stops", ["task": t.title.isEmpty ? w.own("this_timer") : t.title]))
            .wristName()
            .font(.footnote).foregroundStyle(.secondary)
          if pickTime {
            NavigationLink {
              TimePickerView(mode: .switchAt(t, chosen: $switchAt))
            } label: {
              Label(
                switchAt.map { w.own("switch_at", ["time": store.format.time($0)]) } ?? w.own("switched_at"),
                systemImage: "clock")
            }
            .buttonStyle(.bordered)
          }
        }
        if rows.isEmpty {
          Text(verbatim: w.own("open_phone_to_start")).font(.footnote).foregroundStyle(.secondary)
        }
        ForEach(rows) { row in
          StartRowButton(row: row, purpose: purpose, switchAt: switchAt)
        }
      }
    }
  }
}
