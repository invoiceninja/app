#if os(iOS)
  import SwiftUI
  import WidgetKit
  import XCTest

  @testable import HomeWidgets

  /// The iPhone's Live Activity (docs/timer-everywhere.md): which face a state
  /// shows, and every face drawn — the Lock Screen card, the watch's and
  /// CarPlay's small view, the expanded Island and its minimal ninja — for
  /// every mode, move and sync line. Runs only on an iOS Simulator
  /// (tools/native_tests_apple.sh ios).
  @MainActor
  final class LiveActivityTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_791_980_000)

    func row(
      _ id: String, ago: TimeInterval = 600, title: String = "Homepage", company: String = "",
      stillOnIt: TimeInterval? = nil, estimate: Int? = 3600
    ) -> TimerActivityState.Row {
      TimerActivityState.Row(
        companyId: "c1", taskId: id, title: title, subtitle: "Client · Project", company: company,
        since: now - ago, taskStart: now - ago - 1800, estimate: estimate, canStop: true,
        inForm: false, stillOnItAt: stillOnIt.map { now + $0 })
    }

    func state(_ rows: [TimerActivityState.Row], names: Bool = true, rtl: Bool = false)
      -> TimerActivityState
    {
      TimerActivityState(
        rows: rows, runningCount: rows.filter(\.running).count, names: names,
        lockScreenNames: names, animate: true, stillOnItAfter: 3600,
        day: WidgetText.iso(now), todayStart: rows.count == 1 ? now - 4000 : nil,
        todayValue: rows.count == 1 ? nil : 9000, asOf: now, rtl: rtl, labels: [:])
    }

    // MARK: Which face

    func testModes() {
      func mode(_ s: TimerActivityState, stale: Bool = false) -> String {
        switch TimerFace(state: s, userId: "u", isStale: stale).mode {
        case .running: "running"
        case .many: "many"
        case .asking: "asking"
        case .summary: "summary"
        }
      }
      XCTAssertEqual(mode(state([row("t1")])), "running")
      XCTAssertEqual(mode(state([row("t1"), row("t2")])), "many")
      XCTAssertEqual(mode(state([row("t1", stillOnIt: 60)])), "running", "not yet")
      XCTAssertEqual(mode(state([row("t1", stillOnIt: 60)]), stale: true), "asking", "at its staleDate")
      XCTAssertEqual(mode(state([row("t1", stillOnIt: -60)])), "asking", "already past")
      XCTAssertEqual(
        mode(state([row("t1"), row("t2", stillOnIt: -1)])), "asking", "the question wins over many")
      var stopped = row("t1")
      stopped.stoppedAt = now
      XCTAssertEqual(mode(state([stopped])), "summary")
      XCTAssertEqual(mode(state([stopped, row("t2")])), "many", "a Stop here stays shown beside the one running")
      var elsewhere = row("t1")
      elsewhere.elsewhere = true
      XCTAssertEqual(mode(state([elsewhere])), "summary")
      XCTAssertEqual(mode(state([])), "summary", "never drawn, but never a trap")
    }

    func testNamesFollowAppLockAndTheLockScreen() {
      let face = TimerFace(state: state([row("t1")]), userId: "u", isStale: false)
      XCTAssertEqual(face.names(face.primary!, lockScreen: false).0, "Homepage")
      var hidden = state([row("t1", title: "")], names: false)
      hidden.lockScreenNames = false
      let locked = TimerFace(state: hidden, userId: "u", isStale: false)
      XCTAssertEqual(locked.names(locked.primary!, lockScreen: true).0, "Timer running")
      XCTAssertEqual(locked.names(locked.primary!, lockScreen: false).0, "Timer running")
      let many = TimerFace(
        state: state([row("t1", title: "", company: "Acme"), row("t2", title: "")], names: false),
        userId: "u", isStale: false)
      XCTAssertEqual(many.rowNames(many.state.rows[0], lockScreen: true).0, "Acme", "told apart by company")
      XCTAssertNil(many.rowNames(many.state.rows[1], lockScreen: true).1)
    }

    func testBadgeAndPose() {
      XCTAssertNil(TimerFace(state: state([row("t1")]), userId: "u", isStale: false).badge)
      XCTAssertEqual(
        TimerFace(state: state([row("t1"), row("t2")]), userId: "u", isStale: false).badge, "2")
      XCTAssertEqual(
        TimerFace(state: state([row("t1", stillOnIt: -1)]), userId: "u", isStale: false).badge, "?")
      var moving = state([row("t1")])
      moving.beat = .pop
      XCTAssertEqual(
        TimerFace(state: moving, userId: "u", isStale: false).pose, .awake,
        "an older build's passing frame draws the state's picture")
      moving.beat = .wink
      XCTAssertEqual(TimerFace(state: moving, userId: "u", isStale: false).pose, .wink)
    }

    func testMinutes() {
      XCTAssertEqual(TimerFace.minutes(0), TimerFace.minutes(-50), "never below zero")
      _ = TimerFace.minutes(Int.max)
      _ = TimerFace.minutes(Int.min)
    }

    // MARK: Every face drawn

    var states: [(String, TimerActivityState)] {
      var out: [(String, TimerActivityState)] = [
        ("one", state([row("t1")])),
        ("two", state([row("t1"), row("t2", company: "Globex")])),
        ("three", state([row("t1"), row("t2"), row("t3", estimate: nil)])),
        ("asking", state([row("t1", stillOnIt: -1)])),
        ("no names", state([row("t1", title: "")], names: false)),
        ("rtl", state([row("t1"), row("t2")], rtl: true)),
        ("no estimate", state([row("t1", estimate: nil)])),
        ("a day on", state([row("t1", ago: 30 * 3600)])),
        ("long names", state([row("t1", title: String(repeating: "Ω", count: 500))])),
      ]
      for sync in [TimerActivityState.Sync.syncing, .offline, .done, nil] {
        var stopped = row("t1")
        stopped.stoppedAt = now
        stopped.frozenAt = now + 1
        stopped.sync = sync
        out.append(("stopped \(String(describing: sync))", state([stopped])))
      }
      var elsewhere = row("t1")
      elsewhere.elsewhere = true
      out.append(("elsewhere", state([elsewhere])))
      for move in NinjaMove.allCases {
        var s = state([row("t1")])
        s.beat = move.opening
        s.moving = true
        s.move = move
        s.cue = 1
        out.append(("move \(move)", s))
      }
      return out
    }

    func render<V: View>(_ view: V, _ size: CGSize, _ what: String) {
      for scheme in [ColorScheme.light, .dark] {
        let renderer = ImageRenderer(
          content: view.environment(\.colorScheme, scheme).frame(width: size.width, height: size.height))
        renderer.proposedSize = ProposedViewSize(size)
        XCTAssertNotNil(renderer.uiImage, "\(what) (\(scheme)) drew nothing")
      }
    }

    func testEveryFaceDraws() {
      for (name, s) in states {
        for stale in [false, true] {
          let face = TimerFace(state: s, userId: "u", isStale: stale)
          render(TimerCardBody(face: face, dark: false), CGSize(width: 360, height: 160), "card \(name)")
          render(TimerCardBody(face: face, dark: true), CGSize(width: 360, height: 160), "card \(name)")
          render(TimerSmall(face: face, dark: false), CGSize(width: 170, height: 76), "small \(name)")
          render(TimerExpandedBody(face: face), CGSize(width: 370, height: 160), "island \(name)")
          render(TimerMinimal(face: face), CGSize(width: 36, height: 36), "minimal \(name)")
          render(TimerActivityCard(face: face), CGSize(width: 360, height: 160), "activity \(name)")
        }
      }
    }

    func testEveryPoseDraws() {
      for pose in [
        NinjaBeat.doze, .awake, .wary, .stamped, .asleep, .nod, .dawn, .crouch, .wink, .exhale, .pop,
        .crack, .sunUp, .salute,
      ] {
        for badge in [nil, "?", "3"] {
          render(
            NinjaView(pose: pose, width: 40, badge: badge), CGSize(width: 60, height: 50), "\(pose)")
        }
      }
    }

    /// A state decoded from a snapshot the app wrote, as the app's process
    /// builds it, draws too.
    func testTheGoldenTimerDraws() {
      let data = Fixtures.data("v1_timer.json")
      let s = WidgetSnapshot.parse(data)!
      let block = TimerSurface.parse(snapshot: data)!
      let state = TimerActivityState.make(
        block: block, companyNames: [:], strings: s.strings, rtl: false, stopping: [],
        now: Fixtures.fixtureNoon)!
      let face = TimerFace(state: state, userId: s.userId, isStale: false)
      render(TimerActivityCard(face: face), CGSize(width: 360, height: 160), "golden")
    }
  }
#endif
