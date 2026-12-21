import Foundation
import XCTest

@testable import FocusFilter

/// The Focus filter's file (docs/focus-filter.md): what the intent writes,
/// what the app reads back, and when an activation is new.
final class FocusFilterCoreTests: XCTestCase {
  typealias Core = FocusFilterCore

  private var dir: URL!
  private let t0 = Date(timeIntervalSince1970: 1_766_318_400)  // a fixed instant

  override func setUpWithError() throws {
    dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("FocusFilterCoreTests-\(UUID().uuidString)", isDirectory: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: dir)
  }

  func testNoFileIsNoFilter() {
    let state = Core.read(in: dir)
    XCTAssertFalse(state.isOn)
    XCTAssertEqual(state, Core.State())
    XCTAssertEqual(Core.read(in: nil), Core.State())
  }

  func testAFocusStartingWritesTheCompanyAsANewActivation() {
    let (state, changed) = Core.record(companyId: "Wpmbk5ezJn", name: "Acme LLC", in: dir, now: t0)
    XCTAssertTrue(changed)
    XCTAssertEqual(state.companyId, "Wpmbk5ezJn")
    XCTAssertEqual(state.name, "Acme LLC")
    XCTAssertEqual(state.seq, 1)
    XCTAssertEqual(state.at, 1_766_318_400_000)
    XCTAssertEqual(Core.read(in: dir), state, "the file round-trips")
  }

  func testTheSameCompanyAgainIsNoNewActivation() {
    Core.record(companyId: "Wpmbk5ezJn", name: "Acme LLC", in: dir, now: t0)
    // The system may call perform() again, and the app reconciles on every
    // return: neither may make the app switch a second time.
    let (state, changed) = Core.record(
      companyId: "Wpmbk5ezJn", name: "Acme LLC", in: dir, now: t0.addingTimeInterval(60))
    XCTAssertFalse(changed)
    XCTAssertEqual(state.seq, 1)
    XCTAssertEqual(state.at, 1_766_318_400_000)
  }

  func testARenameOnlyRefreshesTheName() {
    Core.record(companyId: "Wpmbk5ezJn", name: "Acme", in: dir, now: t0)
    let (state, changed) = Core.record(
      companyId: "Wpmbk5ezJn", name: "Acme LLC", in: dir, now: t0.addingTimeInterval(60))
    XCTAssertFalse(changed)
    XCTAssertEqual(state.seq, 1)
    XCTAssertEqual(Core.read(in: dir).name, "Acme LLC")
  }

  func testEndingAndAnotherCompanyEachMoveTheActivationOn() {
    Core.record(companyId: "Wpmbk5ezJn", name: "Acme LLC", in: dir, now: t0)
    let ended = Core.record(companyId: "", name: "", in: dir, now: t0.addingTimeInterval(60))
    XCTAssertTrue(ended.changed)
    XCTAssertFalse(ended.state.isOn)
    XCTAssertEqual(ended.state.name, "")
    XCTAssertEqual(ended.state.seq, 2)
    let again = Core.record(companyId: "Wpmbk5ezJn", name: "Acme LLC", in: dir, now: t0)
    XCTAssertTrue(again.changed, "the same Focus starting again is a new activation")
    XCTAssertEqual(again.state.seq, 3)
    let other = Core.record(companyId: "Xrtq1oa8Aq", name: "Ninja Personal", in: dir, now: t0)
    XCTAssertTrue(other.changed)
    XCTAssertEqual(other.state.seq, 4)
  }

