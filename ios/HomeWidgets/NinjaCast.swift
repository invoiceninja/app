import Foundation

// The ninja's moves on the iPhone's Live Activity (docs/timer-everywhere.md
// § A move plays inside one update; the design is
// ~/.claude/plans/timer-everywhere-design/MOTION.md). A move is ONE
// content-state update, from a whole pose to the next: every part goes on
// its own spring and delay (NinjaView.swift), and any excursion is a
// spring's own bounce past where the part is going, so once the springs
// have played the view rests on the new pose, whatever the system drops or
// merges. Which move plays is the Mac's cast
// (macos/Runner/NinjaMenuBarMoves.swift, `NinjaMenuBarCast`) cut to the
// phone's v1: the same odds, specials and no-repeat rules, over fewer moves.
//
// Foundation only, so the contract test (tools/widget_snapshot_contract.sh)
// checks the cast, the scripts and their timing on any Mac.

/// What the ninja draws: a whole pose.
enum NinjaBeat: String, Codable, Hashable {
  // One picture per state (MOTION.md rule 5): what every move ends on.

  /// No timer: the logo with its eyes shut.
  case doze
  /// Running: the logo, its brow. Every start ends here.
  case awake
  /// "Still on it?": amber, a sidelong, half-shut look.
  case wary
  /// Stopped: turned over onto its own green, stamped back.
  case stamped

  // Opening poses: a start's activity is requested on one, and its move
  // plays from it to the running picture.

  /// A start's request: a plain, crouched envelope.
  case asleep
  /// Crack neck's request: nodded off, sunk deeper, the eyes nearly shut.
  case nod
  /// Sunrise's request: crouched lower, the sun just showing behind it.
  case dawn
  /// Keep going's request: crouched, ready.
  case crouch

  // A stop's first update: a whole pose, upright, held until the stamped
  // back turns from it.

  /// A wink and a look towards the time, the brow up.
  case wink
  /// A breath out after hours: eyes shut, the brow up, sunk a little.
  case exhale

  // Passing frames of the build before one-update moves. Still decoded (an
  // activity it started may outlive it) but never drawn: the view draws the
  // state's own picture for them.
  case pop, crack, sunUp, salute

  /// Whether the view draws this pose when a state carries it.
  var held: Bool {
    switch self {
    case .pop, .crack, .sunUp, .salute: false
    default: true
    }
  }
}

/// A spring as numbers (Foundation only): SwiftUI's
/// `.spring(duration:bounce:)` after [delay], counted from the update.
struct NinjaCurve: Equatable {
  var duration: Double
  var bounce: Double
  var delay: Double

  init(_ duration: Double, _ bounce: Double = 0, at delay: Double = 0) {
    (self.duration, self.bounce, self.delay) = (duration, bounce, delay)
  }

  /// When it has (as near as the eye can tell) arrived.
  var ends: Double { delay + duration }
}

/// What a state's ninja plays: the move it carries (whose springs its parts
/// take), and that move's update (`id`, which the controller changes with
/// every move it sends).
struct NinjaCue: Equatable {
  var move: NinjaMove?
  var id: Int

  static let none = NinjaCue(move: nil, id: 0)
}

/// The spring each part of the pose takes in a move, from the update. A part
/// keeps its own timing only because it is a view of its own (the stage,
/// the brow and its line, each eye, the sun) or a layout change (the eyes'
/// place, the sun's): a Live Activity draws the transforms on one view as one
/// transform, on one spring (docs/timer-everywhere.md § A move plays inside
/// one update).
struct NinjaBase: Equatable {
  /// Its height and lean.
  var stage = NinjaCurve(0.4, 0.3)
  var flap = NinjaCurve(0.34, 0.5)
  /// The eyes coming up and looking (their place).
  var eyes = NinjaCurve(0.3, 0.3, at: 0.1)
  /// The eyes opening or shutting.
  var lids = NinjaCurve(0.25, 0.2, at: 0.1)
  /// The sun's path up, and its going.
  var sun = NinjaCurve(0.4)
  var sunFade = NinjaCurve(0.35)
}

