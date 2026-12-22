// KEFControl — manages a KEF W2-platform speaker (LSX II, LS50 Wireless II, LS60…) connected to
// this Mac over USB (menu bar app + background helper).
//
//  * Unlock / wake (unlocked): power the speaker on via its HTTP API (source = usb),
//    wait for the USB audio device, make it the default + system output.
//  * While unlocked: feed the USB stream digital silence, so the DAC never unlocks and
//    re-locks (that re-lock is the crackle when audio resumes after idle).
//  * Lock / sleep: stop the stream and put the speaker in standby.
//
//  Guardrails (away from home / undocked):
//  * Nothing happens unless the desk display is connected ("docked"), identified by
//    EDID vendor + model + serial (not name), so the same monitor model elsewhere doesn't count and unlocking
//    elsewhere never powers the speaker on and never changes the output device.
//  * HTTP calls only while docked, short timeouts, run off the main thread, bounded retries.
//    Unreachable speaker = logged and ignored.
//  * Undocking while on: stream released, best-effort standby.
//
//  Volume: on every power-on the speaker's own volume is set to the "Volume at power-on" setting (default 50),
//  so the Mac slider (USB volume, separate stage) has a usable range instead of living at 5–10 %.
//
//  Menu bar: a speaker icon (only while docked) opens a controller for the speaker
//  (power, source, volume, mute, sound readout) and the helper's behaviour (Controller.swift).
//  Settings live in the defaults domain com.mrtnplm.kefcontrol. Log: ~/Library/Application Support/KEFControl/log.txt
//
// Build: ./build.sh (see README)
import AppKit
import CoreAudio
import IOKit
import Foundation

// MARK: settings (changed live from the menu bar; defaults domain com.mrtnplm.kefcontrol)
// KEFControl.app: settings live in the app's own defaults domain.
let prefs = Bundle.main.bundleIdentifier == "com.mrtnplm.kefcontrol" ? UserDefaults.standard : UserDefaults(suiteName: "com.mrtnplm.kefcontrol")!
prefs.register(defaults: [
  "autoPower": true, "keepAlive": true, "setOutput": true, "startVolume": 50, "lockFormat": true, "handoff": true, "hotkey": true,
  // Which speaker: its network host and the Mac audio device it shows up as over USB.
  // Empty host = not chosen yet: the app picks the speaker by itself if exactly one is on the network.
  "speakerHost": "", "speakerLabel": "", "audioDevice": "LSX II",
  // "At the desk" = this display (EDID vendor:model:serial) is connected; "" = act anywhere.
  "dockDisplay": "", "dockDisplayName": "",
  // KVM mode: the monitor switches its USB hub (with the KEF on it) between computers (KVM.swift).
  "kvmMode": false, "kvmHub": "",
  // Outputs that count as "using a headset" (device UIDs); empty = any USB/Bluetooth/AirPlay output.
  "handoffDevices": [String](),
])
// One-time move from the old bundle id (com.martin.kefcontrol, before 1.1): copy what was set there.
// Compares saved values only (persistent domains): registered defaults would make every key look set.
if !prefs.bool(forKey: "migratedFromOldID"),
   let old = UserDefaults.standard.persistentDomain(forName: "com.martin.kefcontrol") {
  let mine = UserDefaults.standard.persistentDomain(forName: "com.mrtnplm.kefcontrol") ?? [:]
  var moved: [String] = []
  for (k, v) in old where mine[k] == nil { prefs.set(v, forKey: k); moved.append(k) }
  moved.sort()
  prefs.set(true, forKey: "migratedFromOldID")
  if !moved.isEmpty { DispatchQueue.main.async { log("settings moved from com.martin.kefcontrol: \(moved.joined(separator: ", "))") } }
}
/// `--render-preview` (README screenshots): draw the UI only, never touch the speaker, output or settings.
let previewMode = CommandLine.arguments.contains("--render-preview")
var host: String { prefs.string(forKey: "speakerHost") ?? "" }
var deviceName: String { prefs.string(forKey: "audioDevice") ?? "" }
var dockDisplay: String { prefs.string(forKey: "dockDisplay") ?? "" }
var handoffDevices: [String] { prefs.stringArray(forKey: "handoffDevices") ?? [] }
var autoPower: Bool { prefs.bool(forKey: "autoPower") }      // on at unlock, standby at lock/sleep
var keepAlive: Bool { prefs.bool(forKey: "keepAlive") }      // stream silence (no idle crackle)
var setOutput: Bool { prefs.bool(forKey: "setOutput") }      // make the KEF the output on power-on
var kefVolume: Int { prefs.integer(forKey: "startVolume") }  // speaker volume on power-on; 0 = leave alone
var lockFormat: Bool { prefs.bool(forKey: "lockFormat") }    // hold the USB stream at 48 kHz / 24-bit
var handoffEnabled: Bool { prefs.bool(forKey: "handoff") }   // standby while you use a headset etc.

