// The Swift half of the menu bar ninja's parity test (docs/menu-bar-timer.md).
// Compiled with macos/Runner/NinjaMenuBarIcon.swift and NinjaMenuBarMoves.swift
// by make_references.sh, it writes what the real Swift draws and plays into
// test/fixtures/ninja_parity:
//
// - <move>.png, one sheet per move: five frames across, a dark bar, a light
//   bar, and a dark bar with the time on the left (the pose mirrored) down;
// - parity.json: the SHA-256 of the two Swift files; for every move, where it
//   starts, the times of those frames and its poses at seventeen moments (the
//   parts that aren't 0, to six places); and the picks of a cast fed known
//   random numbers.
//
// ninja_parity_test.dart checks the Dart port against all of it.
import Cocoa
import CryptoKit

typealias Icon = NinjaMenuBarIcon
typealias Pose = Icon.Pose

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
/// The Swift it was made from, by file name: the test fails once they change,
/// until the change is ported and this is run again.
let sources = Dictionary(
  uniqueKeysWithValues: CommandLine.arguments.dropFirst(2).map { path -> (String, String) in
    let data = FileManager.default.contents(atPath: path)!
    let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    return (URL(fileURLWithPath: path).lastPathComponent, hash)
  })
let pixelSize = 56
let pixelHeight = Int((Double(pixelSize) * 22 / 34).rounded())
let fractions: [Double] = [0.1, 0.3, 0.5, 0.7, 0.9]
let samples = 16

/// Pose's parts, by the names the Dart port's `NinjaPart` gives them.
let parts: [(String, WritableKeyPath<Pose, CGFloat>)] = [
  ("flap", \.flap), ("rise", \.rise), ("look", \.look), ("eyes", \.eyes), ("left", \.left),
  ("right", \.right), ("lift", \.lift), ("tall", \.tall), ("tilt", \.tilt), ("turn", \.turn),
  ("flip", \.flip), ("side", \.side), ("blade", \.blade), ("split", \.split), ("sink", \.sink),
  ("propSize", \.propSize), ("propWay", \.propWay), ("propX", \.propX), ("propY", \.propY),
  ("propTurn", \.propTurn), ("folded", \.folded), ("formX", \.formX), ("formY", \.formY),
  ("formTurn", \.formTurn), ("formWay", \.formWay),
]

let rests: [String: Pose] = ["awake": .awake, "asleep": .asleep, "wary": .wary]

/// Every move, and the pose it would start from: a start comes from a sleeping
/// icon, the menu asleep from one too, and the rest from an awake one.
var moves: [(name: String, move: Icon.Move, rest: String)] = []
for (event, rest) in [
  (NinjaMenuBarCast.Event.start(first: false), "asleep"), (.switched(after: 60), "awake"),
  (.stopped(after: 60), "awake"), (.nap, "awake"), (.menu(awake: true, times: 1), "awake"),
  (.menu(awake: false, times: 1), "asleep"), (.slept, "awake"),
] {
  for part in NinjaMenuBarCast.usual(for: event) where !moves.contains(where: { $0.name == part.name }) {
    moves.append((part.name, part.move, rest))
  }
}
for (event, rest, month, hour) in [
  (NinjaMenuBarCast.Event.start(first: true), "asleep", 1, 12), (.start(first: false), "asleep", 6, 3),
  (.start(first: true), "asleep", 6, 9), (.switched(after: 1), "awake", 6, 12),
  (.stopped(after: 1), "awake", 6, 12), (.stopped(after: 5 * 3600), "awake", 6, 12),
  (.menu(awake: true, times: 6), "awake", 6, 12), (.menu(awake: true, times: 7), "awake", 6, 12),
  (.menu(awake: true, times: 8), "awake", 6, 12), (.menu(awake: false, times: 6), "asleep", 6, 12),
] {
  let now = DateComponents(month: month, day: 1, hour: hour)
  for part in NinjaMenuBarCast.special(for: event, at: now).parts
  where !moves.contains(where: { $0.name == part.name }) {
    moves.append((part.name, part.move, rest))
  }
}
moves.append(("hello", Icon.hello(.awake), "asleep"))
func move(_ name: String) -> Icon.Move { moves.first { $0.name == name }!.move }

