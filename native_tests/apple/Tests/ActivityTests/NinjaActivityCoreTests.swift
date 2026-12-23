import XCTest

@testable import Activity

/// Automatic timesheets' Mac recorder, its pure half
/// (docs/automatic-timesheets.md § The Mac recorder).
final class NinjaActivityCoreTests: XCTestCase {
  let t0 = Date(timeIntervalSince1970: 1_800_000_000)
  func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

  func builder() -> NinjaActivitySpanBuilder {
    var b = NinjaActivitySpanBuilder()
    b.settle = 2
    b.idleAfter = 300
    b.checkpoint = 600
    return b
  }

  // MARK: Browsers

  func testBrowsersAndTheirWebAppsAreBrowsers() {
    for id in [
      "com.apple.Safari", "com.apple.Safari.WebApp.1234", "com.google.Chrome",
      "com.google.Chrome.beta", "com.google.Chrome.app.abcdef", "COM.MICROSOFT.EDGEMAC",
      "com.microsoft.edgemac.Dev", "org.mozilla.firefox", "company.thebrowser.Browser",
      "com.brave.Browser.nightly",
    ] {
      XCTAssertTrue(NinjaActivityCore.isBrowser(id), id)
    }
    for id in ["com.google.ChromeRemoteDesktopHost", "com.apple.mail", "com.figma.Desktop", ""] {
      XCTAssertFalse(NinjaActivityCore.isBrowser(id), id)
    }
  }

  // MARK: Excluded apps

  /// An app the user excluded is noted only as the marker: no id, no name,
  /// and its window is never looked at. An entry covers the ids under it.
  func testAnExcludedAppIsOnlyTheMarker() {
    let excluded = ["com.apple.MobileSMS", "com.1password.1password"]
    for id in ["com.apple.MobileSMS", "COM.APPLE.MOBILESMS", "com.1password.1password.helper"] {
      let shown = NinjaActivityCore.shown(appId: id, appName: "Messages", excluded: excluded, opensWebLinks: false)
      XCTAssertEqual(shown.id, NinjaActivityCore.excludedAppId, id)
      XCTAssertEqual(shown.name, "", id)
      XCTAssertFalse(shown.readTitle, id)
    }
    let figma = NinjaActivityCore.shown(appId: "com.figma.Desktop", appName: "Figma", excluded: excluded, opensWebLinks: false)
    XCTAssertEqual(figma.id, "com.figma.Desktop")
    XCTAssertEqual(figma.name, "Figma")
    XCTAssertTrue(figma.readTitle)
    XCTAssertFalse(
      NinjaActivityCore.shown(appId: "com.apple.Safari", appName: "Safari", excluded: excluded, opensWebLinks: false).readTitle)
    // A browser the list has never heard of: macOS offers it for web links.
    let unknown = NinjaActivityCore.shown(
      appId: "com.example.newbrowser", appName: "New", excluded: excluded, opensWebLinks: true)
    XCTAssertEqual(unknown.id, "com.example.newbrowser")
    XCTAssertFalse(unknown.readTitle)
    // Its installed web apps go with it; a namesake does not.
    let found: Set<String> = ["com.example.newbrowser", "/applications/new.app"]
    XCTAssertTrue(NinjaActivityCore.covered("com.Example.newbrowser.app.abc", by: found))
    XCTAssertFalse(NinjaActivityCore.covered("com.example.newbrowserish", by: found))
    XCTAssertFalse(NinjaActivityCore.isExcluded("com.apple.MobileSMSX", excluded))
    XCTAssertFalse(NinjaActivityCore.isExcluded("com.apple.mail", [""]))
  }

  func testABrowsersTitleIsNeverKept() {
    XCTAssertNil(NinjaActivityCore.keptTitle("My bank — Statement", appId: "com.google.Chrome"))
    var b = builder()
    _ = b.front(appId: "com.apple.Safari", appName: "Safari", title: "Secret page", at: at(0))
    let spans = b.finish(at: at(60))
    XCTAssertEqual(spans.count, 1)
    XCTAssertNil(spans[0].title, "a browser's title is dropped whatever the caller passed")
    XCTAssertNil(spans[0].map["title"])
  }

