import SwiftUI

/// Stopped at…, Change end time and Switched at… (D14): presets first
/// (the hour, −30m, −1h), then the crown in 5-minute steps, each showing
/// what it bills. Never before the session's start, never after now.
struct TimePickerView: View {
  enum Mode {
    case stopAt(RunningTimer)
    case changeEnd(group: String, since: Int64, stoppedAt: Int64)
    case switchAt(RunningTimer, chosen: Binding<Int64?>)
  }

  let mode: Mode
  @EnvironmentObject private var store: WatchStore
  @Environment(\.dismiss) private var dismiss
  @State private var crown = 0.0
  @State private var opened = Date().ms

  private var since: Int64 {
    switch mode {
    case .stopAt(let t), .switchAt(let t, _): t.since
    case .changeEnd(_, let since, _): since
    }
  }

  /// Every choice, latest first: now, then each 5 minutes back to the start.
  private var choices: [Int64] {
    let step: Int64 = 5 * 60_000
    var out: [Int64] = [opened]
    var t = opened / step * step
    if t == opened { t -= step }
    while t > since && out.count < 300 {
      out.append(t)
      t -= step
    }
    if out.last != since { out.append(since) }
    return out
  }

  private var presets: [Int64] {
    let hour: Int64 = 3_600_000
    let top = opened / hour * hour
    return [top, opened - 30 * 60_000, opened - hour].filter { $0 > since && $0 < opened }
  }

  private var index: Int { min(max(0, Int(crown.rounded())), choices.count - 1) }

  var body: some View {
    let w = store.words
    let f = store.format
    let list = choices
    let picked = list[index]
    VStack(spacing: 4) {
      HStack(spacing: 4) {
        ForEach(presets, id: \.self) { p in
          Button {
            crown = Double(list.firstIndex { $0 <= p } ?? 0)
          } label: {
            Text(verbatim: p == presets.first && p % 3_600_000 == 0 ? f.time(p) : "−\(f.duration(Int((opened - p) / 1000)))")
              .font(.footnote).lineLimit(1).minimumScaleFactor(0.6)
          }
          .buttonStyle(.bordered)
        }
      }
      VStack(spacing: 0) {
        if index + 1 < list.count { row(list[index + 1], f: f).foregroundStyle(.secondary).font(.footnote) }
        row(picked, f: f).font(.title3.weight(.semibold))
          .padding(.horizontal, 6)
          .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white, lineWidth: 1.5))
        if index > 0 { row(list[index - 1], f: f).foregroundStyle(.secondary).font(.footnote) }
      }
      .focusable()
      .digitalCrownRotation(
        $crown, from: 0, through: Double(max(0, list.count - 1)), by: 1, sensitivity: .medium,
        isContinuous: false, isHapticFeedbackEnabled: true)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(verbatim: "\(f.time(picked)), \(w.own("bills", ["duration": f.duration(Int((picked - since) / 1000))]))"))
      .accessibilityAdjustableAction { direction in
        switch direction {
        case .increment: crown = max(0, crown - 1)
        case .decrement: crown = min(Double(list.count - 1), crown + 1)
        @unknown default: break
        }
      }
      if case .switchAt(let t, _) = mode {
        Text(verbatim: w.own("switch_summary", [
          "from": t.title.isEmpty ? w.own("this_timer") : t.title, "time": f.time(picked), "to": w.own("the_new_task"),
        ]))
        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
      }
      commit(picked)
    }
    .navigationTitle(Text(verbatim: title))
  }

  private var title: String {
    switch mode {
    case .switchAt: store.words.own("switched_at")
    default: store.words.own("stopped_at_title")
    }
  }

  private func row(_ t: Int64, f: WatchFormat) -> some View {
    HStack(spacing: 4) {
      Text(verbatim: f.time(t)).monospacedDigit()
      Text(verbatim: f.duration(Int((t - since) / 1000))).font(.footnote).foregroundStyle(.secondary)
    }
  }

  @ViewBuilder
  private func commit(_ picked: Int64) -> some View {
    let w = store.words
    let f = store.format
    switch mode {
    case .stopAt(let t):
      WristButton(title: w.own("stop_at", ["time": f.time(picked)]), symbol: "stop.fill", kind: .stop) {
        store.stop(t, stopAt: picked)
        dismiss()
      }
    case .changeEnd(let group, _, _):
      WristButton(title: w.own("stop_at", ["time": f.time(picked)]), symbol: "stop.fill", kind: .stop) {
        store.changeEndTime(group: group, stopAt: picked)
        dismiss()
      }
    case .switchAt(_, let chosen):
      // Neutral: the commit only sets the time; a row then switches.
      WristButton(title: w.own("switch_at", ["time": f.time(picked)]), symbol: "arrow.left.arrow.right") {
        chosen.wrappedValue = picked == opened ? nil : picked
        dismiss()
      }
    }
  }
}