/// The phone's v1 cast (DESIGN.md D7).
enum NinjaMove: String, Codable, CaseIterable {
  case wake, neck, sunrise, wink, exhale, salute

  /// One update of a move's script: [after] seconds after the previous one
  /// (the request, for the first). [beat] is the pose it holds (nil: the
  /// state's own picture); [plays] is the move it plays, whole, in this one
  /// update; [alert] expands the Island. An update that plays nothing is a
  /// cut.
  struct Step: Equatable {
    var after: TimeInterval
    var beat: NinjaBeat? = nil
    var plays: NinjaMove? = nil
    var alert = false
  }

  /// Two updates are at least this far apart. On an iPhone 16 Pro a run of
  /// updates ~0.45 s apart dropped or merged its middle ones and left the
  /// icon tilted, while one update animated smoothly (docs/timer-everywhere.md
  /// § A move plays inside one update).
  static let gap: TimeInterval = 1.2

  /// A start's move goes this long after its request.
  static let lead: TimeInterval = 0.7

  /// The pose its activity is requested with, or (a stop) the pose its first
  /// update holds: a whole pose, upright, that the stamped back then turns
  /// from.
  var opening: NinjaBeat {
    switch self {
    case .wake: .asleep
    case .neck: .nod
    case .sunrise: .dawn
    case .salute: .crouch
    case .wink: .wink
    case .exhale: .exhale
    }
  }

  /// Whether it is a stop's (its first update holds a pose, the second turns
  /// to the stamped back).
  var stops: Bool { self == .wink || self == .exhale }

  /// A start's updates after its request: the move, whole, in one update,
  /// then the settle, `settleAfter` later: the state's own picture once
  /// more, as a cut, which changes nothing drawn but has the system draw the
  /// resting pose again. [alert]: the first start of the day, which first
  /// opens the Island on the sleeping ninja (FINAL-ANIMATION-REVIEW.md
  /// must-change 1), the move a `gap` later.
  func start(alert: Bool) -> [Step] {
    var steps: [Step] = []
    if alert { steps.append(Step(after: 0.45, beat: opening, alert: true)) }
    steps.append(Step(after: alert ? Self.gap : Self.lead, plays: self))
    steps.append(Step(after: settleAfter))
    return steps
  }

  /// How long after the move's update the settle goes.
  var settleAfter: TimeInterval { max(Self.gap, length + 0.8) }

  /// How long after a stop's first update the second, the stamped back, is
  /// sent: once the wink (or the breath out) has played.
  var stampAfter: TimeInterval { max(Self.gap, length + 0.4) }

  /// When the last of its parts arrives, from its update.
  var length: TimeInterval {
    let b = base
    var ends = [b.stage.ends, b.flap.ends, b.eyes.ends, b.lids.ends]
    if self == .sunrise { ends += [b.sun.ends, b.sunFade.ends] }
    return ends.max() ?? 0
  }

