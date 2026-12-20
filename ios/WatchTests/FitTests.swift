import SwiftUI
import XCTest

@testable import InvoiceNinjaWatch

/// The corner buttons' words never cut off (DECISIONS D4, D84), measured
/// as the app measures them (`CornerFit`), at 41 mm and the default type.
@MainActor
final class FitTests: XCTestCase {
  let small: CGFloat = 176

  /// On one line beside Stop's circle, a little scaled at most (as
  /// CornerLabel draws it).
  func testKeepGoingStaysOnOneLineBesideStopsCircleAt41mm() {
    let budget = CornerFit.bar(small) - CornerFit.circle - CornerFit.gap
    for keep in ["Keep going", "Weitermachen", "Continuer"] {
      XCTAssertTrue(CornerFit.fits(keep, icon: false, in: budget / 0.85), keep)
    }
  }

  func testGermanStopYieldsToItsIcon() {
    let both = CornerFit.labelled("Weitermachen", icon: false) + CornerFit.labelled("Anhalten", icon: true) + CornerFit.gap
    XCTAssertGreaterThan(both, CornerFit.bar(small), "D84: Stop becomes an icon beside Weitermachen")
  }

  /// Undo keeps its word beside Change end time where it stays 6 pt clear
  /// of it, else it is its icon (review round 3: German at 41 mm).
  func testUndoKeepsItsWordBesideChangeEndTime() {
    let room = StoppedCorner.undoRoom(small)
    XCTAssertEqual(room, CornerFit.bar(small) - CornerFit.circle - CornerFit.gap - 6)
    let budget = StoppedCorner.undoBudget(small, besideCircle: true)
    // CornerLabel shows the word when it fits budget / 0.85: the room itself.
    XCTAssertEqual(budget / 0.85, room, accuracy: 0.001)
    XCTAssertTrue(CornerFit.fits("Undo", icon: true, in: room))
    XCTAssertFalse(CornerFit.fits("Rückgängig", icon: true, in: room), "German: the icon at 41 mm")
  }

  /// "Falsche Aufgabe?" on two lines takes only the width it needs.
  func testTwoLinesTakeOnlyTheirWidth() {
    let budget = CornerFit.bar(small) - CornerFit.circle - CornerFit.gap
    let two = CornerFit.twoLines("Falsche Aufgabe?", in: budget)
    XCTAssertLessThan(two, budget - CornerFit.insets)
    XCTAssertGreaterThanOrEqual(two, CornerFit.width("Aufgabe?", .footnote, weight: .semibold))
  }

  func testAWordThatCannotFitFallsBackInsteadOfBeingCut() {
    let long = String(repeating: "Weitermachen ", count: 4)
    XCTAssertFalse(CornerFit.fits(long, icon: true, in: CornerFit.bar(small)))
  }

  func testTheClockIsThirtyPercentOfTheWidth() {
    XCTAssertEqual(WristMetrics.clock(176), 53)
    XCTAssertEqual(WristMetrics.clock(198), 59)
    XCTAssertEqual(WristMetrics.clock(205), 62)
    XCTAssertEqual(WristMetrics.stillClock(176), 46)
    XCTAssertEqual(WristMetrics.cornerNinja(176), 24)
    XCTAssertEqual(WristMetrics.cornerNinja(198), 28)
  }

  /// Review round 3, F8/F9: with no estimate, the task's time drawn under
  /// the client is read with the hero, its durations in words.
  func testTheHeroReadsTheTaskTimeItDraws() throws {
    let e = Fixtures.engine { j in
      Fixtures.timer(&j) { t in
        var timers = t["timers"] as! [[String: Any]]
        timers[0]["estimate"] = nil
        t["timers"] = timers
      }
    }
    let now = Fixtures.writtenAt + 5_000
    guard case .running(let m) = e.screen(now: now) else { return XCTFail("running") }
    XCTAssertNil(m.timer.estimate)
    XCTAssertGreaterThan(m.timer.workedSoFar, 0)
    let words = e.words
    let spoken = RunningPage.spoken(
      m.timer, still: false, first10: false, words: words, format: Fixtures.utc, now: now, width: small)
    XCTAssertTrue(spoken.hasSuffix(EstimateCentre.spoken(m.timer, words: words, format: Fixtures.utc, now: now)), spoken)
    XCTAssertTrue(spoken.contains("hour"), spoken)
    XCTAssertFalse(spoken.contains("1h 30m"), spoken)
  }
}
