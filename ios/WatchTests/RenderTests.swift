import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import InvoiceNinjaWatch

/// Every screen, state and complication family renders on watchOS without a
/// crash — from the phone's golden projections, through the store the app
/// uses (no files, no WatchConnectivity, no notifications).
@MainActor
final class RenderTests: XCTestCase {
  let now = Fixtures.writtenAt + 5_000

  private func store(_ engine: WatchEngine) -> WatchStore {
    let s = WatchStore(engine: engine)
    s.persist = false
    s.notifier = nil
    s.haptic = { _ in }
    s.reloadFaces = {}
    s.clock = { [now] in Date(ms: now) }
    return s
  }

  @discardableResult
  private func render<V: View>(_ view: V, _ store: WatchStore, size: CGSize = CGSize(width: 198, height: 242),
                               dynamic: DynamicTypeSize = .large, file: StaticString = #filePath, line: UInt = #line) -> CGImage? {
    let r = ImageRenderer(
      content: view.environmentObject(store).environment(\.dynamicTypeSize, dynamic).environment(\.colorScheme, .dark)
        .environment(\.wristWidth, size.width)
        .frame(width: size.width, height: size.height).background(Color.black))
    r.scale = 2
    let image = r.cgImage
    XCTAssertNotNil(image, "nothing rendered", file: file, line: line)
    if let image { Self.dump(image) }
    return image
  }

  /// With WATCH_RENDER_DIR set (`TEST_RUNNER_WATCH_RENDER_DIR=… xcodebuild
  /// test`), every render is also written there as a PNG, to look at.
  private static var dumped = 0
  private static func dump(_ image: CGImage) {
    guard let dir = ProcessInfo.processInfo.environment["WATCH_RENDER_DIR"] else { return }
    dumped += 1
    let url = URL(fileURLWithPath: dir).appendingPathComponent(String(format: "%04d.png", dumped))
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { return }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
  }

