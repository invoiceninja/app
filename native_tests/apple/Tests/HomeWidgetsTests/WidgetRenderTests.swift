import SwiftUI
import WidgetKit
import XCTest

@testable import HomeWidgets

/// Every home-screen widget drawn in every family it offers, from every
/// golden snapshot and from none, signed out, too new, with the clock past
/// its periods and with a Stop queued: each must lay out, and on iOS draw to
/// a picture, which is what WidgetKit does with it (docs/native-tests.md).
@MainActor
final class WidgetRenderTests: XCTestCase {
  static let sizes: [WidgetFamily: CGSize] = {
    var out: [WidgetFamily: CGSize] = [
      .systemSmall: CGSize(width: 170, height: 170),
      .systemMedium: CGSize(width: 364, height: 170),
      .systemLarge: CGSize(width: 364, height: 382),
    ]
    #if os(iOS)
      out[.accessoryRectangular] = CGSize(width: 172, height: 76)
      out[.accessoryCircular] = CGSize(width: 76, height: 76)
      out[.accessoryInline] = CGSize(width: 257, height: 26)
    #endif
    return out
  }()

  /// The snapshots a widget may meet: the fixtures, nothing at all, and the
  /// sample the gallery shows.
  var snapshots: [(String, WidgetSnapshot?)] {
    var out: [(String, WidgetSnapshot?)] = Fixtures.names.map {
      ($0, WidgetSnapshot.parse(Fixtures.data($0)))
    }
    out.append(("none", nil))
    out.append(("sample", SampleSnapshot.value))
    if var locked = WidgetSnapshot.parse(Fixtures.data("v1_full.json")) {
      locked.appLock = true
      locked.rtl = true
      out.append(("locked, rtl", locked))
    }
    return out
  }

  /// When it is drawn: the fixture's day, a month on (every period ended, the
  /// snapshot stale), and long before it was written.
  let moments: [(String, Date)] = [
    ("fixture day", Fixtures.fixtureNoon),
    ("a month on", Fixtures.fixtureNoon.addingTimeInterval(31 * 86_400)),
    ("before", Fixtures.fixtureNoon.addingTimeInterval(-400 * 86_400)),
  ]

  /// On an iOS Simulator the view is drawn to a bitmap, which must come
  /// back. On a Mac it is laid out in a hosting view instead: `ImageRenderer`
  /// there now and then returns no image on CI's hosted runner (no GPU, no
  /// display), for views that drew the run before, so a bitmap would make the
  /// result chance. The layout still evaluates every view's body, which is
  /// where a bad value would trap; the bitmaps are the iOS run's.
  func render<V: View>(_ view: V, _ family: WidgetFamily, _ what: String) {
    let size = Self.sizes[family]!
    let content = view.environment(\.drawnFamily, family).frame(width: size.width, height: size.height)
    #if os(iOS)
      let renderer = ImageRenderer(content: content)
      renderer.proposedSize = ProposedViewSize(size)
      XCTAssertNotNil(renderer.uiImage, "\(what) in \(family) drew nothing")
    #else
      let host = NSHostingView(rootView: content)
      host.frame = CGRect(origin: .zero, size: size)
      host.layoutSubtreeIfNeeded()
      XCTAssertEqual(host.fittingSize, size, "\(what) in \(family) did not lay out")
    #endif
  }

  /// What `render` proves on either platform: each view's body ran.
  func testRenderEvaluatesTheBody() {
    final class Count { var bodies = 0 }
    struct Probe: View {
      let count: Count
      @Environment(\.drawnFamily) var family
      var body: some View {
        count.bodies += 1
        return Text(family == .systemMedium ? "medium" : "other")
      }
    }
    let count = Count()
    render(Probe(count: count), .systemMedium, "probe")
    XCTAssertGreaterThan(count.bodies, 0)
  }

  func testSnapshotWidget() {
    for family in SnapshotWidget.families {
      for (name, snapshot) in snapshots {
        for (when, date) in moments {
          for figure in FigureOption.allCases {
            for period in PeriodOption.allCases {
              for hide in [HideAmountsOption.automatic, .on] {
                var config = SnapshotConfigIntent()
                config.figure = figure
                config.period = period
                config.hideAmounts = hide
                render(
                  SnapshotWidgetView(entry: SnapshotEntry(date: date, snapshot: snapshot, config: config)),
                  family, "snapshot \(name) \(when) \(figure) \(period) \(hide)")
              }
            }
          }
        }
      }
    }
  }

  func testAttentionWidget() {
    for family in [WidgetFamily.systemMedium, .systemLarge] {
      for (name, snapshot) in snapshots {
        for (when, date) in moments {
          render(
            AttentionWidgetView(
              entry: AttentionEntry(date: date, snapshot: snapshot, config: AttentionConfigIntent())),
            family, "attention \(name) \(when)")
        }
      }
    }
  }

  func testTimerWidget() {
    for family in TimerWidget.families {
      for (name, snapshot) in snapshots {
        for (when, date) in moments {
          // And with the running timer's Stop queued here, not yet applied.
          let stops: [[String: Int64]] = [
            [:],
            Dictionary(
              uniqueKeysWithValues: (snapshot?.companies ?? []).flatMap(\.timers).map {
                (WidgetFiles.stopKey($0.taskId, $0.runningSince), Int64(1_791_980_000_000))
              }),
          ]
          for pending in stops {
            render(
              TimerWidgetView(
                entry: TimerEntry(
                  date: date, snapshot: snapshot, config: TimerConfigIntent(),
                  pendingStops: pending)),
              family, "timer \(name) \(when) stops:\(pending.count)")
          }
        }
      }
    }
  }

  /// A malformed snapshot decodes leniently, so whatever comes out of the
  /// decoder must draw too: a sample of the mutated fixtures, in every family.
  func testMutatedSnapshotsDraw() {
    let mutations = Mutations.everyMutation(of: Fixtures.json("v1_full.json"))
    let step = max(1, mutations.count / 150)
    for (i, data) in mutations.enumerated() where i % step == 0 {
      let snapshot = WidgetSnapshot.parse(data)
      let date = Fixtures.fixtureNoon
      for family in SnapshotWidget.families {
        render(
          SnapshotWidgetView(
            entry: SnapshotEntry(date: date, snapshot: snapshot, config: SnapshotConfigIntent())),
          family, "mutation \(i)")
      }
      render(
        AttentionWidgetView(
          entry: AttentionEntry(date: date, snapshot: snapshot, config: AttentionConfigIntent())),
        .systemLarge, "mutation \(i)")
      for family in TimerWidget.families {
        render(
          TimerWidgetView(
            entry: TimerEntry(
              date: date, snapshot: snapshot, config: TimerConfigIntent(), pendingStops: [:])),
          family, "mutation \(i)")
      }
    }
  }
}