  func testATitleIsOneLineAndCapped() {
    XCTAssertEqual(NinjaActivityCore.keptTitle("  a\nb  ", appId: "x"), "a b")
    XCTAssertNil(NinjaActivityCore.keptTitle("   ", appId: "x"))
    XCTAssertEqual(
      NinjaActivityCore.keptTitle(String(repeating: "é", count: 500), appId: "x")?.count,
      NinjaActivityCore.maxTitleLength)
  }

  // MARK: The window list

  func testTheFrontOrdinaryWindowOfTheAppGivesTheTitle() {
    let list: [[String: Any]] = [
      ["kCGWindowOwnerPID": 7, "kCGWindowLayer": 25, "kCGWindowName": "Status item"],
      ["kCGWindowOwnerPID": 9, "kCGWindowLayer": 0, "kCGWindowName": "Other app"],
      ["kCGWindowOwnerPID": 7, "kCGWindowLayer": 0, "kCGWindowName": "logo_v3.ai"],
      ["kCGWindowOwnerPID": 7, "kCGWindowLayer": 0, "kCGWindowName": "behind"],
    ]
    XCTAssertEqual(NinjaActivityCore.frontWindowTitle(list, pid: 7), "logo_v3.ai")
    XCTAssertNil(NinjaActivityCore.frontWindowTitle(list, pid: 3))
  }

  func testTitlesAreReadableOnlyWhenAnotherAppsWindowHasOne() {
    let own: Int32 = 1
    XCTAssertEqual(
      NinjaActivityCore.titlesReadable(
        [["kCGWindowOwnerPID": 2, "kCGWindowLayer": 0, "kCGWindowName": "Doc"]], ownPid: own),
      true)
    XCTAssertEqual(
      NinjaActivityCore.titlesReadable([["kCGWindowOwnerPID": 2, "kCGWindowLayer": 0]], ownPid: own),
      false)
    XCTAssertNil(
      NinjaActivityCore.titlesReadable(
        [["kCGWindowOwnerPID": 1, "kCGWindowLayer": 0, "kCGWindowName": "Mine"]], ownPid: own),
      "only our own window: can't tell")
  }

  // MARK: Spans

  func testASwitchCountsOnceItSettles() {
    var b = builder()
    _ = b.front(appId: "a", appName: "A", title: nil, at: at(0))
    XCTAssertEqual(b.front(appId: "b", appName: "B", title: nil, at: at(10)), [])
    let done = b.tick(secondsSinceInput: 0, at: at(13))
    XCTAssertEqual(done.map(\.appId), ["a"])
    XCTAssertEqual(done.first?.end, at(10), "it ends where the switch was, not where it was seen")
    XCTAssertEqual(b.finish(at: at(20)).map { [$0.appId, "\($0.start == at(10))"] }, [["b", "true"]])
  }

  func testPassingThroughAnAppIsFolded() {
    var b = builder()
    _ = b.front(appId: "a", appName: "A", title: "doc", at: at(0))
    _ = b.front(appId: "b", appName: "B", title: nil, at: at(10))
    _ = b.front(appId: "a", appName: "A", title: "doc", at: at(11))
    let spans = b.finish(at: at(100))
    XCTAssertEqual(spans.count, 1)
    XCTAssertEqual(spans[0].start, at(0))
    XCTAssertEqual(spans[0].end, at(100))
  }

  func testIdleIsAGapFromTheLastInput() {
    var b = builder()
    _ = b.front(appId: "a", appName: "A", title: nil, at: at(0))
    _ = b.tick(secondsSinceInput: 0, at: at(60))
    _ = b.tick(secondsSinceInput: 400, at: at(460))
    XCTAssertTrue(b.isIdle)
    _ = b.tick(secondsSinceInput: 1, at: at(500))
    XCTAssertFalse(b.isIdle)
    let spans = b.finish(at: at(550))
    XCTAssertEqual(spans.count, 1)
    XCTAssertEqual(spans[0].gaps, [NinjaActivityGap(start: at(60), end: at(499), away: false)])
  }

  func testNothingIsHandedOverWhileIdle() {
    var b = builder()
    _ = b.front(appId: "a", appName: "A", title: nil, at: at(0))
    _ = b.tick(secondsSinceInput: 400, at: at(500))
    XCTAssertEqual(b.tick(secondsSinceInput: 1100, at: at(1200)), [], "no checkpoint while idle")
    XCTAssertEqual(b.tick(secondsSinceInput: 2900, at: at(3000)), [])
  }

