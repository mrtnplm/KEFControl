// Writes AppIcon.icon (Icon Composer format, macOS 26 Liquid Glass) for direction A, "Monitor":
// icon.json plus one SVG per layer, so the system applies its own glass, shadow and appearance treatments.
//   swiftc -O tools/make-liquid-icon.swift -o /tmp/make-liquid-icon && /tmp/make-liquid-icon <dir>/AppIcon.icon
// Compile with: xcrun actool AppIcon.icon --compile <out> --app-icon AppIcon --platform macosx \
//   --minimum-deployment-target 15.0 --output-partial-info-plist <out>/partial.plist
// Geometry matches tools/icon-concepts.swift, scaled from the 824 pt tile to the full 1024 canvas
// (in a .icon the canvas IS the tile; the system masks it).
import Foundation
import SwiftUI

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icon"
let k: CGFloat = 1024.0 / 824.0
func X(_ v: CGFloat) -> CGFloat { (v - 512) * k + 512 }
func f(_ v: CGFloat) -> String { String(format: "%.2f", v) }

/// A continuous-corner rounded rect (the same curve the system uses) as SVG path data.
func squirclePath(_ r: CGRect, _ radius: CGFloat) -> String {
  var d = ""
  Path(roundedRect: r, cornerRadius: radius, style: .continuous).cgPath.applyWithBlock { e in
    let p = e.pointee.points
    switch e.pointee.type {
    case .moveToPoint: d += "M\(f(p[0].x)) \(f(p[0].y))"
    case .addLineToPoint: d += "L\(f(p[0].x)) \(f(p[0].y))"
    case .addQuadCurveToPoint: d += "Q\(f(p[0].x)) \(f(p[0].y)) \(f(p[1].x)) \(f(p[1].y))"
    case .addCurveToPoint: d += "C\(f(p[0].x)) \(f(p[0].y)) \(f(p[1].x)) \(f(p[1].y)) \(f(p[2].x)) \(f(p[2].y))"
    case .closeSubpath: d += "Z"
    @unknown default: break
    }
  }
  return d
}
func svg(_ body: String) -> String {
  "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1024\" height=\"1024\" viewBox=\"0 0 1024 1024\">\n\(body)\n</svg>\n"
}
func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, _ fill: String) -> String {
  "<circle cx=\"\(f(X(cx)))\" cy=\"\(f(X(cy)))\" r=\"\(f(r * k))\" fill=\"\(fill)\"/>"
}

// Cabinet 392 x 572 centred; tweeter and woofer as in conceptA_fg.
let w: CGFloat = 392, h: CGFloat = 572, top = 512 - h / 2
let body = CGRect(x: X(512 - w / 2), y: X(top), width: w * k, height: h * k)
let tw = (y: top + 132, r: CGFloat(58)), wf = (y: top + 362, r: CGFloat(138))

let cabinet = svg("""
<defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFFFFF"/><stop offset="0.45" stop-color="#F1F5FD"/><stop offset="1" stop-color="#D3DDF3"/></linearGradient></defs>
<path d="\(squirclePath(body, 88 * k))" fill="url(#g)"/>
""")
// Surround and cone: one dark layer, kept flat so the glass above it does the shading.
func recess(_ y: CGFloat, _ r: CGFloat, _ id: String) -> String {
  """
  <radialGradient id="\(id)" gradientUnits="userSpaceOnUse" cx="\(f(X(512)))" cy="\(f(X(y)))" r="\(f(r * 0.8 * k))"><stop offset="0" stop-color="#3A55B8"/><stop offset="0.55" stop-color="#1B2A6E"/><stop offset="1" stop-color="#0C1440"/></radialGradient>
  \(circle(512, y, r, "#101A45"))
  \(circle(512, y, r * 0.8, "url(#\(id))"))
  """
}
let drivers = svg(recess(tw.y, tw.r, "t") + "\n" + recess(wf.y, wf.r, "w"))
let caps = svg("""
<defs><linearGradient id="c" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#79A9FF"/><stop offset="1" stop-color="#2A56E0"/></linearGradient></defs>
\(circle(512, tw.y, tw.r * 0.42, "url(#c)"))
\(circle(512, wf.y, wf.r * 0.36, "url(#c)"))
""")

// Groups are listed front to back. Cabinet and caps are glass; the dark recess is plain.
let json = """
{
  "fill-specializations" : [
    { "value" : { "linear-gradient" : [ "srgb:0.29804,0.58039,1.00000,1.00000", "srgb:0.10588,0.18431,0.65882,1.00000" ] } },
    { "appearance" : "dark", "value" : { "linear-gradient" : [ "srgb:0.17255,0.19216,0.25882,1.00000", "srgb:0.03529,0.03922,0.06275,1.00000" ] } }
  ],
  "groups" : [
    {
      "name" : "Caps",
      "layers" : [ { "glass" : true, "image-name" : "caps.svg", "name" : "caps" } ],
      "shadow" : { "kind" : "neutral", "opacity" : 0.5 },
      "specular" : true,
      "translucency" : { "enabled" : false, "value" : 0.5 }
    },
    {
      "name" : "Drivers",
      "layers" : [ { "glass" : false, "image-name" : "drivers.svg", "name" : "drivers" } ],
      "shadow" : { "kind" : "none", "opacity" : 0.5 },
      "specular" : false,
      "translucency" : { "enabled" : false, "value" : 0.5 }
    },
    {
      "name" : "Cabinet",
      "layers" : [ { "glass" : true, "image-name" : "cabinet.svg", "name" : "cabinet" } ],
      "shadow" : { "kind" : "neutral", "opacity" : 0.6 },
      "specular" : true,
      "translucency" : { "enabled" : true, "value" : 0.2 }
    }
  ],
  "supported-platforms" : { "squares" : [ "macOS" ] }
}

"""
let fm = FileManager.default
try? fm.removeItem(atPath: out)
try! fm.createDirectory(atPath: out + "/Assets", withIntermediateDirectories: true)
try! json.write(toFile: out + "/icon.json", atomically: true, encoding: .utf8)
for (name, s) in [("cabinet.svg", cabinet), ("drivers.svg", drivers), ("caps.svg", caps)] {
  try! s.write(toFile: out + "/Assets/" + name, atomically: true, encoding: .utf8)
}
print("wrote \(out)")
