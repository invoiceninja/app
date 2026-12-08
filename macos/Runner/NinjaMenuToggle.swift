import Cocoa

/// A menu row that is ticked and unticked with the menu left open, which a
/// menu's own rows can't be: a click on one always closes it.
final class NinjaMenuToggle: NSView {
  var isOn = false { didSet { update() } }
  var isEnabled = true {
    didSet {
      enclosingMenuItem?.isEnabled = isEnabled
      update()
    }
  }
  fileprivate var isHighlighted = false { didSet { update() } }

  private let title: String
  private let rtl: Bool
  private let onToggle: () -> Void
  private let selection = NSVisualEffectView()
  private let label: NSTextField
  private let tick = NSImageView()

  init(title: String, rtl: Bool, onToggle: @escaping () -> Void) {
    self.title = title
    self.rtl = rtl
    self.onToggle = onToggle
    label = NSTextField(labelWithString: title)
    label.font = NSFont.menuFont(ofSize: 0)
    label.alignment = rtl ? .right : .left
    let width = ceil(label.intrinsicContentSize.width) + Self.lead + Self.trail
    super.init(frame: NSRect(x: 0, y: 0, width: max(150, width), height: Self.rowHeight))
    autoresizingMask = .width
    selection.material = .selection
    selection.state = .active
    selection.isEmphasized = true
    selection.wantsLayer = true
    selection.layer?.cornerRadius = Self.radius
    selection.isHidden = true
    tick.image = NSImage(named: NSImage.menuOnStateTemplateName)
    if #available(macOS 11.0, *) {
      tick.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
    }
    tick.imageScaling = .scaleNone
    [selection, tick, label].forEach(addSubview)
    update()
  }

  required init?(coder: NSCoder) { fatalError("not from a nib") }

  // A menu's own measurements, which it doesn't share.
  private static var isRounded: Bool {
    if #available(macOS 11.0, *) { return true }
    return false
  }
  private static var isLarge: Bool {
    if #available(macOS 26.0, *) { return true }
    return false
  }
  private static var rowHeight: CGFloat { isLarge ? 24 : isRounded ? 22 : 19 }
  private static var inset: CGFloat { isRounded ? 5 : 0 }
  private static var radius: CGFloat { isLarge ? 8 : isRounded ? 4 : 0 }
  private static let lead: CGFloat = 25
  private static let trail: CGFloat = 20

  override func layout() {
    super.layout()
    selection.frame = bounds.insetBy(dx: Self.inset, dy: 0)
    let height = label.intrinsicContentSize.height
    label.frame = NSRect(
      x: rtl ? Self.inset : Self.lead, y: (bounds.height - height) / 2,
      width: bounds.width - Self.lead - Self.inset, height: height)
    tick.frame = NSRect(
      x: rtl ? bounds.width - Self.lead : Self.inset + 2, y: 0,
      width: Self.lead - Self.inset - 2, height: bounds.height)
  }

  private func update() {
    let lit = isHighlighted && isEnabled
    selection.isHidden = !lit
    tick.isHidden = !isOn
    let color: NSColor =
      !isEnabled ? .disabledControlTextColor : lit ? .selectedMenuItemTextColor : .labelColor
    label.textColor = color
    if #available(macOS 10.14, *) { tick.contentTintColor = color }
  }

  private func toggle() {
    guard isEnabled else { return }
    // At once; what Dart answers is the same.
    isOn.toggle()
    onToggle()
    NSAccessibility.post(element: self, notification: .valueChanged)
  }

  override func mouseUp(with event: NSEvent) {
    if bounds.contains(convert(event.locationInWindow, from: nil)) { toggle() }
  }

  // All of it, the label too.
  override func hitTest(_ point: NSPoint) -> NSView? {
    super.hitTest(point) == nil ? nil : self
  }

  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
  override func accessibilityLabel() -> String? { title }
  override func accessibilityValue() -> Any? { isOn ? 1 : 0 }
  override func isAccessibilityEnabled() -> Bool { isEnabled }
  override func accessibilityPerformPress() -> Bool {
    toggle()
    return isEnabled
  }
}

/// The delegate of a menu of [NinjaMenuToggle]s.
final class NinjaToggleMenu: NSObject, NSMenuDelegate {
  private(set) var isOpen = false

  func menuWillOpen(_ menu: NSMenu) { isOpen = true }

  func menuDidClose(_ menu: NSMenu) {
    isOpen = false
    light(nil, in: menu)
  }

  func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) { light(item, in: menu) }

  private func light(_ item: NSMenuItem?, in menu: NSMenu) {
    for other in menu.items { (other.view as? NinjaMenuToggle)?.isHighlighted = other === item }
  }
}