  func testEndingWithNoFilterOnWritesNothing() {
    let (state, changed) = Core.record(companyId: "", name: "", in: dir, now: t0)
    XCTAssertFalse(changed)
    XCTAssertEqual(state, Core.State())
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: dir.appendingPathComponent(Core.fileName).path))
  }

  func testSomethingThatIsNoCompanyIdIsNoFilter() {
    for bad in ["../x", "a/b", "a\nb", "abc\n", " ", String(repeating: "a", count: 65), "tmp_1 2"] {
      let (state, _) = Core.record(companyId: bad, name: "X", in: dir, now: t0)
      XCTAssertFalse(state.isOn, bad)
      XCTAssertEqual(state.name, "", bad)
    }
  }

  func testAnUnreadableOrNewerFileIsNoFilter() {
    let good: [String: Any] = ["v": 1, "companyId": "Wpmbk5ezJn", "name": "Acme", "seq": 3, "at": 1]
    XCTAssertTrue(Core.decode(try? JSONSerialization.data(withJSONObject: good)).isOn)
    XCTAssertFalse(Core.decode(nil).isOn)
    XCTAssertFalse(Core.decode(Data("not json".utf8)).isOn)
    XCTAssertFalse(Core.decode(Data("[1,2]".utf8)).isOn)
    for (key, value) in [("v", 2 as Any), ("v", "1"), ("v", 1e300), ("companyId", 7), ("companyId", "../x")] {
      var bad = good
      bad[key] = value
      XCTAssertFalse(
        Core.decode(try? JSONSerialization.data(withJSONObject: bad)).isOn, "\(key)=\(value)")
    }
  }

  func testNumbersAndNamesAreBounded() {
    let wild: [String: Any] = [
      "v": 1, "companyId": "Wpmbk5ezJn", "name": String(repeating: "x", count: 10_000),
      "seq": 1e300, "at": -5,
    ]
    let state = Core.decode(try? JSONSerialization.data(withJSONObject: wild))
    XCTAssertEqual(state.name.count, Core.maxName)
    XCTAssertEqual(state.seq, Core.maxSeq)
    XCTAssertEqual(state.at, 0)
    // And the next activation after the largest seq starts again rather
    // than trap.
    let next = Core.next(after: state, companyId: "", name: "", now: t0)
    XCTAssertEqual(next.state.seq, 1)
    for weird: Any in ["3", NSNull(), [1], ["a": 1]] {
      var w = wild
      w["seq"] = weird
      XCTAssertEqual(Core.decode(try? JSONSerialization.data(withJSONObject: w)).seq, 0)
    }
  }

  func testAFileWrittenMomentsAgoIsLeftToTheIntent() {
    let (state, _) = Core.record(companyId: "Wpmbk5ezJn", name: "Acme", in: dir, now: t0)
    XCTAssertTrue(Core.isFresh(state, now: t0.addingTimeInterval(3)))
    XCTAssertFalse(Core.isFresh(state, now: t0.addingTimeInterval(11)))
    XCTAssertFalse(Core.isFresh(Core.State(), now: t0), "never written: reconcile")
  }

  func testTheChannelCarriesWhatDartReads() {
    let (state, _) = Core.record(companyId: "Wpmbk5ezJn", name: "Acme LLC", in: dir, now: t0)
    let channel = state.channel
    XCTAssertEqual(channel["companyId"] as? String, "Wpmbk5ezJn")
    XCTAssertEqual(channel["name"] as? String, "Acme LLC")
    XCTAssertEqual(channel["seq"] as? Int, 1)
    XCTAssertEqual(channel["at"] as? Int64, 1_766_318_400_000)
  }

  func testTheFilterOffersEveryCompanyOnceAndNeverCurrentCompany() {
    // `CompanyEntity.current` is the empty id: never offered here.
    let offered = Core.companies([
      (id: "", name: "Current company"),
      (id: "Wpmbk5ezJn", name: "Acme LLC"),
      (id: "Xrtq1oa8Aq", name: "Ninja Personal"),
      (id: "Wpmbk5ezJn", name: "Acme LLC"),
    ])
    XCTAssertEqual(offered.map(\.id), ["Wpmbk5ezJn", "Xrtq1oa8Aq"])
    XCTAssertEqual(offered.map(\.name), ["Acme LLC", "Ninja Personal"])
    XCTAssertTrue(Core.companies([]).isEmpty)
  }
}