let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/KEFControl/log.txt")
private let logHandle: FileHandle? = {
  let fm = FileManager.default
  try? fm.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
  // Keep it small: past 1 MB it moves to log.1 (the one before stays readable, e.g. right after an update).
  if let size = (try? fm.attributesOfItem(atPath: logURL.path))?[.size] as? Int, size > 1_000_000 {
    let old = logURL.deletingPathExtension().appendingPathExtension("1.txt")
    try? fm.removeItem(at: old); try? fm.moveItem(at: logURL, to: old)
  }
  // O_APPEND: every line lands at the end, even when a second copy (quitting at once) writes too.
  let fd = open(logURL.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
  return fd >= 0 ? FileHandle(fileDescriptor: fd, closeOnDealloc: true) : nil
}()
private let logTime: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f }()
private let logLock = NSLock()
func log(_ s: String) {
  logLock.lock(); defer { logLock.unlock() }   // DateFormatter and the handle, from any thread
  let line = "\(logTime.string(from: Date())) \(s)\n"
  try? logHandle?.write(contentsOf: Data(line.utf8))
}

// MARK: speaker HTTP API
/// Synchronous so it completes before the Mac goes to sleep.
/// Every on/off decision bumps this; a power-on still retrying gives up once a newer decision exists,
/// so a quick lock or sleep never waits behind it (or gets overtaken by it).
private let powerLock = NSLock()
private var _powerGen = 0
/// The power request on the wire. A newer decision cancels it: a slow "usb" from an unlock mustn't
/// land after the standby that sleep sends right behind it.
private var inflight: URLSessionTask?
func bumpPowerGen() -> Int {
  powerLock.lock(); defer { powerLock.unlock() }
  _powerGen += 1; inflight?.cancel(); inflight = nil
  return _powerGen
}
func currentPowerGen() -> Int { powerLock.lock(); defer { powerLock.unlock() }; return _powerGen }


@discardableResult
func setSource(_ source: String, attempts: Int = 1, timeout: TimeInterval = 5, gen: Int? = nil) -> Bool {
  guard let req = KEF.setRequest("settings:/kef/play/physicalSource", "kefPhysicalSource", source, timeout: timeout) else { return false }
  for i in 1...attempts {
    if let gen, gen != currentPowerGen() { log("speaker \(source): superseded"); return false }
    var task: URLSessionDataTask?
    let r = SpeakerSync.run(req) { t in
      // Registered under the lock, so a newer decision (bumpPowerGen) can cancel it while it's on its way.
      guard let gen else { return true }
      powerLock.lock(); defer { powerLock.unlock() }
      guard gen == _powerGen else { return false }
      inflight = t; task = t
      return true
    }
    if r.aborted { log("speaker \(source): superseded"); return false }
    if gen != nil { powerLock.lock(); if inflight === task { inflight = nil }; powerLock.unlock() }
    let ok = r.status == 200
    if (r.error as? URLError)?.code == .cancelled { log("speaker \(source): cancelled by a newer decision") }
    else if !ok { log("speaker \(source) attempt \(i) failed: \(r.error?.localizedDescription ?? "HTTP \(r.status ?? 0)")") }
    if ok { log("speaker -> \(source)"); return true }
    if i < attempts { Thread.sleep(forTimeInterval: 2) }  // network is often not up right after wake
  }
  return false
}

func setKefVolume(_ v: Int) {
  guard let req = KEF.setRequest("player:volume", "i32_", v, timeout: 5) else { return }
  let r = SpeakerSync.run(req)
  if r.status == 200 { log("speaker volume -> \(v)") }
  else { log("speaker volume failed: \(r.error?.localizedDescription ?? "HTTP error")") }
}

// MARK: CoreAudio helpers
func addr(_ sel: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
  AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
}
let systemObject = AudioObjectID(kAudioObjectSystemObject)

func name(_ id: AudioObjectID) -> String {
  var a = addr(kAudioObjectPropertyName)
  var n: Unmanaged<CFString>?; var s = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
  guard AudioObjectGetPropertyData(id, &a, 0, nil, &s, &n) == noErr, let v = n else { return "" }
  return v.takeRetainedValue() as String
}
func findDevice() -> AudioObjectID? {
  var a = addr(kAudioHardwarePropertyDevices)
  var size: UInt32 = 0
  guard AudioObjectGetPropertyDataSize(systemObject, &a, 0, nil, &size) == noErr else { return nil }
  var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
  guard AudioObjectGetPropertyData(systemObject, &a, 0, nil, &size, &ids) == noErr else { return nil }
  if let d = ids.first(where: { name($0) == deviceName }) { return d }
  // The configured name isn't there (e.g. a new user with an LS50 Wireless II, not an "LSX II"):
  // adopt the one output made by KEF, if there is exactly one.
  let kefs = ids.filter { maker($0).uppercased().contains("KEF") && hasOutput($0) }
  guard kefs.count == 1 else { return nil }
  let n = name(kefs[0])
  prefs.set(n, forKey: "audioDevice")
  log("audio device: using \(n) (made by KEF)")
  return kefs[0]
}
func maker(_ id: AudioObjectID) -> String {
  var a = addr(kAudioObjectPropertyManufacturer)
  var m: Unmanaged<CFString>?; var s = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
  guard AudioObjectGetPropertyData(id, &a, 0, nil, &s, &m) == noErr, let m else { return "" }
  return m.takeRetainedValue() as String
}
func hasOutput(_ id: AudioObjectID) -> Bool {
  var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
  var s: UInt32 = 0
  return AudioObjectGetPropertyDataSize(id, &a, 0, nil, &s) == noErr && s > 0
}
func isAlive(_ id: AudioObjectID) -> Bool {
  var a = addr(kAudioDevicePropertyDeviceIsAlive)
  var v: UInt32 = 0; var s = UInt32(4)
  return AudioObjectGetPropertyData(id, &a, 0, nil, &s, &v) == noErr && v != 0
}
// MARK: stream format (sample-rate switches click on the KEF)
let lockedRate: Float64 = 48000, lockedBits: UInt32 = 24

