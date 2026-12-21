// What the menu shows about the speaker, and the changes made from it (power, source, volume, mute, tuning).
import AppKit
import CommonCrypto
import ServiceManagement
import CoreAudio
import CryptoKit
import SwiftUI
import WidgetKit

struct Source: Identifiable, Hashable { let id: String, label: String, icon: String }
let sources: [Source] = [
  .init(id: "usb", label: "USB", icon: "cable.connector"),
  .init(id: "wifi", label: "Wi‑Fi", icon: "wifi"),
  .init(id: "bluetooth", label: "Bluetooth", icon: "dot.radiowaves.left.and.right"),
  .init(id: "tv", label: "TV", icon: "tv"),
  .init(id: "optic", label: "Optical", icon: "fibrechannel"),
]

// MARK: speaker model
@MainActor
final class SpeakerModel: ObservableObject {
  @Published var reachable = false
  private var misses = 0
  /// Away from the desk (or the monitor is on another computer): the popover shows that and touches nothing.
  @Published var away = false
  /// The speaker's own volume (player:volume), for the popover slider.
  @Published var volume = 0
  @Published var muted = false
  /// The speaker's event feed is working: polling can be rare (see MenuBar.rescheduleTimer).
  var eventsLive = false { didSet { if eventsLive != oldValue { menuBar?.rescheduleTimer() } } }
  private var volumeTask: Task<Void, Never>?
  private var volumeEditedAt = Date.distantPast
  @Published var loaded = false
  @Published var name = "KEF speaker"
  @Published var source = "standby"
  @Published var maxVolume: Double = 100
  @Published var format: String?
  @Published var tune: Tune?
  private var tuneTask: Task<Void, Never>?        // a pending tuning write; refreshes leave `tune` alone meanwhile
  private var tuneGeneration = 0                   // bumped by every edit, so an in-flight read can't undo it
  private var refreshSeq = 0                       // newest refresh wins; late replies are dropped
  @Published var streaming = false
  @Published var handedOff = false { didSet { if handedOff && !oldValue { handedOffAt = Date() } } }
  var handedOffAt = Date.distantPast
  @Published var handoffTarget = ""
  /// Handed off, but the output moved off the headset while it's still connected (main.swift `handoffParked`).
  @Published var handoffParked = false
  @Published var pending: Pending?          // an action in flight, shown until the speaker confirms it
  @Published var pendingSource: String?     // optimistic source selection
  /// A short message in the header after something didn't work ("Couldn't switch to TV"), cleared after a few seconds.
  @Published var notice: String?
  /// What KEFControl last did by itself, newest first (see Activity.swift).
  @Published var activity: [ActivityItem] = []
  /// Per source: how often a switch to it failed (its icon shakes) or was confirmed (one bounce). Counters per
  /// source, so a symbol effect fires on that icon only.
  @Published var sourceFailures: [String: Int] = [:]
  @Published var sourceConfirmations: [String: Int] = [:]
  private var noticeID = 0
  func flash(_ text: String) {
    noticeID &+= 1
    let id = noticeID
    withAnimation(.snappy) { notice = text }
    Task { try? await Task.sleep(nanoseconds: 2_500_000_000); if id == noticeID { withAnimation(.snappy) { notice = nil } } }
  }
  var staticLoaded = false

  enum Pending: Equatable { case waking, sleeping }
  var busy: Bool { pending != nil }
  var pendingSince: Date?

  /// The speaker's tuning (kef:eqProfile/v2), in its own units.
  struct Tune: Equatable {
    var deskMode: Bool, desk: Double      // desk compensation, −10…0 dB
    var wallMode: Bool, wall: Double      // wall compensation, −10…0 dB
    var bass: String                      // less · standard · extra
    var treble: Double                    // −3…+3 dB
  }

  var isOn: Bool { reachable && source != "standby" }

  /// A different speaker was chosen: forget everything about the old one.
  func reset() {
    stopEvents()
    tuneTask?.cancel(); tuneTask = nil; volumeTask?.cancel()
    staticLoaded = false; loaded = false; reachable = false; tune = nil; name = "KEF speaker"; maxVolume = 100
    Task { await refresh() }
    if !away { startEvents() }
  }

  /// Popover volume slider: the UI moves now, the speaker follows (debounced), and speaker events
  /// don't pull the slider back while you're dragging.
  private var muteEditedAt = Date.distantPast
  func setMuted(_ m: Bool) {
    guard isOn, !away else { return }
    withAnimation(.snappy(duration: 0.2)) { muted = m }
    muteEditedAt = Date()
    Task { _ = await KEF.set("settings:/mediaPlayer/mute", "bool_", m) }
  }

  func setVolume(_ v: Int) {
    if muted { setMuted(false) }   // turning it up (or down) means you want to hear it
    volume = v
    volumeEditedAt = Date()
    volumeTask?.cancel()
    volumeTask = Task {
      try? await Task.sleep(nanoseconds: 120_000_000)
      guard !Task.isCancelled else { return }
      await KEF.set("player:volume", "i32_", v)
    }
  }

