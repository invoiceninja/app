import Foundation

/// Automatic timesheets' recorder, the part with no AppKit in it
/// (docs/automatic-timesheets.md § The Mac recorder): which apps are
/// browsers, how a window title is read from the window list, and how the
/// app in front, its title, idle and away become spans. `NinjaActivityRecorder`
/// feeds it from the system; `native_tests/apple` runs it as it ships.
enum NinjaActivityCore {
  /// Apps whose window title is never read, let alone kept: a browser's title
  /// is the page, and the page is browsing history. An entry covers itself and
  /// every id under it, so `com.google.Chrome` takes Chrome's betas and the web
  /// apps it installs (`com.google.Chrome.app.…`), and `com.apple.Safari`
  /// takes Safari's web apps. Dart holds the same list
  /// (`kBrowserBundleIds`), which a test keeps equal to this one. It is the
  /// floor: an app macOS offers for opening web links is a browser too, listed
  /// or not (`shown`'s `opensWebLinks`).
  static let browserBundleIds: [String] = [
    "com.apple.Safari",
    "com.apple.SafariTechnologyPreview",
    "com.google.Chrome",
    "org.chromium.Chromium",
    "org.mozilla.firefox",
    "org.mozilla.firefoxdeveloperedition",
    "org.mozilla.nightly",
    "com.microsoft.edgemac",
    "com.brave.Browser",
    "com.operasoftware.Opera",
    "com.operasoftware.OperaGX",
    "com.operasoftware.OperaNext",
    "com.operasoftware.OperaDeveloper",
    "com.vivaldi.Vivaldi",
    "company.thebrowser.Browser",
    "company.thebrowser.dia",
    "app.zen-browser.zen",
    "org.torproject.torbrowser",
    "com.kagi.kagimacOS",
    "com.duckduckgo.macos.browser",
    "ru.yandex.desktop.yandex-browser",
    "net.waterfox.waterfox",
    "io.gitlab.librewolf-community",
    "com.openai.atlas",
    "ai.perplexity.comet",
    "com.sigmaos.sigmaos",
  ]

  /// What macOS puts in front while nobody is at the Mac: the lock and login
  /// screen, the screen saver. Never a span of its own: the lock and sleep
  /// notifications say the user is away, and the app before it keeps the time
  /// up to then.
  static let awayApps: Set<String> = [
    "com.apple.loginwindow",
    "com.apple.ScreenSaver.Engine",
    "com.apple.screensaver",
  ]

  static func isAwayApp(_ bundleId: String) -> Bool {
    awayApps.contains(bundleId) || bundleId == "loginwindow" || bundleId == "ScreenSaverEngine"
  }

  /// The span a quit was in the middle of, kept for the next launch with the
  /// user it was recorded for: another user's start gets nothing of it.
  static func encodePending(_ spans: [[String: Any]], owner: String) -> Data? {
    guard !spans.isEmpty, !owner.isEmpty else { return nil }
    return try? JSONSerialization.data(withJSONObject: ["owner": owner, "spans": spans])
  }

  static func decodePending(_ data: Data?, owner: String) -> [[String: Any]] {
    guard let data = data, !owner.isEmpty,
          let m = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          m["owner"] as? String == owner
    else { return [] }
    return m["spans"] as? [[String: Any]] ?? []
  }

  static func isBrowser(_ bundleId: String) -> Bool { covered(bundleId, by: browserBundleIds) }

  /// Whether one of [entries] is [bundleId] or an id it is under: a browser's
  /// installed web apps are `<its id>.app.<hash>`, and their titles are pages.
  static func covered<S: Sequence>(_ bundleId: String, by entries: S) -> Bool
  where S.Element == String {
    let id = bundleId.lowercased()
    return entries.contains { entry in
      let e = entry.lowercased()
      return !e.isEmpty && (id == e || id.hasPrefix(e + "."))
    }
  }

  /// What stands in for an app the user excluded: its stretch ends the span
  /// before it, with neither its id, its name nor its title. Dart never
  /// stores it (`kExcludedAppMarker`).
  static let excludedAppId = "excluded"

  /// Whether [bundleId] is one of the apps the user never wants recorded:
  /// an entry covers itself and every id under it, as a browser entry does.
  static func isExcluded(_ bundleId: String, _ excluded: [String]) -> Bool {
    covered(bundleId, by: excluded)
  }

  /// What the recorder may note of the app in front: the app itself, or for
  /// an excluded one only the marker, never its name, and never a title. No
  /// title either for an app that [opensWebLinks]: its title may be a page.
  static func shown(
    appId: String, appName: String, excluded: [String], opensWebLinks: Bool
  ) -> (id: String, name: String, readTitle: Bool) {
    if isExcluded(appId, excluded) { return (excludedAppId, "", false) }
    return (appId, appName, !isBrowser(appId) && !opensWebLinks)
  }

  /// The longest title kept; a longer one is cut, never at a character's middle.
  static let maxTitleLength = 300

