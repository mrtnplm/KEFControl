// KVM mode: for a monitor that switches its USB hub (and the KEF behind it) between computers.
//
// The display can't be trusted for this: many monitors keep reporting their EDID on an inactive
// input, so the Mac still "sees" the desk after the monitor has switched away. The USB hub can be
// trusted: when the monitor's KVM switches, the hub (and everything on it) disappears from this Mac.
//
// The hub the KEF hangs off is learned whenever the KEF's USB device is present, as the chain of
// hubs from the Mac's port down to it ("vid:pid>vid:pid>…"). Port numbers are left out, so it survives
// a move to another port on the Mac. The whole chain makes a match unlikely elsewhere (an office hub
// of the same model sits behind a different chain).
//
// In KVM mode, "at the desk" also needs that hub. When it goes away, the speaker is
// handed over: stream released, no standby (the other computer is playing on it now).
import AppKit
import IOKit

var kvmMode: Bool { prefs.bool(forKey: "kvmMode") }
var kvmHub: String { prefs.string(forKey: "kvmHub") ?? "" }

private func usbInt(_ e: io_registry_entry_t, _ key: String) -> Int? {
  IORegistryEntryCreateCFProperty(e, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
}
private func usbString(_ e: io_registry_entry_t, _ key: String) -> String? {
  IORegistryEntryCreateCFProperty(e, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
}
private func isUSBDevice(_ e: io_registry_entry_t) -> Bool { IOObjectConformsTo(e, "IOUSBHostDevice") != 0 }
private func idPair(_ e: io_registry_entry_t) -> String { "\(usbInt(e, "idVendor") ?? 0):\(usbInt(e, "idProduct") ?? 0)" }

/// Hub chain from the Mac's port down to `e`, `e` excluded: its USB device parents (all hubs), top first.
private func parentChain(_ e: io_registry_entry_t) -> [String] {
  var chain: [String] = []
  var cur = e; IOObjectRetain(cur)
  while true {
    var parent: io_registry_entry_t = 0
    let r = IORegistryEntryGetParentEntry(cur, "IOUSB", &parent)
    IOObjectRelease(cur)
    guard r == KERN_SUCCESS, parent != 0 else { break }
    guard isUSBDevice(parent) else { IOObjectRelease(parent); break }   // reached the controller
    chain.insert(idPair(parent), at: 0)
    cur = parent
  }
  return chain
}

private func forEachUSBDevice(_ body: (io_registry_entry_t) -> Bool) {
  var it: io_iterator_t = 0
  guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &it) == KERN_SUCCESS else { return }
  defer { IOObjectRelease(it) }
  while case let d = IOIteratorNext(it), d != 0 {
    let more = body(d)
    IOObjectRelease(d)
    if !more { break }
  }
}

/// Signature of the hub the KEF is plugged into, or nil: KEF not on USB right now, or not behind a hub.
func kefHubSignature() -> String? {
  var sig: String?
  forEachUSBDevice { d in
    let maker = usbString(d, "USB Vendor Name") ?? "", product = usbString(d, "USB Product Name") ?? ""
    guard maker.uppercased().contains("KEF") || (!deviceName.isEmpty && product == deviceName) else { return true }
    let chain = parentChain(d)
    sig = chain.isEmpty ? nil : chain.joined(separator: ">")
    return false
  }
  return sig
}

/// Whether the KEF is on USB right now but plugged straight into the Mac (KVM mode can't work then).
func kefOnUSBWithoutHub() -> Bool {
  var direct = false
  forEachUSBDevice { d in
    let maker = usbString(d, "USB Vendor Name") ?? "", product = usbString(d, "USB Product Name") ?? ""
    guard maker.uppercased().contains("KEF") || (!deviceName.isEmpty && product == deviceName) else { return true }
    direct = parentChain(d).isEmpty
    return false
  }
  return direct
}

/// Whether the learned desk hub is connected to this Mac, as a snapshot (no hysteresis).
func deskHubPresent() -> Bool {
  let want = kvmHub
  guard !want.isEmpty else { return false }
  var found = false
  forEachUSBDevice { d in
    guard usbInt(d, "bDeviceClass") == 9 else { return true }
    if (parentChain(d) + [idPair(d)]).joined(separator: ">") == want { found = true; return false }
    return true
  }
  return found
}

/// KVM mode is on and a hub is known, so the hub decides (not the display alone).
var kvmActive: Bool { kvmMode && !kvmHub.isEmpty }

/// Hub presence with hysteresis for the Mac that has the speaker: a hub missing for under
/// `hubGrace` seconds still counts while we're on, so a short USB dropout doesn't cause an
/// off/on. Only holding on: a Mac that isn't on never claims the desk early (or two would act).
let hubGrace: TimeInterval = 3
private var hubMissingSince: Date?
/// Start the grace clock at the removal itself (the first check may come seconds later).
func hubMaybeRemoved() { if hubMissingSince == nil && kvmActive && !deskHubPresent() { hubMissingSince = Date() } }
func deskHubHere() -> Bool {
  if deskHubPresent() { hubMissingSince = nil; return true }
  let since = hubMissingSince ?? Date()
  hubMissingSince = since
  return active && Date().timeIntervalSince(since) < hubGrace
}

/// The monitor has switched the desk to another computer: KVM mode on, hub known, hub gone.
func deskSwitchedAway() -> Bool { kvmActive && !deskHubPresent() }

/// Remember the KEF's hub (called when the KEF's USB device shows up).
func learnDeskHub() {
  guard let sig = kefHubSignature(), sig != kvmHub else { return }
  prefs.set(sig, forKey: "kvmHub")
  log("desk hub learned: \(sig)")
}

// MARK: per-Mac volume
// Each switch counts as a power-on, which would set "Speaker level" every time. Instead the Mac
// that loses the desk notes the speaker's volume, and gets it back when the desk returns.
// Read at the USB removal itself, before the other Mac (which waits for the hub to settle) sets its own.

/// The speaker's volume right now, or nil. Synchronous: call off the main thread.
func kefVolumeSync(timeout: TimeInterval) -> Int? {
  guard !host.isEmpty else { return nil }
  var c = URLComponents(); c.scheme = "http"; c.host = host; c.path = "/api/getData"
  c.queryItems = [.init(name: "path", value: "player:volume"), .init(name: "roles", value: "value")]
  guard let url = c.url else { return nil }
  var req = URLRequest(url: url, timeoutInterval: timeout); req.cachePolicy = .reloadIgnoringLocalCacheData
  let sem = DispatchSemaphore(value: 0); var out: Int?
  URLSession.shared.dataTask(with: req) { data, _, _ in
    if let data, let a = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] { out = a.first?["i32_"] as? Int }
    sem.signal()
  }.resume()
  sem.wait()
  return out
}

