// Draws the DMG window background (660×400 pt) at 1× and 2×.
// Usage: make-dmg-background <out-dir>   -> background.png, background@2x.png
//
// The base is a medium blue on purpose: Finder draws icon names in white (dark mode) or
// black (light mode) and can't be told otherwise, and both read on this tone.
// Icon centres used by scripts/dmg-settings.py: app (170, 205), Applications (490, 205).
import AppKit

let size = NSSize(width: 660, height: 400)

func draw(scale: CGFloat, to url: URL) {
  let px = NSSize(width: size.width * scale, height: size.height * scale)
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(px.width), pixelsHigh: Int(px.height),
                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  rep.size = size   // 1 pt = scale px
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let rect = NSRect(origin: .zero, size: size)
  func c(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
  }

  // Base: diagonal blue gradient, same family as the app icon.
  NSGradient(colors: [c(70, 112, 196), c(64, 100, 180), c(52, 82, 156)])!.draw(in: rect, angle: -70)
  // Soft light from the top, and a gentle vignette at the bottom.
  NSGradient(colors: [c(255, 255, 255, 0), c(255, 255, 255, 0.14)])!.draw(in: NSRect(x: 0, y: 200, width: 660, height: 200), angle: 90)
  NSGradient(colors: [c(10, 20, 50, 0), c(10, 20, 50, 0.22)])!.draw(in: NSRect(x: 0, y: 0, width: 660, height: 90), angle: -90)

  // Faint concentric rings behind each icon: a speaker-cone echo.
  for (x, alpha) in [(170.0, 0.09), (490.0, 0.05)] {
    for (i, r) in [74.0, 96.0].enumerated() {
      let ring = NSBezierPath(ovalIn: NSRect(x: x - r, y: 195 - r, width: r * 2, height: r * 2))
      c(255, 255, 255, alpha / Double(i + 1)).setStroke(); ring.lineWidth = 1; ring.stroke()
    }
  }

  // Arrow from the app to Applications: dotted shaft with a rounded head.
  let y: CGFloat = 195
  let shaft = NSBezierPath()
  shaft.move(to: NSPoint(x: 262, y: y)); shaft.line(to: NSPoint(x: 384, y: y))
  shaft.lineWidth = 5; shaft.lineCapStyle = .round
  shaft.setLineDash([0.01, 13], count: 2, phase: 0)
  c(255, 255, 255, 0.85).setStroke(); shaft.stroke()
  let head = NSBezierPath()
  head.move(to: NSPoint(x: 384, y: y + 13)); head.line(to: NSPoint(x: 400, y: y)); head.line(to: NSPoint(x: 384, y: y - 13))
  head.lineWidth = 5; head.lineCapStyle = .round; head.lineJoinStyle = .round
  head.stroke()

  // Title and hint.
  let para = NSMutableParagraphStyle(); para.alignment = .center
  let shadow = NSShadow(); shadow.shadowColor = c(0, 10, 40, 0.25); shadow.shadowOffset = NSSize(width: 0, height: -1); shadow.shadowBlurRadius = 3
  NSAttributedString(string: "Install KEFControl", attributes: [
    .font: NSFont.systemFont(ofSize: 22, weight: .semibold), .foregroundColor: NSColor.white,
    .paragraphStyle: para, .shadow: shadow,
  ]).draw(in: NSRect(x: 0, y: 328, width: 660, height: 32))
  NSAttributedString(string: "Drag the app onto the Applications folder", attributes: [
    .font: NSFont.systemFont(ofSize: 13, weight: .regular), .foregroundColor: c(255, 255, 255, 0.78),
    .paragraphStyle: para,
  ]).draw(in: NSRect(x: 0, y: 306, width: 660, height: 20))
  NSAttributedString(string: "Then open it from Applications · it lives in the menu bar", attributes: [
    .font: NSFont.systemFont(ofSize: 11.5, weight: .regular), .foregroundColor: c(255, 255, 255, 0.62),
    .paragraphStyle: para,
  ]).draw(in: NSRect(x: 0, y: 30, width: 660, height: 18))

  NSGraphicsContext.restoreGraphicsState()
  try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
draw(scale: 1, to: out.appendingPathComponent("background.png"))
draw(scale: 2, to: out.appendingPathComponent("background@2x.png"))
