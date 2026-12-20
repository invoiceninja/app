import AppIntents
import SwiftUI
import WidgetKit

/// The Apple Watch's complications and Smart Stack card (docs/watch-apps.md §
/// Apple Watch app): they read only the face the watch app writes into its
/// App Group — no projection parsing here, no WatchConnectivity, no network.
@main
struct WatchWidgetsBundle: WidgetBundle {
  var body: some Widget {
    TimerFaceWidget()
    if #available(watchOS 26.0, *) {
      StopTimerControl()
    }
  }
}

struct FaceTimelineEntry: TimelineEntry {
  let date: Date
  let state: FaceState
  let relevance: TimelineEntryRelevance?
  /// The moment its minutes are drawn for, as fixed text; nil: ticking
  /// system text (the last entry, and anything past the hour, review R4).
  var at: Date? = nil
}

/// Timeline entries only at state changes (a start, Still on it?, a stop and
/// its +15 min, midnight), as the app worked them out; the clocks in them
/// are system text.
struct FaceProvider: TimelineProvider {
  func placeholder(in context: Context) -> FaceTimelineEntry {
    FaceTimelineEntry(date: Date(), state: Self.sample, relevance: nil)
  }

  func getSnapshot(in context: Context, completion: @escaping (FaceTimelineEntry) -> Void) {
    if context.isPreview {
      completion(placeholder(in: context))
      return
    }
    completion(entries(now: Date()).first ?? placeholder(in: context))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<FaceTimelineEntry>) -> Void) {
    let now = Date()
    let list = entries(now: now)
    // The app reloads us at every change; a running timer's minutes are an
    // entry each for the next hour, then ask again.
    let minuteByMinute = list.contains { [.running, .stillOnIt, .several].contains($0.state.kind) }
    completion(Timeline(entries: list, policy: minuteByMinute ? .after(now.addingTimeInterval(3_600)) : .atEnd))
  }

  private func entries(now: Date) -> [FaceTimelineEntry] {
    // The newest entry at or before now, then every later one, with one a
    // minute while a timer runs (the faces' minutes as fixed text).
    var moments = WatchFiles.loadFace().minuteByMinute(from: now.ms)
    if moments.isEmpty {
      moments = [FaceMoment(entry: FaceEntry(date: now.ms, state: FaceState(asOf: now.ms)), fixed: false)]
    }
    let list = moments.map(\.entry)
    return moments.enumerated().map { i, m in
      let e = m.entry
      return FaceTimelineEntry(
        date: Date(ms: e.date), state: e.state,
        // D8: lead the Smart Stack only while the mirrored Live Activity
        // isn't the truth; never when nothing runs or waits.
        relevance: e.state.boost
          ? TimelineEntryRelevance(score: 100, duration: list.boostSeconds(at: i))
          : TimelineEntryRelevance(score: 0),
        at: m.fixed ? Date(ms: e.date) : nil)
    }
  }

  /// The gallery's: a running timer, no names.
  static var sample: FaceState {
    let now = Date().ms
    var s = FaceState(asOf: now)
    s.kind = .running
    s.since = now - 5_047_000
    s.taskStart = now - 9_060_000
    s.estimate = 10_800
    s.count = 1
    s.todaySeconds = 10_260
    s.todayTicks = true
    return s
  }
}

struct TimerFaceWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: WatchFiles.faceKind, provider: FaceProvider()) { entry in
      FaceEntryView(entry: entry)
    }
    .configurationDisplayName("Timer")
    .description("Your running timer.")
    .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
  }
}

struct FaceEntryView: View {
  let entry: FaceTimelineEntry
  @Environment(\.widgetFamily) private var family
  @Environment(\.isLuminanceReduced) private var dim

  var body: some View {
    FaceView(state: entry.state, family: faceFamily, dim: dim, at: entry.at)
      // A tap opens the app, which shows the screen for its state.
      .containerBackground(for: .widget) { Color.clear }
  }

  private var faceFamily: FaceFamily {
    switch family {
    case .accessoryCorner: .corner
    case .accessoryRectangular: .rectangular
    case .accessoryInline: .inline
    default: .circular
    }
  }
}

/// watchOS 26 Controls: Stop timer, the same intent Siri and the Action
/// button run.
@available(watchOS 26.0, *)
struct StopTimerControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "com.invoiceninja.admin.watch.control.stopTimer") {
      ControlWidgetButton(action: WatchStopTimerIntent()) {
        Label("Stop timer", systemImage: "stop.circle")
      }
    }
    .displayName("Stop timer")
    .description("Stops your running timer.")
  }
}
