// Recovery for the speaker's USB chip coming up in its firmware-update mode.
//
// The LSX II's USB input is a Savitech "Bravo HD" chip (vendor 0x262A). Now and then (seen after a
// monitor's KVM switch handed its USB hub back to this Mac) the chip starts its loader instead of
// its audio firmware: the Mac sees a USB device named "Bravo HD FW Update", no "LSX II" audio
// device, and nothing to play to. The speaker's source is still "usb", so asking for usb again
// does nothing. Other Savitech products (Klipsch The Fives, Razer Seiren Elite, ddHiFi dongles)
// show the same name when stuck.
//
// The chip loses power in standby (the USB device vanishes and returns ~3 s after power-on), so a
// standby, a pause and usb again restarts it. At most two tries per episode, spaced apart; after
// that, one note asking to replug the USB cable. An episode ends when the KEF audio device shows
// up or this Mac stops using the speaker.
import AppKit
import IOKit

private let maxTries = 2
/// The loader must stay up this long before we act (a normal start may show it for a moment).
private let stuckFor: TimeInterval = 4
/// Gap between tries: the restart itself takes ~3 s plus enumeration.
private let retryGap: TimeInterval = 20

private var tries = 0
private var running = false
private var lastTry: Date?
private var stuckSince: Date?
private var gaveUp = false
private var recheck: DispatchWorkItem?
private var lastSkip = ""

/// The stuck chip, described for the log, or nil. In KVM mode only one behind the desk hub counts (so
/// another Savitech gadget stuck elsewhere is left alone). Outside KVM mode the learned hub may be stale
/// (the KEF moved to another port), so it isn't required; findDevice() == nil and the source check guard it.
func stuckKEFChip() -> String? {
  var found: String?
  forEachUSBDevice { d in
    let product = usbString(d, "USB Product Name") ?? ""
    let vid = usbInt(d, "idVendor") ?? 0
    guard isStuckLoader(product: product, vendorID: vid) else { return true }
    if kvmActive && parentChain(d).joined(separator: ">") != kvmHub { return true }
    let pid = usbInt(d, "idProduct") ?? 0, bcd = usbInt(d, "bcdDevice") ?? 0
    found = "\(product) [\(String(format: "%04x:%04x", vid, pid)) bcd \(String(format: "%04x", bcd))]"
    return false
  }
  return found
}

/// A restart of ours is running or just ran: its standby isn't the speaker's own.
func usbRestartRecent() -> Bool { running || lastTry.map { Date().timeIntervalSince($0) < 30 } ?? false }

/// The KEF audio device is here (or we're not using the speaker): the episode is over.
func usbChipHealthy() {
  if tries > 0 && findDevice() != nil {
    log("speaker USB recovered after \(tries) restart\(tries == 1 ? "" : "s")")
    noteActivity("Repaired the speaker's USB connection", symbol: "wrench.and.screwdriver")
  }
  tries = 0; gaveUp = false; stuckSince = nil; lastTry = nil; lastSkip = ""
  recheck?.cancel(); recheck = nil
}

/// Look for the stuck chip and restart it if needed. Main thread; called after USB changes settle
/// and on the 10 s poll.
func checkStuckUSB(_ why: String) {
  guard !previewMode, autoPower else { return }
  guard active, findDevice() == nil else { usbChipHealthy(); return }
  guard !running else { return }
  guard let chip = stuckKEFChip() else { stuckSince = nil; return }

  let now = Date()
  let since = stuckSince ?? now
  stuckSince = since
  if now.timeIntervalSince(since) < stuckFor {
    // Look again once it has had time to start normally.
    if recheck == nil {
      let w = DispatchWorkItem { recheck = nil; checkStuckUSB("recheck") }
      recheck = w
      DispatchQueue.main.asyncAfter(deadline: .now() + stuckFor + 0.5, execute: w)
    }
    return
  }
  if let lastTry, now.timeIntervalSince(lastTry) < retryGap { return }

  guard tries < maxTries else {
    if !gaveUp { gaveUp = true; log("speaker USB still in update mode after \(maxTries) restarts: asking to replug"); askToReplug() }
    return
  }
  tries += 1; running = true; lastTry = now
  if lastSkip.isEmpty { log("speaker USB came up in update mode: \(chip) (\(why)); restarting it, try \(tries) of \(maxTries)") }
  let gen = currentPowerGen()
  // The read goes on a global queue and the restart is two separate apiQueue steps, so an unlock's or
  // a lock's power change never waits behind our 3 s pause. Each step checks the power gen.
  func finish() { DispatchQueue.main.async { running = false; lastTry = Date(); stuckSince = nil } }
  DispatchQueue.global().async {
    // Someone on Bluetooth, Wi-Fi etc. keeps the speaker: no restart then.
    // Neither counts as a try (logged once per reason, checked again after the gap).
    let src = currentSourceSync(timeout: 2)
    guard src == "usb" else {
      let why = src.map { "speaker is on \($0), left alone" } ?? "speaker didn't answer"
      DispatchQueue.main.async { tries -= 1; if why != lastSkip { lastSkip = why; log("USB restart skipped: \(why)") } }
      finish(); return
    }
    DispatchQueue.main.async { if !lastSkip.isEmpty { lastSkip = ""; log("USB restart: speaker on usb now, restarting") } }
    // A newer power decision (lock, sleep, another power-on) wins over the restart.
    apiQueue.async {
      guard gen == currentPowerGen(), setSource("standby", attempts: 1, timeout: 5, gen: gen) else { finish(); return }
      DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
        guard gen == currentPowerGen() else { log("USB restart: superseded, speaker left to the newer decision"); finish(); return }
        apiQueue.async { setSource("usb", attempts: 3, gen: gen); finish() }
      }
    }
  }
}

private func askToReplug() {
  DispatchQueue.main.async {
    let a = NSAlert()
    a.messageText = "The speaker's USB didn't start"
    a.informativeText = "Its USB chip came up in firmware-update mode (\"Bravo HD FW Update\"), and restarting the speaker twice didn't fix it.\n\nUnplug the speaker's USB cable for a few seconds and plug it back in."
    a.addButton(withTitle: "OK")
    NSApp.activate()
    a.runModal()
  }
}
