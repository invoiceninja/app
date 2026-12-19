import XCTest

@testable import HomeWidgets

/// The queued commands a widget or the Live Activity writes for the app
/// (docs/home-screen-widgets.md § The only write is a queued command), in a
/// temporary folder instead of the App Group.
final class WidgetFilesTests: XCTestCase {
  var dir: URL!

  override func setUpWithError() throws {
    dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("native-tests-\(UUID().uuidString)/commands", isDirectory: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
  }

  func testCommandNames() {
    XCTAssertTrue(WidgetFiles.isCommandName("\(UUID().uuidString).json"))
    XCTAssertTrue(WidgetFiles.isCommandName("a.json"))
    XCTAssertTrue(WidgetFiles.isCommandName(String(repeating: "a", count: 64) + ".json"))
    for bad in [
      "", ".json", "a.JSON", "a.json.tmp", "../a.json", "a/b.json", "a b.json", "a.json/",
      String(repeating: "a", count: 65) + ".json", "é.json", "a.json\n", "\na.json",
    ] {
      XCTAssertFalse(WidgetFiles.isCommandName(bad), bad)
    }
  }

  func testQueuedCommandsComeBackOldestTapFirst() throws {
    for (id, at) in [("c", 3), ("a", 1), ("b", 2)] {
      try WidgetFiles.queueCommand(["id": id, "kind": "stop", "at": at], in: dir)
    }
    let ids = WidgetFiles.commands(in: dir).map { $0["fileId"] }
    XCTAssertEqual(ids, ["a.json", "b.json", "c.json"])
  }

  func testACommandWhoseIdIsNoFileNameIsStillQueuedAndListed() throws {
    for id: Any in ["../../escape", "a/b", String(repeating: "x", count: 200), "", 7] {
      try WidgetFiles.queueCommand(["id": id, "kind": "stop", "at": 1], in: dir)
    }
    let listed = WidgetFiles.commands(in: dir)
    XCTAssertEqual(listed.count, 5, "every command lands where commands() reads")
    for entry in listed {
      XCTAssertTrue(WidgetFiles.isCommandName(entry["fileId"]!))
    }
    let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
    XCTAssertEqual(files.count, 5, "nothing written outside the folder")
    XCTAssertFalse(
      FileManager.default.fileExists(
        atPath: dir.deletingLastPathComponent().deletingLastPathComponent()
          .appendingPathComponent("escape.json").path))
    // And each can be deleted once applied.
    for entry in listed { WidgetFiles.deleteCommand(entry["fileId"]!, in: dir) }
    XCTAssertTrue(WidgetFiles.commands(in: dir).isEmpty)
  }

  func testStrayAndCorruptFilesAreSkippedNotFatal() throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: dir.appendingPathComponent("bad.json"))
    try Data([0xFF, 0xFE]).write(to: dir.appendingPathComponent("binary.json"))
    try Data("{}".utf8).write(to: dir.appendingPathComponent("notes.txt"))
    try Data("{\"kind\":\"stop\",\"at\":\"soon\"}".utf8).write(
      to: dir.appendingPathComponent("weird.json"))
    let names = Set(WidgetFiles.commands(in: dir).compactMap { $0["fileId"] })
    XCTAssertFalse(names.contains("notes.txt"), "only command names are read")
    XCTAssertTrue(names.contains("bad.json"), "an unreadable command reaches the app, which drops it")
    XCTAssertTrue(WidgetFiles.pendingStops(in: dir).isEmpty, "no stop without a task")
  }

  func testDeleteRefusesAnythingButACommandName() throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let outside = dir.deletingLastPathComponent().appendingPathComponent("keep.json")
    try Data("{}".utf8).write(to: outside)
    WidgetFiles.deleteCommand("../keep.json", in: dir)
    XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
  }

  func testPendingStopsAreKeyedBySession() throws {
    try WidgetFiles.queueCommand(
      TimerCommand.stop(
        userId: "u", companyId: "c", taskId: "t1", runningSince: 1_000,
        at: Date(timeIntervalSince1970: 5)), in: dir)
    try WidgetFiles.queueCommand(
      ["id": "start1", "kind": "start", "taskId": "t2", "at": 6], in: dir)
    try WidgetFiles.queueCommand(["id": "stop2", "kind": "stop", "at": 7], in: dir)
    let stops = WidgetFiles.pendingStops(in: dir)
    XCTAssertEqual(stops, ["t1|1000": 5_000], "a start, and a stop with no task, are not stops")
    XCTAssertEqual(
      WidgetFiles.stopKey("t1", Date(timeIntervalSince1970: 1)), WidgetFiles.stopKey("t1", 1_000))
  }

  func testAStopAtAChosenTimeIsPendingFromThatTimeNeverAfterTheTap() throws {
    let ref = TimerIntentsCore.TimerRef(companyId: "c", taskId: "t1", runningSince: 1_000)
    try WidgetFiles.queueCommand(
      TimerIntentsCore.stopAllCommand(
        userId: "u", timers: [ref], at: Date(timeIntervalSince1970: 50), source: .siri,
        stopAt: Date(timeIntervalSince1970: 20), id: "a"), in: dir)
    try WidgetFiles.queueCommand(
      ["id": "b", "kind": "stop", "taskId": "t2", "runningSince": 1_000, "at": 50_000,
       "stopAt": 90_000], in: dir)
    XCTAssertEqual(WidgetFiles.pendingStops(in: dir), ["t1|1000": 20_000, "t2|1000": 50_000])
  }

  func testStopKeysOfAnyDateAreNotATrap() {
    for date in [
      Date.distantPast, .distantFuture, Date(timeIntervalSince1970: 1e300),
      Date(timeIntervalSince1970: -1e300), Date(timeIntervalSince1970: .nan),
      Date(timeIntervalSince1970: .infinity),
    ] {
      _ = WidgetFiles.stopKey("t", date)
      _ = TimerCommand.ms(date)
    }
  }

  func testNoFolderIsNoCommands() {
    XCTAssertTrue(WidgetFiles.commands(in: dir).isEmpty)
    XCTAssertTrue(WidgetFiles.commands(in: nil).isEmpty)
    XCTAssertThrowsError(try WidgetFiles.queueCommand(["id": "a"], in: nil))
  }
}
