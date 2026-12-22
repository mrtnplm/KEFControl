// Dev only: render every screen to PNG (KEFControl --render-preview DIR). Touches nothing.
import AppKit
import CommonCrypto
import ServiceManagement
import CoreAudio
import CryptoKit
import SwiftUI
import WidgetKit

// MARK: dev: render the views to PNGs (KEFControl --render-preview DIR); touches nothing
/// Borderless, but key: controls render active (accent switches and buttons), as in the real popover.
final class PreviewWindow: NSWindow {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
}

@MainActor
func renderPreviews(to dir: String) {
  let model = SpeakerModel(), discovery = Discovery()
  func shot(_ view: some View, _ file: String, dark: Bool) async {
    let v = NSHostingView(rootView: view.padding(12).frame(width: 340).background(Color(nsColor: .windowBackgroundColor)))
    let w = PreviewWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    v.wantsLayer = true
    v.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    w.contentView = v; v.layoutSubtreeIfNeeded(); w.setContentSize(v.fittingSize)
    // Far off screen: key and active without showing up on the user's desktop.
    w.setFrameOrigin(NSPoint(x: -20000, y: -20000))
    NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
    try? await Task.sleep(nanoseconds: 500_000_000)
    v.layoutSubtreeIfNeeded(); w.setContentSize(v.fittingSize); v.setFrameSize(v.fittingSize)
    try? await Task.sleep(nanoseconds: 200_000_000)
    v.layoutSubtreeIfNeeded(); v.setFrameSize(v.fittingSize)   // exactly the content: no empty band at an edge
    // Always @2x (README art), whatever screen this Mac has right now.
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(v.bounds.width * 2), pixelsHigh: Int(v.bounds.height * 2),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = v.bounds.size
    v.cacheDisplay(in: v.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(file))
    w.orderOut(nil)
  }
  Task {
    for _ in 0..<6 { await model.refresh(); if model.reachable { break }; try? await Task.sleep(nanoseconds: 2_000_000_000) }
    if let n = prefs.string(forKey: "previewName") { model.name = n }
    // README art looks the same wherever it's rendered: away from the desk there's no USB device to read.
    if model.format == nil { model.format = "48 kHz · 24-bit" }
    model.muted = false   // README screenshots: -previewName "KEF LSX II"
    discovery.scan()
    try? await Task.sleep(nanoseconds: 6_500_000_000)
    model.activity = [ActivityItem(text: "Turned on when you unlocked", symbol: "lock.open", date: Date().addingTimeInterval(-300))]
    await shot(MainView(model: model, discovery: discovery, previewTips: false) {}, "main-light.png", dark: false)
    await shot(MainView(model: model, discovery: discovery, previewTips: true) {}, "main-tips.png", dark: false)
    for (t, suffix) in [(SettingsTab.speaker, ""), (.behaviour, "-behaviour"), (.about, "-about")] {
      await shot(SettingsView(model: model, discovery: discovery, previewTab: t) {}, "settings\(suffix)-light.png", dark: false)
      await shot(SettingsView(model: model, discovery: discovery, previewTab: t) {}, "settings\(suffix)-dark.png", dark: true)
    }
    await shot(MainView(model: model, discovery: discovery, previewTips: false) {}, "main-dark.png", dark: true)
    if let t = model.tune {
      await shot(SoundCard(tune: t, onChange: { _ in }, previewExpanded: true), "tune-open.png", dark: false)
      await shot(SoundCard(tune: t, onChange: { _ in }, previewExpanded: true), "tune-open-dark.png", dark: true)
      var stand = t; stand.deskMode = false; stand.wallMode = false; stand.bass = "standard"; stand.treble = 0
      await shot(SoundCard(tune: stand, onChange: { _ in }, previewExpanded: true), "tune-stand.png", dark: false)
    }
    model.source = "standby"; model.handedOff = true; model.handoffTarget = "AirPods Pro"
    let onActivity = model.activity
    let off = activityText(on: false, why: "output -> AirPods Pro")
    model.activity = [ActivityItem(text: off.text, symbol: off.symbol, date: Date().addingTimeInterval(-120))]
    await shot(MainView(model: model, discovery: discovery, previewTips: false) {}, "standby-light.png", dark: false)
    model.activity = onActivity
    // The update card, in each state (release notes from the changelog's 1.3 section).
    let um = Updates.shared.model
    let md = (try? String(contentsOfFile: "CHANGELOG.md", encoding: .utf8))?.components(separatedBy: "\n## ").dropFirst().first ?? ""
    um.version = "1.4"; um.notes = ReleaseNote.parse(md); um.size = 2_571_025
    for (phase, file, dark, open) in [(UpdateModel.Phase.askPermission, "update-ask.png", false, false),
                                      (.available, "update-available.png", false, false),
                                      (.available, "update-notes-dark.png", true, true),
                                      (.downloading, "update-downloading.png", false, false),
                                      (.verifying, "update-verifying.png", false, false),
                                      (.ready, "update-ready.png", false, false),
                                      (.ready, "update-ready-dark.png", true, false),
                                      (.failed("The update couldn't be verified."), "update-failed.png", false, false)] {
      um.phase = phase; um.received = 1_034_000
      await shot(UpdateCard(m: um, notesOpen: open), file, dark: dark)
    }
    um.phase = .available
    await shot(MainView(model: model, discovery: discovery, previewTips: false) {}, "main-update.png", dark: false)
    um.phase = .upToDate; um.lastChecked = Date()
    await shot(UpdatesSettings(m: um), "settings-updates.png", dark: false)
    um.phase = .available
    await shot(SettingsView(model: model, discovery: discovery, previewTab: .behaviour) {}, "settings-badge.png", dark: false)
    um.phase = .idle
    // The menu bar icon, plain and badged, on a light and a dark bar (4×).
    for (name, appearance, bar) in [("menubar-light.png", NSAppearance.Name.aqua, NSColor(white: 0.93, alpha: 1)),
                                    ("menubar-dark.png", .darkAqua, NSColor(white: 0.17, alpha: 1))] {
      let scale: CGFloat = 4, w: CGFloat = 90, h: CGFloat = 24
      let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w * scale), pixelsHigh: Int(h * scale), bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
      rep.size = NSSize(width: w, height: h)
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
      NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
        bar.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        for (i, sym) in ["hifispeaker.fill", "hifispeaker.fill", "hifispeaker"].enumerated() {
          let base = NSImage(systemSymbolName: sym, accessibilityDescription: nil)!.withSymbolConfiguration(cfg)!
          let im = badgedStatusImage(base, dot: i > 0)   // first: as it looks today, without an update
          let x = 8 + CGFloat(i) * 28
          im.draw(in: NSRect(x: x, y: (h - im.size.height) / 2, width: im.size.width, height: im.size.height))
        }
      }
      NSGraphicsContext.restoreGraphicsState()
      try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }
    // First run: the speakers found on the network, right in the menu.
    model.handedOff = false
    discovery.speakers = [FoundSpeaker(host: "preview-1", label: "Living Room", model: "LSX II"),
                          FoundSpeaker(host: "preview-2", label: "Studio", model: "LS50 Wireless II")]
    let realName = model.name; model.name = "KEF speaker"   // what a fresh install shows
    await shot(MainView(model: model, discovery: discovery, previewTips: false, previewSetup: true) {}, "setup-light.png", dark: false)
    await shot(MainView(model: model, discovery: discovery, previewTips: false, previewSetup: true) {}, "setup-dark.png", dark: true)
    model.name = realName
    model.away = true
    await shot(MainView(model: model, discovery: discovery, previewTips: false) {}, "away-light.png", dark: false)
    model.away = false
    exit(0)
  }
}