/// One move caught by another part way through, to check that each starts
/// from wherever the last had got to.
let chains: [(name: String, after: String, at: Double, rest: String)] = [
  ("wink", "spin", 0.5, "awake"), ("spin", "wake", 0.3, "asleep"),
  ("crumpled", "dizzy", 0.4, "awake"), ("doze", "airmail", 0.8, "awake"),
  ("notice", "boomerang", 0.6, "awake"), ("star", "whoops", 0.7, "awake"),
]

func name(_ prop: Icon.Prop) -> String { "\(prop)" }
func name(_ form: Icon.Form) -> String { "\(form)" }

/// The parts that aren't 0, to six places.
func poseJSON(_ pose: Pose) -> [String: Any] {
  var values: [String: Double] = [:]
  for (name, part) in parts {
    let value = (Double(pose[keyPath: part]) * 1e6).rounded() / 1e6
    if value != 0 { values[name] = value }
  }
  return ["parts": values, "prop": name(pose.prop), "form": name(pose.form)]
}

/// The alpha of [pose] drawn [pixelSize] wide, row by row. The image's own
/// drawing, run straight into a bitmap at that scale: drawn as an NSImage, it
/// would be cached and resampled, half a pixel out and blurred.
func alpha(_ pose: Pose, dark: Bool) -> [UInt8] {
  let context = CGContext(
    data: nil, width: pixelSize, height: pixelHeight, bitsPerComponent: 8,
    bytesPerRow: pixelSize * 4, space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  let scale = CGFloat(pixelSize) / 34
  // Flipped, as the image is: y down from the top.
  context.translateBy(x: 0, y: CGFloat(pixelHeight))
  context.scaleBy(x: scale, y: -scale)
  let image = Icon.image(pose, darkBar: dark)
  let draw = (image.representations.first as! NSCustomImageRep).drawingHandler!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
  _ = draw(NSRect(origin: .zero, size: Icon.size))
  NSGraphicsContext.restoreGraphicsState()
  let data = context.data!.assumingMemoryBound(to: UInt8.self)
  return (0..<(pixelSize * pixelHeight)).map { data[$0 * 4 + 3] }
}

/// Frames across, rows down, as a grayscale PNG whose gray is the alpha:
/// white where the icon is solid.
func sheet(_ rows: [[[UInt8]]]) -> Data {
  let (columns, height) = (rows[0].count, rows.count)
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: pixelSize * columns, pixelsHigh: pixelHeight * height,
    bitsPerSample: 8, samplesPerPixel: 1, hasAlpha: false, isPlanar: false,
    colorSpaceName: .deviceWhite, bytesPerRow: pixelSize * columns, bitsPerPixel: 8)!
  let data = rep.bitmapData!
  for (r, row) in rows.enumerated() {
    for (c, frame) in row.enumerated() {
      for y in 0..<pixelHeight {
        for x in 0..<pixelSize {
          data[(r * pixelHeight + y) * pixelSize * columns + c * pixelSize + x] =
            frame[y * pixelSize + x]
        }
      }
    }
  }
  return rep.representation(using: .png, properties: [:])!
}

var entries: [[String: Any]] = []
func record(_ file: String, _ m: Icon.Move, from start: Pose, start json: [String: Any]) throws {
  let times = fractions.map { $0 * m.duration }
  let frames = times.map { m.pose(at: $0, from: start) }
  try sheet([
    frames.map { alpha($0, dark: true) }, frames.map { alpha($0, dark: false) },
    frames.map { alpha($0.mirrored, dark: true) },
  ]).write(to: out.appendingPathComponent("\(file).png"))
  let moments = (0...samples).map { m.duration * Double($0) / Double(samples) * 1.02 - 0.01 }
  entries.append([
    "file": file, "start": json, "startPose": poseJSON(start), "duration": m.duration,
    "frames": times,
    "poses": moments.map { t -> [String: Any] in
      var pose = poseJSON(m.pose(at: t, from: start))
      pose["t"] = t
      return pose
    },
  ])
}

