// Renders the KEFControl app icon (speaker glyph on a deep blue squircle) into an .iconset.
import AppKit
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
func render(_ px: Int) -> Data {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let s = CGFloat(px), inset = s * 0.1, r = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
  let path = NSBezierPath(roundedRect: r, xRadius: r.width * 0.225, yRadius: r.width * 0.225)
  NSGradient(starting: NSColor(red: 0.25, green: 0.47, blue: 1.0, alpha: 1), ending: NSColor(red: 0.12, green: 0.16, blue: 0.55, alpha: 1))!.draw(in: path, angle: -90)
  let cfg = NSImage.SymbolConfiguration(pointSize: s * 0.44, weight: .medium).applying(.init(paletteColors: [.white]))
  if let g = NSImage(systemSymbolName: "hifispeaker", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
    let gs = g.size
    g.draw(in: NSRect(x: (s - gs.width) / 2, y: (s - gs.height) / 2, width: gs.width, height: gs.height))
  }
  NSGraphicsContext.restoreGraphicsState()
  return rep.representation(using: .png, properties: [:])!
}
for (pt, scale) in [(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)] {
  let name = scale == 1 ? "icon_\(pt)x\(pt).png" : "icon_\(pt)x\(pt)@2x.png"
  try! render(pt * scale).write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
}
