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

  /// Undo keeps its word beside Change end time, a little scaled at most.
  func testUndoKeepsItsWordBesideChangeEndTime() {
    let budget = CornerFit.bar(small) - CornerFit.circle - CornerFit.gap
    for undo in ["Undo", "Rückgängig", "Annuler", "Deshacer"] {
      XCTAssertTrue(CornerFit.fits(undo, icon: true, in: budget / 0.85), undo)
    }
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
}
