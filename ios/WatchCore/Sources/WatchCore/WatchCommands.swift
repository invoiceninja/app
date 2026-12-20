import Foundation

/// One command before it is wrapped for the wire: its own id, kind, tap time
/// and fields. A batch member is sent exactly like this; a whole command adds
/// `v` and `userId` (`WatchCommandFactory.envelope`).
struct CommandDraft: Equatable {
  var id: String
  var kind: String
  var at: Int64
  var fields: [String: WireValue]

  var member: [String: Any] {
    var out = fields.mapValues(\.any)
    out["id"] = id
    out["kind"] = kind
    out["at"] = NSNumber(value: at)
    return out
  }
}

/// The JSON values a command holds, so a draft is Equatable and testable.
indirect enum WireValue: Equatable {
  case string(String)
  case int(Int64)
  case object([String: WireValue])
  case array([WireValue])

  var any: Any {
    switch self {
    case .string(let s): s
    case .int(let n): NSNumber(value: n)
    case .object(let o): o.mapValues(\.any)
    case .array(let a): a.map(\.any)
    }
  }
}

/// Builds the queued commands of docs/watch-apps.md § Every watch command is a
/// queued command — the same kinds the Lock Screen writes, stamped at the tap.
/// The relay adds `source: "watch"`; the watch never sends `start`.
struct WatchCommandFactory {
  var userId: String
  var newId: () -> String = { UUID().uuidString }

  private func ref(_ r: TimerRef) -> [String: WireValue] {
    [
      "companyId": .string(r.companyId), "taskId": .string(r.taskId),
      "runningSince": .int(r.runningSince),
    ]
  }

  /// Stops at `stopAt` ("Stopped at…", no later than the tap) or at the tap.
  func stop(_ timer: TimerRef, at: Int64, stopAt: Int64? = nil) -> CommandDraft {
    var f = ref(timer)
    if let stopAt { f["stopAt"] = .int(min(stopAt, at)) }
    return CommandDraft(id: newId(), kind: "stop", at: at, fields: f)
  }

  func stopAll(_ timers: [TimerRef], at: Int64, stopAt: Int64? = nil) -> CommandDraft {
    var f: [String: WireValue] = ["timers": .array(timers.map { .object(ref($0)) })]
    if let stopAt { f["stopAt"] = .int(min(stopAt, at)) }
    return CommandDraft(id: newId(), kind: "stopAll", at: at, fields: f)
  }

  /// A plain one-tap start, or a booked one with its `answer` and the offered
  /// booking's start as `bookedStart`. A pinned timer's start names its
  /// [pin] (always a plain start).
  func quickStart(
    companyId: String, taskId: String, at: Int64, answer: String? = nil, bookedStart: Int64? = nil,
    pin: String? = nil
  ) -> CommandDraft {
    var f: [String: WireValue] = ["companyId": .string(companyId), "taskId": .string(taskId)]
    if let answer, let bookedStart {
      f["answer"] = .string(answer)
      f["bookedStart"] = .int(bookedStart)
    } else if let pin, !pin.isEmpty {
      f["pin"] = .string(pin)
    }
    return CommandDraft(id: newId(), kind: "quickStart", at: at, fields: f)
  }

  /// Starts `to`, then stops `from` at the same moment only if the start ran.
  func switchTask(
    from: TimerRef, toCompany: String, toTask: String, answer: String? = nil,
    bookedStart: Int64? = nil, at: Int64, switchAt: Int64? = nil
  ) -> CommandDraft {
    var to: [String: WireValue] = ["companyId": .string(toCompany), "taskId": .string(toTask)]
    if let answer, let bookedStart {
      to["answer"] = .string(answer)
      to["bookedStart"] = .int(bookedStart)
    }
    var f: [String: WireValue] = ["from": .object(ref(from)), "to": .object(to)]
    if let switchAt { f["switchAt"] = .int(min(switchAt, at)) }
    return CommandDraft(id: newId(), kind: "switch", at: at, fields: f)
  }

  /// Takes back a start made on the wrist (Cancel, Wrong task?); a claimed
  /// booking is put back as `bookedStart`–`bookedEnd`.
  func cancelStart(
    _ timer: TimerRef, booking: WatchProjection.Booking? = nil, at: Int64
  ) -> CommandDraft {
    var f = ref(timer)
    if let booking {
      f["bookedStart"] = .int(booking.start)
      f["bookedEnd"] = .int(booking.end)
    }
    return CommandDraft(id: newId(), kind: "cancelStart", at: at, fields: f)
  }

  /// Reopens the session; `stoppedAt` is the Stop's tap, not its `stopAt`.
  func undoStop(_ timer: TimerRef, stoppedAt: Int64, at: Int64) -> CommandDraft {
    var f = ref(timer)
    f["stoppedAt"] = .int(stoppedAt)
    return CommandDraft(id: newId(), kind: "undoStop", at: at, fields: f)
  }

  func keepGoing(_ timer: TimerRef, at: Int64) -> CommandDraft {
    CommandDraft(id: newId(), kind: "keepGoing", at: at, fields: ref(timer))
  }