  func testWorkIsHandedOverAtEachCheckpoint() {
    var b = builder()
    _ = b.front(appId: "a", appName: "A", title: "doc", at: at(0))
    let first = b.tick(secondsSinceInput: 0, at: at(600))
    XCTAssertEqual(first.map(\.end), [at(600)])
    XCTAssertEqual(b.open?.start, at(600), "and goes on in the same app")
    XCTAssertEqual(b.open?.title, "doc")
  }

  func testAwayHandsOverTheSpanAndIsAGap() {
    var b = builder()
    _ = b.front(appId: "a", appName: "A", title: nil, at: at(0))
    XCTAssertEqual(b.away(.locked, at: at(100)).map(\.end), [at(100)])
    XCTAssertEqual(b.tick(secondsSinceInput: 0, at: at(900)), [], "no checkpoint while away")
    _ = b.back(.locked, at: at(1000))
    let spans = b.finish(at: at(1100))
    XCTAssertEqual(spans.count, 1)
    XCTAssertEqual(spans[0].start, at(100))
    XCTAssertEqual(spans[0].gaps, [NinjaActivityGap(start: at(100), end: at(1000), away: true)])
  }

  func testIdleThatRunsIntoAwayIsAwayFromWhereTheIdleBegan() {
    var b = builder()
    _ = b.front(appId: "a", appName: "A", title: nil, at: at(0))
    _ = b.tick(secondsSinceInput: 400, at: at(500))
    let handed = b.away(.display, at: at(700))
    XCTAssertEqual(handed.map(\.end), [at(100)])
    XCTAssertEqual(handed.first?.gaps, [])
    _ = b.back(.display, at: at(900))
    XCTAssertEqual(
      b.finish(at: at(1000)).first?.gaps, [NinjaActivityGap(start: at(100), end: at(900), away: true)])
  }

  func testAwayLastsUntilEveryReasonHasGone() {
    var b = builder()
    _ = b.front(appId: "a", appName: "A", title: nil, at: at(0))
    _ = b.away(.locked, at: at(10))
    _ = b.away(.sleep, at: at(20))
    _ = b.back(.sleep, at: at(500))
    XCTAssertTrue(b.isAway, "woken, but the screen is still locked")
    _ = b.back(.locked, at: at(600))
    XCTAssertFalse(b.isAway)
    XCTAssertEqual(
      b.finish(at: at(700)).first?.gaps, [NinjaActivityGap(start: at(10), end: at(600), away: true)])
  }

  /// An unlock macOS never told of must not stop recording for good.
  func testWorkingOnAfterAMissedUnlockEndsTheAway() {
    var b = builder()
    _ = b.front(appId: "a", appName: "A", title: nil, at: at(0))
    _ = b.away(.locked, at: at(100))
    XCTAssertFalse(b.seenWhileAway(secondsSinceInput: 0, frontAppId: "a", at: at(104)), "the lock itself")
    XCTAssertFalse(b.seenWhileAway(secondsSinceInput: 5, frontAppId: "a", at: at(900)), "one look")
    XCTAssertTrue(b.isAway)
    XCTAssertTrue(b.seenWhileAway(secondsSinceInput: 5, frontAppId: "a", at: at(915)))
    XCTAssertFalse(b.isAway)
    XCTAssertEqual(
      b.finish(at: at(1000)).first?.gaps, [NinjaActivityGap(start: at(100), end: at(895), away: true)])
  }

  func testInputAtTheLockScreenOrInAnotherSessionIsNotTheUserBack() {
    var b = builder()
    _ = b.front(appId: "a", appName: "A", title: nil, at: at(0))
    _ = b.away(.locked, at: at(100))
    for t in stride(from: 200.0, to: 260, by: 15) {
      XCTAssertFalse(
        b.seenWhileAway(secondsSinceInput: 1, frontAppId: "com.apple.loginwindow", at: at(t)))
      XCTAssertFalse(b.seenWhileAway(secondsSinceInput: 1, frontAppId: "", at: at(t)))
    }
    // One touch of the mouse, seen twice, is one input.
    _ = b.seenWhileAway(secondsSinceInput: 1, frontAppId: "a", at: at(300))
    XCTAssertFalse(b.seenWhileAway(secondsSinceInput: 16, frontAppId: "a", at: at(315)))
    _ = b.away(.session, at: at(400))
    for t in stride(from: 500.0, to: 560, by: 15) {
      XCTAssertFalse(b.seenWhileAway(secondsSinceInput: 1, frontAppId: "a", at: at(t)))
    }
    XCTAssertTrue(b.isAway)
  }