  // MARK: live events
  // The speaker's event queue (/api/event/modifyQueue + long-poll pollQueue, verified on firmware 3.1):
  // a source or volume change made anywhere (remote, KEF Connect, the speaker's buttons, auto-standby)
  // shows here within a second. The 20 s poll stays as a fallback.
  private var eventTask: Task<Void, Never>?
  func startEvents() {
    // Not while the Mac is locked, asleep or switched to another user: nobody sees it (MenuBar.inUseChanged).
    guard eventTask == nil, !host.isEmpty, !previewMode, macInUse() else { return }
    let speaker = host
    eventTask = Task { [weak self] in
      var backoff: UInt64 = 2, wasDown = false, announced = false
      while !Task.isCancelled {
        guard let q = await KEFEvents.subscribe(at: speaker) else {
          if !wasDown { wasDown = true; log("events: speaker not answering, retrying") }
          self?.eventsLive = false
          try? await Task.sleep(nanoseconds: backoff * 1_000_000_000); backoff = min(backoff * 2, 60); continue
        }
        if wasDown || !announced { log(wasDown ? "events: live again" : "events: live"); announced = true }
        wasDown = false
        self?.eventsLive = true
        var polls = 0
        while !Task.isCancelled {
          guard let events = await KEFEvents.poll(q, at: speaker) else { break }   // queue gone (reboot, network): subscribe again
          polls += 1
          guard let self, speaker == host else { return }
          self.apply(events)
        }
        guard !Task.isCancelled else { break }
        self?.eventsLive = false
        // A queue that fails at once (a speaker or firmware whose pollQueue errors) mustn't turn into a tight
        // subscribe/poll loop against the speaker: back off as for a missing answer. A queue that worked for
        // a while (then the speaker rebooted) starts over gently.
        if polls == 0 { try? await Task.sleep(nanoseconds: backoff * 1_000_000_000); backoff = min(backoff * 2, 60) }
        else { backoff = 2; try? await Task.sleep(nanoseconds: 1_000_000_000) }
      }
    }
  }
  func stopEvents() { eventTask?.cancel(); eventTask = nil; eventsLive = false }

  private func apply(_ events: [[String: Any]]) {
    var sourceChanged = false
    for e in events {
      guard let path = e["path"] as? String, let v = e["itemValue"] as? [String: Any], let t = v["type"] as? String else { continue }
      switch path {
      case "settings:/kef/play/physicalSource":
        if let src = v[t] as? String, src != source { sourceChanged = true }
      case "player:volume":
        if let n = v[t] as? Int, Date().timeIntervalSince(volumeEditedAt) > 2 { withAnimation(.snappy(duration: 0.2)) { volume = n } }
      case "settings:/mediaPlayer/mute":
        if let m = v[t] as? Bool, Date().timeIntervalSince(muteEditedAt) > 2 { withAnimation(.snappy(duration: 0.2)) { muted = m } }
      default: break
      }
    }
    // A full refresh: power, source, tuning and the icon move together, as with the poll.
    if sourceChanged { Task { await refresh() } }
  }

  /// `withTune`: also read the tuning profile (the biggest answer). The closed-menu timer skips it;
  /// opening the menu and a source change read it.
  func refresh(withTune: Bool = true) async {
    streaming = stream != nil
    format = currentFormatText()
    handedOff = handoffEnabled && main_handedOff()
    handoffTarget = main_handoffTarget()
    handoffParked = handedOff && main_handoffParked()
    refreshSeq &+= 1
    let seq = refreshSeq
    let s = host.isEmpty ? nil : await KEF.get("settings:/kef/play/physicalSource") as? String
    guard seq == refreshSeq else { return }   // a newer refresh started meanwhile: its answer counts
    guard let s else {
      // One missed answer (booting, a Wi-Fi hiccup) isn't "not reachable": ask once more first.
      misses += 1
      if misses == 1 && reachable { Task { try? await Task.sleep(nanoseconds: 1_500_000_000); await refresh() }; return }
      reachable = false; loaded = true; menuBar?.refreshIcon(); return
    }
    misses = 0
    reachable = true
    source = s
    if isOn, Date().timeIntervalSince(volumeEditedAt) > 2, let v = await KEF.get("player:volume") as? Int, seq == refreshSeq { volume = v }
    if isOn, Date().timeIntervalSince(muteEditedAt) > 2, let m = await KEF.get("settings:/mediaPlayer/mute") as? Bool, seq == refreshSeq { muted = m }
    if !staticLoaded { await loadStatic() }
    if withTune, tuneTask == nil { await loadTune() }   // picks up changes made in KEF Connect too
    loaded = true
    menuBar?.refreshIcon()
  }