/// Note the volume while this Mac still has the speaker (on any USB removal: cheap, and only
/// used if the desk really did switch away).
func noteVolumeForHandover() {
  guard kvmMode, active else { return }
  DispatchQueue.global().async {
    guard let v = kefVolumeSync(timeout: 1.5), v > 0 else { return }
    DispatchQueue.main.async { prefs.set(v, forKey: "kvmVolume") }
  }
}
/// The desk was switched away: give this Mac's volume back when it returns.
func markHandedOver() { prefs.set(true, forKey: "kvmHandedOver") }
/// Volume for a power-on: this Mac's own after a handover, else "Speaker level" (0 = leave alone).
func powerOnVolume() -> Int {
  defer { prefs.set(false, forKey: "kvmHandedOver") }
  let mine = prefs.integer(forKey: "kvmVolume")
  if kvmMode && prefs.bool(forKey: "kvmHandedOver") && mine > 0 {
    log("desk back: restoring this Mac's volume \(mine)")
    return mine
  }
  return kefVolume
}

// MARK: suggest KVM mode
// Two signs that the monitor switches computers, while KVM mode is still off:
//  a) the KEF's hub disappears but the desk display stays connected (the monitor keeps its EDID up), or
//  b) after the desk went away and we put the speaker in standby, it comes back on USB within a minute
//     although the hub isn't here: another computer powered it on through the same hub.
// Asked once.
func deskDisplayStillHere() -> Bool {
  if !dockDisplay.isEmpty { return connectedDisplayKeys().contains(dockDisplay) }
  return NSScreen.screens.contains { s in
    guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
    return CGDisplayIsBuiltin(CGDirectDisplayID(n.uint32Value)) == 0
  }
}
private var suggesting = false
func suggestKVM(_ why: String) {
  guard !kvmMode, !suggesting, !prefs.bool(forKey: "kvmSuggested"), !kvmHub.isEmpty, !deskHubPresent() else { return }
  suggesting = true
  log("KVM mode suggested: \(why)")
  prefs.set(true, forKey: "kvmSuggested")
  DispatchQueue.main.async {
    let a = NSAlert()
    a.messageText = "Does your monitor switch between computers?"
    a.informativeText = "The speaker's USB went away \(why). If your monitor has a KVM switch and the speaker hangs off its USB, turn on KVM mode: the speaker then follows the monitor, and only the computer it's switched to turns it on or off.\n\nTurn it on for every Mac on this monitor. You can change it later in Settings."
    a.addButton(withTitle: "Turn On KVM Mode"); a.addButton(withTitle: "Not Now")
    NSApp.activate()
    if a.runModal() == .alertFirstButtonReturn {
      prefs.set(true, forKey: "kvmMode")
      log("settings: KVM mode on (from suggestion, hub \(kvmHub))")
      update("KVM setting")
    }
    suggesting = false
  }
}
/// Sign b): called after an undock standby. Checks back twice over the next minute.
func watchForOtherComputer() {
  guard !kvmMode, !prefs.bool(forKey: "kvmSuggested"), !kvmHub.isEmpty else { return }
  for delay in [20.0, 60.0] {
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
      guard !kvmMode, !active, !deskHubPresent() else { return }
      DispatchQueue.global().async {
        guard currentSourceSync(timeout: 2) == "usb" else { return }
        suggestKVM("and another computer turned it back on through the same hub")
      }
    }
  }
}

