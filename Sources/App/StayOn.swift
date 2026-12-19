// Keep the speaker on while this Mac is using it.
//
// The speaker has its own auto-standby (settings:/kef/host/standbyMode, e.g. standby_30mins). Our
// silence stream doesn't count as sound, so after that long without real audio the speaker turns
// itself off while we still think it's on (seen 2026-12-19 18:17, after 1 h 49 min on). Its USB
// device vanishes and macOS moves the output elsewhere.
//
// When the KEF's audio device vanishes while we're on, we look again a few seconds later (a KVM
// handover, a display blink or our own USB restart explain most vanishings) and ask the speaker:
//  - standby, and quiet (no power-on, no sound from any other app) for at least its auto-standby
//    time: auto-standby → turn it back on.
//  - standby sooner than that: someone turned it off (remote, KEF Connect, button) → leave it off.
//  - standby again within 2 minutes of us turning it back on: they mean it → leave it off.
//  - another source (Bluetooth, Wi-Fi…): someone chose it → leave it (until it's back on usb).
// "Left off" lasts until the next power-on (unlock, wake, dock, Use Speaker) or until someone turns
// the speaker back on. Turning it off from our own menu, hotkey or Shortcuts counts as left off too.
// If the speaker can't be asked (slow network, our USB restart running), the check is tried again.
//
// Safety net: a power-on whose retries all failed (the device never appeared) is retried from the
// 10 s poll, at most once a minute.
import CoreAudio
import Foundation

/// Turned off (or switched away) by hand while we're on: don't turn it back on until the next power-on.
private(set) var leftOff = false
private var lastWake: Date?
private var lastRewake: Date?
/// The KEF's audio device has appeared since our last power-on (so a later absence is a vanish, not a failed power-on).
private var seenSinceWake = false
private var check: DispatchWorkItem?
private var checkTries = 0
private var lastSafetyCheck = Date.distantPast
private var checking = false
/// When other apps started or stopped playing (sampled every 10 s). Auto-standby counts from the later
/// of the last such change and our power-on. Changes, not "is playing": some apps keep a silent stream
/// open all day (seen: Windows App), which says nothing about sound.
private var soundChanges: [Date] = []
private var playingPIDs: Set<pid_t>?
private var vanishedAt: Date?

/// Delay before deciding: past the KVM hub grace (3 s) and the hub debounce, and the display grace (3 s).
private let decideAfter: TimeInterval = 6
/// Reads go here, not on apiQueue: a slow answer mustn't hold up an unlock's power-on.
private let readQueue = DispatchQueue(label: "kef.read", attributes: .concurrent)

/// Every power-on of ours (update's ON, Use Speaker, a re-wake).
func speakerPoweredOn() { lastWake = Date(); leftOff = false; seenSinceWake = false; cancelCheck() }
/// Our own menu, hotkey or Shortcuts put it in standby.
func speakerTurnedOffByHand() {
  leftOff = true; cancelCheck()
  log("speaker turned off in KEFControl: left off until the next power-on")
}
private func cancelCheck() { check?.cancel(); check = nil; checkTries = 0 }

/// The KEF's audio device appeared: whoever turned it back on (remote, KEF Connect) wants it on again.
func kefCameBack() {
  cancelCheck()
  seenSinceWake = true
  if leftOff && active { leftOff = false; lastWake = Date(); log("speaker turned back on: keeping it on again") }
}

/// The KEF's audio device just vanished (from reconcile).
func kefVanished() {
  guard active, !leftOff else { return }
  vanishedAt = Date()
  cancelCheck()
  scheduleCheck(after: decideAfter)
}
private func scheduleCheck(after t: TimeInterval) {
  let w = DispatchWorkItem { check = nil; decide("vanished") }
  check = w
  DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: w)
}
/// Couldn't decide yet (no answer, our USB restart running): look again, for up to ~2 minutes.
private func retryCheck() {
  checkTries += 1
  guard checkTries <= 8, check == nil else { return }
  let n = checkTries
  let w = DispatchWorkItem { check = nil; decide("vanished") }
  check = w; checkTries = n   // (cancelCheck isn't involved here)
  DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: w)
}

/// From the 10 s poll.
func stayOnPoll() {
  sampleSound()
  // Safety net, only for a power-on that never came through. A vanish after it came is kefVanished's.
  guard active, !leftOff, !seenSinceWake, check == nil, !checking, findDevice() == nil else { return }
  let since = lastWake ?? .distantPast
  guard Date().timeIntervalSince(since) > 60, Date().timeIntervalSince(lastSafetyCheck) > 60 else { return }
  lastSafetyCheck = Date()
  decide("missing")
}

