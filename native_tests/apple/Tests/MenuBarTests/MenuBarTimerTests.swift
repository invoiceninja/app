import AppKit
import XCTest

@testable import MenuBar

/// The Mac's menu bar timer (docs/menu-bar-timer.md): Dart sends one state
/// dictionary; the native side draws it, builds the menu from it as it opens,
/// and sends back what was chosen with what it was chosen about.
@MainActor
final class MenuBarTimerTests: XCTestCase {
  static let strings: [String: String] = [
    "stop": "Stop", "stopAll": "Stop All", "view": "View Task", "openToStop": "Open to Stop",
    "unlock": "Unlock Invoice Ninja", "quit": "Quit", "quitKeepRunning": "Quit and Keep Timing",
    "resume": "Resume {task}", "recent": "Recent", "switchTo": "Switch To",
    "startAnother": "Start Another", "pinned": "Pinned", "newTask": "New Task", "dueNow": "Due now", "open": "Open",
    "settings": "Settings", "showTotals": "Show Totals", "compare": "Compare", "timer": "Timer",
    "keepAllTime": "Keep All Time", "stopWhenSlept": "Stop at {time}", "unknown": "Unknown",
  ]

  let now = Date()
  var sent: [(method: String, arguments: [String: Any])] = []
  var timer: NinjaMenuBarTimer!

  override func setUp() async throws {
    _ = NSApplication.shared
    sent = []
    timer = NinjaMenuBarTimer()
    timer.send = { [weak self] method, arguments, _ in self?.sent.append((method, arguments)) }
  }

  override func tearDown() async throws {
    timer.apply(["visible": false])
    timer = nil
  }

