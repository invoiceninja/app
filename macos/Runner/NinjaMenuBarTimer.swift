import Cocoa

/// The running task timer in the menu bar (docs/menu-bar-timer.md).
///
/// Dart owns every decision: it sends one state dictionary (`apply`) and gets
/// the user's choices back (`send`). This draws the state and counts the time,
/// so nothing crosses the channel while a timer merely runs.
final class NinjaMenuBarTimer: NSObject, NSMenuDelegate {
  struct RunningTimer {
    let id: String
    let title: String
    let subtitle: String
    let since: Date
    let canStop: Bool
    let editing: Bool
  }

  struct Row {
    let id: String
    let title: String
    /// A pinned timer's id: its click starts the task with the pin's
    /// description and Billable (docs/pinned-timers.md).
    var pin: String = ""
  }

  /// Time worked in a period. A nil figure isn't known, which is not zero.
  struct Total {
    let label: String
    let start: Date
    let end: Date
    /// Last month, which time running now doesn't roll on from.
    let ended: Bool
    let seconds: TimeInterval?
    let earlierLabel: String?
    /// The period before, moved into this one: (from, to), in order.
    let earlier: [(Date, Date)]?
  }

  /// Automatic timesheets' recording (docs/automatic-timesheets.md § The
  /// recording indicator): Dart words every line, the Mac draws the mark and
  /// the rows. While it is here the item can't be dragged off the menu bar.
  struct Recording: Equatable {
    var paused = false
    /// Paused until a day is reviewed: Resume shows it.
    var review = false
    var strings: [String: String] = [:]

    init(paused: Bool = false, strings: [String: String] = [:]) {
      self.paused = paused
      self.strings = strings
    }