  /// How it takes each part of the pose to its new place. A bounce is the
  /// only excursion: past the place, and back to it.
  var base: NinjaBase {
    switch self {
    case .wake:
      // Springs up out of the envelope, stretching past its height; the
      // flap thrown up past the brow and landing; the eyes up and open.
      NinjaBase(
        stage: .init(0.5, 0.55), flap: .init(0.55, 0.6, at: 0.05),
        eyes: .init(0.4, 0.4, at: 0.2), lids: .init(0.25, 0.3, at: 0.35))
    case .neck:
      // Up from deeper down with the eyes nearly shut, a stretch that cracks
      // past its height and back, and the eyes open once it has.
      NinjaBase(
        stage: .init(0.5, 0.7, at: 0.2), flap: .init(0.45, 0.3),
        eyes: .init(0.35, 0.3, at: 0.1), lids: .init(0.3, 0.3, at: 0.65))
    case .sunrise:
      // The sun up behind it, a long stretch, then the sun gone.
      NinjaBase(
        stage: .init(0.9, 0.35), flap: .init(0.6, 0.45, at: 0.3),
        eyes: .init(0.5, 0.25, at: 0.35), lids: .init(0.35, 0.2, at: 0.55),
        sun: .init(0.9), sunFade: .init(0.3, at: 0.7))
    case .salute:
      // At your service: up out of the crouch with a bounce, the brow up.
      NinjaBase(stage: .init(0.35, 0.6), flap: .init(0.4, 0.65, at: 0.05))
    case .wink:
      // The look and the wink at once, the brow up a beat later.
      NinjaBase(flap: .init(0.35, 0.5, at: 0.1), eyes: .init(0.3, 0.3), lids: .init(0.15, 0, at: 0.1))
    case .exhale:
      // Relief: slow, no bounce.
      NinjaBase(
        stage: .init(0.9, 0), flap: .init(0.8, 0, at: 0.05), eyes: .init(0.6),
        lids: .init(0.6, 0, at: 0.1))
    }
  }
}

/// Chooses the move, the Mac's way (`NinjaMenuBarCast.next`).
struct NinjaCast {
  enum Event: Equatable {
    /// [first] of the day.
    case start(first: Bool)
    /// How long the timer had run.
    case stopped(after: TimeInterval)
  }

  /// The Mac's odds.
  enum Odds: Int {
    case blueMoon = 1
    case rare = 6
    case occasional = 25
    case common = 60
    case favourite = 180
  }

  typealias Part = (move: NinjaMove, odds: Odds)

  /// Newest last.
  var played: [String] = []

  mutating func next<R: RandomNumberGenerator>(
    for event: Event, at date: Date, in calendar: Calendar = .current, using random: inout R
  ) -> NinjaMove {
    let now = calendar.dateComponents([.month, .day, .hour], from: date)
    var (chance, special) = Self.special(for: event, at: now)
    // Once is charming.
    let recent = Set(played.suffix(3))
    if chance < 100 { special.removeAll { recent.contains($0.move.rawValue) } }
    if special.isEmpty { chance = 0 }
    let usual = Self.usual(for: event)
    // Not one of the last few (none, with the phone's two starts).
    let tired = Set(
      played.filter { name in usual.contains { $0.move.rawValue == name } }
        .suffix(max(0, min(3, usual.count - 2))))
    let parts =
      Int.random(in: 0..<100, using: &random) < chance
      ? special : usual.filter { !tired.contains($0.move.rawValue) }
    // On International Ninja Day, anything goes.
    let odds = parts.map { now.month == 12 && now.day == 5 ? 1 : $0.odds.rawValue }
    var draw = Int.random(in: 0..<odds.reduce(0, +), using: &random)
    let pick =
      odds.firstIndex { odd in
        draw -= odd
        return draw < 0
      } ?? 0
    played = played.suffix(40) + [parts[pick].move.rawValue]
    return parts[pick].move
  }

  /// What suits the moment, and how often, in a hundred, it is seen. The
  /// Mac's, less the moves the phone has yet (moonlight takes the small
  /// hours there, so sunrise starts at five).
  static func special(for event: Event, at now: DateComponents) -> (chance: Int, parts: [Part]) {
    let hour = now.hour ?? 12
    switch event {
    case .start(true) where hour >= 5 && hour < 12:
      return (50, [(.sunrise, .favourite)])
    case .stopped(let after) where after >= 4 * 3600:
      return (75, [(.exhale, .common)])
    default:
      return (0, [])
    }
  }

  static func usual(for event: Event) -> [Part] {
    switch event {
    case .start: [(.wake, .favourite), (.neck, .favourite)]
    case .stopped: [(.wink, .favourite)]
    }
  }
}