func outputStream(_ dev: AudioObjectID) -> AudioObjectID? {
  var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
  var size: UInt32 = 0
  guard AudioObjectGetPropertyDataSize(dev, &a, 0, nil, &size) == noErr, size > 0 else { return nil }
  var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
  guard AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &ids) == noErr else { return nil }
  return ids.first
}
func physicalFormat(_ dev: AudioObjectID) -> AudioStreamBasicDescription? {
  guard let st = outputStream(dev) else { return nil }
  var a = addr(kAudioStreamPropertyPhysicalFormat)
  var f = AudioStreamBasicDescription(); var s = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
  return AudioObjectGetPropertyData(st, &a, 0, nil, &s, &f) == noErr ? f : nil
}
/// "48 kHz · 24-bit" for the UI, or nil when the KEF isn't present.
func currentFormatText() -> String? {
  guard let dev = findDevice(), let f = physicalFormat(dev) else { return nil }
  let khz = f.mSampleRate / 1000
  return "\(khz == khz.rounded() ? String(Int(khz)) : String(format: "%.1f", khz)) kHz · \(f.mBitsPerChannel)-bit"
}
func enforceFormat(_ dev: AudioObjectID) {
  guard lockFormat, let st = outputStream(dev), let cur = physicalFormat(dev) else { return }
  if cur.mSampleRate == lockedRate && cur.mBitsPerChannel == lockedBits { return }
  var a = addr(kAudioStreamPropertyAvailablePhysicalFormats)
  var size: UInt32 = 0
  guard AudioObjectGetPropertyDataSize(st, &a, 0, nil, &size) == noErr else { return }
  var fmts = [AudioStreamRangedDescription](repeating: .init(), count: Int(size) / MemoryLayout<AudioStreamRangedDescription>.size)
  guard AudioObjectGetPropertyData(st, &a, 0, nil, &size, &fmts) == noErr,
        var want = fmts.first(where: { $0.mFormat.mSampleRate == lockedRate && $0.mFormat.mBitsPerChannel == lockedBits })?.mFormat
  else { log("format: 48 kHz / 24-bit not offered"); return }
  var pa = addr(kAudioStreamPropertyPhysicalFormat)
  let err = AudioObjectSetPropertyData(st, &pa, 0, nil, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &want)
  log(err == noErr ? "format: \(Int(cur.mSampleRate)) Hz/\(cur.mBitsPerChannel)-bit -> 48 kHz/24-bit" : "format: set failed \(err)")
}
var enforcePending = false
func scheduleEnforce(_ dev: AudioObjectID) {   // coalesce the burst of change notifications
  guard !enforcePending else { return }
  enforcePending = true
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { enforcePending = false; if findDevice() == dev { enforceFormat(dev) } }
}
/// Re-lock whenever something (e.g. Music Hi-Res) changes the rate or format.
var watchedDevice: AudioObjectID = 0
private var formatListeners: [(obj: AudioObjectID, sel: AudioObjectPropertySelector, block: AudioObjectPropertyListenerBlock)] = []

func watchFormat(_ dev: AudioObjectID) {
  guard watchedDevice != dev || formatListeners.isEmpty else { return }
  unwatchFormat()
  watchedDevice = dev
  let block: AudioObjectPropertyListenerBlock = { _, _ in scheduleEnforce(dev) }   // let it settle, then put it back
  for sel in [kAudioDevicePropertyNominalSampleRate, kAudioDevicePropertyStreamConfiguration] {
    var a = addr(sel)
    if AudioObjectAddPropertyListenerBlock(dev, &a, DispatchQueue.main, block) == noErr { formatListeners.append((dev, sel, block)) }
  }
  if let st = outputStream(dev) {
    var a = addr(kAudioStreamPropertyPhysicalFormat)
    if AudioObjectAddPropertyListenerBlock(st, &a, DispatchQueue.main, block) == noErr { formatListeners.append((st, kAudioStreamPropertyPhysicalFormat, block)) }
  }
}
func unwatchFormat() {
  for l in formatListeners { var a = addr(l.sel); AudioObjectRemovePropertyListenerBlock(l.obj, &a, DispatchQueue.main, l.block) }
  formatListeners = []
  watchedDevice = 0
}

// MARK: output handoff (headset etc.)
func defaultOutput() -> AudioObjectID {
  var a = addr(kAudioHardwarePropertyDefaultOutputDevice)
  var d: AudioObjectID = 0; var s = UInt32(4)
  AudioObjectGetPropertyData(systemObject, &a, 0, nil, &s, &d)
  return d
}
func transport(_ id: AudioObjectID) -> UInt32 {
  var a = addr(kAudioDevicePropertyTransportType)
  var t: UInt32 = 0; var s = UInt32(4)
  AudioObjectGetPropertyData(id, &a, 0, nil, &s, &t)
  return t
}
/// A device someone picks on purpose (headset, AirPods, interface), as opposed to the
/// built-in or display speakers macOS falls back to when the KEF goes away.
func isDeliberate(_ id: AudioObjectID) -> Bool {
  [kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE,
   kAudioDeviceTransportTypeThunderbolt, kAudioDeviceTransportTypeAirPlay, kAudioDeviceTransportTypePCI,
   kAudioDeviceTransportTypeFireWire].contains(transport(id))
}

