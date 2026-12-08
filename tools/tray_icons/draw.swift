// Draws the tray icon for Windows and Linux (docs/menu-bar-timer.md): the logo, zoomed until
// its envelope spans the circle, with bolder eyes and folds the fewer pixels it
// has. Writes a PNG per mood, taskbar colour and size, for make_icons.sh to
// pack.
import Cocoa
typealias Pt = (CGFloat, CGFloat)
let black = NSColor(white: 0.05, alpha: 1)
let flap: [Pt] = [(100,205.7),(123,214.1),(188,232.3),(281,256.3),(332,267.4),(383,256.3),(476,232.3),(541,214.1),(564,205.7)]
let sides: [[Pt]] = [[(96,234),(253,334.7),(271,347.8),(273.5,353),(96,434)],[(574,234),(412,334.7),(395,347.4),(391.3,353),(574,434)]]
let front: [Pt] = [(104,453.4),(165,423.7),(262,380.8),(307,362.8),(323,357.6),(341,357.6),(357,362.8),(402,380.8),(499,423.7),(565,453.4)]
let visor: [Pt] = [(145,238.5),(182,248),(224.7,262),(275,275.7),(298,283.6),(324,286.6),(344,286.4),(364,283.6),(389,275.7),(438.5,262),(498,248),(520,238.2),(503,251.3),(452,284),(400,317),(377,332.4),(364,338.5),(354,338.5),(335,335.3),(324,335.5),(306,339),(299,338.3),(277,325.3),(264.5,317.5),(211,283.7),(161,251.3)]
func poly(_ p: [Pt]) -> NSBezierPath { let b = NSBezierPath(); b.move(to: NSPoint(x: p[0].0, y: p[0].1)); p.dropFirst().forEach { b.line(to: NSPoint(x: $0.0, y: $0.1)) }; b.close(); return b }
func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: x-r, y: y-r, width: 2*r, height: 2*r)) }

enum Mood: String, CaseIterable { case awake, asleep, wary }
func P(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }
/// The logo, zoomed until its envelope spans the circle. `px` picks the drawing: fewer pixels, fewer and bolder parts.
func icon(_ mood: Mood, dark: Bool, px: Int) {
  let small = px <= 20
  let zoom: CGFloat = small ? 1.78 : 1.52, cy: CGFloat = small ? 306 : 318, stretch: CGFloat = small ? 1.22 : 1.12, seam: CGFloat = small ? 9 : 6, eye: CGFloat = small ? 45 : 41
  let rim: CGFloat = 0.85
  (dark ? NSColor(white: 0.66, alpha: 1) : black).setFill(); disc(8, 8, 8).fill()
  black.setFill(); disc(8, 8, 8 - rim).fill()
  NSGraphicsContext.saveGraphicsState(); disc(8, 8, 8 - rim - (dark ? 0.15 : 0)).addClip()
  let t = NSAffineTransform(); t.translateX(by: 8, yBy: 8); t.scaleX(by: 16/666*zoom, yBy: 16/666*zoom*stretch); t.translateX(by: -335, yBy: -cy); t.concat()
  NSColor.white.setFill()
  // Past the circle's edge, so the envelope has no sides of its own.
  ([[(40,205.7),(100,205.7)] + Array(flap.dropFirst()) + [(630,205.7)], [(40,200)] + [(96,234),(253,334.7),(271,347.8),(273.5,353),(96,434),(40,460)], [(630,200),(574,234),(412,334.7),(395,347.4),(391.3,353),(574,434),(630,460)]] as [[Pt]]).forEach { poly($0).fill() }
  poly(front).fill(); poly(visor).fill()
  black.set()
  for p in [flap, front] + sides { let b = poly(p); b.lineWidth = seam; b.stroke() }
  let v = poly(visor); v.lineWidth = seam*0.4; v.stroke()
  if mood == .asleep { // the flap is down: a plain envelope
    NSColor.white.setFill(); poly([(100,205.7),(564,205.7),(520,238.2),(452,284),(400,317),(364,338.5),(306,339),(264.5,317.5),(211,283.7),(145,238.5)]).fill(); black.set(); let a = NSBezierPath(); a.move(to: P(90, 212)); a.line(to: P(300, 345)); a.curve(to: P(370, 345), controlPoint1: P(320, 356), controlPoint2: P(350, 356)); a.line(to: P(580, 212)); a.lineWidth = 24 + seam; a.stroke()
  } else {
    for x in [246, 424] as [CGFloat] {
      func oval(_ h: CGFloat) { NSBezierPath(ovalIn: NSRect(x: x - eye, y: 290 - h/stretch, width: 2*eye, height: 2*h/stretch)).fill() }
      oval(mood == .wary ? eye*0.5 : eye) } }
  NSGraphicsContext.restoreGraphicsState()
}
func render(_ px: Int, _ m: Mood, dark: Bool, as size: Int? = nil) -> NSBitmapImageRep {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  rep.size = NSSize(width: px, height: px); NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep); let t = NSAffineTransform(); t.translateX(by: 0, yBy: CGFloat(px)); t.scaleX(by: CGFloat(px)/16, yBy: -CGFloat(px)/16); t.concat(); icon(m, dark: dark, px: size ?? px); NSGraphicsContext.restoreGraphicsState(); return rep }

for mood in Mood.allCases { for dark in [true, false] { for px in [16, 20, 24, 32, 40, 48, 64] {
  let file = "\(CommandLine.arguments[1])/\(mood.rawValue)_\(dark ? "dark" : "light")_\(px).png"
  try! render(px, mood, dark: dark).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file)) } } }
