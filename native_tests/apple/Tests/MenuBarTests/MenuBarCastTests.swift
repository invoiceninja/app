import AppKit
import XCTest

@testable import MenuBar

/// The menu bar ninja's cast and moves (docs/menu-bar-timer.md § The menu bar
/// icon … moves only when something changes). Their exact picks and poses are
/// pinned against the Dart port by ninja_parity_test.dart; these are the
/// rules any pick must keep.
final class MenuBarCastTests: XCTestCase {
  struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
      state &+= 0x9E37_79B9_7F4A_7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
      z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
      return z ^ (z >> 31)
    }
  }

  typealias Cast = NinjaMenuBarCast

  static let events: [Cast.Event] = [
    .start(first: true), .start(first: false), .switched(after: 1), .switched(after: 600),
    .stopped(after: 1), .stopped(after: 600), .stopped(after: 5 * 3600), .nap,
    .menu(awake: true, times: 1), .menu(awake: true, times: 6), .menu(awake: true, times: 8),
    .menu(awake: true, times: 9), .menu(awake: false, times: 6), .menu(awake: false, times: 7),
    .slept, .stopped(after: -5), .switched(after: .infinity), .menu(awake: true, times: -1),
    .menu(awake: true, times: .max),
  ]

  func at(_ hour: Int, month: Int = 10, day: Int = 14) -> Date {
    var c = DateComponents()
    (c.year, c.month, c.day, c.hour) = (2026, month, day, hour)
    return Calendar.current.date(from: c)!
  }

  func testEveryEventAtEveryHourPicksAMoveOfItsOwn() {
    var random = Seeded(state: 42)
    var cast = Cast()
    for event in Self.events {
      for hour in 0..<24 {
        for (month, day) in [(1, 1), (12, 5), (6, 15)] {
          let date = at(hour, month: month, day: day)
          let part = cast.next(for: event, at: date, using: &random)
          let allowed = Cast.usual(for: event).map(\.name)
            + Cast.special(for: event, at: Calendar.current.dateComponents([.month, .day, .hour], from: date))
            .parts.map(\.name)
          XCTAssertTrue(allowed.contains(part.name), "\(event) at \(hour): \(part.name)")
          XCTAssertGreaterThan(part.move.duration, 0)
        }
      }
    }
  }

  func testAUsualMoveIsNotPlayedAgainSoon() {
    for event in [Cast.Event.start(first: false), .switched(after: 600), .stopped(after: 600), .nap, .slept] {
      var random = Seeded(state: 9)
      var cast = Cast()
      var last: [String] = []
      let usual = Cast.usual(for: event).map(\.name)
      let window = min(3, usual.count - 2)
      for _ in 0..<500 {
        let name = cast.next(for: event, at: at(14), using: &random).name
        XCTAssertFalse(last.suffix(window).contains(name), "\(event): \(name) again within \(window)")
        last.append(name)
      }
      XCTAssertEqual(Set(last), Set(usual), "\(event): every move gets its turn")
    }
  }

  func testSpecials() {
    var random = Seeded(state: 3)
    var cast = Cast()
    XCTAssertEqual(
      cast.next(for: .start(first: true), at: at(9, month: 1, day: 1), using: &random).name, "fireworks",
      "New Year's first start, always")
    let pestered = (6...8).map {
      Cast.special(for: .menu(awake: true, times: $0), at: DateComponents(hour: 12)).parts.first?.name
    }
    XCTAssertEqual(pestered, ["stare", "eyeRoll", "coldShoulder"])
    XCTAssertTrue(
      Cast.special(for: .menu(awake: true, times: 9), at: DateComponents(hour: 12)).parts.isEmpty,
      "then it puts up with it")
    XCTAssertEqual(
      Cast.special(for: .start(first: false), at: DateComponents(hour: 4)).parts.first?.name, "moonlight")
    XCTAssertEqual(
      Cast.special(for: .start(first: false), at: DateComponents(hour: 23)).parts.first?.name, "moonlight")
    XCTAssertTrue(Cast.special(for: .start(first: false), at: DateComponents(hour: 5)).parts.isEmpty)
    XCTAssertEqual(
      Cast.special(for: .start(first: true), at: DateComponents(hour: 11)).parts.first?.name, "sunrise")
    XCTAssertTrue(Cast.special(for: .start(first: true), at: DateComponents(hour: 12)).parts.isEmpty)
    XCTAssertEqual(
      Cast.special(for: .stopped(after: 4 * 3600), at: DateComponents()).parts.map(\.name),
      ["exhale", "shades"])
    XCTAssertTrue(Cast.special(for: .stopped(after: 4 * 3600 - 1), at: DateComponents()).parts.isEmpty)
  }

  /// Every move ends exactly on its last pose, from wherever it starts, and
  /// every frame on the way draws on a light and a dark bar.
  func testEveryMoveEndsOnItsPoseAndDraws() {
    var parts: [Cast.Part] = []
    for event in Self.events {
      parts += Cast.usual(for: event)
      for hour in [0, 9, 14] {
        for (month, day) in [(1, 1), (10, 14)] {
          var c = DateComponents()
          (c.month, c.day, c.hour) = (month, day, hour)
          parts += Cast.special(for: event, at: c).parts
        }
      }
    }
    let rests: [NinjaMenuBarIcon.Pose] = [.awake, .asleep, .wary]
    var seen = Set<String>()
    for part in parts where seen.insert(part.name).inserted {
      for rest in rests {
        let move = part.move
        XCTAssertEqual(
          String(describing: move.pose(at: move.duration, from: rest)), String(describing: move.end),
          "\(part.name) ends on its pose")
        XCTAssertEqual(
          String(describing: move.pose(at: .infinity, from: rest)), String(describing: move.end))
        for t in [-1, 0, move.duration / 3, move.duration * 0.9] {
          let pose = move.pose(at: t, from: rest)
          for dark in [false, true] {
            let image = NinjaMenuBarIcon.image(pose, darkBar: dark)
            XCTAssertEqual(image.size, NinjaMenuBarIcon.size)
            XCTAssertNotNil(
              image.cgImage(forProposedRect: nil, context: nil, hints: nil), "\(part.name) at \(t)")
          }
        }
      }
    }
    XCTAssertGreaterThan(seen.count, 50)
  }
}
