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
  }

  struct State {
    var visible = false
    var locked = false
    var rtl = false
    var showSeconds = false
    var military = false
    var canCreate = false
    var companyId = ""
    var locale = ""
    var timers: [RunningTimer] = []
    var recents: [Row] = []
    var due: Row?
    var todayStart: Date?
    var todaySeconds: TimeInterval = 0
    var strings: [String: String] = [:]

    init() {}

    init(_ map: [String: Any]) {
      func date(_ value: Any?) -> Date? {
        (value as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
      }
      func row(_ value: Any?) -> Row? {
        guard let m = value as? [String: Any], let id = m["id"] as? String else { return nil }
        return Row(id: id, title: m["title"] as? String ?? "")
      }
      visible = map["visible"] as? Bool ?? false
      locked = map["locked"] as? Bool ?? false
      rtl = map["rtl"] as? Bool ?? false
      showSeconds = map["showSeconds"] as? Bool ?? false
      military = map["military"] as? Bool ?? false
      canCreate = map["canCreate"] as? Bool ?? false
      companyId = map["companyId"] as? String ?? ""
      locale = map["locale"] as? String ?? ""
      strings = map["strings"] as? [String: String] ?? [:]
      due = row(map["due"])
      recents = (map["recents"] as? [Any] ?? []).compactMap(row)
      todayStart = date(map["todayStart"])
      todaySeconds = (map["todaySeconds"] as? NSNumber)?.doubleValue ?? 0
      timers = (map["timers"] as? [[String: Any]] ?? []).compactMap { m in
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

  /// What the user chose, for Dart.
  var send: (_ method: String, _ arguments: [String: Any]) -> Void = { _, _ in }
  var showWindow: () -> Void = {}

  private var state = State()
  private var item: NSStatusItem?
  private var visibility: NSKeyValueObservation?
  private var ticker: Timer?
  private var liveRows: [(item: NSMenuItem, update: () -> Void)] = []
  private var menuOpen = false
  private var justStopped: String?
  /// The stops chosen here and the time each was to end at: only these are
  /// confirmed with a ✓, since the length of any other is not known here.
  private var chosenStops: [String: Date] = [:]
  private var blinking = false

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
  }

  /// Whether closing the window should hide it rather than quit.
  var keepsAppRunning: Bool { item?.isVisible ?? false }

  // MARK: State

  func apply(_ map: [String: Any]) {
    let old = state
    state = State(map)
    guard state.visible else { remove(); return }
    installIfNeeded()
    if let slept = sleptAt, !state.timers.contains(where: { $0.since < slept }) {
      sleptAt = nil
    }
    if old.visible && old.companyId == state.companyId {
      announceChange(from: old)
    } else {
      justStopped = nil
    }
    tick()
  }

  private func announceChange(from old: State) {
    let before = Set(old.timers.map(\.id))
    let after = Set(state.timers.map(\.id))
    if !after.subtracting(before).isEmpty {
      justStopped = nil
      blink()
      speak("started")
    } else if !before.subtracting(after).isEmpty {
      speak("stopped")
      if after.isEmpty, let last = newest(of: old.timers), let end = chosenStops[last.id] {
        chosenStops = [:]
        justStopped = Self.format(
          max(0, end.timeIntervalSince(last.since)), seconds: state.showSeconds)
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
    item.button?.imagePosition = .imageLeading
    visibility = item.observe(\.isVisible, options: [.new]) { [weak self] _, change in
      guard change.newValue == false else { return }
      DispatchQueue.main.async { self?.send("removed", [:]) }
    }
    self.item = item
    showInWindowMenu(true)
  }

  private func remove() {
    ticker?.invalidate()
    ticker = nil
    justStopped = nil
    sleptAt = nil
    visibility = nil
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
    guard let timer = newest(of: state.timers) else { return }
    let elapsed = max(0, Date().timeIntervalSince(timer.since))
    let step: TimeInterval = state.showSeconds || menuOpen ? 1 : 60
    let next = step - elapsed.truncatingRemainder(dividingBy: step)
    let ticker = Timer(timeInterval: next + 0.02, repeats: false) { [weak self] _ in
      self?.tick()
    }
    ticker.tolerance = step == 60 ? 0.5 : 0.05
    // `.common` so it also counts while a menu is open.
    RunLoop.main.add(ticker, forMode: .common)
    self.ticker = ticker
  }

  private func renderBar() {
    guard let button = item?.button else { return }
    var title = ""
    if let timer = newest(of: state.timers) {
      title = duration(since: timer.since, seconds: state.showSeconds)
      if state.timers.count > 1 { title += " +\(state.timers.count - 1)" }
      if sleptAt != nil { title += " ?" }
    } else if let stopped = justStopped {
      title = "✓ \(stopped)"
    }
    let awake = !state.timers.isEmpty && !blinking
    button.image = Self.glyph(awake: awake)
    button.userInterfaceLayoutDirection = state.rtl ? .rightToLeft : .leftToRight
    button.attributedTitle = NSAttributedString(
      string: title.isEmpty ? "" : " " + ltr(title),
      attributes: [.font: barFont, .baselineOffset: 0])
    button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading

    let name = state.locked ? "" : newest(of: state.timers)?.title ?? ""
    button.toolTip = name.isEmpty ? nil : name
    button.setAccessibilityTitle(
      [text("timer"), spokenDuration(), name].filter { !$0.isEmpty }.joined(separator: ", "))
  }

  private var barFont: NSFont {
    NSFont.monospacedDigitSystemFont(
      ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
  }

  private func blink() {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    blinking = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
      self?.blinking = false
      self?.renderBar()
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

  /// The logo, redrawn for the menu bar: the envelope, its flap for a brow and
  /// the X of its folds, with the eyes given more room than the logo's own,
  /// which close up at this size. Looking while a timer runs, asleep when none
  /// does.
  static func glyph(awake: Bool) -> NSImage {
    let image = NSImage(size: NSSize(width: 24, height: 18), flipped: true) { _ in
      guard let context = NSGraphicsContext.current else { return false }
      let left: CGFloat = 0.5, top: CGFloat = 1.5, bottom: CGFloat = 16.5
      NSColor.black.set()
      NSBezierPath(
        roundedRect: NSRect(x: left, y: top, width: 23, height: bottom - top),
        xRadius: 0.8, yRadius: 0.8
      ).fill()
      context.saveGraphicsState()
      // Every line is cut out of the envelope, so the bar shows through.
      context.compositingOperation = .destinationOut
      let brow = NSBezierPath()
      for (i, point) in [
        NSPoint(x: 0.2, y: top), NSPoint(x: 12, y: top + 4),
        NSPoint(x: 23.8, y: top), NSPoint(x: 23.8, y: top + 0.9),
        NSPoint(x: 12, y: top + 5.15), NSPoint(x: 0.2, y: top + 0.9),
      ].enumerated() {
        if i == 0 { brow.move(to: point) } else { brow.line(to: point) }
      }
      brow.close()
      brow.fill()
      let fold: CGFloat = top + 10.6
      for mirrored in [false, true] {
        func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: mirrored ? 24 - x : x, y: y) }
        let seam = NSBezierPath()
        seam.lineJoinStyle = .round
        seam.move(to: p(0.1, top + 0.7))
        seam.line(to: p(10.1, fold))
        seam.line(to: p(0.1, bottom + 0.2))
        seam.stroke()
        let eye = NSBezierPath()
        if awake {
          eye.appendOval(in: NSRect(origin: .zero, size: NSSize(width: 3.5, height: 3.5)))
          let center = p(7.7, top + 5.2)
          eye.transform(
            using: AffineTransform(translationByX: center.x - 1.75, byY: center.y - 1.75))
          eye.fill()
        } else {
          eye.lineWidth = 1.2
          eye.lineCapStyle = .round
          eye.move(to: p(7.0, top + 5.5))
          eye.curve(
            to: p(9.9, top + 6.1),
            controlPoint1: p(7.5, top + 6.9), controlPoint2: p(9.0, top + 7.3))
          eye.stroke()
        }
      }
      NSBezierPath.strokeLine(from: NSPoint(x: 10, y: fold), to: NSPoint(x: 14, y: fold))
      context.restoreGraphicsState()
      return true
    }
    image.isTemplate = true
    return image
  }

  // MARK: The menu

  func menuWillOpen(_ menu: NSMenu) {
    menuOpen = true
    chosenStops = [:]
    tick()
    send("opened", [:])
  }

  func menuDidClose(_ menu: NSMenu) {
    menuOpen = false
    liveRows = []
    tick()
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
    let timers = state.timers.sorted { $0.since > $1.since }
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
        live(item, title: timer.title, width: nameWidth(timers.map(\.title))) {
          [weak self] in self?.duration(since: timer.since, seconds: true) ?? ""
        }
        menu.addItem(item)
      }
      let stoppable = timers.filter { $0.canStop && !$0.editing }
      if stoppable.count > 1 { menu.addItem(stopAllRow(stoppable.count)) }
      addKeepAllTime(to: menu)
    }

    var recents = state.recents
    if timers.isEmpty {
      if let due = state.due {
        menu.addItem(row("\(text("dueNow")): \(due.title)…") { [weak self] in
          self?.showWindow()
          self?.choose("view", due.id)
        })
      }
      if !recents.isEmpty {
        let first = recents.removeFirst()
        menu.addItem(startRow(first, title: text("resume").replacingOccurrences(of: "{task}", with: first.title)))
      }
    }
    if !recents.isEmpty {
      menu.addItem(.separator())
      menu.addItem(header(text(
        timers.isEmpty ? "recent" : timers.count == 1 ? "switchTo" : "startAnother")))
      for recent in recents {
        let item = startRow(
          recent, title: recent.title,
          // "Switch To" stops the one timer it switches from.
          from: timers.count == 1 && timers[0].canStop && !timers[0].editing ? timers[0] : nil)
        item.indentationLevel = 1
        menu.addItem(item)
      }
    }

    menu.addItem(.separator())
    let today = NSMenuItem(title: text("today"), action: nil, keyEquivalent: "")
    today.isEnabled = false
    live(today, title: text("today"), width: timers.isEmpty ? 150 : nameWidth(timers.map(\.title)), dimmed: true) {
      [weak self] in self?.todayTotal() ?? ""
    }
    menu.addItem(today)
    menu.addItem(.separator())
    if state.canCreate {
      menu.addItem(row(text("newTask")) { [weak self] in
        self?.showWindow()
        self?.choose("newTask", "")
      })
    }
    menu.addItem(row(text("open")) { [weak self] in self?.showWindow() })
    addQuit(menu)
  }

  private func addTimer(_ timer: RunningTimer, to menu: NSMenu) {
    let head = NSMenuItem(title: timer.title, action: nil, keyEquivalent: "")
    head.isEnabled = false
    live(head, title: timer.title, width: nameWidth([timer.title]), bold: true) { [weak self] in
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

  private func startRow(_ task: Row, title: String, from: RunningTimer? = nil) -> NSMenuItem {
    row(title) { [weak self] in
      var extra: [String: Any] = [:]
      if let from = from {
        extra["stopId"] = from.id
        extra["since"] = Self.ms(from.since)
      }
      self?.choose("start", task.id, extra)
    }
  }

  private func addQuit(_ menu: NSMenu) {
    menu.addItem(.separator())
    let quit = row(text(state.timers.isEmpty ? "quit" : "quitKeepRunning")) {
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

  private func choose(_ method: String, _ id: String, _ extra: [String: Any] = [:]) {
    var arguments = extra
    arguments["id"] = id
    arguments["companyId"] = state.companyId
    send(method, arguments)
  }

  /// A row with a time at its far edge, kept current while the menu is open.
  private func live(
    _ item: NSMenuItem, title: String, width: CGFloat, bold: Bool = false, dimmed: Bool = false,
    _ value: @escaping () -> String
  ) {
    let size = NSFont.menuFont(ofSize: 0).pointSize
    let paragraph = NSMutableParagraphStyle()
    paragraph.baseWritingDirection = state.rtl ? .rightToLeft : .leftToRight
    paragraph.tabStops = [NSTextTab(textAlignment: .left, location: width + 24)]
    let color: NSColor = dimmed ? .secondaryLabelColor : .labelColor
    let update = { [weak self, weak item] in
      guard let self = self, let item = item else { return }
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
    if item != nil { send("opened", [:]) }
  }

  // MARK: Closing the window

  /// Says where the app went, the first time its window is closed.
  func explainClose() {
    let defaults = UserDefaults.standard
    guard !defaults.bool(forKey: Self.hintKey),
      let button = item?.button, button.window != nil
    else { return }
    defaults.set(true, forKey: Self.hintKey)
    let label = NSTextField(wrappingLabelWithString: text("closeHint"))
    label.preferredMaxLayoutWidth = 240
    label.baseWritingDirection = state.rtl ? .rightToLeft : .leftToRight
    label.alignment = .natural
    let view = NSView()
    label.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(label)
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      label.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
      label.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
      label.widthAnchor.constraint(lessThanOrEqualToConstant: 240),
    ])
    let controller = NSViewController()
    controller.view = view
    let popover = NSPopover()
    popover.contentViewController = controller
    popover.behavior = .transient
    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    DispatchQueue.main.asyncAfter(deadline: .now() + 8) { popover.close() }
  }

  // MARK: Words

  private func text(_ key: String) -> String { state.strings[key] ?? "" }

  /// Keeps a time reading left to right inside right-to-left text.
  private func ltr(_ value: String) -> String { state.rtl ? "\u{2066}\(value)\u{2069}" : value }

  private static func ms(_ date: Date) -> Int { Int((date.timeIntervalSince1970 * 1000).rounded()) }

  private func duration(since start: Date, seconds: Bool) -> String {
    Self.format(max(0, Date().timeIntervalSince(start)), seconds: seconds)
  }

  static func format(_ interval: TimeInterval, seconds: Bool) -> String {
    let total = Int(interval)
    let hm = String(format: "%d:%02d", total / 3600, total / 60 % 60)
    return seconds ? hm + String(format: ":%02d", total % 60) : hm
  }

  private func todayTotal() -> String {
    let midnight = Calendar.current.startOfDay(for: Date())
    var total = state.todayStart == midnight ? state.todaySeconds : 0
    for timer in state.timers {
      total += max(0, Date().timeIntervalSince(max(timer.since, midnight)))
    }
    return Self.format(total, seconds: false)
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
    guard let timer = newest(of: state.timers) else { return "" }
    let formatter = DateComponentsFormatter()
    formatter.unitsStyle = .full
    formatter.allowedUnits = [.hour, .minute]
    var calendar = Calendar.current
    calendar.locale = locale
    formatter.calendar = calendar
    return formatter.string(from: max(0, Date().timeIntervalSince(timer.since))) ?? ""
  }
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