    init?(_ value: Any?) {
      guard let m = value as? [String: Any] else { return nil }
      paused = m["paused"] as? Bool ?? false
      review = m["review"] as? Bool ?? false
      strings = (m["strings"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
    }

    func text(_ key: String) -> String { strings[key] ?? "" }
  }

  struct State {
    var visible = false
    var recording: Recording?
    var locked = false
    var animated = true
    var rtl = false
    var military = false
    var canCreate = false
    var companyId = ""
    var locale = ""
    var timers: [RunningTimer] = []
    var recents: [Row] = []
    var pins: [Row] = []
    /// Start or stop the timer's global shortcut ("ctrl+alt+meta+T"), shown
    /// on Resume; blank when none is registered.
    var resumeShortcut = ""
    var due: Row?
    var totals: [Total] = []
    var totalChoices: [(id: String, title: String, on: Bool)] = []
    var compare = false
    var canCompare = false
    var strings: [String: String] = [:]
    /// What a global shortcut just did, shown at the top for a few seconds
    /// (docs/global-hotkeys.md).
    var notice = ""

    init() {}

    /// Dart's state, read leniently: a value of the wrong type is absent, one
    /// bad row drops that row and not the list, and a time that is no time
    /// (not finite, 0 or before, past the year 275760) is left out, so nothing
    /// sent can trap a conversion later (docs/native-tests.md).
    init(_ map: [String: Any]) {
      func date(_ value: Any?) -> Date? {
        guard let ms = (value as? NSNumber)?.doubleValue, ms.isFinite, ms > 0, ms <= 8.64e15
        else { return nil }
        return Date(timeIntervalSince1970: ms / 1000)
      }
      func maps(_ value: Any?) -> [[String: Any]] {
        (value as? [Any] ?? []).compactMap { $0 as? [String: Any] }
      }
      func row(_ value: Any?) -> Row? {
        guard let m = value as? [String: Any], let id = m["id"] as? String else { return nil }
        return Row(id: id, title: m["title"] as? String ?? "")
      }
      visible = map["visible"] as? Bool ?? false
      recording = Recording(map["recording"])
      locked = map["locked"] as? Bool ?? false
      notice = map["notice"] as? String ?? ""
      animated = map["animated"] as? Bool ?? true
      rtl = map["rtl"] as? Bool ?? false
      military = map["military"] as? Bool ?? false
      canCreate = map["canCreate"] as? Bool ?? false
      companyId = map["companyId"] as? String ?? ""
      locale = map["locale"] as? String ?? ""
      strings = (map["strings"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
      due = row(map["due"])
      recents = (map["recents"] as? [Any] ?? []).compactMap(row)
      resumeShortcut = map["resumeShortcut"] as? String ?? ""
      pins = (map["pins"] as? [Any] ?? []).compactMap { raw -> Row? in
        guard var r = row(raw), let m = raw as? [String: Any] else { return nil }
        r.pin = m["pin"] as? String ?? ""
        return r.pin.isEmpty ? nil : r
      }
      compare = map["compare"] as? Bool ?? false
      canCompare = map["canCompare"] as? Bool ?? false
      totalChoices = maps(map["totalChoices"]).map {
        ($0["id"] as? String ?? "", $0["title"] as? String ?? "", $0["on"] as? Bool ?? false)
      }
      totals = maps(map["totals"]).compactMap { m in
        guard let start = date(m["start"]), let end = date(m["end"]) else { return nil }
        let times = (m["earlier"] as? [Any])?.compactMap(date)
        return Total(
          label: m["label"] as? String ?? "", start: start, end: end,
          ended: m["ended"] as? Bool ?? false,
          seconds: (m["seconds"] as? NSNumber)?.doubleValue.nonNegativeFinite,
          earlierLabel: m["earlierLabel"] as? String,
          earlier: times.map { times in
            stride(from: 0, to: times.count - 1, by: 2).map { (times[$0], times[$0 + 1]) }
          })
      }
      timers = maps(map["timers"]).compactMap { m in
        guard let id = m["id"] as? String, let since = date(m["since"]) else { return nil }
        return RunningTimer(
          id: id,
          title: m["title"] as? String ?? "",
          subtitle: m["subtitle"] as? String ?? "",
          since: since,
          canStop: m["canStop"] as? Bool ?? false,
          editing: m["editing"] as? Bool ?? false)
      }
    }
  }

  /// What the user chose, for Dart, and what it answers.
  var send:
    (_ method: String, _ arguments: [String: Any], _ reply: ((Any?) -> Void)?) -> Void = {
      _, _, _ in
    }
  var showWindow: () -> Void = {}

  private var state = State()
  private let prompt = NinjaTaskPrompt()
  private var item: NSStatusItem?
  private var visibility: NSKeyValueObservation?
  private var appearance: NSKeyValueObservation?
  private var ticker: Timer?
  private var activity: NSObjectProtocol?
  private var liveRows: [(item: NSMenuItem, update: () -> Void)] = []
  private var menuOpen = false
  private var totalRows: [NSMenuItem] = []
  private var choiceRows: [String: NinjaMenuToggle] = [:]
  private let totalsMenu = NinjaToggleMenu()
  private var justStopped: String?
  /// The stops chosen here and the time each was to end at: only these are
  /// confirmed with a ✓, since the length of any other is not known here.
  private var chosenStops: [String: Date] = [:]

  private static let hintKey = "ninja.menuBarTimer.closeHintShown"

  override init() {
    super.init()
    let center = NSWorkspace.shared.notificationCenter
    for (name, selector) in [
      (NSWorkspace.screensDidSleepNotification, #selector(screensDidSleep)),
      (NSWorkspace.screensDidWakeNotification, #selector(screensDidWake)),
      (NSWorkspace.willSleepNotification, #selector(systemWillSleep)),
      (NSWorkspace.didWakeNotification, #selector(systemDidWake)),
    ] {
      center.addObserver(self, selector: selector, name: name, object: nil)
    }
  }

  deinit {
    NSWorkspace.shared.notificationCenter.removeObserver(self)
    ticker?.invalidate()
    frames?.invalidate()
  }

  /// Whether closing the window should hide it rather than quit.
  var keepsAppRunning: Bool { item?.isVisible ?? false }

  /// Whether ⌘-dragging the icon off the bar would remove it: never while
  /// recording.
  var removable: Bool { item?.behavior.contains(.removalAllowed) ?? false }

  // MARK: State

  func apply(_ map: [String: Any]) {
    let old = state
    state = State(map)
    if state.locked || !state.visible || state.companyId != old.companyId { prompt.close() }
    guard state.visible else { remove(); return }
    installIfNeeded()
    // Recording can't be hidden: no ⌘-drag off the bar while it runs.
    item?.behavior = state.recording == nil ? .removalAllowed : []
    if state.recording != old.recording { drawIcon() }
    if let slept = sleptAt, !state.timers.contains(where: { $0.since < slept }) {
      sleptAt = nil
    }
    if old.visible && old.companyId == state.companyId {
      announceChange(from: old)
    } else {
      justStopped = nil
    }
    if totalsMenu.isOpen { refreshTotals() }
    if old.visible && state.animated && !old.animated {
      play(NinjaMenuBarIcon.hello(restingPose))
    }
    tick()
  }

  private func announceChange(from old: State) {
    let before = Set(old.timers.map(\.id))
    let after = Set(state.timers.map(\.id))
    if !after.subtracting(before).isEmpty {
      justStopped = nil
      play(for: before.isEmpty ? .start(first: isFirstToday()) : .switched(after: sinceBegan()))
      began = Date()
      speak("started")
    } else if !before.subtracting(after).isEmpty {
      speak("stopped")
      if after.isEmpty, let last = newest(of: old.timers), let end = chosenStops[last.id] {
        chosenStops = [:]
        let length = max(0, end.timeIntervalSince(last.since))
        justStopped = Self.format(length, seconds: true)
        play(for: .stopped(after: length))
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
          self?.justStopped = nil
          self?.renderBar()
        }
      }
    }
  }

  private func installIfNeeded() {
    if item != nil { return }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.autosaveName = "InvoiceNinjaTimer"
    item.behavior = .removalAllowed
    // A drag off the bar is remembered under the autosave name; the setting
    // it turned off is on again, or there would be nothing to install.
    item.isVisible = true
    let menu = NSMenu()
    menu.autoenablesItems = false
    menu.delegate = self
    item.menu = menu
    // Asleep, to wake with the timer that brought it here.
    pose = .asleep
    item.button?.imagePosition = .imageOnly
    visibility = item.observe(\.isVisible, options: [.new]) { [weak self] _, change in
      guard change.newValue == false else { return }
      DispatchQueue.main.async { self?.send("removed", [:], nil) }
    }
    // The bar turns light or dark with the wallpaper behind it.
    appearance = item.button?.observe(\.effectiveAppearance) { [weak self] _, _ in
      guard let self = self, self.darkBar != self.drawnDark else { return }
      self.drawIcon()
    }
    self.item = item
    lastSpoken = ""
    drawIcon()
    showInWindowMenu(true)
    if !state.timers.isEmpty { play(for: .start(first: false)) }
  }

  private func remove() {
    state.timers = []
    tick()
    justStopped = nil
    sleptAt = nil
    visibility = nil
    appearance = nil
    stopFrames()
    if let item = item { NSStatusBar.system.removeStatusItem(item) }
    item = nil
    showInWindowMenu(false)
  }

  /// A window hidden by its close button leaves the Window menu, and App
  /// Review wants a menu way back to it.
  private var windowMenuItem: NSMenuItem?
  private func showInWindowMenu(_ show: Bool) {
    guard let menu = NSApp.windowsMenu else { return }
    if let existing = windowMenuItem {
      if existing.menu === menu { menu.removeItem(existing) }
      windowMenuItem = nil
    }
    guard show else { return }
    let open = NSMenuItem(title: text("open"), action: #selector(openApp), keyEquivalent: "")
    open.target = self
    menu.insertItem(open, at: 0)
    windowMenuItem = open
  }

  @objc private func openApp() { showWindow() }

  // MARK: The bar

  private func newest(of timers: [RunningTimer]) -> RunningTimer? {
    timers.max { $0.since < $1.since }
  }

  private func tick() {
    renderBar()
    if menuOpen { liveRows.forEach { $0.update() } }
    ticker?.invalidate()
    ticker = nil
    guard let timer = newest(of: state.timers) else {
      if let awake = activity { ProcessInfo.processInfo.endActivity(awake) }
      activity = nil
      return
    }
    // Or App Nap slows the clock of an app with no window showing.
    if activity == nil {
      activity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Showing a running timer")
    }
    let elapsed = max(0, Date().timeIntervalSince(timer.since))
    let next = 1 - elapsed.truncatingRemainder(dividingBy: 1)
    let ticker = Timer(timeInterval: next + 0.02, repeats: false) { [weak self] _ in
      self?.tick()
    }
    ticker.tolerance = 0.05
    // `.common` so it also counts while a menu is open.
    RunLoop.main.add(ticker, forMode: .common)
    self.ticker = ticker
  }

  private func renderBar() {
    guard let button = item?.button else { return }
    var title = ""
    if let timer = newest(of: state.timers) {
      title = duration(since: timer.since, seconds: true)
      if state.timers.count > 1 { title += " +\(state.timers.count - 1)" }
      if sleptAt != nil { title += " ?" }
    } else if let stopped = justStopped {
      title = "✓ \(stopped)"
    }
    settle()
    // Always left to right: [timeFirst] has already chosen the side.
    let gap = "\u{00a0}"
    button.userInterfaceLayoutDirection = .leftToRight
    button.attributedTitle = NSAttributedString(
      string: title.isEmpty ? "" : timeFirst ? ltr(title) + gap : gap + ltr(title),
      attributes: [.font: barFont, .baselineOffset: 0])
    button.imagePosition = title.isEmpty ? .imageOnly : timeFirst ? .imageRight : .imageLeft

    // Once a minute, not with every second: VoiceOver would never stop.
    let timer = newest(of: state.timers)
    let name = state.locked ? "" : timer?.title ?? ""
    let minutes = timer.map { Int(Date().timeIntervalSince($0.since) / 60) } ?? -1
    let recording = state.recording?.text("status") ?? ""
    let spoken = "\(minutes) \(state.locale) \(name) \(recording)"
    guard spoken != lastSpoken else { return }
    lastSpoken = spoken
    button.toolTip = name.isEmpty ? recording.isEmpty ? nil : recording : name
    button.setAccessibilityTitle(
      [text("timer"), spokenDuration(), name, recording].filter { !$0.isEmpty }
        .joined(separator: ", "))
  }

  private var lastSpoken = ""

  /// The time goes on the side an item grows towards, so the icon stays put as
  /// it comes and goes: the left, or the right on a Mac in a right-to-left
  /// language, whatever language the app is in.
  private let timeFirst =
    Locale.characterDirection(forLanguage: Locale.preferredLanguages.first ?? "en") != .rightToLeft

  private var barFont: NSFont {
    NSFont.monospacedDigitSystemFont(
      ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
  }

  // MARK: The eyes

  private var pose = NinjaMenuBarIcon.Pose.asleep
  private var move = NinjaMenuBarIcon.Move(to: .asleep)
  private var moveFrom = NinjaMenuBarIcon.Pose.asleep
  private var moveStart: TimeInterval = 0
  private var frames: Timer?

  private var cast = NinjaMenuBarCast()
  private var random = SystemRandomNumberGenerator()
  /// The last start or switch.
  private var began: Date?
  private var menuOpened: Date?
  private var menuTimes = 0

  private static let startedKey = "ninja.menuBarTimer.lastStart"

  private var stillness: Bool {
    !state.animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }

  /// How the icon sits with nothing happening.
  private var restingPose: NinjaMenuBarIcon.Pose {
    if state.timers.isEmpty { return justStopped == nil ? .asleep : .awake }
    return sleptAt == nil ? .awake : .wary
  }

  private func play(for event: NinjaMenuBarCast.Event) {
    guard !stillness else { return settle() }
    play(cast.next(for: event, at: Date(), using: &random).move)
  }

  private func isFirstToday() -> Bool {
    let defaults = UserDefaults.standard
    let last = defaults.object(forKey: Self.startedKey) as? Date
    defaults.set(Date(), forKey: Self.startedKey)
    return !(last.map(Calendar.current.isDateInToday) ?? false)
  }

  private func sinceBegan() -> TimeInterval {
    began.map { Date().timeIntervalSince($0) } ?? .infinity
  }

  /// Plays [move] from wherever the icon is, then settles.
  private func play(_ move: NinjaMenuBarIcon.Move) {
    guard !stillness else { return settle() }
    self.move = move
    moveFrom = pose
    moveStart = ProcessInfo.processInfo.systemUptime
    guard frames == nil else { return }
    let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.frame() }
    RunLoop.main.add(timer, forMode: .common)
    frames = timer
  }

  private func frame() {
    let time = ProcessInfo.processInfo.systemUptime - moveStart
    pose = move.pose(at: time, from: moveFrom)
    drawIcon()
    guard time >= move.duration else { return }
    stopFrames()
    // The state may have moved on while this played.
    settle()
  }

  private var drawnDark: Bool?

  private var darkBar: Bool {
    let bar = item?.button?.effectiveAppearance.bestMatch(
      from: [.aqua, .vibrantLight, .darkAqua, .vibrantDark])
    return bar == .darkAqua || bar == .vibrantDark
  }

  private func drawIcon() {
    guard let button = item?.button else { return }
    let dark = darkBar
    drawnDark = dark
    button.image = Self.marked(
      NinjaMenuBarIcon.image(timeFirst ? pose.mirrored : pose, darkBar: dark),
      recording: state.recording, darkBar: dark)
  }

  /// The icon with recording's mark in its corner: a red dot while recording,
  /// two bars while paused, each cut out of the ninja so it reads apart from
  /// it. No longer a template, so it is inked here as the bar inks one.
  static func marked(_ icon: NSImage, recording: Recording?, darkBar: Bool) -> NSImage {
    guard let recording = recording else { return icon }
    let size = icon.size
    return NSImage(size: size, flipped: true) { rect in
      guard let context = NSGraphicsContext.current else { return false }
      let ink = darkBar ? NSColor.white : NSColor.black.withAlphaComponent(0.85)
      icon.draw(in: rect)
      ink.set()
      rect.fill(using: .sourceAtop)
      let d: CGFloat = 7
      let mark = NSRect(x: size.width - d - 0.5, y: size.height - d - 0.5, width: d, height: d)
      context.compositingOperation = .clear
      NSBezierPath(ovalIn: mark.insetBy(dx: -1.5, dy: -1.5)).fill()
      context.compositingOperation = .sourceOver
      if recording.paused {
        ink.set()
        NSBezierPath(rect: NSRect(x: mark.minX + 1, y: mark.minY, width: 2, height: d)).fill()
        NSBezierPath(rect: NSRect(x: mark.maxX - 3, y: mark.minY, width: 2, height: d)).fill()
      } else {
        NSColor.systemRed.set()
        NSBezierPath(ovalIn: mark).fill()
      }
      return true
    }
  }

  private func stopFrames() {
    frames?.invalidate()
    frames = nil
  }

  /// Brings the icon to [restingPose], unless it is busy.
  private func settle() {
    guard frames == nil || stillness else { return }
    let rest = restingPose
    if stillness {
      stopFrames()
      pose = rest
      drawIcon()
    } else if pose != rest {
      switch rest {
      case .asleep: play(for: .nap)
      case .wary: play(for: .slept)
      default: play(NinjaMenuBarIcon.Move(to: rest))
      }
    }
  }

  private func speak(_ key: String) {
    let message = text(key)
    guard !message.isEmpty else { return }
    NSAccessibility.post(
      element: NSApp as Any,
      notification: .announcementRequested,
      userInfo: [
        .announcement: message,
        .priority: NSAccessibilityPriorityLevel.medium.rawValue,
      ])
  }

  // MARK: The menu

  func menuWillOpen(_ menu: NSMenu) {
    menuOpen = true
    chosenStops = [:]
    let again = menuOpened.map { Date().timeIntervalSince($0) < 8 } ?? false
    menuTimes = again ? menuTimes + 1 : 1
    menuOpened = Date()
    if frames == nil, pose == .awake || pose == .asleep {
      play(for: .menu(awake: pose == .awake, times: menuTimes))
    }
    tick()
  }

  func menuDidClose(_ menu: NSMenu) {
    menuOpen = false
    liveRows = []
    totalRows = []
    choiceRows = [:]
    tick()
    // A timer started on a phone. Not as it opens, which would stall the menu
    // for news it can't show until the next time.
    send("refresh", [:], nil)
  }

  /// Built only as it opens: a state that lands while it is open waits for
  /// the next time, so no row moves under the pointer. A choice carries what
  /// it was made about, and Dart checks that it still holds.
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    liveRows = []
    menu.userInterfaceLayoutDirection = state.rtl ? .rightToLeft : .leftToRight
    if state.locked { buildLocked(menu) } else { buildUnlocked(menu) }
  }

  private func buildLocked(_ menu: NSMenu) {
    addRecording(to: menu)
    let stoppable = state.timers.filter { $0.canStop && !$0.editing }
    if !stoppable.isEmpty {
      menu.addItem(stoppable.count == 1 ? stopRow(stoppable[0]) : stopAllRow(stoppable.count))
      if let slept = sleptAt {
        // A lock is what most mornings open on, so the offer is here too.
        let overnight = stoppable.filter { $0.since < slept }
        if !overnight.isEmpty {
          menu.addItem(row(
            text("stopWhenSlept").replacingOccurrences(of: "{time}", with: clock(slept))
          ) { [weak self] in
            overnight.forEach { self?.stop($0, at: slept) }
          })
          addKeepAllTime(to: menu)
        }
      }
      menu.addItem(.separator())
    }
    menu.addItem(row(text("unlock")) { [weak self] in self?.showWindow() })
    addQuit(menu)
  }

  private func buildUnlocked(_ menu: NSMenu) {
    addRecording(to: menu)
    // Kept by recording alone (no company, or the timer's setting off): the
    // way into the app, and out.
    if state.companyId.isEmpty {
      menu.addItem(row(text("open")) { [weak self] in self?.showWindow() })
      addQuit(menu)
      return
    }
    if !state.notice.isEmpty {
      let item = NSMenuItem(title: state.notice, action: nil, keyEquivalent: "")
      item.isEnabled = false
      menu.addItem(item)
      menu.addItem(.separator())
    }
    let timers = state.timers.sorted { $0.since > $1.since }
    let names = timers.map(\.title) + state.totals.flatMap { [$0.label, $0.earlierLabel ?? ""] }
    column = nameWidth(names)
    if timers.count == 1 {
      addTimer(timers[0], to: menu)
    } else if timers.count > 1 {
      for timer in timers {
        let item = NSMenuItem(title: timer.title, action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        submenu.userInterfaceLayoutDirection = menu.userInterfaceLayoutDirection
        addControls(for: timer, to: submenu)
        item.submenu = submenu
        live(item, title: timer.title) {
          [weak self] in self?.duration(since: timer.since, seconds: true) ?? ""
        }
        menu.addItem(item)
      }
      let stoppable = timers.filter { $0.canStop && !$0.editing }
      if stoppable.count > 1 { menu.addItem(stopAllRow(stoppable.count)) }
      addKeepAllTime(to: menu)
    }

    var recents = state.recents
    // "Switch To" stops the one timer it switches from.
    let from =
      timers.count == 1 && timers[0].canStop && !timers[0].editing ? timers[0] : nil
    if timers.isEmpty {
      if let due = state.due {
        menu.addItem(row("\(text("dueNow")): \(due.title)…") { [weak self] in
          self?.showWindow()
          self?.choose("view", due.id)
        })
      }
      if !recents.isEmpty {
        let first = recents.removeFirst()
        let resume = startRow(first, title: text("resume").replacingOccurrences(of: "{task}", with: first.title))
        // The menu teaches the shortcut: drawn as the item's key equivalent.
        if let (key, mask) = Self.keyEquivalent(state.resumeShortcut) {
          resume.keyEquivalent = key
          resume.keyEquivalentModifierMask = mask
        }
        menu.addItem(resume)
      }
      if state.canCreate { menu.addItem(newTaskRow()) }
    }
    if !state.pins.isEmpty {
      menu.addItem(.separator())
      menu.addItem(header(text("pinned")))
      for pin in state.pins {
        let item = startRow(pin, title: pin.title, from: from)
        item.indentationLevel = 1
        menu.addItem(item)
      }
    }
    if !recents.isEmpty || (state.canCreate && !timers.isEmpty) {
      menu.addItem(.separator())
      menu.addItem(header(text(
        timers.isEmpty ? "recent" : timers.count == 1 ? "switchTo" : "startAnother")))
      var rows = recents.map { startRow($0, title: $0.title, from: from) }
      if state.canCreate && !timers.isEmpty { rows.insert(newTaskRow(from: from), at: 0) }
      for item in rows {
        item.indentationLevel = 1
        menu.addItem(item)
      }
    }

    menu.addItem(.separator())
    addTotals(to: menu)
    menu.addItem(.separator())
    menu.addItem(row(text("open")) { [weak self] in self?.showWindow() })
    menu.addItem(row(text("settings") + "…") { [weak self] in
      self?.showWindow()
      self?.choose("settings", "")
    })
    addQuit(menu)
  }

  private func addTimer(_ timer: RunningTimer, to menu: NSMenu) {
    let head = NSMenuItem(title: timer.title, action: nil, keyEquivalent: "")
    head.isEnabled = false
    live(head, title: timer.title, bold: true) { [weak self] in
      self?.duration(since: timer.since, seconds: true) ?? ""
    }
    menu.addItem(head)
    if !timer.subtitle.isEmpty {
      let sub = NSMenuItem(title: timer.subtitle, action: nil, keyEquivalent: "")
      sub.isEnabled = false
      menu.addItem(sub)
    }
    addControls(for: timer, to: menu)
    addKeepAllTime(to: menu)
  }

  private func addControls(for timer: RunningTimer, to menu: NSMenu) {
    if timer.editing {
      // Its edit form holds a timer that is a draft until Save.
      menu.addItem(row(text("openToStop")) { [weak self] in self?.showWindow() })
    } else {
      if timer.canStop {
        menu.addItem(stopRow(timer))
        if let slept = sleptAt, timer.since < slept {
          menu.addItem(row(
            text("stopWhenSlept").replacingOccurrences(of: "{time}", with: clock(slept))
          ) { [weak self] in
            // The offer stays for any other timer; `apply` withdraws it once
            // none is left.
            self?.stop(timer, at: slept)
          })
        }
      }
      menu.addItem(row(text("view")) { [weak self] in
        self?.showWindow()
        self?.choose("view", timer.id)
      })
    }
  }

  /// The app's "You were away" prompt answered the sleep: no offer here too
  /// (docs/idle-detection.md).
  func clearSleep() {
    guard sleptAt != nil else { return }
    sleptAt = nil
    renderBar()
  }

  private func addKeepAllTime(to menu: NSMenu) {
    guard sleptAt != nil else { return }
    menu.addItem(row(text("keepAllTime")) { [weak self] in
      self?.sleptAt = nil
      self?.renderBar()
    })
  }

  private func stopRow(_ timer: RunningTimer) -> NSMenuItem {
    row(text("stop")) { [weak self] in self?.stop(timer) }
  }

  private func stop(_ timer: RunningTimer, at: Date? = nil) {
    chosenStops[timer.id] = at ?? Date()
    var extra = ["since": Self.ms(timer.since)]
    if let at = at { extra["at"] = Self.ms(at) }
    choose("stop", timer.id, extra)
  }

  private func stopAllRow(_ count: Int) -> NSMenuItem {
    row("\(text("stopAll")) (\(count))") { [weak self] in
      guard let self = self else { return }
      for timer in self.state.timers { self.chosenStops[timer.id] = Date() }
      self.choose("stopAll", "")
    }
  }

  /// A stored chord as a menu item's key equivalent, or nil.
  static func keyEquivalent(_ chord: String) -> (String, NSEvent.ModifierFlags)? {
    var parts = chord.split(separator: "+").map(String.init)
    guard let key = parts.popLast(), !key.isEmpty else { return nil }
    var mask: NSEvent.ModifierFlags = []
    for part in parts {
      switch part {
      case "ctrl": mask.insert(.control)
      case "alt": mask.insert(.option)
      case "shift": mask.insert(.shift)
      case "meta": mask.insert(.command)
      default: return nil
      }
    }
    if mask.isEmpty { return nil }
    if key == "Space" { return (" ", mask) }
    if key.count > 1, key.hasPrefix("F"), let n = Int(key.dropFirst()), (1...12).contains(n) {
      return (String(UnicodeScalar(NSF1FunctionKey + n - 1)!), mask)
    }
    guard key.count == 1 else { return nil }
    return (key.lowercased(), mask)
  }

  private func startRow(_ task: Row, title: String, from: RunningTimer? = nil) -> NSMenuItem {
    row(title) { [weak self] in
      var extra: [String: Any] = [:]
      if !task.pin.isEmpty { extra["pin"] = task.pin }
      if let from = from {
        extra["stopId"] = from.id
        extra["since"] = Self.ms(from.since)
      }
      self?.choose("start", task.id, extra)
    }
  }

  /// Asks what to call it; nothing of the app's own opens. With Auto Start
  /// Tasks on the task is already running by then, and only its name is asked.
  private func newTaskRow(from: RunningTimer? = nil) -> NSMenuItem {
    row(text("newTask") + "…") { [weak self] in
      var stop: [String: Any] = [:]
      if let from = from { stop = ["stopId": from.id, "since": Self.ms(from.since)] }
      // Answered once the menu has gone, or it would take the keyboard back
      // as it closes.
      self?.choose("beginTask", "", stop) { started in
        self?.askForTask(started: started as? String, from: from, stop: stop)
      }
    }
  }

  private func askForTask(started: String?, from: RunningTimer?, stop: [String: Any]) {
    guard let button = item?.button, let window = button.window else { return }
    let note =
      started != nil
      ? text("counting")
      : from.map { text("stops").replacingOccurrences(of: "{task}", with: $0.title) } ?? ""
    prompt.show(
      under: window.convertToScreen(button.convert(button.bounds, to: nil)),
      question: text("question"), note: note, rtl: state.rtl
    ) { [weak self] name in
      if let started = started {
        self?.choose("nameTask", started, ["name": name])
      } else {
        self?.choose("newTask", "", stop.merging(["name": name]) { $1 })
      }
    }
  }

  /// Automatic timesheets first, ahead of the timer: what is being recorded,
  /// and the pause, a click away on every menu, the locked one included.
  private func addRecording(to menu: NSMenu) {
    guard let rec = state.recording else { return }
    menu.addItem(header(rec.text("header")))
    let status = NSMenuItem(title: rec.text("status"), action: nil, keyEquivalent: "")
    status.isEnabled = false
    status.image = Self.marked(
      NSImage(size: NSSize(width: 9, height: 9)), recording: rec, darkBar: darkBar)
    menu.addItem(status)
    if rec.paused {
      menu.addItem(row(rec.text("resume")) { [weak self] in
        if rec.review { self?.showWindow() }
        self?.send("recordingResume", [:], nil)
      })
    } else {
      for (key, minutes) in [("pause15", 15), ("pause60", 60), ("pauseTomorrow", 0)] {
        menu.addItem(row(rec.text(key)) { [weak self] in
          self?.send("recordingPause", ["minutes": minutes], nil)
        })
      }
    }
    if !rec.text("reviewToday").isEmpty {
      menu.addItem(row(rec.text("reviewToday")) { [weak self] in
        self?.showWindow()
        self?.send("recordingReview", [:], nil)
      })
    }
    menu.addItem(.separator())
  }

  private func addQuit(_ menu: NSMenu) {
    menu.addItem(.separator())
    // Quitting stops recording, and the menu says so.
    let title =
      state.recording.map { $0.text("quit") }
      ?? text(state.timers.isEmpty ? "quit" : "quitKeepRunning")
    let quit = row(title) {
      NSApp.terminate(nil)
    }
    quit.keyEquivalent = "q"
    menu.addItem(quit)
  }

  private func header(_ title: String) -> NSMenuItem {
    if #available(macOS 14.0, *) { return NSMenuItem.sectionHeader(title: title) }
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.isEnabled = false
    return item
  }

  private func row(_ title: String, _ action: @escaping () -> Void) -> NSMenuItem {
    ActionItem(title: title, action: action)
  }

  private func choose(
    _ method: String, _ id: String, _ extra: [String: Any] = [:],
    reply: ((Any?) -> Void)? = nil
  ) {
    var arguments = extra
    arguments["id"] = id
    arguments["companyId"] = state.companyId
    send(method, arguments, reply)
  }

  /// The totals, and which of them to show.
  private func addTotals(to menu: NSMenu) {
    // First, since an open menu's highlight doesn't move with its row: the
    // totals come and go below it. They are all made now, to be shown and hidden
    // while it is open.
    let show = NSMenuItem(title: text("showTotals"), action: nil, keyEquivalent: "")
    menu.addItem(show)
    totalRows = (0..<state.totalChoices.count * 2).map { _ in
      let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
      item.isEnabled = false
      return item
    }
    totalRows.forEach(menu.addItem)
    fillTotals()

    let choices = NSMenu()
    choices.autoenablesItems = false
    choices.userInterfaceLayoutDirection = menu.userInterfaceLayoutDirection
    choices.delegate = totalsMenu
    choiceRows = [:]
    for choice in state.totalChoices { addChoice(choice.id, choice.title, to: choices) }
    choices.addItem(.separator())
    addChoice("compare", text("compare"), to: choices)
    showChosen()
    show.submenu = choices
  }

  /// Ticked and unticked with the menu left open, to tick more than one.
  private func addChoice(_ id: String, _ title: String, to menu: NSMenu) {
    let item = row(title) { [weak self] in self?.choose("toggleTotal", id) }
    let toggle = NinjaMenuToggle(title: title, rtl: state.rtl) { [weak self] in
      self?.choose("toggleTotal", id)
    }
    item.view = toggle
    choiceRows[id] = toggle
    menu.addItem(item)
  }

  private func showChosen() {
    for choice in state.totalChoices { choiceRows[choice.id]?.isOn = choice.on }
    choiceRows["compare"]?.isOn = state.compare
    choiceRows["compare"]?.isEnabled = state.canCompare
  }

  /// With the choices open, so that each is seen to take effect.
  private func refreshTotals() {
    showChosen()
    column = max(column, nameWidth(state.totals.flatMap { [$0.label, $0.earlierLabel ?? ""] }))
    fillTotals()
    liveRows.forEach { $0.update() }
  }

  private func fillTotals() {
    liveRows.removeAll { live in totalRows.contains { $0 === live.item } }
    var spare = totalRows[...]
    for total in state.totals {
      guard let item = spare.popFirst() else { break }
      live(item, title: total.label, dimmed: true) { [weak self] in
        guard let worked = self?.worked(total) else { return nil }
        return worked
      }
      item.isHidden = false
      // The earlier figure itself, never how far ahead or behind: a short week
      // is only a smaller number.
      guard let label = total.earlierLabel else { continue }
      if total.earlier != nil, (earlier(total) ?? 0) < 60 { continue }
      guard let before = spare.popFirst() else { break }
      live(before, title: label, dimmed: true, small: true) { [weak self] in
        self?.earlier(total)
      }
      before.isHidden = false
    }
    spare.forEach { $0.isHidden = true }
  }

  /// Worked in [total]'s period, with what is running now.
  private func worked(_ total: Total) -> TimeInterval? {
    let now = Date()
    // The day has turned since Dart last said: it starts again from nothing.
    let over = !total.ended && now >= total.end
    guard var sum = total.seconds else { return nil }
    if over { sum = 0 }
    let start = over ? total.end : total.start
    let end = total.ended ? min(now, total.end) : now
    for timer in state.timers {
      sum += max(0, end.timeIntervalSince(max(timer.since, start)))
    }
    return sum
  }

  /// What had been worked by this point in the period before.
  private func earlier(_ total: Total) -> TimeInterval? {
    let now = Date()
    guard let spans = total.earlier, now < total.end else { return nil }
    return spans.reduce(0) { $0 + max(0, min($1.1, now).timeIntervalSince($1.0)) }
  }

  private var column: CGFloat = 150

  /// A row with a duration at its far edge, kept current while the menu is
  /// open: a running timer's to the second, a total's to the minute.
  private func live(
    _ item: NSMenuItem, title: String, dimmed: Bool = false, small: Bool = false,
    _ value: @escaping () -> TimeInterval?
  ) {
    live(item, title: title, dimmed: dimmed, small: small) { [weak self] () -> String in
      let interval = value()
      let spoken = interval.map { self?.spoken($0) ?? "" } ?? self?.text("unknown") ?? ""
      item.setAccessibilityTitle("\(title), \(spoken)")
      return interval.map { Self.format($0, seconds: false) } ?? "—"
    }
  }

  private func live(
    _ item: NSMenuItem, title: String, bold: Bool = false, dimmed: Bool = false,
    small: Bool = false, _ value: @escaping () -> String
  ) {
    let size = NSFont.menuFont(ofSize: 0).pointSize - (small ? 2 : 0)
    // Times end in line, however long.
    let widest = ("100:00:00" as NSString).size(withAttributes: [
      .font: NSFont.monospacedDigitSystemFont(
        ofSize: NSFont.menuFont(ofSize: 0).pointSize, weight: .regular)
    ]).width
    let color: NSColor = dimmed ? .secondaryLabelColor : .labelColor
    let update = { [weak self, weak item] in
      guard let self = self, let item = item else { return }
      let paragraph = NSMutableParagraphStyle()
      paragraph.baseWritingDirection = self.state.rtl ? .rightToLeft : .leftToRight
      paragraph.tabStops = [
        NSTextTab(
          textAlignment: self.state.rtl ? .left : .right,
          location: self.column + 16 + ceil(widest))
      ]
      let line = NSMutableAttributedString(
        string: title,
        attributes: [
          .font: NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular),
          .paragraphStyle: paragraph,
          .foregroundColor: color,
        ])
      line.append(NSAttributedString(
        string: "\t" + self.ltr(value()),
        attributes: [
          .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular),
          .paragraphStyle: paragraph,
          .foregroundColor: NSColor.secondaryLabelColor,
        ]))
      // A row the user can choose is left to AppKit's own colour, or its
      // text stays dark on the highlight.
      if item.isEnabled {
        line.removeAttribute(
          .foregroundColor, range: NSRange(location: 0, length: line.length))
      }
      item.attributedTitle = line
    }
    update()
    liveRows.append((item, update))
  }

  private func nameWidth(_ names: [String]) -> CGFloat {
    let font = NSFont.systemFont(ofSize: NSFont.menuFont(ofSize: 0).pointSize, weight: .semibold)
    let widest = names.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
    return max(150, ceil(widest))
  }

  // MARK: Sleep

  private var screenAsleep: Date?
  private var systemAsleep: Date?
  private var lastWake: Date?
  private var lastSleepStart: Date?

  /// When the Mac last slept for [minimumSleep] with a timer running: what the
  /// menu offers to stop at, so nobody bills a night by accident.
  private var sleptAt: Date?
  private static let minimumSleep: TimeInterval = 30 * 60
  /// A wake shorter than this (the lid bumped at 11pm) is still one sleep.
  private static let briefWake: TimeInterval = 10 * 60

  @objc private func screensDidSleep() { if screenAsleep == nil { screenAsleep = Date() } }
  @objc private func systemWillSleep() { if systemAsleep == nil { systemAsleep = Date() } }
  @objc private func screensDidWake() { wake() }
  @objc private func systemDidWake() {
    // The display wakes next, when it slept too; the two are one wake.
    if screenAsleep == nil { wake() }
  }

  private func wake() {
    let starts = [screenAsleep, systemAsleep].compactMap { $0 }
    screenAsleep = nil
    systemAsleep = nil
    guard let asleep = starts.min() else { return }
    let now = Date()
    var start = asleep
    if let woke = lastWake, let earlier = lastSleepStart,
      start.timeIntervalSince(woke) < Self.briefWake
    {
      start = earlier
    }
    lastWake = now
    lastSleepStart = start
    // From the first of the merged sleeps, or, for a timer started since, from
    // this one.
    for candidate in [start, asleep] {
      guard now.timeIntervalSince(candidate) >= Self.minimumSleep,
        state.timers.contains(where: { $0.canStop && $0.since < candidate })
      else { continue }
      sleptAt = candidate
      break
    }
    tick()
    if item != nil { send("refresh", [:], nil) }
  }

  // MARK: Closing the window

  /// Says where the app went, the first time its window is closed.
  func explainClose() {
    let defaults = UserDefaults.standard
    guard !defaults.bool(forKey: Self.hintKey),
      let button = item?.button, button.window != nil
    else { return }
    defaults.set(true, forKey: Self.hintKey)
    let view = Self.hint(text("closeHint"), rtl: state.rtl)
    let controller = NSViewController()
    controller.view = view
    let popover = NSPopover()
    popover.contentViewController = controller
    popover.contentSize = view.frame.size
    popover.behavior = .transient
    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    DispatchQueue.main.asyncAfter(deadline: .now() + 8) { popover.close() }
  }

  /// Laid out by hand: left to Auto Layout, the popover opened before it had a
  /// size, and showed an empty bubble.
  static func hint(_ message: String, rtl: Bool) -> NSView {
    let label = NSTextField(wrappingLabelWithString: message)
    label.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
    label.alignment = rtl ? .right : .left
    label.isSelectable = false
    let room = NSRect(x: 0, y: 0, width: 240, height: 1000)
    let size = label.cell?.cellSize(forBounds: room) ?? NSSize(width: 240, height: 60)
    label.frame = NSRect(x: 16, y: 14, width: 240, height: ceil(size.height))
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 272, height: ceil(size.height) + 28))
    view.addSubview(label)
    return view
  }

  // MARK: Words

  private func text(_ key: String) -> String { state.strings[key] ?? "" }

  /// Keeps a time reading left to right inside right-to-left text.
  private func ltr(_ value: String) -> String { state.rtl ? "\u{2066}\(value)\u{2069}" : value }

  private static func ms(_ date: Date) -> Int { Int((date.timeIntervalSince1970 * 1000).rounded()) }

  private func duration(since start: Date, seconds: Bool) -> String {
    Self.format(max(0, Date().timeIntervalSince(start)), seconds: seconds)
  }

  /// "1:05" or "1:05:09"; nothing below 0:00 and never a trap, whatever the
  /// interval (a million hours at most).
  static func format(_ interval: TimeInterval, seconds: Bool) -> String {
    let total = Int(min(interval.nonNegativeFinite ?? 0, 3.6e9))
    let hm = String(format: "%d:%02d", total / 3600, total / 60 % 60)
    return seconds ? hm + String(format: ":%02d", total % 60) : hm
  }

  private var locale: Locale { state.locale.isEmpty ? .current : Locale(identifier: state.locale) }

  private func clock(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = locale
    let time = state.military ? "Hmm" : "hmma"
    let today = Calendar.current.isDateInToday(date)
    // Past a day, a bare time no longer says which one.
    let recent = Date().timeIntervalSince(date) < 24 * 3600
    formatter.setLocalizedDateFormatFromTemplate(today || recent ? time : "EEE" + time)
    return formatter.string(from: date)
  }

  private func spokenDuration() -> String {
    newest(of: state.timers).map { spoken(Date().timeIntervalSince($0.since)) } ?? ""
  }

  private func spoken(_ interval: TimeInterval) -> String {
    let formatter = DateComponentsFormatter()
    formatter.unitsStyle = .full
    formatter.allowedUnits = [.hour, .minute]
    var calendar = Calendar.current
    calendar.locale = locale
    formatter.calendar = calendar
    return formatter.string(from: max(0, interval)) ?? ""
  }
}

extension Double {
  /// Itself when finite, 0 when below 0, nil when not a number at all.
  var nonNegativeFinite: Double? { isFinite ? Swift.max(0, self) : nil }
}

private final class ActionItem: NSMenuItem {
  private let run: () -> Void

  init(title: String, action run: @escaping () -> Void) {
    self.run = run
    super.init(title: title, action: #selector(fire), keyEquivalent: "")
    target = self
  }

  required init(coder: NSCoder) { fatalError("not from a nib") }

  @objc private func fire() { run() }
}