func deviceUID(_ id: AudioObjectID) -> String {
  var a = addr(kAudioDevicePropertyDeviceUID)
  var u: Unmanaged<CFString>?; var s = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
  guard AudioObjectGetPropertyData(id, &a, 0, nil, &s, &u) == noErr, let v = u else { return "" }
  return v.takeRetainedValue() as String
}
/// Does choosing this output mean "I'm on my headset now"?
func countsAsHeadset(_ id: AudioObjectID) -> Bool {
  guard isDeliberate(id) else { return false }
  let list = handoffDevices
  return list.isEmpty || list.contains(deviceUID(id))
}

/// True while you've switched the Mac to another output: the KEF stays in standby.
/// Kept across restarts (with the output's UID), so a restart doesn't take the output back from a headset.
var handedOff = false {
  didSet {
    guard handedOff != oldValue else { return }
    if handedOff { prefs.set(deviceUID(defaultOutput()), forKey: "handoffUID"); handoffOnHeadsetAt = Date() }
    else { prefs.removeObject(forKey: "handoffUID"); handoffParked = false }
  }
}
/// When the output last arrived on the headset: a move away soon after is AirPods connecting, not a choice.
var handoffOnHeadsetAt = Date.distantPast
/// Handed off, but the output is on something else while the headset is still connected (shown in the menu).
var handoffParked = false { didSet { if handoffParked != oldValue { menuRefresh() } } }
/// When the KEF's audio device last vanished: the output moving right after that is macOS falling back.
var kefGoneAt = Date.distantPast
/// The KEF is up, or gone long enough that an output change isn't macOS falling back from it.
/// Never seen yet (still booting after launch or unlock) counts as gone long ago.
func outputChangeIsAChoice() -> Bool {
  if let kef = findDevice(), isAlive(kef) { return true }
  return Date().timeIntervalSince(kefGoneAt) > 3
}
/// At start: still on the headset we handed off to? Then stay handed off. On something else while that
/// headset is still connected: handed off, and watch as if the output had just left it.
func restoreHandoff() {
  guard let uid = prefs.string(forKey: "handoffUID") else { return }
  let d = defaultOutput()
  if handoffEnabled, deviceUID(d) == uid, countsAsHeadset(d) {
    handedOff = true; handoffTarget = name(d)
    log("handoff restored: \(handoffTarget)")
  } else if handoffEnabled, !isDeliberate(d), let h = device(uid: uid), isAlive(h) {
    handedOff = true; handoffTarget = name(h)
    prefs.set(uid, forKey: "handoffUID")   // didSet stored the current output's
    log("handoff restored: \(handoffTarget), output on \(name(d))")
    watchHeadsetLeaving(d)
  } else { prefs.removeObject(forKey: "handoffUID") }
}
var handoffTarget = ""

func defaultOutputChanged() {
  let d = defaultOutput()
  if let kef = findDevice(), d == kef {
    if handedOff { log("handoff ended: \(deviceName) chosen"); handedOff = false; update("speaker chosen") }   // keep-alive resumes now
    return
  }
  // Wait a beat: if the KEF itself is vanishing (standby), this is macOS falling back, not a choice.
  DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
    let now = defaultOutput()
    guard now == d else { return }   // superseded by a newer change
    if handedOff {
      if !countsAsHeadset(d) { watchHeadsetLeaving(d); return }
      if handoffTarget != name(d) {
        // The headset died and macOS fell back to another device: not a choice, so watch the old one leave.
        let old = prefs.string(forKey: "handoffUID") ?? ""
        if let h = device(uid: old), isAlive(h) {} else { watchHeadsetLeaving(d); return }
        handoffTarget = name(d); prefs.set(deviceUID(d), forKey: "handoffUID")
        log("handoff now \(handoffTarget)")
      }
      handoffOnHeadsetAt = Date(); handoffParked = false; menuRefresh()
      return
    }
    guard handoffEnabled, countsAsHeadset(d), outputChangeIsAChoice() else { return }
    if active {
      handedOff = true; handoffTarget = name(d)
      update("output -> \(handoffTarget)")
    } else if screenIsLocked(), isDocked(), Date().timeIntervalSince(wokeAt) > 10 {
      // Locked: a headset that connects now is still the output at unlock, so stay off then.
      // Not just after a wake: USB devices come back then and macOS may shuffle its fallback output.
      handedOff = true; handoffTarget = name(d)
      log("handoff while locked: \(handoffTarget)"); menuRefresh()
    }
  }
}

