import SwiftUI
import XCTest

@testable import InvoiceNinjaWatch

/// The corner buttons' words never cut off (DECISIONS D4, D84), measured
/// as the app measures them (`CornerFit`), at 41 mm and the default type.
@MainActor
final class FitTests: XCTestCase {
  let small: CGFloat = 176

  func testKeepGoingAndStopShareTheBarAt41mmInEnglish() {
    let both = CornerFit.labelled("Keep going", icon: false) + CornerFit.labelled("Stop", icon: true) + CornerFit.gap
    XCTAssertLessThanOrEqual(both, CornerFit.bar(small))
  }

  func testGermanStopYieldsToItsIconAndKeepGoingStaysWhole() {
    let both = CornerFit.labelled("Weitermachen", icon: false) + CornerFit.labelled("Anhalten", icon: true) + CornerFit.gap
    XCTAssertGreaterThan(both, CornerFit.bar(small), "D84: Stop becomes an icon beside Weitermachen")
    XCTAssertTrue(
      CornerFit.fits("Weitermachen", icon: false, in: CornerFit.bar(small) - CornerFit.circle - CornerFit.gap),
      "beside Stop's circle it fits on one line")
  }

  func testUndoKeepsItsWordBesideChangeEndTime() {
    for undo in ["Undo", "Rückgängig", "Annuler", "Deshacer"] {
      XCTAssertTrue(
        CornerFit.fits(undo, icon: true, in: CornerFit.bar(small) - CornerFit.circle - CornerFit.gap), undo)
    }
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