  /// What is kept of a window's title: nothing for a browser, whatever it says;
  /// else the title on one line, cut to [maxTitleLength], or nil when blank.
  static func keptTitle(_ raw: String?, appId: String) -> String? {
    guard !isBrowser(appId), let raw = raw else { return nil }
    let line = raw.split(whereSeparator: \.isNewline).joined(separator: " ")
      .trimmingCharacters(in: .whitespaces)
    if line.isEmpty { return nil }
    return line.count > maxTitleLength ? String(line.prefix(maxTitleLength)) : line
  }

  /// The title of [pid]'s frontmost ordinary window in a
  /// `CGWindowListCopyWindowInfo` list (front to back), or nil. Layer 0 only:
  /// a menu, a panel or a status item is not the document.
  static func frontWindowTitle(_ windows: [[String: Any]], pid: Int32) -> String? {
    for w in windows {
      guard (w["kCGWindowOwnerPID"] as? NSNumber)?.int32Value == pid,
            (w["kCGWindowLayer"] as? NSNumber)?.intValue == 0
      else { continue }
      return w["kCGWindowName"] as? String
    }
    return nil
  }

  /// Whether window titles can be read, from the list itself: another app's
  /// window came back with a name, or none did. Nil when no other app has a
  /// window to tell by. The truth, where `CGPreflightScreenCaptureAccess` can
  /// read false while access is granted (the titles spike).
  static func titlesReadable(_ windows: [[String: Any]], ownPid: Int32) -> Bool? {
    var others = false
    for w in windows {
      guard let pid = (w["kCGWindowOwnerPID"] as? NSNumber)?.int32Value, pid != ownPid,
            (w["kCGWindowLayer"] as? NSNumber)?.intValue == 0
      else { continue }
      if w["kCGWindowName"] != nil { return true }
      others = true
    }
    return others ? false : nil
  }
}

/// Part of a span when the user was not working: idle (no input with an app
/// in front) or away (asleep, locked, another user's session).
struct NinjaActivityGap: Equatable {
  var start: Date
  var end: Date
  var away: Bool
}

/// One stretch with one app (and title) in front, as Dart stores it
/// (`ActivityRecord`).
struct NinjaActivitySpan: Equatable {
  var appId: String
  var appName: String
  var title: String?
  var start: Date
  var end: Date
  var gaps: [NinjaActivityGap] = []

  var map: [String: Any] {
    var m: [String: Any] = [
      "appId": appId, "appName": appName,
      "start": Self.ms(start), "end": Self.ms(end),
      "gaps": gaps.map { ["s": Self.ms($0.start), "e": Self.ms($0.end), "k": $0.away ? "away" : "idle"] },
    ]
    if let title = title { m["title"] = title }
    return m
  }

  static func ms(_ date: Date) -> Int { Int((date.timeIntervalSince1970 * 1000).rounded()) }
}

/// Builds spans from what the recorder sees. Every call returns the spans it
/// finished, for Dart to store.
///
/// - A switch counts once the new app (or title) has stayed [settle] seconds:
///   ⌘Tab passing through an app, or a title that flickers, is folded into
///   the span it interrupted.
/// - Idle opens a gap back at the last input once there has been none for
///   [idleAfter], and closes it at the next input.
/// - Away (sleep, a locked screen, another user's session) closes nothing: it
///   is a gap, so the day's Away group can show it. The span so far is handed
///   over as it begins, so a Mac that never wakes loses nothing.
/// - A span is handed over every [checkpoint] while the user works, so a crash
///   loses at most that much; never while idle or away, when nothing changes.
struct NinjaActivitySpanBuilder {
  var settle: TimeInterval = 2
  var idleAfter: TimeInterval = 300
  var checkpoint: TimeInterval = 600

  enum AwayReason: Hashable { case sleep, display, locked, session }

  private(set) var open: NinjaActivitySpan?
  private var pending: (appId: String, appName: String, title: String?, at: Date)?
  private var idleSince: Date?
  private var awaySince: Date?
  private var reasons: Set<AwayReason> = []
  /// When the last of [reasons] began, and the first input seen after it.
  private var lastAway: Date?
  private var inputWhileAway: Date?

  init() {}

  var isIdle: Bool { idleSince != nil }
  var isAway: Bool { !reasons.isEmpty }

  /// The app in front now, with its window title when titles are read. A
  /// browser's title is dropped here, whatever the caller passed.
  mutating func front(appId: String, appName: String, title: String?, at: Date) -> [NinjaActivitySpan] {
    let done = settlePending(at: at)
    // Nothing comes forward while the user is away, and the lock screen or
    // screen saver is never what they worked in.
    if isAway || NinjaActivityCore.isAwayApp(appId) {
      pending = nil
      return done
    }
    let kept = NinjaActivityCore.keptTitle(title, appId: appId)
    guard let span = open else {
      open = NinjaActivitySpan(appId: appId, appName: appName, title: kept, start: at, end: at)
      return done
    }
    pending = span.appId == appId && span.title == kept ? nil : (appId, appName, kept, at)
    return done
  }

