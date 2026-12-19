// README art: places screenshots from `KEFControl --render-preview` on a backdrop, with the popover's rounded
// corners and shadow, optionally under a menu bar with the speaker icon. All sizes in pixels (@2x).
//
//   swiftc -O tools/make-showcase.swift -o build/make-showcase
//   build/make-showcase <out.png> <width> <height> <tahoe|soft|night> [--menubar <iconX>] <shot.png> <x> <y> [<shot.png> <x> <y>]...
import AppKit
import CoreGraphics

let a = CommandLine.arguments
guard a.count >= 8 else {
  FileHandle.standardError.write("usage: make-showcase out.png W H tahoe|soft|night [--menubar iconX] shot.png x y ...\n".data(using: .utf8)!)
  exit(2)
}
let out = a[1], W = Int(a[2])!, H = Int(a[3])!, style = a[4]
var i = 5
var menubarIconX: CGFloat? = nil
if a[i] == "--menubar" { menubarIconX = CGFloat(Double(a[i + 1])!); i += 2 }

let cs = CGColorSpace(name: CGColorSpace.displayP3)!
let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// Top-left origin, like the coordinates we pass in.
ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)
let full = CGRect(x: 0, y: 0, width: W, height: H)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
  CGColor(colorSpace: cs, components: [CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255,
                                       CGFloat(hex & 0xFF) / 255, alpha])!
}
func linear(_ colors: [CGColor], from: CGPoint, to: CGPoint) {
  let g = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: nil)!
  ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