  /// The engines for every state the wrist has.
  private func engines() -> [(String, WatchEngine)] {
    var out: [(String, WatchEngine)] = []
    out.append(("looking", WatchEngine(format: Fixtures.utc)))
    var signedOut = WatchEngine(format: Fixtures.utc)
    signedOut.receive(WatchProjection.decode(Fixtures.data("v1_watch_signed_out.json"))!, now: now)
    out.append(("signed out", signedOut))
    var tooNew = WatchEngine(format: Fixtures.utc)
    tooNew.receive(Fixtures.projection { $0["v"] = 2 }, now: now)
    out.append(("update phone", tooNew))
    out.append(("running", Fixtures.engine()))
    out.append(("locked", Fixtures.engine("v1_watch_locked.json")))
    out.append(("still on it", Fixtures.engine()))
    out.append(("several", Fixtures.engine { j in
      Fixtures.timer(&j) { t in t["timers"] = (t["timers"] as! [[String: Any]]) + [Fixtures.secondTimer()] }
    }))
    var stopped = Fixtures.engine()
    stopped.stop(stopped.running(now: now)[0], now: now)
    out.append(("stopped", stopped))
    var both = Fixtures.engine { j in
      Fixtures.timer(&j) { t in t["timers"] = (t["timers"] as! [[String: Any]]) + [Fixtures.secondTimer()] }
    }
    both.stopAll(both.running(now: now), now: now)
    out.append(("both stopped", both))
    var oneOfTwo = Fixtures.engine { j in
      Fixtures.timer(&j) { t in t["timers"] = (t["timers"] as! [[String: Any]]) + [Fixtures.secondTimer()] }
    }
    oneOfTwo.stop(oneOfTwo.running(now: now)[0], now: now, fromSeveral: true)
    out.append(("one of two stopped", oneOfTwo))
    var idle = Fixtures.engine { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    idle.welcomed()
    out.append(("idle", idle))
    out.append(("welcome", Fixtures.engine { j in Fixtures.timer(&j) { $0["timers"] = [] } }))
    var started = Fixtures.engine { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    started.start(started.startRows(now: now).first { $0.recent.taskId == "t2" }!, now: now)
    out.append(("first 10 seconds", started))
    var refused = started
    let q = refused.local.queue[0]
    refused.receive(RelayReply(id: q.id, queued: false, reason: "expired"), now: now)
    out.append(("refused", refused))
    var waiting = Fixtures.engine()
    waiting.keepGoing(waiting.running(now: now)[0], now: now)
    out.append(("waiting", waiting))
    out.append(("pins and a stale projection", Fixtures.engine { j in
      j["writtenAt"] = Fixtures.writtenAt - 7_200_000
      Fixtures.timer(&j) { $0["timers"] = [] }
    }))
    return out
  }

  func testEveryScreenRenders() {
    for (name, engine) in engines() {
      let s = store(engine)
      let at = name == "still on it" ? Int64(1_791_993_600_000) : now
      s.clock = { Date(ms: at) }
      // ScreenContent, not ScreenView or RootView: ImageRenderer cannot draw
      // a NavigationStack or a sheet (a SwiftUI fatal error on CI's runtime).
      // The whole app, stack and all, is launched by tools/watch_app_test.sh.
      let screen = engine.screen(now: at)
      for size in Self.sizes {
        render(ScreenContent(screen: screen, paged: false), s, size: size)
        // Always-On: the same layout, dimmed.
        render(ScreenContent(screen: screen, paged: false).environment(\.isLuminanceReduced, true), s, size: size)
      }
      render(ScreenContent(screen: screen, paged: false), s, size: Self.sizes[0], dynamic: .xxLarge)
      render(ScreenContent(screen: screen, paged: false), s, dynamic: .accessibility3)
      _ = name
    }
  }

  /// 41, 45 and 49 mm.
  static let sizes = [CGSize(width: 176, height: 215), CGSize(width: 198, height: 242), CGSize(width: 205, height: 251)]

  /// The crown pages and Just stopped's page 1, each on its own (the
  /// TabView that holds them is a platform view).
  func testEveryPageRenders() throws {
    let engine = Fixtures.engine()
    let s = store(engine)
    let t = try XCTUnwrap(engine.running(now: now).first)
    var stopped = Fixtures.engine()
    stopped.stop(stopped.running(now: now)[0], now: now)
    guard case .idle(let idle) = stopped.screen(now: now), let seal = idle.stopped else { return XCTFail() }
    for size in Self.sizes {
      for dim in [false, true] {
        render(StoppedEarlierPage(timer: t).environment(\.isLuminanceReduced, dim), s, size: size)
        render(SwitchToList(from: t).environment(\.isLuminanceReduced, dim), s, size: size)
        render(NothingRunningPage(model: idle).environment(\.isLuminanceReduced, dim), store(stopped), size: size)
        render(JustStoppedPage(model: seal).environment(\.isLuminanceReduced, dim), store(stopped), size: size)
      }
    }
    render(StoppedEarlierPage(timer: t), s, dynamic: .accessibility3)
    render(JustStoppedPage(model: seal), store(stopped), dynamic: .accessibility3)
  }

  func testEveryPushedScreenRenders() throws {
    let engine = Fixtures.engine()
    let s = store(engine)
    let t = try XCTUnwrap(engine.running(now: now).first)
    let rows = engine.startRows(now: now)
    var chosen: Int64? = nil
    let binding = Binding(get: { chosen }, set: { chosen = $0 })
    render(TimePickerView(mode: .stopAt(t)), s)
    render(TimePickerView(mode: .switchAt(t, chosen: binding)), s)
    render(TimePickerView(mode: .changeEnd(group: "g", since: t.since, end: now - 60_000)), s)
    render(PickTaskView(purpose: .switchFrom(t)), s)
    render(PickTaskView(purpose: .wrongTask(t)), s)
    for row in rows + engine.pinRows(now: now) {
      render(BookedQuestionView(row: row, purpose: .start), s)
      render(StartRowButton(row: row, purpose: .start), s)
      render(StartRowButton(row: row, purpose: .start, locked: true), s)
    }
    for size in Self.sizes {
      render(NoticeView(notice: Notice(id: "n", from: now - 6_720_000, to: now, title: "Logo", reason: "changed")), s, size: size)
      render(LookingView(launchedAt: Date(ms: now - 61_000)), s, size: size)
      render(WelcomeView(), s, size: size)
    }
    for status in [TimeStatus.waiting, .opens, .onPhone, .saved, .notRecorded, .elsewhere] {
      let w = StatusWords(status: status, words: engine.words)
      render(CornerState(pose: .stamped, texts: [(Text(verbatim: w.short), w.short)], icon: w.icon, tint: w.tint, spoken: w.long), s)
    }
  }

  func testEveryComplicationFamilyAndStateRenders() {
    var states: [FaceState] = []
    for (_, engine) in engines() {
      states.append(engine.face(now: now))
      states.append(contentsOf: engine.faceTimeline(now: now).map(\.state))
    }
    states.append(Fixtures.engine { $0["faceNames"] = true }.face(now: now))
    states.append(Fixtures.engine().face(now: 1_791_993_600_000))
    let kinds = Set(states.map(\.kind))
    XCTAssertEqual(kinds, [.none, .idle, .running, .several, .stillOnIt, .stopped])
    let s = store(Fixtures.engine())
    let sizes: [FaceFamily: CGSize] = [
      .circular: CGSize(width: 50, height: 50), .corner: CGSize(width: 40, height: 40),
      .rectangular: CGSize(width: 180, height: 60), .inline: CGSize(width: 180, height: 20),
    ]
    for state in states {
      for family in FaceFamily.allCases {
        for dim in [false, true] {
          render(FaceView(state: state, family: family, dim: dim), s, size: sizes[family]!)
        }
        // A tinted face (D71): the one-colour cut-out.
        render(FaceView(state: state, family: family).environment(\.widgetRenderingMode, .accented), s, size: sizes[family]!)
      }
    }
  }

  /// The ninja in every pose and appearance (D70, D71): the outlined drawing,
  /// the one-colour cut-out, the seal.
  func testEveryNinjaRenders() {
    let s = store(Fixtures.engine())
    for pose in [NinjaBeat.doze, .awake, .wary, .stamped] {
      for width in [17.0, 24, 28, 56] as [CGFloat] {
        render(WatchNinja(pose: pose, width: width, badge: pose == .wary ? "?" : nil), s, size: CGSize(width: 70, height: 50))
        render(WatchNinja(pose: pose, width: width).environment(\.isLuminanceReduced, true), s, size: CGSize(width: 70, height: 50))
        render(WatchNinja(pose: pose, width: width).environment(\.widgetRenderingMode, .accented), s, size: CGSize(width: 70, height: 50))
      }
    }
    render(SealedEnvelope(width: 44, landing: true), s, size: CGSize(width: 70, height: 50))
  }
}
