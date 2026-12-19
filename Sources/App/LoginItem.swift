// Open at login, and the offer to move the app to Applications.
import AppKit
import CommonCrypto
import ServiceManagement
import CoreAudio
import CryptoKit
import SwiftUI
import WidgetKit

// MARK: open at login
/// A hand-made LaunchAgent (the developer's setup) also keeps the app running; then the login item stays off.
let launchAgentInstalled = prefs.string(forKey: "previewName") == nil && FileManager.default.fileExists(atPath: FileManager.default.homeDirectoryForCurrentUser
  .appendingPathComponent("Library/LaunchAgents/com.mrtnplm.kefcontrol.plist").path)

/// Downloaded copies run from Downloads (or a randomized read-only path). Offer to move into
/// /Applications, relaunch from there and quit this copy.
/// Returns true when a moved copy is being launched: this process then does nothing more and quits.
@MainActor func offerMoveToApplications() -> Bool {
  let path = Bundle.main.bundlePath
  guard path.hasSuffix(".app"), !isInApplications, !prefs.bool(forKey: "skipMoveOffer") else { return false }
  let a = NSAlert()
  a.messageText = "Move KEFControl to Applications?"
  a.informativeText = "It lives in the menu bar (no Dock icon) and opens at login, so it should sit in your Applications folder."
  a.addButton(withTitle: "Move to Applications"); a.addButton(withTitle: "Not now")
  a.showsSuppressionButton = true
  NSApp.activate()
  let r = a.runModal()
  if a.suppressionButton?.state == .on { prefs.set(true, forKey: "skipMoveOffer") }
  guard r == .alertFirstButtonReturn else { return false }
  let dest = URL(fileURLWithPath: "/Applications/KEFControl.app"), fm = FileManager.default
  do {
    // Copy next to the target first, then swap it in: a failed copy never costs an existing install.
    let temp = URL(fileURLWithPath: "/Applications/.KEFControl-\(UUID().uuidString).app")
    try fm.copyItem(at: URL(fileURLWithPath: path), to: temp)
    if fm.fileExists(atPath: dest.path) { _ = try fm.replaceItemAt(dest, withItemAt: temp) }
    else { try fm.moveItem(at: temp, to: dest) }
    try? fm.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)   // fails if translocated; fine
    log("moved to \(dest.path)")
  } catch {
    let e = NSAlert(); e.messageText = "Couldn't move KEFControl"; e.informativeText = "Drag it into Applications yourself.\n\n\(error.localizedDescription)"; e.runModal()
    return false
  }
  let cfg = NSWorkspace.OpenConfiguration(); cfg.createsNewApplicationInstance = true
  NSWorkspace.shared.openApplication(at: dest, configuration: cfg) { _, error in
    DispatchQueue.main.async {
      if let error {
        let e = NSAlert(); e.messageText = "KEFControl was moved but couldn't open"
        e.informativeText = "Open it from your Applications folder.\n\n\(error.localizedDescription)"; e.runModal()
      }
      exit(0)
    }
  }
  return true
}

/// Running from /Applications or ~/Applications (not Downloads, a disk image or a translocated copy).
var isInApplications: Bool {
  let path = Bundle.main.bundlePath
  return path.hasPrefix("/Applications/")
    || path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path + "/")
}

/// First launch of a downloaded copy: register as a login item once, so it is there after a restart.
func setUpLoginItem() {
  // Only from Applications: a login item for a copy in Downloads or the Trash would break on the next move.
  guard !launchAgentInstalled, !prefs.bool(forKey: "loginItemOffered"), isInApplications else { return }
  prefs.set(true, forKey: "loginItemOffered")
  do { try SMAppService.mainApp.register(); log("registered as login item") }
  catch { log("login item: \(error.localizedDescription)") }
}

/// Content fades in after it appears (the frame is already final, so nothing jumps).