/// A soft glow, like the light blooms in the macOS Tahoe wallpapers.
func blob(_ c: CGColor, at p: CGPoint, radius r: CGFloat) {
  let g = CGGradient(colorsSpace: cs, colors: [c, c.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
  ctx.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: r, options: [])
}

// MARK: backdrop
let w = CGFloat(W), h = CGFloat(H)
switch style {
case "soft":
  linear([color(0xEEF2FB), color(0xF7EEF6)], from: .zero, to: CGPoint(x: w, y: h))
  blob(color(0x9DB8FF, 0.55), at: CGPoint(x: w * 0.15, y: h * 0.2), radius: w * 0.45)
  blob(color(0xF6B6D6, 0.45), at: CGPoint(x: w * 0.9, y: h * 0.85), radius: w * 0.45)
  blob(color(0xB9F0E6, 0.35), at: CGPoint(x: w * 0.75, y: h * 0.05), radius: w * 0.3)
case "night":
  linear([color(0x0E1430), color(0x1B1036)], from: .zero, to: CGPoint(x: w, y: h))
  blob(color(0x2F5BFF, 0.45), at: CGPoint(x: w * 0.2, y: h * 0.9), radius: w * 0.5)
  blob(color(0x9B3CF0, 0.35), at: CGPoint(x: w * 0.85, y: h * 0.15), radius: w * 0.45)
default: // tahoe: deep blue to violet with warm and cool blooms
  linear([color(0x10236B), color(0x3B1C7A), color(0x7A2D73)], from: CGPoint(x: 0, y: 0), to: CGPoint(x: w, y: h))
  blob(color(0x3FA9FF, 0.55), at: CGPoint(x: w * 0.12, y: h * 0.95), radius: w * 0.5)
  blob(color(0xFF8A5B, 0.35), at: CGPoint(x: w * 0.95, y: h * 0.9), radius: w * 0.45)
  blob(color(0xC56BFF, 0.40), at: CGPoint(x: w * 0.7, y: h * 0.1), radius: w * 0.4)
}

// MARK: menu bar (a translucent strip with the speaker symbol, where the menu hangs from)
let barH: CGFloat = 48
if let iconX = menubarIconX {
  ctx.setFillColor(style == "soft" ? color(0xFFFFFF, 0.55) : color(0x000000, 0.22))
  ctx.fill(CGRect(x: 0, y: 0, width: w, height: barH))
  let cfg = NSImage.SymbolConfiguration(pointSize: 30, weight: .regular)
  if let sym = NSImage(systemSymbolName: "hifispeaker.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
    let tinted = NSImage(size: sym.size, flipped: false) { r in
      sym.draw(in: r); (style == "soft" ? NSColor.black : NSColor.white).set(); r.fill(using: .sourceAtop); return true
    }
    var r = CGRect(x: iconX - tinted.size.width / 2, y: (barH - tinted.size.height) / 2, width: tinted.size.width, height: tinted.size.height)
    if let cg = tinted.cgImage(forProposedRect: &r, context: nil, hints: nil) {
      // The bar is drawn in flipped space: flip the symbol back upright.
      ctx.saveGState()
      ctx.translateBy(x: r.minX, y: r.maxY); ctx.scaleBy(x: 1, y: -1)
      // Selected status item: a rounded highlight behind the icon.
      ctx.setFillColor(style == "soft" ? color(0x000000, 0.1) : color(0xFFFFFF, 0.22))
      ctx.addPath(CGPath(roundedRect: CGRect(x: -14, y: -6, width: r.width + 28, height: r.height + 12), cornerWidth: 10, cornerHeight: 10, transform: nil))
      ctx.fillPath()
      ctx.draw(cg, in: CGRect(origin: .zero, size: r.size))
      ctx.restoreGState()
    }
  }
}

/// Drops fully transparent rows at the top and bottom (the renderer can leave a thin empty band).
func trimmed(_ img: CGImage) -> CGImage {
  let w = img.width, h = img.height
  var px = [UInt8](repeating: 0, count: w * h * 4)
  let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
  // Memory row 0 is the image's top row.
  func opaque(_ row: Int) -> Bool { px[(row * w + w / 2) * 4 + 3] > 250 && px[(row * w + 8) * 4 + 3] > 250 }
  var top = 0, bottom = h - 1
  while top < h / 2 && !opaque(top) { top += 1 }
  while bottom > h / 2 && !opaque(bottom) { bottom -= 1 }
  return img.cropping(to: CGRect(x: 0, y: top, width: w, height: bottom - top + 1)) ?? img
}

// MARK: shots
while i + 2 < a.count {
  let path = a[i], x = CGFloat(Double(a[i + 1])!), y = CGFloat(Double(a[i + 2])!)
  i += 3
  guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
        let raw = CGImageSourceCreateImageAtIndex(src, 0, nil) else { print("can't read \(path)"); exit(1) }
  let img = trimmed(raw)
  let r = CGRect(x: x, y: y, width: CGFloat(img.width), height: CGFloat(img.height))
  let shape = CGPath(roundedRect: r, cornerWidth: 32, cornerHeight: 32, transform: nil)
  // Shadow: a wide soft one and a tight contact one, like a macOS window.
  ctx.saveGState()
  ctx.setShadow(offset: CGSize(width: 0, height: 30), blur: 80, color: color(0x000000, 0.35))
  ctx.addPath(shape); ctx.setFillColor(color(0x000000)); ctx.fillPath()
  ctx.restoreGState()
  ctx.saveGState()
  ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 6, color: color(0x000000, 0.25))
  ctx.addPath(shape); ctx.setFillColor(color(0x000000)); ctx.fillPath()
  ctx.restoreGState()
  ctx.saveGState()
  ctx.addPath(shape); ctx.clip()
  // The image is top-down; we're in flipped space.
  ctx.translateBy(x: r.minX, y: r.maxY); ctx.scaleBy(x: 1, y: -1)
  ctx.draw(img, in: CGRect(origin: .zero, size: r.size))
  ctx.restoreGState()
  // Hairline edge, as the system draws around popovers.
  ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 32, cornerHeight: 32, transform: nil))
  ctx.setStrokeColor(color(0xFFFFFF, 0.18)); ctx.setLineWidth(1.5); ctx.strokePath()
}

let cg = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: cg)
rep.size = NSSize(width: W / 2, height: H / 2)   // @2x
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out) (\(W)×\(H))")