/// The output moved from the headset to a non-headset (built-in or display speakers). AirPods blip through
/// the built-in speakers while they connect, and taking the KEF back then yanks the sound off them.
/// The decision is `judgeHeadsetLeave` (Rules.swift): the headset gone for 3 s ends the handoff; with it
/// still connected, a move within 15 s of reaching it is a blip, later 5 s elsewhere is a choice.
var headsetWatch = 0
func watchHeadsetLeaving(_ d: AudioObjectID) {
  headsetWatch += 1
  let token = headsetWatch
  let since = Date()
  var goneSince: Date?, noted = false
  func check() {
    guard token == headsetWatch, handedOff, defaultOutput() == d else { return }   // superseded
    let uid = prefs.string(forKey: "handoffUID") ?? ""
    let present = device(uid: uid).map(isAlive) ?? false
    let now = Date()
    if present { goneSince = nil } else if goneSince == nil { goneSince = now }
    switch judgeHeadsetLeave(sinceOnHeadset: now.timeIntervalSince(handoffOnHeadsetAt), headsetPresent: present,
                             onOtherFor: now.timeIntervalSince(since), headsetGoneFor: goneSince.map { now.timeIntervalSince($0) } ?? 0) {
    case .headsetGone:
      handedOff = false; log("handoff ended: \(handoffTarget) gone, \(name(d)) chosen"); update("headset gone")
      return
    case .movedAway:
      // A device picked on purpose (an interface not on the handoff list) keeps the sound; the speaker just wakes.
      let keep = isDeliberate(d)
      handedOff = false; log("handoff ended: output stayed on \(name(d))\(keep ? ", left as the output" : "")")
      if keep { keepOutput = true }
      update("headset gone")
      if !active { keepOutput = false }   // still locked: the next unlock is a fresh start
      return
    case .wait:
      if present && !noted {
        noted = true; handoffParked = true
        log("output -> \(name(d)) while \(handoffTarget) is still connected: speaker stays off for now")
        noteActivity("Paused: \(handoffTarget) is still connected", symbol: "headphones")
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { check() }
  }
  check()
}
func device(uid: String) -> AudioObjectID? {
  guard !uid.isEmpty else { return nil }
  var a = addr(kAudioHardwarePropertyDevices)
  var size: UInt32 = 0
  guard AudioObjectGetPropertyDataSize(systemObject, &a, 0, nil, &size) == noErr else { return nil }
  var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
  guard AudioObjectGetPropertyData(systemObject, &a, 0, nil, &size, &ids) == noErr else { return nil }
  return ids.first { deviceUID($0) == uid }
}

/// Menu bar "Use speaker": end any handoff, power on, and make the KEF the output.
func useSpeaker() {
  handedOff = false
  keepOutput = false
  forceDefault = true
  speakerPoweredOn()
  let wasActive = active
  update("use speaker")                     // powers on via autoPower if this is a transition
  // With this decision's gen: a lock or sleep right after must win over these retries.
  let gen = currentPowerGen()
  if wasActive || !autoPower || !active { apiQueue.async { _ = setSource("usb", attempts: 3, gen: gen) } }
  wantDefault = true
  reconcile()
}
var forceDefault = false
/// The handoff ended on a device you picked (not on the handoff list): the speaker wakes, the output stays.
var keepOutput = false

/// Speaker, audio device or desk display changed in Settings: drop what we hold and re-evaluate.
func identityChanged(_ why: String) {
  stopStream()
  unwatchFormat()
  handedOff = false
  _ = bumpPowerGen()        // retries still running were for the old choice
  active = false            // re-run the power-on path for the new speaker
  log("settings: \(why) (host \(host), device \(deviceName), dock \(dockDisplay.isEmpty ? "any" : dockDisplay))")
  update(why)
}
func menuRefresh() { MainActor.assumeIsolated { menuBar?.refreshSoon() } }

func makeDefault(_ id: AudioObjectID) {
  var dev = id
  for sel in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultSystemOutputDevice] {
    var a = addr(sel)
    AudioObjectSetPropertyData(systemObject, &a, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &dev)
  }
  log("default output -> \(deviceName)")
}

let silence: AudioDeviceIOProc = { _, _, _, _, out, _, _ in
  for b in UnsafeMutableAudioBufferListPointer(out) { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
  return noErr
}

// MARK: state (main thread only)
var active = false          // unlocked & awake: speaker should be on and kept streaming
var wantDefault = false     // set default output once the device shows up after power-on
var stream: (dev: AudioObjectID, proc: AudioDeviceIOProcID)?
var lastSeenDevice: AudioObjectID = 0
var standbyPending = false  // an async standby is queued but not confirmed (sleep sends one itself)

func stopStream() {
  guard let s = stream else { return }
  AudioDeviceStop(s.dev, s.proc); AudioDeviceDestroyIOProcID(s.dev, s.proc)
  stream = nil
  log("stream released")
}

/// Reconcile CoreAudio with `active`. Called on device-list changes and on a timer.
func reconcile() {
  guard !previewMode else { return }
  if let s = stream, !active || !keepAlive || !isAlive(s.dev) || findDevice() != s.dev { stopStream() }
  let found = findDevice()
  if found != lastSeenDevice {
    // The KEF (re)appeared, e.g. after a quick lock + unlock let a queued standby through: hand it
    // the output again, as at power-on.
    if active, found != nil, lastSeenDevice == 0 { wantDefault = true }
    let vanished = found == nil && lastSeenDevice != 0
    lastSeenDevice = found ?? 0
    if vanished {
      kefGoneAt = Date()
      // Its listeners go with it: a device ID can come back later (coreaudiod restart), and must be watched afresh.
      unwatchFormat(); kefDeviceGone()
      kefVanished()   // auto-standby? see StayOn.swift
    }
    if let found {
      kefAppeared(found)   // it comes up at 100% Mac volume: back to the user's level before it's the output
      kefCameBack()
      learnDeskHub()       // the KEF's hub, for KVM mode (kept current if re-cabled)
    }
  }
  guard active, let dev = found else { return }
  if wantDefault {
    if forceDefault || (setOutput && !keepOutput) { makeDefault(dev) }
    wantDefault = false; forceDefault = false; keepOutput = false
  }
  watchFormat(dev)
  enforceFormat(dev)
  guard keepAlive, stream == nil else { return }
  var pid: AudioDeviceIOProcID?
  guard AudioDeviceCreateIOProcID(dev, silence, nil, &pid) == noErr, let p = pid else { log("create IO proc failed"); return }
  if AudioDeviceStart(dev, p) == noErr { stream = (dev, p); log("streaming silence to \(deviceName)") }
  else { AudioDeviceDestroyIOProcID(dev, p); log("start failed") }
}

let apiQueue = DispatchQueue(label: "kef.api")  // serialises on/off requests

func screenIsLocked() -> Bool {
  guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
  return (d["CGSSessionScreenIsLocked"] as? Bool) ?? false
}
/// The desk display's identity: "vendor:model:serial". Many monitors report serial 0; for those the
/// EDID's text serial (the one on the sticker) is added, "vendor:model:0:2L56H34", so another monitor
/// of the same model still doesn't count. A key ending in ":0" has no serial at all (Settings warns).
func displayKey(_ id: CGDirectDisplayID) -> String {
  let v = CGDisplayVendorNumber(id), m = CGDisplayModelNumber(id), s = CGDisplaySerialNumber(id)
  if s != 0 { return "\(v):\(m):\(s)" }
  // Several identical serial-less monitors can't be told apart here; then the first one's serial is used.
  if let text = textSerials(vendor: v, model: m).first { return "\(v):\(m):0:\(text)" }
  return "\(v):\(m):0"
}
/// Keys of every connected display (for identical serial-less monitors, all their text serials).
/// Cached for a second (Settings asks on every redraw); a screen change clears it at once.
private var displayKeysCache: (at: Date, keys: Set<String>)?
func displaysChanged() { displayKeysCache = nil }
func connectedDisplayKeys() -> Set<String> {
  if let c = displayKeysCache, Date().timeIntervalSince(c.at) < 1 { return c.keys }
  let keys = scanDisplayKeys()
  displayKeysCache = (Date(), keys)
  return keys
}
private func scanDisplayKeys() -> Set<String> {
  var keys = Set<String>()
  for s in NSScreen.screens {
    guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
    let id = CGDirectDisplayID(n.uint32Value)
    keys.insert(displayKey(id))
    if CGDisplaySerialNumber(id) == 0 {
      for t in textSerials(vendor: CGDisplayVendorNumber(id), model: CGDisplayModelNumber(id)) {
        keys.insert("\(CGDisplayVendorNumber(id)):\(CGDisplayModelNumber(id)):0:\(t)")
      }
    }
  }
  return keys
}
/// EDID text serials of connected displays of this vendor and model (Apple silicon framebuffers).
func textSerials(vendor: UInt32, model: UInt32) -> [String] {
  var it: io_iterator_t = 0
  guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMobileFramebufferShim"), &it) == KERN_SUCCESS else { return [] }
  defer { IOObjectRelease(it) }
  var out: [String] = []
  while case let svc = IOIteratorNext(it), svc != 0 {
    defer { IOObjectRelease(svc) }
    guard let attrs = IORegistryEntryCreateCFProperty(svc, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any],
          let p = attrs["ProductAttributes"] as? [String: Any],
          (p["LegacyManufacturerID"] as? Int) == Int(vendor), (p["ProductID"] as? Int) == Int(model),
          let text = p["AlphanumericSerialNumber"] as? String, !text.isEmpty else { continue }
    out.append(text)
  }
  return out.sorted()
}
func isDocked() -> Bool {
  // KVM mode: the monitor may still report its display on another input, so its USB hub decides too.
  if kvmActive && !deskHubHere() { return false }
  if dockDisplay.isEmpty { return true }   // "any location"
  return deskDisplayHere()
}

/// First run on a laptop: one external display besides the built-in one is very likely the desk. Without
/// a desk display KEFControl acts "at any location", which on a laptop means turning the speaker on away from it.
/// (A Mac without a built-in display is left at any location: its only screen says nothing about a desk.)
func adoptDeskDisplayIfObvious() {
  guard dockDisplay.isEmpty else { return }
  var builtIn = false, external: [(CGDirectDisplayID, String)] = []
  for s in NSScreen.screens {
    guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
    let id = CGDirectDisplayID(n.uint32Value)
    if CGDisplayIsBuiltin(id) != 0 { builtIn = true } else { external.append((id, s.localizedName)) }
  }
  guard builtIn, external.count == 1, let (id, name) = external.first else { return }
  prefs.set(displayKey(id), forKey: "dockDisplay"); prefs.set(name, forKey: "dockDisplayName")
  displaysChanged()
  log("first run: desk display \(name)")
}

/// Desk display presence with hysteresis while the speaker is on: a monitor can drop off the bus for
/// a moment (a DisplayPort link retrain, the screen blanking and coming back) without anyone leaving.
/// Seen: a monitor vanished for under a second, and the speaker went standby, then usb.
/// Missing for under `displayGrace` seconds still counts as docked while we're on; only holding on,
/// never docking early.
let displayGrace: TimeInterval = 3
private var deskGrace = DisplayGrace(grace: displayGrace)
private func deskDisplayHere() -> Bool {
  let (here, event) = deskGrace.check(displayHere: connectedDisplayKeys().contains(dockDisplay), active: active, now: Date())
  switch event {
  case .back(let after): log(String(format: "desk display back after %.1f s: no change", after))
  case .gone:
    log("desk display gone: waiting \(Int(displayGrace)) s before standby")
    // Decide once the grace is over (the 10 s poll would be late).
    DispatchQueue.main.asyncAfter(deadline: .now() + displayGrace + 0.2) { displaysChanged(); update(isDocked() ? "docked" : "undocked") }
  case nil: break
  }
  return here
}

var awake = true
var wokeAt = Date.distantPast
var sessionActive = true

/// The speaker's source right now (asked, not remembered), or nil if it doesn't answer in time.
func currentSourceSync(timeout: TimeInterval) -> String? {
  SpeakerSync.value("settings:/kef/play/physicalSource", timeout: timeout) as? String
}

/// Standby, unless someone is using the speaker on Bluetooth, Wi-Fi, TV or optical: locking or sleeping
/// this Mac shouldn't cut them off. Synchronous (call off the main thread, or at sleep).
@discardableResult
func standbyUnlessBusy(attempts: Int, timeout: TimeInterval, gen: Int? = nil) -> Bool {
  if let src = currentSourceSync(timeout: 2), !["usb", "standby"].contains(src) {
    log("speaker is playing \(src): left on"); return true
  }
  return setSource("standby", attempts: attempts, timeout: timeout, gen: gen)
}

var sigterm: DispatchSourceSignal?   // kept alive for the app's lifetime

/// The KEF's volume when we handed off to a headset (0 = none). Our own standby isn't a new session:
/// coming back from the headset restores this instead of "Volume at power-on". Only touched on apiQueue.
var handoffVolume = 0

/// Turn the speaker on for a power-on decision (source usb, then the power-on volume).
/// `why`: update()'s reason. Only the end of a handoff gets the volume from before the headset back.
func powerOnSpeaker(force: Bool, gen: Int, why: String) {
  let handover = kvmMode && prefs.bool(forKey: "kvmHandedOver")
  let startVol = powerOnVolume()
  let handoffEnded = ["headset gone", "speaker chosen", "use speaker"].contains(why)
  apiQueue.async {
    let back = handoffVolume; handoffVolume = 0   // always used up: a lock in between starts afresh
    let vol = handoffEnded && back > 0 ? back : startVol
    if handoffEnded && back > 0 { log("volume from before the headset: \(back)") }
    // Someone streaming on another source: leave it, as lock and sleep do ("Use speaker" still takes it).
    // Already on usb (an app restart, a long display blink): keep the level the user has.
    let src = currentSourceSync(timeout: 2)
    if !force, let src, !["usb", "standby"].contains(src) { log("speaker is playing \(src): left on, not switched to usb"); return }
    if setSource("usb", attempts: 5, gen: gen), vol > 0, gen == currentPowerGen(), src != "usb" || handover || force { setKefVolume(vol) }
  }
}

/// "Follow lock and unlock" switched on in Settings while we're in use: act now, not at the next unlock.
func autoPowerTurnedOn() {
  guard autoPower, active, !leftOff, !(kvmMode && kvmHub.isEmpty) else { return }
  log("settings: follow lock on while in use: turning the speaker on")
  speakerPoweredOn()
  wantDefault = true
  powerOnSpeaker(force: false, gen: bumpPowerGen(), why: "follow lock")
  reconcile()
}

/// Someone could be looking at the menu: awake, our session in front, unlocked.
func macInUse() -> Bool { awake && sessionActive && !screenIsLocked() }

/// Single source of truth: speaker on iff awake, our session in front, unlocked and docked.
func update(_ why: String, syncOff: Bool = false) {
  guard !previewMode else { return }
  let docked = isDocked(), inUse = macInUse()
  MainActor.assumeIsolated { menuBar?.dockedChanged(docked); menuBar?.inUseChanged(inUse) }
  let want = awake && sessionActive && !screenIsLocked() && docked && !(handoffEnabled && handedOff)
  if want == active { reconcile(); return }
  active = want
  menuRefresh()
  let gen = bumpPowerGen()
  if want {
    log("ON (\(why))")
    speakerPoweredOn()
    wantDefault = true
    standbyPending = false
    // No speaker chosen yet (first run): nothing to turn on.
    if autoPower && !host.isEmpty { powerOnSpeaker(force: why == "use speaker", gen: gen, why: why); noteActivity(on: true, why: why) }
  } else {
    log("OFF (\(why))")
    wantDefault = false
    forceDefault = false
    keepOutput = false
    stopStream()
    // Only reached if we were on, i.e. we were docked at home moments ago, so the
    // speaker is very likely reachable. If not (e.g. undocked and left), one quick try, then give up.
    if !autoPower {}
    else if kvmMode && kvmHub.isEmpty {
      // KVM mode, but this Mac hasn't seen the speaker's hub yet: the display alone can't tell whether
      // the monitor is on us, and a standby here could cut off the other computer.
      log("KVM hub not learned yet: standby skipped")
    }
    else if deskSwitchedAway() {
      // The monitor switched the desk (and the KEF's USB) to another computer, which plays on it now.
      log("desk switched to another computer: speaker left on")
      noteActivity("Left on for the other computer", symbol: "display.2")
      markHandedOver()
    }
    else if syncOff { noteActivity(on: false, why: why); apiQueue.async { handoffVolume = 0 }; standbyUnlessBusy(attempts: 1, timeout: 3) }   // direct: never queued behind a power-on
    else {
      noteActivity(on: false, why: why)
      standbyPending = true
      if why == "undocked" { watchForOtherComputer() }
      let toHeadset = why.hasPrefix("output ->")
      apiQueue.async {
        handoffVolume = toHeadset ? (SpeakerSync.value("player:volume", timeout: 2) as? Int ?? 0) : 0
        let ok = standbyUnlessBusy(attempts: 2, timeout: 5, gen: gen)
        DispatchQueue.main.async { if gen == currentPowerGen() && ok { standbyPending = false } }
      }
    }
  }
  reconcile()
}

// MARK: wiring
let dnc = DistributedNotificationCenter.default()
dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in update("locked") }
dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in update("unlocked") }