  /// One tap of several commands (1–6, no batch inside), applied in order.
  func batch(_ members: [CommandDraft], at: Int64) -> CommandDraft {
    CommandDraft(
      id: newId(), kind: "batch", at: at,
      fields: ["commands": .array(members.prefix(6).map(Self.wire))])
  }

  private static func wire(_ d: CommandDraft) -> WireValue {
    var o = d.fields
    o["id"] = .string(d.id)
    o["kind"] = .string(d.kind)
    o["at"] = .int(d.at)
    return .object(o)
  }

  /// The command as sent: `v`, `userId` and the draft.
  func envelope(_ d: CommandDraft) -> [String: Any] {
    var out = d.member
    out["v"] = 1
    out["userId"] = userId
    return out
  }

  /// A queue entry for [d]: its JSON, and the member ids a result may name.
  func queued(_ d: CommandDraft) -> QueuedCommand {
    let data =
      (try? JSONSerialization.data(withJSONObject: envelope(d), options: [.sortedKeys])) ?? Data()
    var members: [String] = []
    if case .array(let list)? = d.fields["commands"] {
      for case .object(let m) in list {
        if case .string(let id)? = m["id"] { members.append(id) }
      }
    }
    return QueuedCommand(
      id: d.id, kind: d.kind, at: d.at, userId: userId,
      json: String(data: data, encoding: .utf8) ?? "{}", memberIds: members)
  }
}

/// A command in the watch's outgoing queue, kept in tap order and across
/// restarts for the same user only. It stays after the relay takes it, as the
/// log "where your time is" is read from, until its result has come back and
/// gone, or it is a week old.
struct QueuedCommand: Codable, Equatable {
  enum State: String, Codable {
    /// Never left the watch: "Waiting for iPhone". Only this one may be
    /// deleted instead of answered (an Undo, a Cancel, Wrong task?).
    case unsent
    /// Handed to WatchConnectivity (a message or a user-info transfer), no
    /// verdict yet: it may still land on the iPhone, so it is answered, never
    /// deleted. Still "Waiting for iPhone".
    case handedOff
    /// The relay queued it on the iPhone (not yet on the server).
    case onPhone
    /// The relay refused it ([relayReason]); it is not sent again.
    case refused
  }

  var id: String
  var kind: String
  var at: Int64
  var userId: String
  var json: String
  var memberIds: [String] = []
  var state: State = .unsent
  var relayReason: String? = nil
  /// When it was handed to WatchConnectivity.
  var handedAt: Int64? = nil

  /// Not yet on the iPhone as far as the watch knows.
  var waiting: Bool { state == .unsent || state == .handedOff }

  /// Whether [commandId] is this command or one of its batch members.
  func names(_ commandId: String) -> Bool { id == commandId || memberIds.contains(commandId) }

  /// The message for WatchConnectivity (`["command": json]`).
  var message: [String: Any] { ["command": json] }
}

/// The relay's verdict on one message: `{v, id, status, reason?}`.
struct RelayReply: Equatable {
  var id: String
  var queued: Bool
  var reason: String?

  /// Nil for anything that isn't a reply.
  static func decode(_ text: String) -> RelayReply? {
    guard
      let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
      let id = json["id"] as? String, !id.isEmpty,
      let status = json["status"] as? String
    else { return nil }
    return RelayReply(id: id, queued: status == "queued", reason: json["reason"] as? String)
  }
}

// MARK: - Decoding that survives an update

// What the watch keeps on disk outlives the build that wrote it: a key added
// by a newer build, or one an older build never wrote, must never make the
// whole file unreadable, which would drop the unsent commands in it.

extension KeyedDecodingContainer {
  /// [key]'s value, or [fallback] when it is missing or of another type.
  func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
    ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
  }

  /// [key]'s list, keeping every element that decodes.
  func list<T: Decodable>(_ key: Key) -> [T] {
    guard var items = try? nestedUnkeyedContainer(forKey: key) else { return [] }
    var out: [T] = []
    while !items.isAtEnd {
      if let item = try? items.decode(T.self) {
        out.append(item)
      } else if (try? items.decode(Skip.self)) == nil {
        break
      }
    }
    return out
  }
}

/// Decodes anything, to step past an element that doesn't.
private struct Skip: Decodable {
  init(from decoder: Decoder) throws {}
}

extension QueuedCommand.State {
  init(from decoder: Decoder) throws {
    let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
    // A state this build doesn't know: send it again (the relay answers a
    // second copy "duplicate").
    self = QueuedCommand.State(rawValue: raw) ?? .unsent
  }
}

extension QueuedCommand {
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    json = try c.decode(String.self, forKey: .json)
    kind = c.value(.kind, "")
    at = c.value(.at, 0)
    userId = c.value(.userId, "")
    memberIds = c.value(.memberIds, [])
    state = c.value(.state, .unsent)
    relayReason = c.value(.relayReason, nil)
    handedAt = c.value(.handedAt, nil)
  }
}
