import Foundation

// The ninja's moves on the iPhone's Live Activity (docs/timer-everywhere.md
// § The ninja moves only on an event; the design is
// ~/.claude/plans/timer-everywhere-design/MOTION.md). A move is a short run of
// content-state updates, one pose each: the system animates from one to the
// next with the springs the view gives that pose (NinjaView.swift). Which move
// plays is the Mac's cast (macos/Runner/NinjaMenuBarMoves.swift,
// `NinjaMenuBarCast`) cut to the phone's v1: the same odds, specials and
// no-repeat rules, over fewer moves.
//
// Foundation only, so the contract test (tools/widget_snapshot_contract.sh)
// checks the cast and the scripts on any Mac.

/// What the ninja draws in one update.
enum NinjaBeat: String, Codable, Hashable {
  // One picture per state (MOTION.md rule 5).

  /// No timer: the logo with its eyes shut.
  case doze
  /// Running: the logo, its brow. Every start ends here.
  case awake
  /// "Still on it?": amber, a sidelong, half-shut look.
  case wary
  /// Stopped: turned over onto its own green, stamped back.
  case stamped

  // Passing frames: each is only ever on screen during a move.

  /// A start's request: a plain, crouched envelope (only ever a first frame).
  case asleep
  /// Sunrise's request: crouched lower, the sun just showing behind it.
  case dawn
  /// The wake: the flap thrown open, a stretch, the eyes find the clock.
  case pop
  /// Crack neck: eyes half shut, the head cracked one way, then the other.
  case crack
  /// Sunrise: the sun up, a long stretch, a look at it.
  case sunUp
  /// A stop: a wink and a lean towards the time.
  case wink
  /// A stop after hours: a long breath out, eyes shut and smiling.
  case exhale
  /// Keep going's request: crouched, ready.
  case crouch
  /// Keep going: a hop, the brow up.
  case salute
}

/// The phone's v1 cast (DESIGN.md D7).
enum NinjaMove: String, Codable, CaseIterable {
  case wake, neck, sunrise, wink, exhale, salute

  /// One update of a move: [after] seconds after the previous one (the
  /// request, for the first), to [beat]; [alert] expands the Island.
  struct Step: Equatable {
    var after: TimeInterval
    var beat: NinjaBeat
    var alert = false
  }

  /// The spike dropped the middle of beats sent ~0.5 s apart and drew every
  /// one sent 1 s apart (SPIKE-RESULTS.md 1j): a move's updates are this far
  /// apart, and every one is a whole pose, so a dropped one only loses a beat.
  static let gap: TimeInterval = 1.0

  /// The pose its activity is requested with (or the stop's first update).
  var opening: NinjaBeat {
    switch self {
    case .wake, .neck: .asleep
    case .sunrise: .dawn
    case .wink: .wink
    case .exhale: .exhale
    case .salute: .crouch
    }
  }

  /// A start's updates after its request. [alert]: the first start of the
  /// day, which opens the Island on the sleeping ninja before it moves
  /// (FINAL-ANIMATION-REVIEW.md must-change 1).
  func start(alert: Bool) -> [Step] {
    var steps: [Step] = []
    var lead: TimeInterval = 0.7
    if alert {
      // The alert, the pose unchanged; the morph takes ~0.5 s.
      steps.append(Step(after: 0.45, beat: opening, alert: true))
      lead = 0.65
    }
    switch self {
    case .wake: steps += [Step(after: lead, beat: .pop), Step(after: Self.gap, beat: .awake)]
    case .neck:
      // The crack plays inside one update (per-part delays), ~1 s long.
      steps += [Step(after: lead, beat: .crack), Step(after: 1.15, beat: .awake)]
    case .sunrise:
      steps += [Step(after: lead, beat: .sunUp), Step(after: 1.2, beat: .awake)]
    case .salute: steps += [Step(after: lead, beat: .salute), Step(after: Self.gap, beat: .awake)]
    case .wink, .exhale: steps += [Step(after: Self.gap, beat: .awake)]
    }
    return steps
  }

  /// How long after a stop's first update the stamped back is sent.
  var stampAfter: TimeInterval { self == .exhale ? 1.1 : Self.gap }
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