  /// Seconds since the last keyboard or mouse input, read now.
  mutating func tick(secondsSinceInput: TimeInterval, at: Date) -> [NinjaActivitySpan] {
    var done = settlePending(at: at)
    guard open != nil, !isAway else { return done }
    let lastInput = at.addingTimeInterval(-max(0, secondsSinceInput))
    if let since = idleSince {
      if secondsSinceInput < idleAfter {
        closeGap(from: since, to: max(lastInput, since), away: false)
        idleSince = nil
      }
    } else if secondsSinceInput >= idleAfter {
      idleSince = max(lastInput, open!.start)
    }
    if idleSince == nil, let span = open, at.timeIntervalSince(span.start) >= checkpoint {
      done += close(at: at, continuing: true)
    }
    return done
  }

  mutating func away(_ reason: AwayReason, at: Date) -> [NinjaActivitySpan] {
    var done = settlePending(at: at)
    // A switch still settling when the user went away was the lock screen
    // coming forward, or not worth a span: the open one ends at the away.
    pending = nil
    let wasAway = isAway
    reasons.insert(reason)
    lastAway = at
    inputWhileAway = nil
    guard !wasAway, open != nil else { return done }
    // Idle that runs into away is away from where the idle began.
    let from = idleSince ?? at
    idleSince = nil
    done += close(at: from, continuing: true)
    awaySince = from
    return done
  }

  mutating func back(_ reason: AwayReason, at: Date) -> [NinjaActivitySpan] {
    guard reasons.remove(reason) != nil, reasons.isEmpty else { return [] }
    if let since = awaySince, open != nil {
      closeGap(from: since, to: max(at, since), away: true)
    }
    awaySince = nil
    return []
  }

  /// The user is plainly back though macOS never said so: someone types or
  /// clicks at two looks in a row, five seconds or more after the away began,
  /// with an app in front that is not the lock screen. Without this a missed
  /// unlock would stop recording until the next one. Never in another user's
  /// session: that input is not theirs.
  mutating func seenWhileAway(secondsSinceInput: TimeInterval, frontAppId: String, at: Date) -> Bool {
    guard isAway, !reasons.contains(.session), let began = lastAway else { return false }
    let input = at.addingTimeInterval(-max(0, secondsSinceInput))
    guard !frontAppId.isEmpty, !NinjaActivityCore.isAwayApp(frontAppId),
          input.timeIntervalSince(began) >= 5, input > (inputWhileAway ?? .distantPast)
    else {
      inputWhileAway = nil
      return false
    }
    guard let first = inputWhileAway else {
      inputWhileAway = input
      return false
    }
    inputWhileAway = nil
    for reason in reasons { _ = back(reason, at: first) }
    return true
  }

  /// Recording stops: the open span is handed over up to [at].
  mutating func finish(at: Date) -> [NinjaActivitySpan] {
    var done = settlePending(at: at)
    pending = nil
    done += close(at: at, continuing: false)
    reasons = []
    return done
  }

  // MARK: -

  private mutating func settlePending(at: Date) -> [NinjaActivitySpan] {
    guard let p = pending, at.timeIntervalSince(p.at) >= settle else { return [] }
    pending = nil
    // Never before the open span began: a checkpoint may have cut it after
    // the switch was seen.
    let switchAt = max(p.at, open?.start ?? p.at)
    let done = close(at: switchAt, continuing: false)
    open = NinjaActivitySpan(
      appId: p.appId, appName: p.appName, title: p.title, start: switchAt, end: switchAt)
    return done
  }

  private mutating func closeGap(from: Date, to: Date, away: Bool) {
    guard var span = open else { return }
    let start = max(from, span.start)
    if to > start { span.gaps.append(NinjaActivityGap(start: start, end: to, away: away)) }
    open = span
  }

  /// Ends the open span at [at], closing any open gap there, and hands it over
  /// unless it is empty. [continuing] opens the same app again from [at].
  private mutating func close(at: Date, continuing: Bool) -> [NinjaActivitySpan] {
    guard var span = open else { return [] }
    let end = max(at, span.start)
    if let since = idleSince {
      let start = max(since, span.start)
      if end > start { span.gaps.append(NinjaActivityGap(start: start, end: end, away: false)) }
    }
    if let since = awaySince {
      let start = max(since, span.start)
      if end > start { span.gaps.append(NinjaActivityGap(start: start, end: end, away: true)) }
    }
    span.end = end
    open = continuing
      ? NinjaActivitySpan(appId: span.appId, appName: span.appName, title: span.title, start: end, end: end)
      : nil
    if idleSince != nil { idleSince = continuing ? end : nil }
    if awaySince != nil { awaySince = continuing ? end : nil }
    return span.end.timeIntervalSince(span.start) >= 1 ? [span] : []
  }
}
