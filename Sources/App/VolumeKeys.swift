// Opt-in (Settings → Speaker → Volume keys): while the KEF is the Mac's output, the keyboard's volume and
// mute keys set the speaker's own volume, with the small volume bar under the menu bar icon. The Mac's
// own level stays where it is. Any other output (a headset, AirPlay) keeps the keys as usual.
// Needs Accessibility permission (a keyboard event tap); macOS asks once, and it sticks to the signature.
import AppKit
import ApplicationServices

enum VolumeKeys {
  private static var tap: CFMachPort?
  private static var source: CFRunLoopSource?
  private static var waitTimer: Timer?

  static var enabled: Bool { prefs.bool(forKey: "volumeKeys") }
  static var trusted: Bool { AXIsProcessTrusted() }

  /// From startup and the Settings switch.
  static func apply(prompt: Bool = false) {
    guard enabled else { stop(); return }
    if trusted { start(); return }
    if prompt {
      // System Settings opens on Accessibility with KEFControl listed; we start as soon as it's allowed.
      let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
      _ = AXIsProcessTrustedWithOptions(opts)
      log("volume keys: asked for Accessibility permission")
    }
    waitForTrust()
  }

  private static func waitForTrust() {
    waitTimer?.invalidate()
    var left = 120
    waitTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { t in
      left -= 1
      if trusted { t.invalidate(); waitTimer = nil; if enabled { start() } }
      else if left <= 0 || !enabled { t.invalidate(); waitTimer = nil }
    }
  }

  private static func start() {
    guard tap == nil else { return }
    let mask = CGEventMask(1 << 14)   // NX_SYSDEFINED: media and volume keys
    guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                    eventsOfInterest: mask, callback: { _, type, event, _ in
      if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = VolumeKeys.tap { CGEvent.tapEnable(tap: t, enable: true) }
        return Unmanaged.passUnretained(event)
      }
      return VolumeKeys.handle(event) ? nil : Unmanaged.passUnretained(event)
    }, userInfo: nil) else { log("volume keys: event tap refused"); return }
    tap = t
    source = CFMachPortCreateRunLoopSource(nil, t, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: t, enable: true)
    log("volume keys: on")
  }

  static func stop() {
    waitTimer?.invalidate(); waitTimer = nil
    guard let t = tap else { return }
    CGEvent.tapEnable(tap: t, enable: false)
    if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
    tap = nil; source = nil
    log("volume keys: off")
  }

  /// true = ours (swallowed). Runs on the main run loop; must stay quick.
  private static func handle(_ cg: CGEvent) -> Bool {
    guard let e = NSEvent(cgEvent: cg), e.subtype.rawValue == 8 else { return false }   // aux control buttons
    let code = (e.data1 & 0xFFFF0000) >> 16
    let flags = e.data1 & 0xFFFF
    let down = ((flags & 0xFF00) >> 8) == 0xA
    guard [0, 1, 7].contains(code) else { return false }   // sound up, sound down, mute
    guard let device = findDevice(), device == defaultOutput() else { return false }   // not our output: the Mac's keys
    return MainActor.assumeIsolated {
      guard let mb = menuBar, mb.volumeKeysApply() else { return false }
      if down {
        // ⌥⇧ for fine steps, as with the Mac's own volume.
        let fine = e.modifierFlags.contains(.option) && e.modifierFlags.contains(.shift)
        switch code {
        case 0: mb.keyVolume(fine ? 1 : 2)
        case 1: mb.keyVolume(fine ? -1 : -2)
        default: mb.keyMute()
        }
      }
      return true
    }
  }
}