  private func loadStatic() async {
    // Read everything for this speaker first, and keep it only if it's still the chosen one
    // (reset() for another speaker may run while these are in flight).
    let speaker = host
    let n = await KEF.get("settings:/deviceName", at: speaker) as? String
    let limited = (await KEF.get("settings:/kef/host/volumeLimit", at: speaker) as? Bool) == true
    let mv = limited ? await KEF.get("settings:/kef/host/maximumVolume", at: speaker) as? Int : nil
    guard speaker == host, !staticLoaded else { return }
    if let n { name = n }
    if let mv { maxVolume = Double(mv) }
    staticLoaded = true
  }

  private func loadTune() async {
    let gen = tuneGeneration
    guard let eq = await KEF.get("kef:eqProfile/v2") as? [String: Any],
          gen == tuneGeneration, tuneTask == nil else { return }   // you edited meanwhile: keep your edit
    let t = Tune(deskMode: (eq["deskMode"] as? Bool) ?? false, desk: (eq["deskModeSetting"] as? Double) ?? 0,
                 wallMode: (eq["wallMode"] as? Bool) ?? false, wall: (eq["wallModeSetting"] as? Double) ?? 0,
                 bass: (eq["bassExtension"] as? String) ?? "standard", treble: (eq["trebleAmount"] as? Double) ?? 0)
    if t != tune { withAnimation(.snappy) { tune = t } }
  }

  /// Optimistic tuning change: the UI moves now; the speaker gets one signed write after you pause.
  func setTune(_ t: Tune) {
    tune = t
    tuneGeneration &+= 1
    let speaker = host
    tuneTask?.cancel()
    tuneTask = Task {
      try? await Task.sleep(nanoseconds: 300_000_000)
      guard !Task.isCancelled else { return }
      guard let current = await KEF.get("kef:eqProfile/v2", at: speaker) as? [String: Any], !Task.isCancelled else {
        if !Task.isCancelled { tuneTask = nil; flash("Couldn't save the tuning"); await loadTune() }
        return
      }
      var p = current
      p["deskMode"] = t.deskMode; p["deskModeSetting"] = t.desk
      p["wallMode"] = t.wallMode; p["wallModeSetting"] = t.wall
      p["bassExtension"] = t.bass; p["trebleAmount"] = t.treble
      let ok = await KEF.signedSet("kef:eqProfile/v2", value: ["type": "kefEqProfileV2", "kefEqProfileV2": p], at: speaker)
      guard !Task.isCancelled else { return }
      if ok {
        log("tuning: desk \(t.deskMode ? "\(t.desk) dB" : "off"), wall \(t.wallMode ? "\(t.wall) dB" : "off"), bass \(t.bass), treble \(t.treble) dB")
      } else { flash("Couldn't save the tuning") }
      tuneTask = nil
      await loadTune()   // confirm (or revert) from what the speaker actually has
    }
  }

  /// Power on/off, then poll until the speaker itself confirms (max ~10 s).
  func setPower(_ on: Bool) {
    guard pending == nil, !away else { return }   // away: the speaker at home isn't ours to switch
    guard reachable || on else { NSSound.beep(); return }   // can't send standby to a speaker we can't reach
    withAnimation(.snappy) { pending = on ? .waking : .sleeping }
    pendingSince = Date()
    if on { useSpeaker() } else { speakerTurnedOffByHand(); Task { await KEF.set("settings:/kef/play/physicalSource", "kefPhysicalSource", "standby") } }
    Task {
      for _ in 0..<14 {
        try? await Task.sleep(nanoseconds: 700_000_000)
        await refresh()
        if isOn == on { break }
      }
      withAnimation(.snappy) { pending = nil }
      menuBar?.publishStatus()
    }
  }
  /// Optimistic: highlight moves now, reverts if the speaker doesn't follow.
  func setSource(_ id: String) {
    guard id != source, pendingSource == nil else { return }
    withAnimation(.snappy(duration: 0.3)) { pendingSource = id }
    Task {
      let ok = await KEF.set("settings:/kef/play/physicalSource", "kefPhysicalSource", id)
      if ok { for _ in 0..<6 { await refresh(); if source == id { break }; try? await Task.sleep(nanoseconds: 500_000_000) } }
      withAnimation(.snappy(duration: 0.3)) { pendingSource = nil }
      if source == id {
        sourceConfirmations[id, default: 0] &+= 1
      } else {
        // The highlight slides back; say why, where you're already looking.
        sourceFailures[id, default: 0] &+= 1
        flash("Couldn't switch to \(sources.first { $0.id == id }?.label ?? id)")
        NSSound.beep()
      }
    }
  }
  var shownSource: String { pendingSource ?? source }

}
// main.swift globals, read through functions so the model stays the only UI state
func main_handedOff() -> Bool { handedOff }
func main_handoffTarget() -> String { handoffTarget }
func main_handoffParked() -> Bool { handoffParked }