try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (name, m, rest) in moves {
  try record(name, m, from: rests[rest]!, start: ["rest": rest])
}
for chain in chains {
  let start = move(chain.after).pose(at: chain.at, from: rests[chain.rest]!)
  try record(
    "\(chain.name)_after_\(chain.after)", move(chain.name), from: start,
    start: ["rest": chain.rest, "after": chain.after, "at": chain.at, "move": chain.name])
}
// The resting poses, as a sheet of their own.
let still: [Pose] = [.awake, .asleep, .wary]
try sheet([
  still.map { alpha($0, dark: true) }, still.map { alpha($0, dark: false) },
  still.map { alpha($0.mirrored, dark: true) },
]).write(to: out.appendingPathComponent("rest.png"))

// MARK: The cast

/// Known random numbers: an LCG whose top 53 bits, made odd, are the
/// fraction of 2^53 a draw is, so that `Int.random(in: 0..<n)` is
/// `(m * n) >> 53` in Dart, with never a redraw.
struct Known: RandomNumberGenerator {
  var state: UInt64
  mutating func next() -> UInt64 {
    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return ((state >> 11) | 1) << 11
  }
}

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "UTC")!
func date(_ month: Int, _ day: Int, _ hour: Int) -> Date {
  calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour))!
}

/// The event in a word or three: "start first", "switched 600", "menu
/// asleep 6", as the Dart test reads it.
func label(_ event: NinjaMenuBarCast.Event) -> String {
  switch event {
  case .start(let first): return first ? "start first" : "start"
  case .switched(let after): return "switched \(Int(after))"
  case .stopped(let after): return "stopped \(Int(after))"
  case .nap: return "nap"
  case .menu(let awake, let times): return "menu \(awake ? "awake" : "asleep") \(times)"
  case .slept: return "slept"
  }
}

var events: [(NinjaMenuBarCast.Event, Date)] = []
// The ordinary run of a day, many times over, then the special moments.
for day in 0..<20 {
  let d = 1 + day
  events += [
    (.start(first: true), date(3, d, 9 + day % 3 * 2)), (.switched(after: 600), date(3, d, 13)),
    (.switched(after: 5), date(3, d, 13)), (.stopped(after: 3600), date(3, d, 14)),
    (.stopped(after: 3), date(3, d, 14)), (.stopped(after: 5 * 3600), date(3, d, 18)),
    (.nap, date(3, d, 18)), (.start(first: false), date(3, d, day % 2 == 0 ? 23 : 15)),
    (.slept, date(3, d, 8)),
  ]
  events += (1...9).map { (.menu(awake: true, times: $0), date(3, d, 16)) }
  events += (1...7).map { (.menu(awake: false, times: $0), date(3, d, 20)) }
}
events += [(.start(first: true), date(1, 1, 10)), (.start(first: true), date(1, 1, 2))]
for _ in 0..<12 {
  events += [(.stopped(after: 60), date(12, 5, 12)), (.start(first: false), date(12, 5, 12))]
}

var cast = NinjaMenuBarCast()
var random = Known(state: 2026)
/// [event, seconds since 1970, pick].
let trace: [[Any]] = events.map { event, when in
  [
    label(event), when.timeIntervalSince1970,
    cast.next(for: event, at: when, in: calendar, using: &random).name,
  ]
}

let parity: [String: Any] = [
  "pixelSize": pixelSize, "pixelHeight": pixelHeight, "fractions": fractions,
  "moves": entries, "cast": ["seed": 2026, "trace": trace], "sources": sources,
]
try JSONSerialization.data(withJSONObject: parity, options: [.sortedKeys])
  .write(to: out.appendingPathComponent("parity.json"))
print("\(entries.count) moves, \(trace.count) picks, written to \(out.path)")