let wnc = NSWorkspace.shared.notificationCenter
wnc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
  awake = false
  // Locked just before (the usual order): that standby went out async and may not have landed yet.
  if !active && autoPower && standbyPending {
    _ = bumpPowerGen()
    if standbyUnlessBusy(attempts: 1, timeout: 3) { standbyPending = false }
  }
  update("sleep", syncOff: true)
}
wnc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in awake = true; wokeAt = Date(); update("wake") }
wnc.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { _ in sessionActive = false; update("user switched out") }
wnc.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { _ in sessionActive = true; update("user switched in") }
// Dock / undock = desk display appears or disappears.
NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
  displaysChanged()
  update(isDocked() ? "docked" : "undocked")
}

var devicesAddr = addr(kAudioHardwarePropertyDevices)
AudioObjectAddPropertyListenerBlock(systemObject, &devicesAddr, DispatchQueue.main) { _, _ in reconcile() }
var defaultAddr = addr(kAudioHardwarePropertyDefaultOutputDevice)
AudioObjectAddPropertyListenerBlock(systemObject, &defaultAddr, DispatchQueue.main) { _, _ in defaultOutputChanged() }
// Common modes: keeps polling while an alert (e.g. the KVM suggestion) is open.
// Local checks only (no network unless KVM has no live volume): every input also has its own notification.
let corePoll = Timer(timeInterval: 10, repeats: true) { _ in update("poll"); kvmPoll(); checkStuckUSB("poll"); stayOnPoll() }
corePoll.tolerance = 2
RunLoop.main.add(corePoll, forMode: .common)