// USB arrivals and removals: re-check soon, after the hub has settled (a KVM switch re-enumerates
// several hubs in a row, and wake can drop the hub for a moment).
private var usbNotifyPort: IONotificationPortRef?
private var usbIterators: [io_iterator_t] = []
private var usbDebounce: DispatchWorkItem?

/// Arrivals settle for 1.5 s; removals wait past the grace period, so a dropout that heals is a no-op.
private func usbChanged(removed: Bool) {
  if removed { hubMaybeRemoved(); noteVolumeForHandover() }
  usbDebounce?.cancel()
  let w = DispatchWorkItem {
    if kvmMode { update(isDocked() ? "desk hub here" : "desk switched away") }
    else if removed && awake && !screenIsLocked() && deskDisplayStillHere() && !deskHubPresent() { suggestKVM("while the monitor stayed connected") }
  }
  usbDebounce = w
  DispatchQueue.main.asyncAfter(deadline: .now() + (removed ? hubGrace + 0.5 : 1.5), execute: w)
}

func watchUSB() {
  guard usbNotifyPort == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
  usbNotifyPort = port
  IONotificationPortSetDispatchQueue(port, .main)
  func drain(_ it: io_iterator_t) { while case let d = IOIteratorNext(it), d != 0 { IOObjectRelease(d) } }
  let added: IOServiceMatchingCallback = { _, it in
    while case let d = IOIteratorNext(it), d != 0 { IOObjectRelease(d) }   // drain to re-arm
    usbChanged(removed: false)
  }
  let removed: IOServiceMatchingCallback = { _, it in
    while case let d = IOIteratorNext(it), d != 0 { IOObjectRelease(d) }
    usbChanged(removed: true)
  }
  for (type, cb) in [(kIOFirstMatchNotification, added), (kIOTerminatedNotification, removed)] {
    var it: io_iterator_t = 0
    if IOServiceAddMatchingNotification(port, type, IOServiceMatching("IOUSBHostDevice"), cb, nil, &it) == KERN_SUCCESS {
      drain(it)   // existing devices; arms the notification
      usbIterators.append(it)
    }
  }
}
