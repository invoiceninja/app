import Foundation

/// The watch's numbers and times, in the watch's locale and time zone (on a
/// trip, Since is the watch's local time).
struct WatchFormat {
  var locale: Locale = .autoupdatingCurrent
  var timeZone: TimeZone = .autoupdatingCurrent
  var calendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.locale = locale
    c.timeZone = timeZone
    return c
  }

  /// "1h 24m", "12m", "0m": hours and minutes, never seconds and never
  /// "1:24" (DESIGN.md § Always-On) — the phone's `TimerFace.minutes`.
  func duration(_ seconds: Int) -> String {
    Duration.seconds(max(0, seconds)).formatted(Self.durationStyle)
  }

  /// "1 hour, 27 minutes" in the watch's language, for VoiceOver: the
  /// on-screen "1h 27m" is the phone's, and reads badly aloud in German or
  /// Arabic (review round 3, F9).
  func spoken(_ seconds: Int) -> String {
    Duration.seconds(max(0, seconds) / 60 * 60).formatted(
      Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: .wide, fractionalPart: .hide(rounded: .down))
        .locale(locale))
  }

  /// "1h 27m" in every language, as the phone app's timer panel and menu bar
  /// write it (`timerHoursMinutes`), never "1 Std., 27 Min.".
  static let durationStyle = Duration.UnitsFormatStyle(
    allowedUnits: [.hours, .minutes], width: .narrow, fractionalPart: .hide(rounded: .down)
  ).locale(Locale(identifier: "en_US_POSIX"))

  /// "12h": hours only, floored, where "12h 5m" doesn't fit (a circular
  /// complication).
  func hours(_ seconds: Int) -> String {
    Duration.seconds(max(0, seconds)).formatted(
      .units(allowed: [.hours], width: .narrow, fractionalPart: .hide(rounded: .down))
        .locale(Locale(identifier: "en_US_POSIX")))
  }

  /// "1:24:07": the session clock as drawn when it is not ticking (a stop's
  /// frozen time, a test, VoiceOver's text).
  func clock(_ seconds: Int) -> String {
    // In the locale's digits, as the ticking clock beside it is drawn.
    Duration.seconds(max(0, seconds)).formatted(
      .time(pattern: .hourMinuteSecond(padHourToLength: 1)).locale(locale))
  }

  /// "9:42 AM".
  func time(_ ms: Int64) -> String {
    var style = Date.FormatStyle(date: .omitted, time: .shortened).locale(locale)
    style.timeZone = timeZone
    return Date(ms: ms).formatted(style)
  }

  /// "Mon 6:40 PM" — for a projection from another day ("as of").
  func dayTime(_ ms: Int64, now: Int64) -> String {
    if calendar.isDate(Date(ms: ms), inSameDayAs: Date(ms: now)) { return time(ms) }
    var style = Date.FormatStyle().weekday(.abbreviated).hour().minute().locale(locale)
    style.timeZone = timeZone
    return Date(ms: ms).formatted(style)
  }

  /// "9:14 – 11:06 AM (1h 52m)": a span the watch names in a notice.
  func span(_ from: Int64, _ to: Int64) -> String {
    "\(range(from, to)) (\(duration(Int((max(from, to) - from) / 1000))))"
  }

  /// "9:14 – 11:06 AM": the span's times alone (the stopped screen, the
  /// notice's big line).
  func range(_ from: Int64, _ to: Int64) -> String {
    let a = Date(ms: from)
    let b = Date(ms: max(from, to))
    // Across midnight the interval style adds both dates ("12/20/2026, 10:13
    // PM – 12:13 AM"); the times alone say it on a wrist.
    if !calendar.isDate(a, inSameDayAs: b) { return "\(time(from)) – \(time(max(from, to)))" }
    var style = Date.IntervalFormatStyle(date: .omitted, time: .shortened).locale(locale)
    style.timeZone = timeZone
    return (a..<b).formatted(style)
  }

  /// The top of [ms]'s hour, in the watch's calendar (a half-hour zone's
  /// hour too).
  func topOfHour(_ ms: Int64) -> Int64 {
    calendar.dateInterval(of: .hour, for: Date(ms: ms))?.start.ms ?? ms / 3_600_000 * 3_600_000
  }

  /// Stopped earlier?'s choices (DECISIONS D31), latest first: 15 and 30
  /// minutes ago, the top of the hour and an hour ago, each to the minute;
  /// only those at least a minute after the session's start, and the top of
  /// the hour only when it is more than 5 minutes from every other choice.
  func stopChoices(since: Int64, now: Int64) -> [StopChoice] {
    let minute: Int64 = 60_000
    let at = now / minute * minute
    var out = [15, 30, 60].map { StopChoice(at: at - Int64($0) * minute, top: false, ago: $0) }
    let top = topOfHour(now) / minute * minute
    if top < now, !out.contains(where: { abs($0.at - top) <= 5 * minute }) {
      out.append(StopChoice(at: top, top: true, ago: nil))
    }
    return out.filter { $0.at >= since + minute }.sorted { $0.at > $1.at }
  }

  /// [choice] as of [now]: "15m ago" is 15 minutes before now's minute
  /// however long the page has shown; the top of the hour stays the time its
  /// chip names; nil once it is no longer offered. A tap stops here, never at the time the
  /// page worked out when it appeared.
  func current(_ choice: StopChoice, since: Int64, now: Int64) -> Int64? {
    // The top of the hour is a time on the clock, as its chip says.
    if choice.top { return choice.at >= since + 60_000 && choice.at < now ? choice.at : nil }
    return stopChoices(since: since, now: now).first { $0.ago == choice.ago }?.at
  }

  /// The time picker's choices (DECISIONS D55), latest first: [top], then
  /// every 5 minutes on the clock (:00, :05 …) down to the session's start,
  /// which is the last.
  static func pickerChoices(since: Int64, top: Int64, including mark: Int64? = nil) -> [Int64] {
    let step: Int64 = 5 * 60_000
    var out: [Int64] = [top]
    // Compared by the minute: 9:25:30 is "9:25 PM" already, so the next
    // choice is 9:20, never a second 9:25.
    var t = top / step * step
    if t >= top / 60_000 * 60_000 { t -= step }
    while t > since && out.count < 300 {
      out.append(t)
      t -= step
    }
    if out.last != since && since < top { out.append(since) }
    // Change end time's stop itself (review R2): in the list, in place of a
    // choice in its minute, so the picker can open on it.
    if let mark, mark > since, mark <= top {
      let minute = mark / 60_000
      out.removeAll { $0 / 60_000 == minute }
      out.append(mark)
      out.sort(by: >)
    }
    return out
  }

  /// Whether [since] was before today's midnight: "Since yesterday 9:42 PM".
  func beforeToday(_ since: Int64, now: Int64) -> Bool {
    Date(ms: since) < calendar.startOfDay(for: Date(ms: now))
  }

  func midnight(_ now: Int64) -> Int64 { calendar.startOfDay(for: Date(ms: now)).ms }

  func nextMidnight(_ now: Int64) -> Int64 {
    let start = calendar.startOfDay(for: Date(ms: now))
    return (calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)).ms
  }

  /// `yyyy-MM-dd` of [ms] in the watch's calendar — the form `timer.day` takes.
  func iso(_ ms: Int64) -> String {
    let f = DateFormatter()
    f.calendar = Calendar(identifier: .gregorian)
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = timeZone
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: Date(ms: ms))
  }

  /// Fills `:name` placeholders, longest name first (as `Localization.lookup`).
  static func fill(_ template: String, _ params: [String: String]) -> String {
    var out = template
    for (k, v) in params.sorted(by: { $0.key.count > $1.key.count }) {
      out = out.replacingOccurrences(of: ":\(k)", with: v)
    }
    return out
  }
}

/// One of Stopped earlier?'s choices: ":duration ago", or the top of the
/// hour, shown as its time.
struct StopChoice: Equatable {
  var at: Int64
  var top: Bool
  /// Minutes before now's minute; nil for the top of the hour.
  var ago: Int?
}