_ = NSApplication.shared   // needed before NSScreen / screen-change notifications
NSApplication.shared.setActivationPolicy(.accessory)
if CommandLine.arguments.contains("--diagnostics") {
  // Support: `KEFControl.app/Contents/MacOS/KEFControl --diagnostics` prints what "Copy diagnostics" copies.
  print(diagnostics(speakerName: prefs.string(forKey: "speakerLabel") ?? ""))
  exit(0)
}
log("started (host \(host), device \(deviceName), dock \(dockDisplay)\(kvmMode ? ", KVM hub \(kvmHub.isEmpty ? "not learned" : kvmHub)" : ""); docked=\(isDocked()) locked=\(screenIsLocked()))")
if let i = CommandLine.arguments.firstIndex(of: "--render-preview"), i + 1 < CommandLine.arguments.count {
  MainActor.assumeIsolated { renderPreviews(to: CommandLine.arguments[i + 1]) }   // dev only: no speaker control
} else {
  // One copy only (e.g. opened from Finder while the login item already runs).
  let me = ProcessInfo.processInfo.processIdentifier
  func otherCopy() -> NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
      .first { $0.processIdentifier != me && !$0.isTerminated }
  }
  // A copy that just moved itself to /Applications is still quitting: give it a moment.
  for _ in 0..<15 where otherCopy() != nil { Thread.sleep(forTimeInterval: 0.2) }
  if let other = otherCopy() {
    log("already running (pid \(other.processIdentifier)), quitting")
    other.activate()
    // Show its icon and popover (it may be dimmed away from the desk, or dragged out of the menu bar).
    DistributedNotificationCenter.default().postNotificationName(.init("com.mrtnplm.kefcontrol.show"), object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
  }
  let relaunching = MainActor.assumeIsolated { offerMoveToApplications() }
  if !relaunching {
    MainActor.assumeIsolated { menuBar = MenuBar() }
    setUpLoginItem()
    watchUSB()
    watchPresence()
    restoreHandoff()
    update("start")
    // Quit (menu, logout) or stopped (launchctl, kill): tell the widgets first.
    let bye = { MainActor.assumeIsolated { menuBar?.publishNotRunning() } }
    NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in bye() }
    signal(SIGTERM, SIG_IGN)
    let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    term.setEventHandler { log("stopping (SIGTERM)"); bye(); exit(0) }
    term.resume()
    sigterm = term
  }
}

NSApplication.shared.run()