  func ms(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1000).rounded() }

  func running(_ id: String, _ title: String, ago: TimeInterval, canStop: Bool = true, editing: Bool = false)
    -> [String: Any]
  {
    [
      "id": id, "title": title, "subtitle": "Client · Project", "since": ms(now - ago),
      "canStop": canStop, "editing": editing,
    ]
  }

  func state(_ extra: [String: Any]) -> [String: Any] {
    var map: [String: Any] = [
      "visible": true, "companyId": "co1", "locale": "en_US", "canCreate": true,
      "strings": Self.strings, "animated": false,
    ]
    map.merge(extra) { $1 }
    return map
  }

  /// The menu as it would open now.
  func menu(_ map: [String: Any]) -> NSMenu {
    timer.apply(state(map))
    let menu = NSMenu()
    timer.menuNeedsUpdate(menu)
    return menu
  }

  func titles(_ menu: NSMenu) -> [String] {
    menu.items.filter { !$0.isSeparatorItem && !$0.isHidden }.map {
      $0.attributedTitle?.string ?? $0.title
    }
  }

  func item(_ menu: NSMenu, _ title: String) -> NSMenuItem? {
    menu.items.first { ($0.attributedTitle?.string ?? $0.title).hasPrefix(title) }
  }

  func choose(_ item: NSMenuItem?, file: StaticString = #filePath, line: UInt = #line) {
    guard let item, let action = item.action else {
      return XCTFail("no such row", file: file, line: line)
    }
    _ = (item.target as AnyObject).perform(action, with: item)
  }

  // MARK: Unlocked

  func testOneTimer() {
    let m = menu([
      "timers": [running("t1", "Homepage", ago: 3725)],
      "recents": [["id": "r1", "title": "Logo"]],
    ])
    let t = titles(m)
    XCTAssertTrue(t[0].hasPrefix("Homepage\t"), "the task and its time: \(t[0])")
    // A loaded machine can take a few seconds between building the timer and
    // reading the menu.
    XCTAssertTrue((5...9).contains { t[0].hasSuffix("1:02:0\($0)") }, t[0])
    XCTAssertEqual(t[1], "Client · Project")
    XCTAssertEqual(Array(t[2...3]), ["Stop", "View Task"])
    XCTAssertTrue(t.contains("Switch To"))
    XCTAssertTrue(t.contains("New Task…"))
    XCTAssertEqual(t.last, "Quit and Keep Timing", "quitting says the timer keeps going")

    choose(item(m, "Stop"))
    XCTAssertEqual(sent.last?.method, "stop")
    XCTAssertEqual(sent.last?.arguments["id"] as? String, "t1")
    XCTAssertEqual(sent.last?.arguments["companyId"] as? String, "co1")
    XCTAssertEqual(
      sent.last?.arguments["since"] as? Int, Int(ms(now - 3725)), "a choice names its session")

    choose(item(m, "Logo"))
    XCTAssertEqual(sent.last?.method, "start")
    XCTAssertEqual(sent.last?.arguments["id"] as? String, "r1")
    XCTAssertEqual(sent.last?.arguments["stopId"] as? String, "t1", "Switch To stops the one it switches from")

    choose(item(m, "View Task"))
    XCTAssertEqual(sent.last?.method, "view")
  }

  func testTwoTimers() {
    let m = menu([
      "timers": [running("t1", "Older", ago: 7200), running("t2", "Newer", ago: 60)]
    ])
    let t = titles(m)
    XCTAssertTrue(t[0].hasPrefix("Newer"), "newest first")
    XCTAssertTrue(t[1].hasPrefix("Older"))
    XCTAssertNotNil(m.items[0].submenu, "each timer's controls in its own submenu")
    XCTAssertTrue(t.contains("Stop All (2)"))
    XCTAssertTrue(t.contains("Start Another"))
    choose(item(m, "Stop All"))
    XCTAssertEqual(sent.last?.method, "stopAll")
  }

  func testATimerOpenInItsFormIsStoppedThere() {
    let m = menu(["timers": [running("t1", "Draft", ago: 60, editing: true)]])
    let t = titles(m)
    XCTAssertTrue(t.contains("Open to Stop"))
    XCTAssertFalse(t.contains("Stop"))
  }

  func testATimerThatCantBeStoppedOffersNoStop() {
    let m = menu([
      "timers": [running("t1", "Theirs", ago: 60, canStop: false), running("t2", "Mine", ago: 30)]
    ])
    XCTAssertFalse(titles(m).contains { $0.hasPrefix("Stop All") }, "one stoppable: no Stop All")
  }

  func testNothingRunning() {
    let m = menu([
      "recents": [["id": "r1", "title": "Logo"], ["id": "r2", "title": "Copy"]],
      "due": ["id": "d1", "title": "Call Acme"],
    ])
    let t = titles(m)
    XCTAssertEqual(Array(t[0...2]), ["Due now: Call Acme…", "Resume Logo", "New Task…"])
    XCTAssertTrue(t.contains("Recent"))
    XCTAssertTrue(t.contains("Copy"))
    XCTAssertEqual(t.last, "Quit")
    choose(item(m, "Due now"))
    XCTAssertEqual(sent.last?.method, "view")
    XCTAssertEqual(sent.last?.arguments["id"] as? String, "d1")
    choose(item(m, "Resume Logo"))
    XCTAssertEqual(sent.last?.method, "start")
    XCTAssertNil(sent.last?.arguments["stopId"])
  }

  func testPinnedTimersStartWithThePin() {
    let m = menu([
      "timers": [running("t1", "A", ago: 60)],
      "pins": [["id": "p", "pin": "pin1", "title": "Standup"], ["id": "x", "title": "no pin"]],
      "recents": [["id": "r1", "title": "Logo"]],
    ])
    let t = titles(m)
    XCTAssertEqual(t.firstIndex(of: "Pinned").map { t[$0 + 1] }, "Standup")
    XCTAssertFalse(t.contains("no pin"), "a row with no pin id is dropped")
    XCTAssertLessThan(t.firstIndex(of: "Pinned")!, t.firstIndex(of: "Switch To")!)
    choose(item(m, "Standup"))
    XCTAssertEqual(sent.last?.method, "start")
    XCTAssertEqual(sent.last?.arguments["id"] as? String, "p")
    XCTAssertEqual(sent.last?.arguments["pin"] as? String, "pin1")
    XCTAssertEqual(sent.last?.arguments["stopId"] as? String, "t1")
    choose(item(m, "Logo"))
    XCTAssertNil(sent.last?.arguments["pin"])
  }

  func testResumeShowsTheShortcut() {
    let m = menu([
      "recents": [["id": "r1", "title": "Logo"]], "resumeShortcut": "ctrl+alt+meta+T",
    ])
    let resume = item(m, "Resume Logo")
    XCTAssertEqual(resume?.keyEquivalent, "t")
    XCTAssertEqual(resume?.keyEquivalentModifierMask, [.control, .option, .command])
    XCTAssertNil(NinjaMenuBarTimer.keyEquivalent("T"), "no modifier, no equivalent")
    XCTAssertEqual(NinjaMenuBarTimer.keyEquivalent("ctrl+shift+Space")?.0, " ")
    XCTAssertEqual(
      NinjaMenuBarTimer.keyEquivalent("ctrl+alt+F5")?.0,
      String(UnicodeScalar(NSF5FunctionKey)!))
    let plain = menu(["recents": [["id": "r1", "title": "Logo"]]])
    XCTAssertEqual(item(plain, "Resume Logo")?.keyEquivalent, "")
  }

  func testNoCreatePermissionNoNewTask() {
    let m = menu(["canCreate": false, "timers": [running("t1", "A", ago: 1)]])
    XCTAssertFalse(titles(m).contains("New Task…"))
  }

  // MARK: Locked

  func testALockedMenuNamesNothing() {
    let m = menu([
      "locked": true,
      "timers": [running("t1", "Secret project", ago: 600)],
      "recents": [["id": "r1", "title": "Secret recent"]],
      "due": ["id": "d1", "title": "Secret due"],
    ])
    let t = titles(m)
    XCTAssertEqual(t, ["Stop", "Unlock Invoice Ninja", "Quit and Keep Timing"])
    XCTAssertFalse(t.joined().contains("Secret"))
    choose(item(m, "Stop"))
    XCTAssertEqual(sent.last?.method, "stop")
  }

  func testALockedMenuStopsAllOfSeveral() {
    let m = menu([
      "locked": true,
      "timers": [running("t1", "A", ago: 600), running("t2", "B", ago: 60)],
    ])
    XCTAssertEqual(titles(m).first, "Stop All (2)")
  }

  // MARK: Totals

  func testTotals() {
    let day = Calendar.current.startOfDay(for: now)
    let m = menu([
      "totals": [
        [
          "label": "Today", "start": ms(day), "end": ms(day + 86_400), "seconds": 3600,
        ],
        [
          "label": "Unknown week", "start": ms(day), "end": ms(day + 86_400), "seconds": NSNull(),
        ],
      ],
      "totalChoices": [
        ["id": "today", "title": "Today", "on": true], ["id": "week", "title": "This Week", "on": true],
      ],
    ])
    let t = titles(m)
    XCTAssertTrue(t.contains("Show Totals"))
    XCTAssertTrue(t.contains("Today\t1:00"), "\(t)")
    XCTAssertTrue(t.contains("Unknown week\t—"), "unknown is not zero: \(t)")
  }

  // MARK: Whatever Dart sends

  func testVisibilityAndKeepingTheAppRunning() {
    timer.apply(state(["timers": [running("t1", "A", ago: 1)]]))
    XCTAssertTrue(timer.keepsAppRunning)
    timer.apply(state(["visible": false]))
    XCTAssertFalse(timer.keepsAppRunning)
  }

  func testEveryMalformedStateIsDrawnWithoutATrap() {
    let full = state([
      "timers": [running("t1", "A", ago: 60), running("t2", "B", ago: 7200)],
      "recents": [["id": "r1", "title": "R"]],
      "due": ["id": "d1", "title": "D"],
      "totals": [
        [
          "label": "Today", "start": ms(now - 3600), "end": ms(now + 3600), "seconds": 60,
          "earlierLabel": "Yesterday", "earlier": [ms(now - 90_000), ms(now - 86_000)],
        ]
      ],
      "totalChoices": [["id": "today", "title": "Today", "on": true]],
      "compare": true, "canCompare": true,
    ])
    let wrong: [Any] = [
      NSNull(), "", 0, -1, Double.nan, Double.infinity, -Double.infinity, 1e300, -1e300,
      Int64.max, Int64.min, true, [Any](), [String: Any](), [1, "x", NSNull()],
    ]
    var count = 0
    func sweep(_ map: [String: Any], _ apply: ([String: Any]) -> Void) {
      for key in map.keys {
        for value in wrong {
          var m = map
          m[key] = value
          apply(m)
          count += 1
        }
        if let list = map[key] as? [[String: Any]] {
          for (i, row) in list.enumerated() {
            sweep(row) { mutated in
              var m = map
              var l = list
              l[i] = mutated
              m[key] = l
              apply(m)
            }
            // One bad row among good ones.
            for value in wrong {
              var m = map
              var l: [Any] = list
              l.insert(value, at: i)
              m[key] = l
              apply(m)
            }
          }
        }
      }
    }
    sweep(full) { map in
      timer.apply(map)
      let menu = NSMenu()
      timer.menuNeedsUpdate(menu)
      timer.menuWillOpen(menu)
      timer.menuDidClose(menu)
    }
    XCTAssertGreaterThan(count, 100)
  }

  func testOneBadRowDropsOnlyThatRow() {
    let s = NinjaMenuBarTimer.State(
      state([
        "timers": [running("t1", "A", ago: 60), "garbage", running("t2", "B", ago: 30), ["id": 7]],
        "recents": [["id": "r1", "title": "R"], NSNull(), ["title": "no id"]],
        "strings": ["stop": "Stop", "broken": 3],
        "totalChoices": [["id": "a", "title": "A", "on": true], 5],
      ]))
    XCTAssertEqual(s.timers.map(\.id), ["t1", "t2"])
    XCTAssertEqual(s.recents.map(\.id), ["r1"])
    XCTAssertEqual(s.strings["stop"], "Stop", "one mistyped string loses only itself")
    XCTAssertEqual(s.totalChoices.map(\.id), ["a"])
  }

  func testTimesThatAreNoTime() {
    for since: Any in [0, -1, Double.nan, Double.infinity, 1e300, -1e300, "123"] {
      let s = NinjaMenuBarTimer.State(["timers": [["id": "t", "since": since]]])
      XCTAssertTrue(s.timers.isEmpty, "since \(since)")
    }
    let s = NinjaMenuBarTimer.State([
      "totals": [
        [
          "label": "T", "start": 1000, "end": 2000, "seconds": Double.nan,
          "earlier": [1000, 2000, 3000],
        ]
      ]
    ])
    XCTAssertNil(s.totals.first?.seconds, "NaN is unknown, not a number of seconds")
    XCTAssertEqual(s.totals.first?.earlier?.count, 1, "an odd time out is dropped, not paired")
  }

  // MARK: Formatting

  func testFormat() {
    XCTAssertEqual(NinjaMenuBarTimer.format(0, seconds: true), "0:00:00")
    XCTAssertEqual(NinjaMenuBarTimer.format(61, seconds: true), "0:01:01")
    XCTAssertEqual(NinjaMenuBarTimer.format(3725.9, seconds: true), "1:02:05", "truncated, never rounded up")
    XCTAssertEqual(NinjaMenuBarTimer.format(3725, seconds: false), "1:02")
    XCTAssertEqual(NinjaMenuBarTimer.format(100 * 3600, seconds: false), "100:00")
    XCTAssertEqual(NinjaMenuBarTimer.format(-5, seconds: true), "0:00:00", "never below zero")
    for odd in [Double.nan, .infinity, -.infinity, 1e300, -1e300, Double(Int.max)] {
      _ = NinjaMenuBarTimer.format(odd, seconds: true)
    }
  }

  func testCloseHintLaysOut() {
    for rtl in [false, true] {
      let view = NinjaMenuBarTimer.hint(String(repeating: "Closed, still timing. ", count: 20), rtl: rtl)
      XCTAssertGreaterThan(view.frame.height, 28, "the popover never opens empty")
      XCTAssertEqual(view.frame.width, 272)
    }
    XCTAssertGreaterThan(NinjaMenuBarTimer.hint("", rtl: false).frame.height, 0)
  }
}
