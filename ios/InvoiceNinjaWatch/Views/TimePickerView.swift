import SwiftUI

/// Stopped at, Change end time and Switched at (DECISIONS § K): latest first
/// in 5-minute steps on the clock, from now down to the session's start. The
/// later choice above, the chosen one with what it bills, the earlier one
/// below; turning the crown up moves to earlier times, as scrolling a list.
/// One full-width button in the bottom bar commits.
struct TimePickerView: View {
  enum Mode {
    case stopAt(RunningTimer)
    /// [end]: where the stop ended, which the picker opens on.
    case changeEnd(group: String, since: Int64, end: Int64)
    case switchAt(RunningTimer, chosen: Binding<Int64?>)
  }

  let mode: Mode
  @EnvironmentObject private var store: WatchStore
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var type
  @State private var crown = 0.0
  @State private var opened: Int64?

  private var since: Int64 {
    switch mode {
    case .stopAt(let t), .switchAt(let t, _): t.since
    case .changeEnd(_, let since, _): since
    }
  }

  private func choices(_ top: Int64) -> [Int64] {
    // Change end time's list holds the stop itself, and opens on it (R2).
    if case .changeEnd(_, _, let end) = mode {
      return WatchFormat.pickerChoices(since: since, top: top, including: end)
    }
    return WatchFormat.pickerChoices(since: since, top: top)
  }

  /// Where each mode opens (D56): Stopped at, the first step below now;
  /// Switched at, now; Change end time, the step at or below the stop.
  private func start(_ list: [Int64]) -> Int {
    switch mode {
    case .stopAt: return min(1, list.count - 1)
    case .switchAt: return 0
    case .changeEnd(_, _, let end): return list.firstIndex { $0 <= end } ?? 0
    }
  }

  var body: some View {
    let w = store.words
    let f = store.format
    let top = opened ?? store.now
    let list = choices(top)
    let index = min(max(0, Int(crown.rounded())), list.count - 1)
    let picked = list[index]
    let bills = w.own("bills", ["duration": f.duration(Int((picked - since) / 1000))])
    // The crown picks; only the accessibility sizes, with the button in the
    // content, scroll (D5).
    let above = Text(verbatim: index > 0 ? f.time(list[index - 1]) : " ")
      .font(.title3).foregroundStyle(.tertiary).monospacedDigit()
    let below = Text(verbatim: index + 1 < list.count ? f.time(list[index + 1]) : " ")
      .font(.title3).foregroundStyle(.tertiary).monospacedDigit()
    let chosen = VStack(alignment: .leading, spacing: 2) {
      Text(verbatim: f.time(picked))
        .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
        .lineLimit(1).minimumScaleFactor(0.6)
      Text(verbatim: bills).font(.footnote).foregroundStyle(WatchPalette.running)
        .fixedSize(horizontal: false, vertical: true)
    }
    let summary = Group {
      if case .switchAt(let t, _) = mode {
        Text(
          verbatim: w.own("switch_summary", [
            "from": t.title.isEmpty ? w.own("this_timer") : t.title, "time": f.time(picked), "to": w.own("the_new_task"),
          ])
        )
        .wristName()
        .font(.footnote).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 4)
      }
    }
    // The crown picks; only the accessibility sizes, with the button in the
    // content, scroll (D5). Otherwise the hints go, the later time first,
    // before anything slides under the bottom bar (review U6: "Angehalten
    // um" wraps at 41 mm).
    // The title in the content, in the primary colour: a title bar's grey
    // read as one of the wheel's rows (review).
    let heading = Text(verbatim: title).font(.headline).fixedSize(horizontal: false, vertical: true)
      .accessibilityAddTraits(.isHeader)
    let content = VStack(alignment: .leading, spacing: 2) {
        heading
        if type.stacksCorners {
          above.accessibilityHidden(true)
          chosen.accessibilityHidden(true)
          below.accessibilityHidden(true)
          summary
          commit(picked).padding(.top, 6)
        } else {
          ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 2) { above; chosen; below; summary }
            VStack(alignment: .leading, spacing: 2) { chosen; below; summary }
            VStack(alignment: .leading, spacing: 2) { chosen; summary }
            chosen
          }
          // The bottom bar's button draws over the page: what fits, fits
          // above it.
          .padding(.bottom, CornerFit.circle + 4)
          .accessibilityHidden(true)
        }
      }
      .wristPage()
      .frame(maxHeight: .infinity, alignment: .top)
      .focusable()
      .digitalCrownRotation(
        $crown, from: 0, through: Double(max(0, list.count - 1)), by: 1, sensitivity: .medium,
        isContinuous: false, isHapticFeedbackEnabled: true)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(verbatim: "\(f.time(picked)), \(bills)"))
      .accessibilityAdjustableAction { direction in
        switch direction {
        case .increment: crown = max(0, crown - 1)
        case .decrement: crown = min(Double(list.count - 1), crown + 1)
        @unknown default: break
        }
      }
    Group {
      if type.stacksCorners { ScrollView { content } } else { content }
    }
    .toolbar {
      if !type.stacksCorners {
        ToolbarItem(placement: .bottomBar) { commit(picked) }
      }
    }
    .onAppear {
      guard opened == nil else { return }
      let now = store.now
      opened = now
      crown = Double(start(choices(now)))
    }
  }

  private var title: String {
    switch mode {
    case .switchAt: store.words.own("switched_at")
    default: store.words.own("stopped_at_title")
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