  /// A lock or sleep is never work: not when the lock screen came forward
  /// first, nor when any switch was still settling as the user went away.
  func testALockJustAfterASwitchIsAwayNotWork() {
    for next in ["com.apple.loginwindow", "b"] {
      var b = builder()
      var spans: [NinjaActivitySpan] = []
      spans += b.front(appId: "a", appName: "A", title: nil, at: at(0))
      spans += b.tick(secondsSinceInput: 1, at: at(100))
      spans += b.front(appId: next, appName: next, title: nil, at: at(200))
      spans += b.away(.locked, at: at(200.5))
      spans += b.back(.locked, at: at(7400))
      spans += b.front(appId: "a", appName: "A", title: nil, at: at(7400))
      spans += b.tick(secondsSinceInput: 1, at: at(7415))
      spans += b.finish(at: at(7500))
      XCTAssertFalse(spans.contains { $0.appId == next }, next)
      let worked = spans.reduce(0.0) { total, s in
        total + s.end.timeIntervalSince(s.start)
          - s.gaps.reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) }
      }
      XCTAssertEqual(worked, 300.5, accuracy: 0.01, "only the time before the lock and after it")
      XCTAssertTrue(
        spans.contains { $0.gaps.contains { $0.away && $0.start == at(200.5) && $0.end == at(7400) } },
        "the two hours are away")
    }
  }

  func testNothingComesForwardWhileAway() {
    var b = builder()
    _ = b.front(appId: "a", appName: "A", title: nil, at: at(0))
    _ = b.away(.sleep, at: at(10))
    _ = b.front(appId: "b", appName: "B", title: nil, at: at(20))
    _ = b.tick(secondsSinceInput: 0, at: at(40))
    _ = b.back(.sleep, at: at(100))
    XCTAssertEqual(b.finish(at: at(110)).map(\.appId), ["a"])
  }

  func testASwitchSeenBeforeACheckpointNeverStartsBeforeIt() {
    var b = builder()
    _ = b.front(appId: "a", appName: "A", title: nil, at: at(0))
    _ = b.front(appId: "b", appName: "B", title: nil, at: at(599))
    let cut = b.tick(secondsSinceInput: 0, at: at(600))
    let rest = b.tick(secondsSinceInput: 0, at: at(615)) + b.finish(at: at(700))
    for span in cut + rest { XCTAssertGreaterThanOrEqual(span.end, span.start) }
    XCTAssertEqual(rest.first { $0.appId == "b" }?.start, at(600))
  }

  func testAQuitsSpanGoesOnlyToItsOwnUser() {
    let data = NinjaActivityCore.encodePending([["appId": "a", "title": "Secret"]], owner: "user-a")
    XCTAssertEqual(NinjaActivityCore.decodePending(data, owner: "user-a").count, 1)
    XCTAssertTrue(NinjaActivityCore.decodePending(data, owner: "user-b").isEmpty)
    XCTAssertTrue(NinjaActivityCore.decodePending(data, owner: "").isEmpty)
    XCTAssertNil(NinjaActivityCore.encodePending([["appId": "a"]], owner: ""))
  }

  func testTheMapDartReads() {
    let span = NinjaActivitySpan(
      appId: "com.figma.Desktop", appName: "Figma", title: "Logo", start: at(0), end: at(60),
      gaps: [NinjaActivityGap(start: at(10), end: at(20), away: true)])
    let m = span.map
    XCTAssertEqual(m["appId"] as? String, "com.figma.Desktop")
    XCTAssertEqual(m["title"] as? String, "Logo")
    XCTAssertEqual(m["start"] as? Int, 1_800_000_000_000)
    XCTAssertEqual(m["end"] as? Int, 1_800_000_060_000)
    let gap = (m["gaps"] as? [[String: Any]])?.first
    XCTAssertEqual(gap?["k"] as? String, "away")
    XCTAssertEqual(gap?["s"] as? Int, 1_800_000_010_000)
  }
}
