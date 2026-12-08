import Cocoa

/// The box under the menu bar's icon that asks what to time
/// (docs/menu-bar-timer.md). A panel that takes the keyboard without bringing
/// the app forward, so whatever the user was doing stays in front.
final class NinjaTaskPrompt: NSObject, NSTextFieldDelegate, NSWindowDelegate {
  private final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
  }

  private var panel: Panel?
  private var answer: ((String) -> Void)?

  func show(
    under icon: NSRect, question: String, note: String, rtl: Bool,
    answer: @escaping (String) -> Void
  ) {
    close()
    let (view, field) = Self.content(question: question, note: note, rtl: rtl)
    field.delegate = self
    let panel = Panel(
      contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    panel.contentView = view
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .popUpMenu
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.delegate = self
    panel.setAccessibilityTitle(question)

    let size = view.frame.size
    let center = NSPoint(x: icon.midX, y: icon.midY)
    let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
    let room = (screen?.visibleFrame ?? icon).insetBy(dx: 8, dy: 0)
    panel.setFrameOrigin(
      NSPoint(
        x: max(room.minX, min(icon.midX - size.width / 2, room.maxX - size.width)),
        y: min(icon.minY, room.maxY) - size.height - 6))
    self.panel = panel
    self.answer = answer
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(field)
  }

  func close() {
    guard let panel = panel else { return }
    self.panel = nil
    answer = nil
    panel.delegate = nil
    panel.close()
  }

  /// A click anywhere else.
  func windowDidResignKey(_ notification: Notification) { close() }

  func control(
    _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
  ) -> Bool {
    switch selector {
    case #selector(NSResponder.insertNewline(_:)):
      let name = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
      let answer = self.answer
      close()
      answer?(name)
      return true
    case #selector(NSResponder.cancelOperation(_:)):
      close()
      return true
    default:
      return false
    }
  }

  static func content(question: String, note: String, rtl: Bool) -> (NSView, NSTextField) {
    let width: CGFloat = 340
    let height: CGFloat = note.isEmpty ? 52 : 72
    let view = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    view.material = .popover
    view.state = .active
    view.wantsLayer = true
    view.layer?.cornerRadius = 12
    view.layer?.masksToBounds = true

    func place(_ label: NSTextField, _ frame: NSRect) {
      var frame = frame
      if rtl { frame.origin.x = width - frame.maxX }
      label.frame = frame
      view.addSubview(label)
    }
    let direction: NSWritingDirection = rtl ? .rightToLeft : .leftToRight
    let line = height - 38

    let field = NSTextField(frame: .zero)
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = .systemFont(ofSize: 16)
    field.placeholderString = question
    field.setAccessibilityLabel(question)
    field.alignment = rtl ? .right : .left
    field.baseWritingDirection = direction
    field.usesSingleLineMode = true
    field.lineBreakMode = .byTruncatingTail
    (field.cell as? NSTextFieldCell)?.isScrollable = true
    place(field, NSRect(x: 16, y: line, width: width - 62, height: 24))

    let key = NSTextField(labelWithString: "↩")
    key.font = .systemFont(ofSize: 14)
    key.textColor = .tertiaryLabelColor
    key.alignment = .center
    key.setAccessibilityElement(false)
    place(key, NSRect(x: width - 40, y: line + 1, width: 24, height: 20))

    if !note.isEmpty {
      let label = NSTextField(labelWithString: note)
      label.font = .systemFont(ofSize: 11)
      label.textColor = .secondaryLabelColor
      label.alignment = rtl ? .right : .left
      label.baseWritingDirection = direction
      label.lineBreakMode = .byTruncatingTail
      place(label, NSRect(x: 16, y: 14, width: width - 32, height: 15))
    }
    return (view, field)
  }
}