/// Apps other than us that are playing right now (any output device).
private func othersPlaying() -> Set<pid_t> {
  var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                     mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
  var size: UInt32 = 0
  let sys = AudioObjectID(kAudioObjectSystemObject)
  var out = Set<pid_t>()
  guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &size) == noErr, size > 0 else { return out }
  var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
  guard AudioObjectGetPropertyData(sys, &a, 0, nil, &size, &ids) == noErr else { return out }
  let me = ProcessInfo.processInfo.processIdentifier
  for p in ids {
    var pa = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var pid: pid_t = 0; var s = UInt32(MemoryLayout<pid_t>.size)
    guard AudioObjectGetPropertyData(p, &pa, 0, nil, &s, &pid) == noErr, pid != me else { continue }
    var ra = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningOutput, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var running: UInt32 = 0; s = UInt32(MemoryLayout<UInt32>.size)
    if AudioObjectGetPropertyData(p, &ra, 0, nil, &s, &running) == noErr, running != 0 { out.insert(pid) }
  }
  return out
}
private func sampleSound() {
  // Only while the KEF is here: streams stopping because it vanished aren't anyone playing.
  guard active, findDevice() != nil else { playingPIDs = nil; return }
  let now = othersPlaying()
  if let before = playingPIDs, before != now {
    soundChanges.append(Date())
    if soundChanges.count > 20 { soundChanges.removeFirst() }
  }
  playingPIDs = now
}

private enum Block { case none, wait, never }
/// Why we can't act now: `.wait` for things that pass (try again), `.never` for this episode.
private func blocker() -> Block {
  if !active || !autoPower || leftOff || previewMode || findDevice() != nil { return .never }
  if kvmMode && kvmHub.isEmpty { return .never }   // can't tell whether the other computer has it
  if deskSwitchedAway() { return .never }
  if usbRestartRecent() { return .wait }           // our own Bravo HD restart
  return .none
}

private func decide(_ why: String) {
  guard !checking else { if why == "vanished" { retryCheck() }; return }
  switch blocker() {
  case .never: return
  case .wait: if why == "vanished" { retryCheck() }; return
  case .none: break
  }
  checking = true
  let gen = currentPowerGen()
  readQueue.async {
    let src = currentSourceSync(timeout: 3)
    let autoMins = src == "standby" && why == "vanished" ? autoStandbyMinutes() : nil
    DispatchQueue.main.async {
      checking = false
      guard gen == currentPowerGen() else { return }
      switch blocker() {
      case .never: return
      case .wait: if why == "vanished" { retryCheck() }; return
      case .none: break
      }
      guard let src else {
        log("speaker gone and not answering (\(why))")
        if why == "vanished" { retryCheck() }
        return
      }
      guard src == "standby" else {
        if src == "usb" { log("speaker on usb but its audio device is missing (\(why))") }   // USB trouble: see USBRecovery
        else { leftOff = true; log("speaker switched to \(src): left alone until it's back on usb or the next power-on") }
        return
      }
      let now = Date()
      if why == "vanished" {
        // Only a vanish can be "again": the device came back after the re-wake and went once more.
        if let r = lastRewake, now.timeIntervalSince(r) < 120 {
          leftOff = true
          log("speaker went to standby again right after being turned back on: left off until the next power-on")
          return
        }
        // Auto-standby can't come sooner than its time after the last power-on or sound (its idle
        // clock restarts on both). No auto-standby configured (or unknown) means any standby was by hand.
        // Changes in the last 15 s before the vanish may be the vanish itself (streams stopping).
        let cutoff = (vanishedAt ?? now).addingTimeInterval(-15)
        let lastSound = soundChanges.last(where: { $0 < cutoff })
        let quietSince = max(lastWake ?? .distantPast, lastSound ?? .distantPast)
        let quiet = now.timeIntervalSince(quietSince)
        guard let mins = autoMins, quiet >= Double(mins) * 60 - 60 else {
          leftOff = true
          log(String(format: "speaker went to standby after %.0f min quiet (auto-standby %@): turned off by hand, left off until the next power-on",
                     quiet / 60, autoMins.map { "\($0) min" } ?? "off"))
          return
        }
        log(String(format: "speaker went to standby by itself after %.0f min quiet (its %d min auto-standby): turning it back on", quiet / 60, mins))
        lastRewake = now
      } else {
        log("speaker in standby while in use, power-on didn't come through: turning it on")
      }
      speakerPoweredOn()
      wantDefault = true
      let g = bumpPowerGen()
      apiQueue.async { setSource("usb", attempts: 3, gen: g) }
    }
  }
}

/// The speaker's auto-standby time in minutes, or nil (never, or unknown). Synchronous: off main.
private func autoStandbyMinutes() -> Int? {
  guard !host.isEmpty else { return nil }
  var c = URLComponents(); c.scheme = "http"; c.host = host; c.path = "/api/getData"
  c.queryItems = [.init(name: "path", value: "settings:/kef/host/standbyMode"), .init(name: "roles", value: "value")]
  guard let url = c.url else { return nil }
  var req = URLRequest(url: url, timeoutInterval: 3); req.cachePolicy = .reloadIgnoringLocalCacheData
  let sem = DispatchSemaphore(value: 0); var mode: String?
  URLSession.shared.dataTask(with: req) { data, _, _ in
    if let data, let a = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] { mode = a.first?["kefStandbyMode"] as? String }
    sem.signal()
  }.resume()
  sem.wait()
  // "standby_20mins", "standby_30mins", "standby_60mins"; "standby_none" = never.
  guard let mode, let r = mode.range(of: #"\d+"#, options: .regularExpression) else { return nil }
  return Int(mode[r])
}
