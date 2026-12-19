// KEFControl menu bar UI: main view (power, source, audio) and a Settings page
// (speaker, Mac audio device, desk display, headset handoff, behaviour).
// Away from the desk the icon stays, dimmed, and the popover only says the speaker is left alone.
// Firmware note: the LSX II accepts writes for source/power, volume and mute only;
// Firmware 3.x runs the web API in authMode "setData": plain writes work for source/volume, but
// tuning (kef:eqProfile/v2) must be signed (HMAC_SHA256_AES256, see KEF.signedSet).
import AppKit
import CommonCrypto
import ServiceManagement
import CoreAudio
import CryptoKit
import SwiftUI
import WidgetKit

var menuBar: MenuBar?
/// Posted by a second launch: the running copy shows its icon and popover.
let showNotification = Notification.Name("com.mrtnplm.kefcontrol.show")

// MARK: async speaker API (UI side; the helper's power calls stay synchronous in main.swift)
enum KEF {
  /// nil for an empty or malformed host (typed by hand in defaults), instead of crashing.
  static func url(_ endpoint: String, at h: String = host, query: [URLQueryItem]? = nil) -> URL? {
    guard !h.isEmpty else { return nil }
    var c = URLComponents(); c.scheme = "http"; c.host = h; c.path = "/api/" + endpoint; c.queryItems = query
    return c.url
  }
  static func get(_ path: String, at h: String = host) async -> Any? {
    guard let u = url("getData", at: h, query: [.init(name: "path", value: path), .init(name: "roles", value: "value")]) else { return nil }
    var req = URLRequest(url: u, timeoutInterval: 3)
    req.cachePolicy = .reloadIgnoringLocalCacheData
    guard let (data, resp) = try? await URLSession.shared.data(for: req),
          (resp as? HTTPURLResponse)?.statusCode == 200,
          let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]], let first = arr.first
    else { return nil }
    if let t = first["type"] as? String, let v = first[t] { return v }   // {"type":"i32_","i32_":50}
    return first
  }
  @discardableResult
  static func set(_ path: String, _ type: String, _ value: Any, at h: String = host) async -> Bool {
    let body: [String: Any] = ["path": path, "roles": "value", "value": ["type": type, type: value]]
    guard let u = url("setData", at: h) else { return false }
    var req = URLRequest(url: u, timeoutInterval: 3)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try? JSONSerialization.data(withJSONObject: body)
    guard let (data, resp) = try? await URLSession.shared.data(for: req) else { return false }
    let ok = (resp as? HTTPURLResponse)?.statusCode == 200 && !(String(data: data, encoding: .utf8) ?? "").contains("\"error\"")
    if !ok { log("ui: set \(path) failed") }
    return ok
  }
}

/// The speaker's event queue. subscribe → queue id; poll → events, [] on a quiet timeout, nil when the
/// queue is gone or the speaker doesn't answer.
enum KEFEvents {
  static let paths = ["settings:/kef/play/physicalSource", "player:volume", "settings:/mediaPlayer/mute"]
  static func subscribe(at h: String) async -> String? {
    guard let u = KEF.url("event/modifyQueue", at: h) else { return nil }
    var req = URLRequest(url: u, timeoutInterval: 5)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let body: [String: Any] = ["subscribe": paths.map { ["path": $0, "type": "itemWithValue"] }, "unsubscribe": [Any]()]
    req.httpBody = try? JSONSerialization.data(withJSONObject: body)
    guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
          let id = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? String, !id.isEmpty else { return nil }
    return id   // "{uuid}", braces included
  }
  static func poll(_ queue: String, at h: String) async -> [[String: Any]]? {
    guard let u = KEF.url("event/pollQueue", at: h, query: [.init(name: "queueId", value: queue), .init(name: "timeout", value: "25")]) else { return nil }
    var req = URLRequest(url: u, timeoutInterval: 35)
    req.cachePolicy = .reloadIgnoringLocalCacheData
    guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
          let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
    return arr
  }
}

extension KEF {
  /// Signed write for protected paths (authMode "setData"): per-request 6-byte salt,
  /// key = SHA256(salt + web password), value AES-256-CBC encrypted, request HMAC-signed.
  /// Scheme as implemented by the Home Assistant KEF integration (EvotecIT/homeassistant-kef).
  static func signedSet(_ path: String, value: Any, at h: String = host,
                        password: String = prefs.string(forKey: "webPassword") ?? "") async -> Bool {
    func random(_ n: Int) -> Data? {
      var d = Data(count: n)
      let ok = d.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, n, $0.baseAddress!) } == errSecSuccess
      return ok ? d : nil
    }
    guard let salt = random(6), let iv = random(16) else { log("signed set \(path): no random bytes"); return false }
    let saltB64 = salt.base64EncodedString()
    let key = Data(SHA256.hash(data: salt + Data(password.utf8)))
    guard let plain = try? JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes]) else { return false }
    // AES-256-CBC, PKCS7, random IV prepended
    let pad = 16 - plain.count % 16
    let padded = plain + Data(repeating: UInt8(pad), count: pad)
    var out = Data(count: padded.count + 16); var moved = 0
    let st = out.withUnsafeMutableBytes { o in padded.withUnsafeBytes { p in key.withUnsafeBytes { k in iv.withUnsafeBytes { v in
      CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), 0, k.baseAddress, 32, v.baseAddress,
              p.baseAddress, padded.count, o.baseAddress, o.count, &moved) } } } }
    guard st == kCCSuccess else { return false }
    out.count = moved
    let enc = (iv + out).base64EncodedString()
    guard let pathJSON = try? JSONSerialization.data(withJSONObject: path, options: [.fragmentsAllowed, .withoutEscapingSlashes]),
          let pathStr = String(data: pathJSON, encoding: .utf8) else { return false }
    let body = "{\"path\":\(pathStr),\"role\":\"value\",\"value\":\"\(enc)\"}"
    guard let u = KEF.url("setData", at: h) else { return false }
    let url = u.absoluteString
    let ts = String(Int(Date().timeIntervalSince1970 * 1000))
    let sig = Data(HMAC<SHA256>.authenticationCode(for: Data("user.\(saltB64).\(ts).\(url).\(body)".utf8), using: SymmetricKey(data: key)))
    var req = URLRequest(url: u, timeoutInterval: 4)
    req.httpMethod = "POST"; req.httpBody = Data(body.utf8)
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("HMAC_SHA256_AES256 \(Data("user".utf8).base64EncodedString()).\(saltB64).\(ts).\(sig.base64EncodedString())", forHTTPHeaderField: "Authorization")
    guard let (data, resp) = try? await URLSession.shared.data(for: req) else { log("ui: signed set \(path) failed (network)"); return false }
    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
    let ok = code == 200 && !(String(data: data, encoding: .utf8) ?? "").contains("\"error\"")
    if !ok { log("ui: signed set \(path) failed: HTTP \(code)\(code == 401 ? " (speaker has a web password?)" : "")") }
    return ok
  }
}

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
  @Published var handedOff = false
  @Published var handoffTarget = ""
  @Published var pending: Pending?          // an action in flight, shown until the speaker confirms it
  @Published var pendingSource: String?     // optimistic source selection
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
    Haptics.tick()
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
        if !Task.isCancelled { tuneTask = nil; NSSound.beep(); await loadTune() }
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
        Haptics.done()
      } else { NSSound.beep() }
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
        if isOn == on { Haptics.done(); break }
      }
      withAnimation(.snappy) { pending = nil }
      menuBar?.publishStatus()
    }
  }
  /// Optimistic: highlight moves now, reverts if the speaker doesn't follow.
  func setSource(_ id: String) {
    guard id != source, pendingSource == nil else { return }
    withAnimation(.snappy(duration: 0.3)) { pendingSource = id }
    Haptics.tick()
    Task {
      let ok = await KEF.set("settings:/kef/play/physicalSource", "kefPhysicalSource", id)
      if ok { for _ in 0..<6 { await refresh(); if source == id { break }; try? await Task.sleep(nanoseconds: 500_000_000) } }
      else { NSSound.beep() }
      withAnimation(.snappy(duration: 0.3)) { pendingSource = nil }
    }
  }
  var shownSource: String { pendingSource ?? source }

}
// main.swift globals, read through functions so the model stays the only UI state
func main_handedOff() -> Bool { handedOff }
func main_handoffTarget() -> String { handoffTarget }

// MARK: what's around: KEF speakers on the network, Mac outputs, displays
struct FoundSpeaker: Identifiable, Hashable { var id: String { host }; let host: String; let label: String; let model: String }
struct OutputDevice: Identifiable, Hashable { var id: String { uid }; let uid: String; let name: String; let maker: String; let headsetLike: Bool; let icon: String }
struct DisplayInfo: Identifiable, Hashable { var id: String { key }; let key: String; let name: String }

@MainActor
final class Discovery: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
  @Published var speakers: [FoundSpeaker] = []
  @Published var searching = false
  @Published var outputs: [OutputDevice] = []
  @Published var displays: [DisplayInfo] = []
  private var browser: NetServiceBrowser?
  private var pending: [NetService] = []
  private var scanTask: Task<Void, Never>?

  func scan() {
    outputs = Discovery.listOutputs()
    displays = NSScreen.screens.compactMap { s in
      guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
      // README screenshots must not show the real monitor (-previewDisplay "Studio Display").
      let name = previewMode ? (prefs.string(forKey: "previewDisplay") ?? s.localizedName) : s.localizedName
      return DisplayInfo(key: displayKey(CGDirectDisplayID(n.uint32Value)), name: name)
    }
    browser?.stop(); pending = []; speakers = []; searching = true
    let b = NetServiceBrowser(); b.delegate = self; browser = b
    b.searchForServices(ofType: "_kef-info._tcp.", inDomain: "local.")
    scanTask?.cancel()   // an earlier scan's timer must not stop this one
    scanTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: 6_000_000_000)
      guard !Task.isCancelled, let self else { return }
      self.searching = false; self.browser?.stop()
    }
  }

  static func listOutputs() -> [OutputDevice] {
    var a = addr(kAudioHardwarePropertyDevices)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(systemObject, &a, 0, nil, &size) == noErr else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(systemObject, &a, 0, nil, &size, &ids) == noErr else { return [] }
    return ids.compactMap { id in
      var sa = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
      var ss: UInt32 = 0
      guard AudioObjectGetPropertyDataSize(id, &sa, 0, nil, &ss) == noErr, ss > 0 else { return nil }
      var ma = addr(kAudioObjectPropertyManufacturer)
      var m: Unmanaged<CFString>?; var ms = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
      let maker = AudioObjectGetPropertyData(id, &ma, 0, nil, &ms, &m) == noErr ? (m?.takeRetainedValue() as String? ?? "") : ""
      let icon: String
      switch transport(id) {
      case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: icon = "dot.radiowaves.left.and.right"
      case kAudioDeviceTransportTypeAirPlay: icon = "airplayaudio"
      case kAudioDeviceTransportTypeUSB: icon = name(id).lowercased().contains("arctis") || name(id).lowercased().contains("head") ? "headphones" : "cable.connector"
      default: icon = "speaker.wave.2"
      }
      return OutputDevice(uid: deviceUID(id), name: name(id), maker: maker, headsetLike: isDeliberate(id), icon: icon)
    }
  }

  nonisolated func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
    MainActor.assumeIsolated {
      pending.append(service)
      service.delegate = self
      service.resolve(withTimeout: 5)
    }
  }
  nonisolated func netServiceDidResolveAddress(_ sender: NetService) {
    MainActor.assumeIsolated {
      guard let h = sender.hostName?.trimmingCharacters(in: CharacterSet(charactersIn: ".")), !h.isEmpty else { return }
      let model = sender.name.split(separator: "@").last.map(String.init) ?? "KEF"
      Task {
        let fetched = await KEF.get("settings:/deviceName", at: h) as? String
        let label = prefs.string(forKey: "previewName") ?? fetched ?? sender.name
        if !speakers.contains(where: { $0.host == h }) {
          speakers.append(FoundSpeaker(host: h, label: label, model: model))
          speakers.sort { $0.label < $1.label }
        }
      }
    }
  }
}

// MARK: feel: haptics, press/hover, toast
enum Haptics {
  /// Light tick for a selection (only felt on Force Touch trackpads).
  static func tick() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
  /// Confirmation that the speaker did what was asked.
  static func done() { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
}

/// Buttons sink a little when pressed.
struct PressScale: ButtonStyle {
  var scale: CGFloat = 0.94
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .contentShape(Rectangle())   // the whole label is clickable, not just its drawn pixels
      .scaleEffect(configuration.isPressed ? scale : 1)
      .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
  }
}

/// Soft rounded highlight under the pointer.
struct HoverBackground: ViewModifier {
  var radius: CGFloat = 8
  var enabled = true
  @State private var hover = false
  func body(content: Content) -> some View {
    content
      .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
        .fill(Color.primary.opacity(hover && enabled ? 0.06 : 0)))
      .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
  }
}
extension View {
  func hoverBackground(radius: CGFloat = 8, enabled: Bool = true) -> some View { modifier(HoverBackground(radius: radius, enabled: enabled)) }
}

struct Toast: View {
  let text: String
  var body: some View {
    Label(text, systemImage: "checkmark.circle.fill")
      .font(.system(size: 11.5, weight: .medium))
      .symbolRenderingMode(.multicolor)
      .padding(.horizontal, 12).padding(.vertical, 7)
      .background(Capsule().fill(.regularMaterial))
      .overlay(Capsule().strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
      .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
  }
}

/// A pulsing status dot: steady when settled, breathing while something is in flight.
struct StatusDot: View {
  let color: Color
  var pulsing = false
  var body: some View {
    ZStack {
      if pulsing {
        Circle().fill(color.opacity(0.35)).frame(width: 7, height: 7)
          .phaseAnimator([false, true]) { v, big in v.scaleEffect(big ? 2.2 : 1).opacity(big ? 0 : 1) }
            animation: { _ in .easeOut(duration: 1.0) }
      }
      Circle().fill(color).frame(width: 7, height: 7)
    }
    .frame(width: 10, height: 10)
    .animation(.easeInOut(duration: 0.25), value: color)
  }
}

// MARK: building blocks
struct IconTile: View {
  let symbol: String, color: Color
  var size: CGFloat = 22
  var body: some View {
    RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
      .fill(color.gradient)
      .frame(width: size, height: size)
      .overlay(Image(systemName: symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
        .contentTransition(.symbolEffect(.replace)))
      .animation(.snappy, value: symbol)
  }
}

struct Card<Content: View>: View {
  let title: String?
  @ViewBuilder var content: Content
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let title { Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary) }
      content
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(groupFill))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator.opacity(0.5), lineWidth: 0.5))
  }
}

struct SettingRow<Trailing: View>: View {
  let symbol: String, color: Color, title: String
  var detail: String? = nil
  @ViewBuilder var trailing: Trailing
  var body: some View {
    HStack(spacing: 10) {
      IconTile(symbol: symbol, color: color)
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.system(size: 12.5))
        if let detail {
          Text(detail).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(2)
            .fixedSize(horizontal: false, vertical: true).contentTransition(.opacity)
        }
      }
      Spacer(minLength: 8)
      trailing
    }
  }
}

/// Icon + title with a full-width menu underneath and a live status line.
struct PickerRow<P: View>: View {
  let symbol: String, color: Color, title: String
  var status: (text: String, color: Color)? = nil
  @ViewBuilder var picker: P
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        IconTile(symbol: symbol, color: color)
        Text(title).font(.system(size: 12.5))
        Spacer(minLength: 0)
      }
      VStack(alignment: .leading, spacing: 4) {
        picker.labelsHidden().pickerStyle(.menu).controlSize(.small)
        if let status {
          HStack(spacing: 5) {
            StatusDot(color: status.color)
            Text(status.text).font(.system(size: 10.5)).foregroundStyle(.secondary).contentTransition(.opacity)
          }
          .animation(.easeInOut(duration: 0.2), value: status.text)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.leading, 32)
    }
  }
}

struct MiniSwitch: View {
  @Binding var isOn: Bool
  var body: some View {
    Toggle("", isOn: Binding(get: { isOn }, set: { v in withAnimation(.snappy) { isOn = v }; Haptics.tick() }))
      .toggleStyle(.switch).labelsHidden().controlSize(.mini)
  }
}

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
struct FadeIn: ViewModifier {
  @State private var shown = false
  func body(content: Content) -> some View {
    content.opacity(shown ? 1 : 0)
      .onAppear { withAnimation(.easeOut(duration: 0.15).delay(0.03)) { shown = true } }
  }
}

// MARK: root
struct ControllerView: View {
  @ObservedObject var model: SpeakerModel
  @StateObject var discovery = Discovery()
  @State var showSettings = false

  /// Swap pages in one step (no overlap, so the popover resizes once), then fade the new page in.
  func go(_ settings: Bool) {
    var t = Transaction(); t.disablesAnimations = true
    withTransaction(t) { showSettings = settings }
  }

  var body: some View {
    ZStack {
      if showSettings {
        SettingsView(model: model, discovery: discovery) { go(false) }.modifier(FadeIn())
      } else {
        MainView(model: model) { go(true) }.modifier(FadeIn())
      }
    }
    .padding(12)
    .frame(width: 340)
    .background(Color(nsColor: .windowBackgroundColor))   // solid: wallpaper never tints the text
    .background {   // ⌘, toggles Settings from anywhere in the popover
      Button("") { go(!showSettings) }.keyboardShortcut(",", modifiers: .command).opacity(0)
    }
    .onReceive(NotificationCenter.default.publisher(for: .kefShowMain)) { _ in if showSettings { go(false) } }
    .onReceive(NotificationCenter.default.publisher(for: .kefShowSettings)) { _ in if !showSettings { go(true) } }
  }
}
extension Notification.Name {
  /// The popover closed: next time it opens on the controls.
  static let kefShowMain = Notification.Name("kefShowMain")
  /// "Settings…" in the right-click menu.
  static let kefShowSettings = Notification.Name("kefShowSettings")
}

// MARK: main view
struct PowerButton: View {
  let isOn: Bool, busy: Bool, enabled: Bool
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      ZStack {
        Circle().fill(isOn ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(Color.primary.opacity(hover ? 0.1 : 0.06)))
        if busy {
          TimelineView(.animation) { ctx in
            Circle().trim(from: 0, to: 0.28)
              .stroke(isOn ? Color.white.opacity(0.9) : Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
              .rotationEffect(.degrees(ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360))
              .padding(2)
          }
        }
        Image(systemName: "power")
          .font(.system(size: 13, weight: .bold))
          .foregroundStyle(isOn ? Color.white : (hover ? Color.primary : Color.secondary))
          .symbolEffect(.pulse, isActive: busy)
      }
      .frame(width: 32, height: 32)
      .shadow(color: isOn ? Color.accentColor.opacity(0.35) : .clear, radius: hover ? 6 : 3, y: 1)
      .scaleEffect(hover && enabled ? 1.06 : 1)
    }
    .buttonStyle(PressScale(scale: 0.9))
    .disabled(!enabled)
    .opacity(enabled ? 1 : 0.45)
    .onHover { h in withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { hover = h } }
    .help(isOn ? "Put the speaker in standby" : "Turn the speaker on")
    .animation(.snappy, value: isOn)
  }
}

struct MainView: View {
  @ObservedObject var model: SpeakerModel
  @AppStorage("startVolume", store: prefs) var startVolume = 50   // the tick on the volume slider
  @ObservedObject var updates = Updates.shared.model
  let openSettings: () -> Void
  @Namespace private var sourceNS
  @State private var gearSpin = 0

  var sourceLabel: String { sources.first { $0.id == model.source }?.label ?? model.source.capitalized }
  var shortFormat: String? { model.format?.components(separatedBy: " · ").first }
  var formatIsLocked: Bool { model.format == "48 kHz · 24-bit" }

  var statusText: String {
    if model.away { return deskSwitchedAway() ? "Monitor is on another computer" : "Away from your desk" }
    if host.isEmpty { return "No speaker chosen" }
    if !model.loaded { return "Connecting…" }
    if model.pending == .waking { return "Waking up…" }
    if model.pending == .sleeping { return "Going to standby…" }
    if !model.reachable { return "Not reachable" }
    if model.isOn {
      if model.source == "usb" { return shortFormat.map { "On · USB · \($0)" } ?? "On · USB" }
      return "On · \(sourceLabel)"
    }
    if model.handedOff { return model.handoffTarget.count <= 18 ? "Standby · \(model.handoffTarget)" : "Standby · headset in use" }
    return "Standby"
  }
  var statusColor: Color {
    if model.away { return .gray }
    if model.busy { return .accentColor }
    return model.isOn ? .green : (model.reachable ? .orange : .red)
  }

  var body: some View {
    VStack(spacing: 10) {
      header
      if model.away {
        awayPanel.transition(.move(edge: .top).combined(with: .opacity))
      } else {
      if host.isEmpty || (model.loaded && !model.reachable && !model.busy) {
        notFoundPanel.transition(.move(edge: .top).combined(with: .opacity))
      }
      if model.reachable && !model.isOn {
        standbyPanel.transition(.move(edge: .top).combined(with: .opacity))
      }
      if model.isOn {
        sourcePicker.transition(.move(edge: .top).combined(with: .opacity))
        volumeRow.transition(.move(edge: .top).combined(with: .opacity))
        audioCard.transition(.move(edge: .top).combined(with: .opacity))
      }
      }
      footer
      // The very last thing, under the footer: an update never moves what your hand reaches for
      // (the icon's dot says it's here).
      if UpdateCard.shows(updates.phase) {
        UpdateCard(m: updates).transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(.snappy(duration: 0.3), value: model.away)
    .animation(.snappy(duration: 0.35), value: updates.phase)
    .animation(.snappy(duration: 0.3), value: model.isOn)
    .animation(.snappy(duration: 0.3), value: model.reachable)
    .animation(.snappy(duration: 0.3), value: model.handedOff)
  }

  var header: some View {
    HStack(spacing: 12) {
      IconTile(symbol: model.isOn ? "hifispeaker.fill" : "hifispeaker", color: model.isOn ? .accentColor : .gray, size: 40)
        .symbolEffect(.bounce, value: model.isOn)
      VStack(alignment: .leading, spacing: 3) {
        Text(model.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).contentTransition(.opacity)
        HStack(spacing: 4) {
          StatusDot(color: statusColor, pulsing: model.busy || !model.loaded)
          Text(statusText).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            .contentTransition(.numericText())
            .animation(.snappy, value: statusText)
        }
      }
      Spacer(minLength: 4)
      if !model.away { PowerButton(isOn: model.isOn || model.pending == .waking, busy: model.busy, enabled: model.reachable && !model.busy) {
        model.setPower(!model.isOn)
      } }
    }
    .padding(.horizontal, 4).padding(.top, 2)
  }

  /// Away from the desk: nothing here switches the speaker at home; Settings stay reachable.
  var awayPanel: some View {
    HStack(spacing: 10) {
      Image(systemName: deskSwitchedAway() ? "display.2" : "figure.walk")
        .font(.system(size: 18)).foregroundStyle(.secondary).frame(width: 28)
      VStack(alignment: .leading, spacing: 2) {
        Text("The speaker is left alone").font(.system(size: 12, weight: .medium))
        Text(deskSwitchedAway() ? "The other computer has it now." : (dockDisplay.isEmpty ? "Not at the desk." : "Your desk display isn't connected."))
          .font(.system(size: 10.5)).foregroundStyle(.secondary)
      }
      Spacer()
    }
    .padding(12)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(groupFill))
  }

  /// The speaker's own volume, live (events) and set as you drag.
  var volumeRow: some View {
    HStack(spacing: 10) {
      // The waves fill with the level, like Control Center's sound slider. Click: mute / unmute.
      Button { model.setMuted(!model.muted) } label: {
        Image(systemName: model.muted || model.volume == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill",
              variableValue: Double(model.volume) / Double(max(Int(model.maxVolume), 1)))
          .font(.system(size: 12)).foregroundStyle(model.muted ? Color.orange : .secondary)
          .frame(width: 20, height: 20, alignment: .leading)
          .contentTransition(.symbolEffect(.replace))
          .contentShape(Rectangle())
      }
      .buttonStyle(PressScale())
      .help(model.muted ? "Unmute the speaker" : "Mute the speaker")
      .accessibilityLabel(model.muted ? "Unmute" : "Mute")
      LevelSlider(value: Binding(get: { model.volume }, set: { _ in }), max: Int(model.maxVolume), tint: .accentColor,
                  help: startVolume > 0
                    ? "The speaker's volume now. Each time it turns on, it starts at \(startVolume) (the tick; change that in Settings → Volume at power-on)."
                    : "The speaker's volume now.",
                  marker: startVolume > 0 ? startVolume : nil) { model.setVolume($0) }
        .opacity(model.muted ? 0.45 : 1).animation(.snappy(duration: 0.2), value: model.muted)
      Text("\(model.volume)")
        .font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(.secondary)
        .frame(width: 26, alignment: .trailing)
        .contentTransition(.numericText(value: Double(model.volume)))
        .animation(.snappy(duration: 0.15), value: model.volume)
    }
    .padding(.horizontal, 12).padding(.vertical, 9)
    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(groupFill))
    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.separator.opacity(0.5), lineWidth: 0.5))
  }

  var notFoundPanel: some View {
    HStack(spacing: 10) {
      Image(systemName: host.isEmpty ? "hifispeaker.badge.plus" : "wifi.exclamationmark")
        .font(.system(size: 18)).foregroundStyle(.secondary).frame(width: 28)
        .symbolEffect(.pulse, isActive: !host.isEmpty)
      VStack(alignment: .leading, spacing: 2) {
        Text(host.isEmpty ? "Choose your speaker" : "Can't reach the speaker").font(.system(size: 12, weight: .medium))
        Text(host.isEmpty ? "Pick a KEF on this network in Settings." : "Check it has power and is on this network.")
          .font(.system(size: 10.5)).foregroundStyle(.secondary)
      }
      Spacer()
      Button("Settings", action: openSettings).controlSize(.small)
    }
    .padding(12)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(groupFill))
  }

  var standbyPanel: some View {
    VStack(spacing: 8) {
      if model.handedOff {
        HStack(spacing: 8) {
          Image(systemName: "headphones").foregroundStyle(.secondary)
            .symbolEffect(.wiggle, value: model.handedOff)
          Text("Paused while \(model.handoffTarget) is the output").font(.system(size: 11.5)).foregroundStyle(.secondary)
          Spacer()
        }
      }
      Button { model.setPower(true) } label: {
        HStack(spacing: 8) {
          if model.pending == .waking {
            ProgressView().controlSize(.small).tint(.white)
            Text("Waking speaker…")
          } else {
            Image(systemName: "hifispeaker.fill")
            Text("Use speaker")
          }
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 34)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.accentColor.gradient))
        .contentShape(Rectangle())
        .animation(.snappy, value: model.pending)
      }
      .buttonStyle(PressScale(scale: 0.97))
      .disabled(model.busy)
      .keyboardShortcut(.defaultAction)
    }
    .padding(12)
    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(groupFill))
  }

  var sourcePicker: some View {
    HStack(spacing: 4) {
      ForEach(sources) { s in
        let selected = model.shownSource == s.id
        let waiting = model.pendingSource == s.id
        Button { model.setSource(s.id) } label: {
          VStack(spacing: 3) {
            ZStack {
              Image(systemName: s.icon).font(.system(size: 13, weight: .medium)).opacity(waiting ? 0 : 1)
              if waiting { ProgressView().controlSize(.mini).tint(.white) }
            }
            .frame(height: 15)
            Text(s.label).font(.system(size: 9.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
          }
          .frame(maxWidth: .infinity, minHeight: 38)
          .foregroundStyle(selected ? Color.white : .primary)
          .background {
            if selected {
              RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.accentColor.gradient)
                .matchedGeometryEffect(id: "sourceHighlight", in: sourceNS)
                .shadow(color: Color.accentColor.opacity(0.3), radius: 3, y: 1)
            }
          }
          .hoverBackground(enabled: !selected)
          .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .help(s.id == "usb" ? "Play from this Mac" : "Switch the speaker to \(s.label)")
      }
    }
    .padding(4)
    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(groupFill))
    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.separator.opacity(0.5), lineWidth: 0.5))
  }

  var audioCard: some View {
    Card(title: "Audio") {
      if model.source == "usb" {
        SettingRow(symbol: "waveform", color: .blue, title: "Signal from this Mac",
                   detail: formatIsLocked ? (lockFormat ? "Locked · apps can't change the rate" : "Clean 24-bit stream") : "An app changed the format · tap to fix") {
          Text(model.format ?? "–")
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .contentTransition(.numericText())
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill((formatIsLocked ? Color.green : Color.orange).opacity(0.18)))
            .animation(.snappy, value: model.format)
            .onTapGesture { if !formatIsLocked { openSettings() } }
            .help(formatIsLocked ? "What the Mac sends the speaker over USB" : "Turn on Lock to 48 kHz · 24-bit in Settings")
        }
      }
      if let tune = model.tune {
        TuningPanel(tune: tune) { model.setTune($0) }
      }
    }
  }

  var footer: some View {
    HStack(spacing: 6) {
      if model.streaming { StatusDot(color: .green, pulsing: true) }
      else { Image(systemName: "moon.zzz").font(.system(size: 10)).foregroundStyle(.secondary) }
      Text(model.streaming ? "Keep-alive running" : (model.isOn ? "Keep-alive off" : "Idle"))
        .font(.system(size: 10.5)).foregroundStyle(.secondary).contentTransition(.opacity)
      Spacer()
      Button(action: openSettings) {
        HStack(spacing: 5) {
          Image(systemName: "gearshape").symbolEffect(.rotate, value: gearSpin)
          Text("Settings")
        }
        .font(.system(size: 11.5)).padding(.horizontal, 10).padding(.vertical, 6)
        .hoverBackground(radius: 7)
      }
      .buttonStyle(PressScale())
      .onHover { if $0 { gearSpin += 1 } }
      .help("Settings (⌘,)")
    }
    .padding(.horizontal, 6)
  }
}

// MARK: speaker tuning (interactive)
func dbText(_ v: Double) -> String {
  if v == 0 { return "0 dB" }
  return String(format: "%+g dB", v).replacingOccurrences(of: "-", with: "−")
}

/// Four tiles (Desk · Wall · Bass · Treble). Clicking one opens its editor underneath.
struct TuningPanel: View {
  let tune: SpeakerModel.Tune
  let onChange: (SpeakerModel.Tune) -> Void
  @State var selected: String? = nil
  @Namespace private var ns

  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 6) {
        tile("Desk", "rectangle.split.3x1", tune.deskMode ? dbText(tune.desk) : "Off", active: tune.deskMode)
        tile("Wall", "square.split.bottomrightquarter", tune.wallMode ? dbText(tune.wall) : "Off", active: tune.wallMode)
        tile("Bass", "waveform.path.ecg", tune.bass.capitalized, active: true)
        tile("Treble", "waveform", dbText(tune.treble), active: true)
      }
      if let selected {
        editor(selected)
          .padding(10)
          .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.045)))
          .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)), removal: .opacity))
          .id(selected)
      } else {
        Text("Click a tile to adjust · saved on the speaker").font(.system(size: 10)).foregroundStyle(.tertiary)
          .frame(maxWidth: .infinity, alignment: .center)
          .transition(.opacity)
      }
    }
    .animation(.snappy(duration: 0.25), value: selected)
  }

  func tile(_ id: String, _ icon: String, _ value: String, active: Bool) -> some View {
    TuneTile(id: id, icon: icon, value: value, active: active, selected: selected == id, ns: ns) {
      Haptics.tick()
      selected = selected == id ? nil : id
    }
  }

  @ViewBuilder func editor(_ id: String) -> some View {
    switch id {
    case "Desk":
      compensation(title: "Desk mode", hint: "Trims the bass boost a desk adds",
                   on: tune.deskMode, value: tune.desk,
                   setOn: { var t = tune; t.deskMode = $0; onChange(t) },
                   setValue: { var t = tune; t.desk = $0; t.deskMode = true; onChange(t) })
    case "Wall":
      compensation(title: "Wall mode", hint: "Trims the bass boost a wall behind adds",
                   on: tune.wallMode, value: tune.wall,
                   setOn: { var t = tune; t.wallMode = $0; onChange(t) },
                   setValue: { var t = tune; t.wall = $0; t.wallMode = true; onChange(t) })
    case "Bass":
      VStack(alignment: .leading, spacing: 8) {
        editorTitle("Bass extension", value: tune.bass.capitalized)
        Segmented(options: [("less", "Less"), ("standard", "Standard"), ("extra", "Extra")], selection: tune.bass) {
          var t = tune; t.bass = $0; onChange(t)
        }
        Text("How deep the speaker plays. Less suits small rooms or late nights.").font(.system(size: 10.5)).foregroundStyle(.secondary)
      }
    default:
      VStack(alignment: .leading, spacing: 8) {
        editorTitle("Treble", value: dbText(tune.treble))
        TuneSlider(value: tune.treble, range: -3...3, step: 0.25, origin: 0, labels: ("−3", "+3"), label: "Treble") {
          var t = tune; t.treble = $0; onChange(t)
        }
        Text("Double-click the slider to reset to 0 dB.").font(.system(size: 10.5)).foregroundStyle(.secondary)
      }
    }
  }

  func editorTitle(_ title: String, value: String) -> some View {
    HStack {
      Text(title).font(.system(size: 12, weight: .medium))
      Spacer()
      Text(value).font(.system(size: 12, weight: .semibold).monospacedDigit())
        .contentTransition(.numericText()).animation(.snappy(duration: 0.15), value: value)
    }
  }

  func compensation(title: String, hint: String, on: Bool, value: Double,
                    setOn: @escaping (Bool) -> Void, setValue: @escaping (Double) -> Void) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(title).font(.system(size: 12, weight: .medium))
        Spacer()
        Text(on ? dbText(value) : "Off").font(.system(size: 12, weight: .semibold).monospacedDigit())
          .foregroundStyle(on ? .primary : .secondary)
          .contentTransition(.numericText()).animation(.snappy(duration: 0.15), value: value)
        MiniSwitch(isOn: Binding(get: { on }, set: { setOn($0) }))
      }
      TuneSlider(value: value, range: -10...0, step: 0.5, origin: 0, labels: ("−10 dB", "0"), enabled: on, label: title, onChange: setValue)
      Text(hint).font(.system(size: 10.5)).foregroundStyle(.secondary)
    }
  }
}

struct TuneTile: View {
  let id: String, icon: String, value: String
  let active: Bool, selected: Bool
  let ns: Namespace.ID
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      VStack(spacing: 3) {
        Image(systemName: icon).font(.system(size: 11))
          .foregroundStyle(selected ? Color.accentColor : (hover ? .primary : .secondary))
        Text(value).font(.system(size: 11.5, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
          .foregroundStyle(active ? .primary : .secondary)
          .contentTransition(.numericText()).animation(.snappy(duration: 0.15), value: value)
        Text(id).font(.system(size: 9.5)).foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity).padding(.vertical, 6)
      .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(hover ? 0.09 : 0.05)))
      .overlay {
        if selected {
          RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5)
            .matchedGeometryEffect(id: "tuneSelection", in: ns)
        }
      }
    }
    .buttonStyle(PressScale(scale: 0.95))
    .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    .help("Adjust \(id.lowercased())")
  }
}

/// Small custom segmented control with a sliding highlight.
struct Segmented: View {
  let options: [(value: String, label: String)]
  let selection: String
  let onSelect: (String) -> Void
  @Namespace private var ns
  var body: some View {
    HStack(spacing: 2) {
      ForEach(options, id: \.value) { o in
        let on = o.value == selection
        Button { if !on { Haptics.tick(); onSelect(o.value) } } label: {
          Text(o.label).font(.system(size: 11.5, weight: on ? .semibold : .regular))
            .foregroundStyle(on ? Color.white : .primary)
            .frame(maxWidth: .infinity, minHeight: 24)
            .background {
              if on { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor.gradient).matchedGeometryEffect(id: "seg", in: ns) }
            }
            .hoverBackground(radius: 6, enabled: !on)
        }
        .buttonStyle(PressScale(scale: 0.96))
      }
    }
    .padding(2)
    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
    .animation(.snappy(duration: 0.25), value: selection)
  }
}

/// Stepped slider for dB values: fill runs from the origin (0 dB) to the value, haptic at the
/// origin and the ends, double-click resets to the origin.
struct TuneSlider: View {
  let value: Double
  let range: ClosedRange<Double>
  let step: Double
  let origin: Double
  var labels: (String, String)? = nil
  var enabled = true
  /// What VoiceOver calls it.
  var label = "Adjustment"
  let onChange: (Double) -> Void
  @State private var dragging = false
  @State private var hover = false

  func frac(_ v: Double) -> CGFloat { CGFloat((v - range.lowerBound) / (range.upperBound - range.lowerBound)) }

  var body: some View {
    track
      .accessibilityElement()
      .accessibilityLabel(label)
      .accessibilityValue(String(format: "%g", value))
      .accessibilityAdjustableAction { dir in
        guard enabled else { return }
        let v = Swift.max(range.lowerBound, Swift.min(range.upperBound, value + (dir == .increment ? step : dir == .decrement ? -step : 0)))
        if v != value { onChange(v) }
      }
  }

  private var track: some View {
    VStack(spacing: 3) {
      GeometryReader { geo in
        let thumb: CGFloat = dragging ? 18 : (hover ? 16 : 14)
        let w = geo.size.width, track = Swift.max(w - thumb, 1)     // thumb centre runs from thumb/2 to w - thumb/2
        let xv = frac(value) * track + thumb / 2, xo = frac(origin) * track + thumb / 2
        ZStack(alignment: .leading) {
          Capsule().fill(Color.primary.opacity(0.08)).frame(height: dragging ? 8 : 6)
          Capsule().fill(Color.accentColor.gradient)
            .frame(width: max(abs(xv - xo), 0), height: dragging ? 8 : 6)
            .offset(x: min(xv, xo))
          Rectangle().fill(Color.primary.opacity(0.25)).frame(width: 1, height: 10).offset(x: xo - 0.5)   // origin mark
          Circle().fill(.white)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
            .shadow(color: .black.opacity(dragging ? 0.3 : 0.18), radius: dragging ? 4 : 2, y: 1)
            .frame(width: thumb, height: thumb)
            .offset(x: frac(value) * track)
        }
        .frame(height: 20)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
          .onChanged { g in
            guard enabled else { return }
            if !dragging { withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) { dragging = true } }
            let raw = range.lowerBound + Double(min(max((g.location.x - thumb / 2) / track, 0), 1)) * (range.upperBound - range.lowerBound)
            let v = (raw / step).rounded() * step + 0   // + 0 turns -0.0 into 0
            if v != value {
              if v == origin || v == range.lowerBound || v == range.upperBound || (value < origin) != (v < origin) { Haptics.tick() }
              onChange(v)
            }
          }
          .onEnded { _ in withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { dragging = false } })
        .simultaneousGesture(TapGesture(count: 2).onEnded { if enabled { Haptics.done(); onChange(origin) } })
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
      }
      .frame(height: 20)
      if let labels {
        HStack {
          Text(labels.0); Spacer(); Text(labels.1)
        }
        .font(.system(size: 9.5).monospacedDigit()).foregroundStyle(.tertiary)
      }
    }
    .opacity(enabled ? 1 : 0.4)
    .animation(.easeInOut(duration: 0.2), value: enabled)
    .animation(.spring(response: 0.2, dampingFraction: 0.8), value: dragging)
  }
}

// MARK: settings view
/// Volume slider (the menu's live volume, and Settings' volume at power-on): filled track, thumb that
/// grows under the finger, haptic ticks every 10. For the power-on volume, 0 = "Keep last".
struct LevelSlider: View {
  @Binding var value: Int
  let max: Int
  var tint: Color = .pink
  var help = ""
  /// A small tick on the track (the menu's volume slider marks where the speaker starts at power-on).
  var marker: Int? = nil
  /// What VoiceOver calls it.
  var label = "Volume"
  var onChange: (Int) -> Void
  @State private var hover = false
  @State private var dragging = false

  /// VoiceOver reads the value and can adjust it (swipe up/down), like a system slider.
  var body: some View {
    track
      .accessibilityElement()
      .accessibilityLabel(label)
      .accessibilityValue(value == 0 && marker == nil && label != "Volume" ? "Keep last" : "\(value)")
      .accessibilityHint(help)
      .accessibilityAdjustableAction { dir in
        let v = Swift.max(0, Swift.min(max, value + (dir == .increment ? 1 : dir == .decrement ? -1 : 0)))
        guard v != value else { return }
        value = v; onChange(v)
      }
  }

  private var track: some View {
    GeometryReader { geo in
      let w = geo.size.width, f = Swift.min(Swift.max(CGFloat(value) / CGFloat(Swift.max(max, 1)), 0), 1)
      let thumb: CGFloat = dragging ? 18 : (hover ? 16 : 14)
      ZStack(alignment: .leading) {
        Capsule().fill(Color.primary.opacity(0.08)).frame(height: dragging ? 8 : 6)
        Capsule().fill(LinearGradient(colors: [tint.opacity(0.75), tint], startPoint: .leading, endPoint: .trailing))
          .frame(width: Swift.max(f * w, dragging ? 8 : 6), height: dragging ? 8 : 6)
          .opacity(value == 0 ? 0 : 1)
        if let marker, marker > 0 {
          let mf = Swift.min(CGFloat(marker) / CGFloat(Swift.max(max, 1)), 1)
          Capsule().fill(Color.primary.opacity(0.35)).frame(width: 2, height: 10)
            .offset(x: mf * (w - thumb) + thumb / 2 - 1)
        }
        Circle().fill(.white)
          .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
          .shadow(color: .black.opacity(dragging ? 0.3 : 0.18), radius: dragging ? 4 : 2, y: 1)
          .frame(width: thumb, height: thumb)
          .offset(x: f * (w - thumb))
      }
      .frame(height: 20)
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0)
        .onChanged { g in
          if !dragging { withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) { dragging = true } }
          let v = Int((Swift.min(Swift.max(g.location.x / w, 0), 1) * CGFloat(max)).rounded())
          if v != value {
            if v / 10 != value / 10 || v == 0 || v == max { Haptics.tick() }
            value = v
            onChange(v)
          }
        }
        .onEnded { _ in withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { dragging = false }; onChange(value) })
      .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
      .animation(.spring(response: 0.2, dampingFraction: 0.8), value: dragging)
    }
    .frame(height: 20)
    .help(help)
  }
}

// MARK: settings building blocks (System Settings style: grouped rows, value menus on the right)
let groupFill = Color(nsColor: .controlBackgroundColor)

/// A titled group of rows with hairline dividers between them.
struct SettingsGroup<Content: View>: View {
  let title: String
  @ViewBuilder var content: Content
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 6)
      VStack(spacing: 0) {
        Group(subviews: content) { rows in
          ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
            if i > 0 { Divider().padding(.leading, 40) }
            row
          }
        }
      }
      .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(groupFill))
      .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
    }
  }
}

/// One line: icon, title + subtitle (optionally with a status dot), control on the right.
struct SRow<Trailing: View>: View {
  let symbol: String, color: Color, title: String
  var subtitle: String? = nil
  var dot: Color? = nil
  @ViewBuilder var trailing: Trailing
  var body: some View {
    HStack(spacing: 10) {
      IconTile(symbol: symbol, color: color, size: 20)
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.system(size: 12.5)).lineLimit(1)
        if let subtitle {
          HStack(spacing: 3) {
            if let dot { StatusDot(color: dot).scaleEffect(0.8).frame(width: 8, height: 8) }
            Text(subtitle).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
              .contentTransition(.opacity)
          }
          .animation(.easeInOut(duration: 0.2), value: subtitle)
        }
      }
      .layoutPriority(1)
      Spacer(minLength: 6)
      trailing
    }
    .padding(.horizontal, 10).padding(.vertical, 7)
    .frame(minHeight: 40)
  }
}

/// Compact "Value ⌄" menu, like System Settings' pop-up buttons without the box.
struct ValueMenu<T: Hashable>: View {
  let options: [(value: T, label: String)]
  let selection: T
  var maxWidth: CGFloat = 140
  /// Shorter text for the closed menu (e.g. without the model name); defaults to the item label.
  var short: ((String) -> String)? = nil
  let onSelect: (T) -> Void
  @State private var hover = false
  var current: String {
    guard let l = options.first(where: { $0.value == selection })?.label else { return "Choose…" }
    return short?(l) ?? l
  }
  var body: some View {
    Menu {
      ForEach(Array(options.enumerated()), id: \.offset) { _, o in
        Button { if o.value != selection { onSelect(o.value) } } label: {
          if o.value == selection { Label(o.label, systemImage: "checkmark") } else { Text(o.label) }
        }
      }
    } label: {
      HStack(spacing: 4) {
        Text(current).font(.system(size: 12)).lineLimit(1).truncationMode(.tail).frame(maxWidth: maxWidth - 20, alignment: .trailing)
        Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
      }
      .foregroundStyle(hover ? Color.primary : .secondary)
      .padding(.horizontal, 7).padding(.vertical, 3)
      .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(hover ? 0.08 : 0)))
      .frame(maxWidth: maxWidth, alignment: .trailing)
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
  }
}

// MARK: settings view
struct SettingsView: View {
  @ObservedObject var model: SpeakerModel
  @ObservedObject var discovery: Discovery
  let back: () -> Void

  @AppStorage("speakerHost", store: prefs) var speakerHost = ""
  @AppStorage("speakerLabel", store: prefs) var speakerLabel = ""
  @AppStorage("audioDevice", store: prefs) var audioDevice = ""
  @AppStorage("dockDisplay", store: prefs) var dockKey = ""
  @AppStorage("dockDisplayName", store: prefs) var dockName = ""
  @AppStorage("kvmMode", store: prefs) var kvmPref = false
  @AppStorage("kvmHub", store: prefs) var kvmHubPref = ""
  @State private var usbTick = 0   // redraws the KVM row when USB devices come and go
  @AppStorage("handoff", store: prefs) var handoffPref = true
  @AppStorage("autoPower", store: prefs) var autoPowerPref = true
  @AppStorage("keepAlive", store: prefs) var keepAlivePref = true
  @AppStorage("setOutput", store: prefs) var setOutputPref = true
  @AppStorage("lockFormat", store: prefs) var lockFormatPref = true
  @AppStorage("hotkey", store: prefs) private var hotkeyPref = true
  @AppStorage("startVolume", store: prefs) var startVolumePref = 50
  @State var handoffList: [String] = handoffDevices
  @State private var chooseHeadsets = false
  @State private var toast: String?
  @State private var toastID = 0
  @State private var speakerOK: Bool?
  @State private var confirmReset = false
  @State private var openAtLogin = SMAppService.mainApp.status == .enabled
  @AppStorage("settingsTab", store: prefs) private var tabPref = SettingsTab.speaker.rawValue
  @Namespace private var tabNS
  @ObservedObject private var updates = Updates.shared.model
  private var tab: SettingsTab { SettingsTab(rawValue: tabPref) ?? .speaker }

  func saved(_ text: String) {
    toastID += 1
    let id = toastID
    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { toast = text }
    Task { try? await Task.sleep(nanoseconds: 1_600_000_000); if id == toastID { withAnimation(.easeOut(duration: 0.25)) { toast = nil } } }
  }

  func checkSpeaker() {
    speakerOK = nil
    let h = speakerHost
    guard !h.isEmpty else { return }
    Task { let ok = await KEF.get("settings:/deviceName", at: h) != nil; if h == speakerHost { withAnimation { speakerOK = ok } } }
  }

  var body: some View {
    VStack(spacing: 12) {
      header
      tabBar
      // All three panes are laid out on top of each other, and only the chosen one is shown. The page is
      // always as tall as the tallest pane, so the popover never resizes or jumps when you switch tabs;
      // the panes just cross-fade in place.
      ZStack(alignment: .top) {
        pane(.speaker) { VStack(spacing: 12) { speakerGroup; soundGroup } }
        pane(.behaviour) { VStack(spacing: 12) { powerGroup; handoffGroup } }
        pane(.about) { VStack(spacing: 12) { UpdatesSettings(m: updates); helpGroup } }
      }
    }
    .overlay(alignment: .bottom) {
      if let toast { Toast(text: toast).padding(.bottom, 30).transition(.move(edge: .bottom).combined(with: .opacity)) }
    }
    .onReceive(NotificationCenter.default.publisher(for: .kefUSBChanged)) { _ in usbTick &+= 1 }
    .onAppear { discovery.scan(); handoffList = handoffDevices; chooseHeadsets = !handoffList.isEmpty; checkSpeaker() }
  }

  var header: some View {
    ZStack {
      Text("Settings").font(.system(size: 13, weight: .semibold))
      HStack {
        Button(action: back) {
          HStack(spacing: 3) { Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold)); Text("Back") }
            .font(.system(size: 12)).padding(.horizontal, 6).padding(.vertical, 3).hoverBackground(radius: 6)
        }
        .buttonStyle(PressScale()).keyboardShortcut(.cancelAction).help("Back (Esc)")
        Spacer()
      }
    }
  }

  // MARK: Speaker & desk
  var speakerSubtitle: (String, Color) {
    if speakerHost.isEmpty { return ("Pick a speaker", .orange) }
    if discovery.searching && speakerOK == nil { return ("Searching…", .gray) }
    switch speakerOK {
    case .some(true): return ("Reachable", .green)
    case .some(false): return ("Not responding", .red)
    case .none: return ("Checking…", .gray)
    }
  }
  var deviceSubtitle: (String, Color) {
    if let d = discovery.outputs.first(where: { $0.name == audioDevice }) {
      return (d.maker.uppercased().contains("KEF") ? "KEF over USB" : "Connected", .green)
    }
    return ("Shows when speaker is on", .gray)
  }
  var deskSubtitle: (String, Color) {
    if dockKey.isEmpty { return ("Works anywhere", .blue) }
    if dockKey.hasSuffix(":0") { return ("No serial · any of this model counts", .orange) }
    return !model.away ? ("Connected", .green) : ("Not connected · idle", .gray)   // no isDocked() in a view: it has side effects
  }

  var kvmSubtitle: (String, Color?) {
    _ = usbTick
    if !kvmPref { return ("Monitor switches between computers", nil) }
    if kefOnUSBWithoutHub() { return ("Speaker isn't on the monitor's USB", .orange) }
    if kvmHubPref.isEmpty { return ("Turn the speaker on here to learn its hub", .orange) }
    return deskHubPresent() ? ("Monitor is on this Mac", .green) : ("Monitor is on another computer", .gray)
  }

  var speakerGroup: some View {
    SettingsGroup(title: "Connection") {
      SRow(symbol: "hifispeaker.fill", color: .blue, title: "Speaker", subtitle: speakerSubtitle.0, dot: speakerSubtitle.1) {
        HStack(spacing: 2) {
          ValueMenu(options: speakerOptions, selection: speakerHost, maxWidth: 140,
                    short: { $0.components(separatedBy: " · ").first ?? $0 }) { chooseSpeaker($0) }
          Button { discovery.scan(); checkSpeaker() } label: {
            Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold))
              .symbolEffect(.rotate, options: .repeat(.continuous), isActive: discovery.searching)
              .foregroundStyle(.secondary).frame(width: 20, height: 20).hoverBackground(radius: 5)
          }
          .buttonStyle(PressScale()).disabled(discovery.searching)
          .help(discovery.searching ? "Searching the network…" : "Search the network again")
        }
      }
      SRow(symbol: "cable.connector", color: .cyan, title: "Audio device", subtitle: deviceSubtitle.0, dot: deviceSubtitle.1) {
        ValueMenu(options: deviceOptions, selection: audioDevice, short: { $0.components(separatedBy: " · ").first ?? $0 }) { d in
          audioDevice = d; identityChanged("audio device"); model.reset(); saved("Audio device set")
        }
      }
      SRow(symbol: "display", color: .indigo, title: "Desk display", subtitle: deskSubtitle.0, dot: deskSubtitle.1) {
        ValueMenu(options: displayOptions, selection: dockKey) { k in
          dockKey = k
          dockName = discovery.displays.first { $0.key == k }?.name ?? (k.isEmpty ? "" : dockName)
          identityChanged("desk display")
          saved(k.isEmpty ? "Works anywhere" : "Desk set to \(dockName)")
        }
      }
      SRow(symbol: "rectangle.2.swap", color: .teal, title: "Shared monitor (KVM)", subtitle: kvmSubtitle.0, dot: kvmSubtitle.1) {
        MiniSwitch(isOn: $kvmPref).onChange(of: kvmPref) {
          if kvmPref { learnDeskHub() }
          log("settings: KVM mode \(kvmPref ? "on" : "off") (hub \(kvmHub.isEmpty ? "not learned" : kvmHub))")
          update("KVM setting")
          saved(kvmPref ? "Speaker follows the monitor" : "KVM mode off")
        }
      }
    }
  }

  var speakerOptions: [(value: String, label: String)] {
    var o: [(value: String, label: String)] = discovery.speakers.map { ($0.host, "\($0.label) · \($0.model)") }
    if !speakerHost.isEmpty && !o.contains(where: { $0.value == speakerHost }) { o.insert((speakerHost, speakerLabel.isEmpty ? speakerHost : speakerLabel), at: 0) }
    return o
  }
  var deviceOptions: [(value: String, label: String)] {
    var o: [(value: String, label: String)] = discovery.outputs.map { ($0.name, $0.maker.uppercased().contains("KEF") ? "\($0.name) · KEF" : $0.name) }
    if !audioDevice.isEmpty && !o.contains(where: { $0.value == audioDevice }) { o.insert((audioDevice, audioDevice), at: 0) }
    return o
  }
  var displayOptions: [(value: String, label: String)] {
    var o: [(value: String, label: String)] = [("", "Any location")]
    if !dockKey.isEmpty && !discovery.displays.contains(where: { $0.key == dockKey }) { o.append((dockKey, dockName.isEmpty ? dockKey : dockName)) }
    o += discovery.displays.map { ($0.key, $0.name) }
    return o
  }

  var loginRow: some View {
    SRow(symbol: "power", color: .gray, title: "Open at login",
         subtitle: openAtLogin ? "Starts with your Mac" : "Start it yourself after a restart") {
      MiniSwitch(isOn: Binding(get: { openAtLogin }, set: { on in
        do {
          if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
          saved(on ? "Opens at login" : "Won't open at login")
        } catch { log("login item: \(error.localizedDescription)"); NSSound.beep() }
        openAtLogin = SMAppService.mainApp.status == .enabled
      }))
    }
  }

  func chooseSpeaker(_ h: String) {
    guard h != speakerHost else { return }
    // The speaker we were running goes to standby, unless someone is using it on another source.
    let old = speakerHost
    if !old.isEmpty, active, autoPower {
      Task {
        if (await KEF.get("settings:/kef/play/physicalSource", at: old) as? String) == "usb",
           await KEF.set("settings:/kef/play/physicalSource", "kefPhysicalSource", "standby", at: old) {
          log("previous speaker \(old) -> standby")
        }
      }
    }
    speakerHost = h
    speakerLabel = discovery.speakers.first { $0.host == h }?.label ?? h
    // A KEF that is on usually shows as a USB device with "KEF" as maker: pick it if exactly one.
    let kefs = discovery.outputs.filter { $0.maker.uppercased().contains("KEF") }
    if kefs.count == 1 { audioDevice = kefs[0].name }
    identityChanged("speaker")
    model.reset()
    checkSpeaker()
    saved("Now controlling \(speakerLabel)")
  }

  // MARK: Headset handoff
  var handoffGroup: some View {
    let candidates = discovery.outputs.filter { $0.headsetLike && $0.name != audioDevice }
    return SettingsGroup(title: "Headset handoff") {
      SRow(symbol: "headphones", color: .teal, title: "Sleep while on a headset", subtitle: "When you pick another output") {
        MiniSwitch(isOn: $handoffPref).onChange(of: handoffPref) {
          update("handoff setting"); Task { await model.refresh() }
          saved(handoffPref ? "Handoff on" : "Handoff off")
        }
      }
      if handoffPref {
        SRow(symbol: "list.bullet", color: .gray, title: "Counts as headset",
             subtitle: chooseHeadsets ? "\(handoffList.count) chosen" : "USB, Bluetooth or AirPlay") {
          ValueMenu(options: [(false, "Any"), (true, "Only chosen")], selection: chooseHeadsets) { only in
            withAnimation(.snappy) { chooseHeadsets = only }
            if !only { setHandoff([]) }
            else if handoffList.isEmpty, let first = candidates.first { setHandoff([first.uid]) }
          }
        }
        if chooseHeadsets {
          ForEach(candidates) { d in
            let on = handoffList.contains(d.uid)
            Button {
              var l = handoffList.filter { $0 != d.uid }
              if !on { l.append(d.uid) }
              if !l.isEmpty { setHandoff(l) } else { NSSound.beep() }   // keep at least one
            } label: {
              HStack(spacing: 10) {
                Image(systemName: d.icon).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 20)
                Text(d.name).font(.system(size: 12)).lineLimit(1)
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                  .font(.system(size: 14))
                  .foregroundStyle(on ? Color.accentColor : Color.secondary.opacity(0.5))
                  .contentTransition(.symbolEffect(.replace))
              }
              .padding(.horizontal, 10).padding(.vertical, 6)
              .contentShape(Rectangle()).hoverBackground(radius: 0)
            }
            .buttonStyle(PressScale(scale: 0.98))
          }
        }
      }
    }
    .animation(.snappy(duration: 0.25), value: handoffPref)
    .animation(.snappy(duration: 0.25), value: chooseHeadsets)
  }

  func setHandoff(_ l: [String]) {
    handoffList = l
    prefs.set(l, forKey: "handoffDevices")
    Haptics.tick()
    log("settings: handoff devices \(l.isEmpty ? "any" : l.joined(separator: ", "))")
    saved(l.isEmpty ? "Any headset counts" : "\(l.count) device\(l.count == 1 ? "" : "s") chosen")
  }

  // MARK: Behaviour
  /// One pane of the tab view: kept in the layout when hidden (see body), but invisible and out of reach.
  func pane(_ t: SettingsTab, @ViewBuilder _ content: () -> some View) -> some View {
    let shown = t == tab
    return content()
      .opacity(shown ? 1 : 0)
      .allowsHitTesting(shown)
      .disabled(!shown)            // no keyboard shortcuts (Return = Install) from a hidden pane
      .accessibilityHidden(!shown)
  }

  // MARK: tabs
  /// Three panes, like System Settings: what the speaker is, when it acts, and the app itself.
  var tabBar: some View {
    HStack(spacing: 4) {
      ForEach(SettingsTab.allCases, id: \.self) { t in
        let selected = t == tab
        Button {
          guard t != tab else { return }
          Haptics.tick()
          withAnimation(.easeInOut(duration: 0.18)) { tabPref = t.rawValue }
        } label: {
          HStack(spacing: 5) {
            Image(systemName: t.symbol).font(.system(size: 11, weight: .medium))
            Text(t.title).font(.system(size: 11.5, weight: selected ? .semibold : .regular))
          }
          .foregroundStyle(selected ? Color.white : .primary)
          .frame(maxWidth: .infinity, minHeight: 26)
          .overlay(alignment: .topTrailing) {
            // An update (or the one-time question) waits on the About pane.
            if t == .about && updates.needsAttention && !selected {
              Circle().fill(Color.accentColor).frame(width: 6, height: 6).offset(x: -10, y: 4)
                .transition(.scale.combined(with: .opacity))
            }
          }
          .background {
            if selected {
              RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor.gradient)
                .matchedGeometryEffect(id: "tab", in: tabNS)
                .shadow(color: Color.accentColor.opacity(0.3), radius: 3, y: 1)
            }
          }
          .hoverBackground(enabled: !selected)
          .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .keyboardShortcut(t.key, modifiers: .command)
        .help("\(t.title) (⌘\(t.index + 1))")
      }
    }
    .padding(3)
    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(groupFill))
    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator.opacity(0.5), lineWidth: 0.5))
    .animation(.snappy, value: updates.needsAttention)
  }

  // MARK: Speaker pane: sound
  var soundGroup: some View {
    SettingsGroup(title: "Sound") {
      levelRow
      SRow(symbol: "waveform.badge.checkmark", color: .green, title: "Keep stream alive", subtitle: "Prevents the idle crackle") {
        MiniSwitch(isOn: $keepAlivePref).onChange(of: keepAlivePref) {
          update("keep-alive setting"); Task { await model.refresh() }; saved(keepAlivePref ? "Keep-alive on" : "Keep-alive off")
        }
      }
      SRow(symbol: "lock.fill", color: .blue, title: "Lock to 48 kHz · 24-bit",
           subtitle: lockFormatPref ? "Apps can't switch rates" : "Hi-Res apps may cause clicks") {
        MiniSwitch(isOn: $lockFormatPref).onChange(of: lockFormatPref) {
          if let d = findDevice() { enforceFormat(d) }
          Task { try? await Task.sleep(nanoseconds: 500_000_000); await model.refresh() }
          saved(lockFormatPref ? "Format locked" : "Format unlocked")
        }
      }
    }
  }

  // MARK: Behaviour pane: power
  var powerGroup: some View {
    SettingsGroup(title: "Power") {
      SRow(symbol: "lock.open.fill", color: .purple, title: "Follow lock and unlock", subtitle: "On at unlock, off at lock and sleep") {
        MiniSwitch(isOn: $autoPowerPref).onChange(of: autoPowerPref) { saved("Saved"); if autoPowerPref { autoPowerTurnedOn() } }
      }
      SRow(symbol: "macbook", color: .orange, title: "Make it the Mac output", subtitle: "When the speaker powers on") {
        MiniSwitch(isOn: $setOutputPref).onChange(of: setOutputPref) { saved("Saved") }
      }
      SRow(symbol: "command", color: .indigo, title: "Keyboard shortcut",
           subtitle: hotkeyPref ? "\(Hotkey.display) turns the speaker on or off" : "Off") {
        MiniSwitch(isOn: $hotkeyPref).onChange(of: hotkeyPref) { Hotkey.apply(); saved(hotkeyPref ? "\(Hotkey.display) on" : "Shortcut off") }
      }
      if !launchAgentInstalled { loginRow }
    }
  }

  // MARK: About pane: help
  var helpGroup: some View {
    SettingsGroup(title: "Help") {
      SRow(symbol: "stethoscope", color: .teal, title: "Copy diagnostics", subtitle: "Names and addresses removed") {
        Button("Copy") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(diagnostics(speakerName: model.name), forType: .string)
          Haptics.done(); saved("Diagnostics copied")
        }.controlSize(.small).fixedSize()
      }
      SRow(symbol: "doc.text.magnifyingglass", color: .gray, title: "Log", subtitle: "What KEFControl did, and why") {
        Button("Open") { NSWorkspace.shared.open(logURL) }.controlSize(.small)
      }
      SRow(symbol: "power", color: .gray, title: "Quit KEFControl", subtitle: "The speaker stays as it is") {
        Button("Quit") { quitApp() }.controlSize(.small).fixedSize().keyboardShortcut("q", modifiers: .command)
      }
      SRow(symbol: "arrow.counterclockwise", color: .red, title: "Reset behaviour",
           subtitle: confirmReset ? "Click again to restore the defaults" : "Speaker and desk stay as they are") {
        Button(confirmReset ? "Reset" : "Reset…") {
          if confirmReset { resetBehaviour() } else {
            withAnimation(.snappy) { confirmReset = true }
            Task { try? await Task.sleep(nanoseconds: 3_000_000_000); withAnimation(.snappy) { confirmReset = false } }
          }
        }
        .controlSize(.small).tint(confirmReset ? .red : nil)
        .buttonStyle(.bordered)
      }
    }
  }

  var levelRow: some View {
    HStack(spacing: 10) {
      IconTile(symbol: "speaker.wave.2.fill", color: .pink, size: 20)
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Text("Volume at power-on").font(.system(size: 12.5))
          Spacer()
          Text(startVolumePref == 0 ? "Keep last" : "\(startVolumePref)")
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .contentTransition(.numericText(value: Double(startVolumePref)))
            .animation(.snappy(duration: 0.15), value: startVolumePref)
        }
        // Only the starting point: dragging here doesn't change what you hear (that's the menu's slider).
        LevelSlider(value: $startVolumePref, max: Int(model.maxVolume),
                    help: "The speaker starts at this volume each time it turns on. All the way left keeps the volume it had.",
                    label: "Volume at power-on") { _ in }
        Text(startVolumePref == 0 ? "Keeps the volume it had last time" : "Where it starts each time it turns on")
          .font(.system(size: 10.5)).foregroundStyle(.secondary)
          .contentTransition(.opacity).animation(.snappy, value: startVolumePref == 0)
      }
    }
    .padding(.horizontal, 10).padding(.vertical, 8)
  }

  func resetBehaviour() {
    for k in ["autoPower", "keepAlive", "setOutput", "lockFormat", "startVolume", "handoff", "handoffDevices", "hotkey"] { prefs.removeObject(forKey: k) }
    handoffList = []; chooseHeadsets = false
    Hotkey.apply()
    Task { await model.refresh() }
    withAnimation(.snappy) { confirmReset = false }
    update("reset behaviour")
    if let d = findDevice() { enforceFormat(d) }
    Haptics.done()
    saved("Defaults restored")
  }
}

// MARK: diagnostics
/// Settings and the last 200 log lines for a bug report, with personal details taken out: the speaker's
/// host, name and address, the desk display's serial, this Mac's name, the user's name and home folder.
func diagnostics(speakerName: String) -> String {
  let info = Bundle.main.infoDictionary
  var model = [CChar](repeating: 0, count: 64); var size = model.count
  sysctlbyname("hw.model", &model, &size, nil, 0)
  let on = { (k: String) in prefs.bool(forKey: k) ? "on" : "off" }
  let header = """
    KEFControl \(info?["CFBundleShortVersionString"] as? String ?? "dev") (\(info?["CFBundleVersion"] as? String ?? "-"))
    macOS \(ProcessInfo.processInfo.operatingSystemVersionString) · \(String(cString: model))
    audio device: \(deviceName) · desk display: \(dockDisplay.isEmpty ? "any location" : "set") · KVM mode: \(on("kvmMode")), hub \(kvmHub.isEmpty ? "not learned" : "learned")
    follow lock: \(on("autoPower")) · keep-alive: \(on("keepAlive")) · make output: \(on("setOutput")) · format lock: \(on("lockFormat")) · handoff: \(on("handoff")) · start volume: \(prefs.integer(forKey: "startVolume"))
    now: active=\(active) docked=\(isDocked()) handedOff=\(handedOff) leftOff=\(leftOff) streaming=\(stream != nil)
    ---- last 200 log lines ----
    """
  let lines = (try? String(contentsOf: logURL, encoding: .utf8))?
    .split(separator: "\n", omittingEmptySubsequences: false).suffix(200).joined(separator: "\n") ?? "(no log)"
  var text = header + "\n" + lines
  var secrets = [host, prefs.string(forKey: "speakerLabel") ?? "", prefs.string(forKey: "dockDisplayName") ?? "",
                 dockDisplay, NSHomeDirectory(), NSUserName(), NSFullUserName(), Host.current().localizedName ?? ""]
  if speakerName != deviceName { secrets.append(speakerName) }
  secrets += dockDisplay.split(separator: ":").dropFirst(2).map(String.init)   // vendor:model:SERIAL[:text serial]
  for s in secrets.sorted(by: { $0.count > $1.count }) where s.count >= 3 {
    text = text.replacingOccurrences(of: s, with: "‹redacted›")
  }
  for (pattern, with) in [(#"\b\d{1,3}(\.\d{1,3}){3}\b"#, "‹ip›"), (#"[A-Za-z0-9-]+\.local\b"#, "‹host›.local")] {
    text = text.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
  }
  return text
}

// MARK: status item
/// Painted under the popover's own frame (which clips it to the rounded shape and arrow), so frame,
/// arrow and content are one solid surface instead of see-through chrome around a solid box.
final class PopoverBackgroundView: NSView {
  override func draw(_ dirtyRect: NSRect) {
    NSColor.windowBackgroundColor.setFill()
    bounds.fill()
  }
  override var allowsVibrancy: Bool { false }
}

@MainActor
final class MenuBar: NSObject, NSPopoverDelegate {
  let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  let popover = NSPopover()
  let model = SpeakerModel()
  var timer: Timer?

  private let finder = Discovery()

  /// First run: if exactly one KEF answers on the network, use it; otherwise the popover asks.
  func autoPickSpeaker() {
    finder.scan()
    Task { @MainActor in
      // Resolving and naming a speaker can take a few seconds: look again until it has settled.
      var found: [FoundSpeaker] = []
      for wait in [5, 4, 6] {
        try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000)
        guard host.isEmpty else { return }   // chosen by hand meanwhile
        found = finder.speakers
        if found.count == 1 && !finder.searching { break }
        if found.isEmpty || finder.searching { continue }
        break
      }
      guard found.count == 1, let s = found.first else {
        log("first run: \(found.count) speakers found, waiting for a choice in Settings"); return
      }
      prefs.set(s.host, forKey: "speakerHost"); prefs.set(s.label, forKey: "speakerLabel")
      let kefs = finder.outputs.filter { $0.maker.uppercased().contains("KEF") }
      if kefs.count == 1 { prefs.set(kefs[0].name, forKey: "audioDevice") }
      log("first run: picked \(s.label) (\(s.host))")
      identityChanged("speaker")
      model.reset(); await model.refresh(); refreshIcon()
    }
  }

  override init() {
    super.init()
    item.button?.target = self
    item.button?.action = #selector(clicked)
    item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    watchScroll()
    popover.behavior = .transient
    popover.animates = true
    popover.delegate = self
    let hc = NSHostingController(rootView: ControllerView(model: model))
    hc.sizingOptions = [.preferredContentSize]   // popover resizes with the content, staying anchored
    popover.contentViewController = hc
    refreshIcon()
    if host.isEmpty { autoPickSpeaker() }
    // Widgets, Control Center and Shortcuts: commands run here, in the app that owns the speaker.
    KEFCommand.handler = { [weak self] c in self?.perform(c) }
    for c in KEFCommand.allCases {
      DistributedNotificationCenter.default().addObserver(forName: c.notification, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.perform(c) }
      }
    }
    Hotkey.apply()
    rescheduleTimer()
    _ = Updates.shared   // starts Sparkle's schedule (asks about automatic checks on the second launch)
    // A second launch (e.g. from Finder, when the icon was dragged out of the menu bar) asks us to show up.
    DistributedNotificationCenter.default().addObserver(forName: showNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.item.isVisible = true
        if !self.popover.isShown { self.toggle() }
      }
    }
    // After sleep the event queue is gone: subscribe afresh instead of waiting out the backoff.
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { guard let m = self?.model, !m.away else { return }; m.stopEvents(); m.startEvents() }
    }
    let docked = isDocked()
    model.away = !docked; shownDocked = docked
    if docked { Task { await model.refresh() }; model.startEvents() }
    refreshIcon()
  }

  /// Refresh rhythm. The speaker's event feed brings volume, mute and source changes within a second, so
  /// with it live, polling is only a safety net: every 5 min with the menu closed, 5 s with it open.
  /// Without the feed: 20 s / 2 s as before. Nothing at all while the Mac isn't in use or away from the desk.
  func rescheduleTimer() {
    let open = popover.isShown, live = model.eventsLive
    let every: TimeInterval = open ? (live ? 5 : 2) : (live ? 300 : 20)
    guard timer == nil || timer!.timeInterval != every else { return }
    timer?.invalidate()
    let t = Timer(timeInterval: every, repeats: true) { [weak self] _ in
      Task { @MainActor in
        guard let s = self, s.inUse, !s.model.away else { return }
        await s.model.refresh(withTune: s.popover.isShown)
      }
    }
    t.tolerance = every * 0.2   // lets macOS bundle our wakeups with others
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  private var inUse = true
  /// Locked, asleep or another user in front: stop the feed and the refreshes; start again when back.
  func inUseChanged(_ yes: Bool) {
    guard yes != inUse else { return }
    inUse = yes
    if yes {
      log("Mac in use again: speaker status resumes")
      if !model.away { model.startEvents(); Task { await model.refresh() } }
    } else {
      log("Mac not in use (locked, asleep or another user): speaker status paused")
      model.stopEvents()
    }
  }

  private var shownDocked: Bool?
  /// Away, the icon stays (dimmed) so Settings are always reachable; the popover says the speaker is left alone.
  func dockedChanged(_ docked: Bool) {
    guard shownDocked != docked else { return }
    shownDocked = docked
    withAnimation(.snappy) { model.away = !docked }
    if docked { model.startEvents(); Task { await model.refresh() } }
    else { model.stopEvents() }
    refreshIcon()   // and widgets: "Away from your desk" / back
  }

  func refreshSoon() {
    Task { try? await Task.sleep(nanoseconds: 1_500_000_000); if isDocked() { await model.refresh() } }
  }

  func perform(_ c: KEFCommand) {
    log("command: \(c.rawValue)\(model.busy ? " (busy, ignored)" : "")")
    Task {
      // The model may be stale (refreshed only every 20 s, and not at all away from the desk).
      if [.on, .off, .toggle].contains(c), isDocked() { await model.refresh() }   // away: run() refuses, no network
      run(c)
    }
  }

  private func run(_ c: KEFCommand) {
    // Same guardrail as unlock: away from the desk display, nothing switches the speaker at home.
    guard isDocked() else { log("command \(c.rawValue) ignored: \(deskSwitchedAway() ? "desk is on another computer" : "away from the desk")"); NSSound.beep(); publishStatus(force: true); return }
    // Waking or going to standby: a source change now could be overwritten by that power change's retries.
    guard !model.busy else { publishStatus(force: true); return }
    switch c {
    case .on: if !model.isOn { model.setPower(true) }
    case .off: if model.isOn { model.setPower(false) }
    case .toggle: model.setPower(!model.isOn)
    case .usb where !model.isOn: model.setPower(true)   // waking on USB = the full power-on (output, volume)
    default: model.setSource(c.rawValue)
    }
    publishStatus(force: true)   // even when nothing changed: a tapped control must snap back to the truth
  }

  /// Snapshot for the widget and the Control Center control; reloads them only when something changed.
  func publishStatus(force: Bool = false) {
    let m = model
    let detail = [KEFShared.label(m.source), m.format.map { $0.components(separatedBy: " · ").first ?? $0 }]
      .compactMap { $0 }.joined(separator: " · ")
    let away = !isDocked(), noSpeaker = host.isEmpty
    let s = KEFShared.Status(name: m.name, reachable: m.reachable && !away && !noSpeaker, on: m.isOn && !away,
                             pending: away ? nil : m.pending.map { $0 == .waking ? "waking" : "sleeping" },
                             source: m.source, handedOff: m.handedOff,
                             detail: noSpeaker ? "Choose a speaker in KEFControl"
                               : away ? (deskSwitchedAway() ? "Monitor is on another computer" : "Away from your desk")
                               : !m.reachable ? (m.loaded ? "Not reachable" : "Connecting…")
                               : m.source == "usb" ? detail : KEFShared.label(m.source),
                             pendingSince: m.pendingSince)
    guard KEFShared.write(s) || force else { return }
    WidgetCenter.shared.reloadAllTimelines()
    if #available(macOS 26.0, *) { ControlCenter.shared.reloadAllControls() }
  }

  /// Quitting: the widget and Control Center must not keep showing "On" with buttons nobody answers.
  func publishNotRunning() {
    let s = KEFShared.Status(name: model.name, reachable: false, on: false, pending: nil, source: "standby", handedOff: false,
                             detail: "KEFControl isn't running", pendingSince: nil)
    guard KEFShared.write(s) else { return }
    WidgetCenter.shared.reloadAllTimelines()
    if #available(macOS 26.0, *) { ControlCenter.shared.reloadAllControls() }
  }

  func refreshIcon() {
    publishStatus()
    let symbol = model.away ? "hifispeaker" : !model.reachable && model.loaded ? "hifispeaker.badge.exclamationmark" : (model.isOn ? "hifispeaker.fill" : "hifispeaker")
    let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "KEF speaker")
      ?? NSImage(systemSymbolName: "hifispeaker", accessibilityDescription: "KEF speaker")
    img?.isTemplate = true
    // An update (or the one-time question) waits: a small accent dot on the icon, like a badge on a Dock icon.
    let attention = MainActor.assumeIsolated { Updates.shared.model.needsAttention }
    if attention, let base = img {
      item.button?.image = badgedStatusImage(base)
    } else {
      item.button?.image = img
    }
    item.button?.setAccessibilityLabel(attention ? "KEF speaker, update available" : "KEF speaker")
    item.button?.appearsDisabled = model.away || !model.isOn
    item.button?.toolTip = model.away ? "KEFControl · away from the desk" : nil
  }

  // MARK: right-click menu, scroll for volume
  /// Left click: the popover. Right click (or Control-click): a quick menu.
  @objc func clicked() {
    let e = NSApp.currentEvent
    if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true { showQuickMenu() } else { toggle() }
  }

  private func showQuickMenu() {
    if popover.isShown { popover.performClose(nil) }
    let m = NSMenu()
    m.autoenablesItems = false
    func add(_ title: String, _ key: String = "", on: Bool = false, enabled: Bool = true, _ action: @escaping () -> Void) {
      let i = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: key)
      let a = MenuAction(action); i.target = a; i.representedObject = a
      i.state = on ? .on : .off; i.isEnabled = enabled
      m.addItem(i)
    }
    let header = NSMenuItem(title: model.name, action: nil, keyEquivalent: "")
    header.isEnabled = false
    m.addItem(header)
    let canSwitch = !model.away && model.reachable && !model.busy
    if model.away {
      add("Away from the desk", enabled: false) {}
    } else {
      add(model.isOn ? "Turn Off" : "Turn On", enabled: canSwitch) { [weak self] in guard let self else { return }; self.perform(self.model.isOn ? .off : .on) }
      if model.isOn {
        m.addItem(.separator())
        for (cmd, title) in [(KEFCommand.usb, "USB"), (.wifi, "Wi-Fi"), (.bluetooth, "Bluetooth"), (.tv, "TV"), (.optic, "Optical")] {
          add(title, on: model.source == cmd.rawValue, enabled: canSwitch) { [weak self] in self?.perform(cmd) }
        }
        m.addItem(.separator())
        add("Mute", on: model.muted, enabled: canSwitch) { [weak self] in self?.model.setMuted(!(self?.model.muted ?? false)) }
      }
    }
    m.addItem(.separator())
    add("Settings…", ",") { [weak self] in
      self?.showPopover()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { NotificationCenter.default.post(name: .kefShowSettings, object: nil) }
    }
    add("Quit KEFControl", "q") { quitApp() }
    guard let b = item.button else { return }
    m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.maxY + 4), in: b)
  }

  private var scrollMonitor: Any?
  private var scrollRest: CGFloat = 0
  /// Scroll (wheel or two fingers) over the menu bar icon: the speaker's volume, one step per notch.
  private func watchScroll() {
    scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
      guard let self, let b = self.item.button, e.window === b.window else { return e }
      self.scrolled(e)
      return nil
    }
  }
  private func scrolled(_ e: NSEvent) {
    guard inUse, !model.away, model.isOn, !model.busy else { return }
    // Positive = wheel or fingers up = louder, whatever "natural scrolling" says.
    let d = e.isDirectionInvertedFromDevice ? -e.scrollingDeltaY : e.scrollingDeltaY
    scrollRest += e.hasPreciseScrollingDeltas ? d / 8 : d   // trackpads send many small deltas
    let steps = Int(scrollRest.rounded(.towardZero))
    guard steps != 0 else { return }
    scrollRest -= CGFloat(steps)
    let v = max(0, min(Int(model.maxVolume), model.volume + steps))
    guard v != model.volume else { return }
    model.setVolume(v)
    VolumeHUD.shared.show(v, max: Int(model.maxVolume), muted: model.muted, under: item.button)
  }

  /// Open the menu (an update asks for attention, or a second launch).
  func showPopover() { if !popover.isShown { item.isVisible = true; toggle() } }

  @objc func toggle() {
    if popover.isShown { popover.performClose(nil); return }
    guard let b = item.button else { return }
    popover.contentViewController?.view.layoutSubtreeIfNeeded()
    NSApp.activate()   // so the first click inside the popover acts instead of just focusing it
    popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
    if let frame = popover.contentViewController?.view.window?.contentView?.superview,
       !frame.subviews.contains(where: { $0 is PopoverBackgroundView }) {
      let bg = PopoverBackgroundView(frame: frame.bounds)
      bg.autoresizingMask = [.width, .height]
      frame.addSubview(bg, positioned: .below, relativeTo: nil)
    }
    if !model.away { Task { await model.refresh() } }
    popover.contentViewController?.view.window?.makeKey()
    rescheduleTimer()
  }

  nonisolated func popoverDidClose(_ notification: Notification) {
    Task { @MainActor in
      self.rescheduleTimer()
      // A click on the icon always lands on the controls, not on the Settings page left open last time.
      NotificationCenter.default.post(name: .kefShowMain, object: nil)
    }
  }
}

// MARK: dev: render the views to PNGs (KEFControl --render-preview DIR); touches nothing
@MainActor
func renderPreviews(to dir: String) {
  let model = SpeakerModel(), discovery = Discovery()
  func shot(_ view: some View, _ file: String, dark: Bool) async {
    let v = NSHostingView(rootView: view.padding(12).frame(width: 340).background(Color(nsColor: .windowBackgroundColor)))
    let w = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    v.wantsLayer = true
    v.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    w.contentView = v; v.layoutSubtreeIfNeeded(); w.setContentSize(v.fittingSize); w.orderBack(nil)
    try? await Task.sleep(nanoseconds: 500_000_000)
    v.layoutSubtreeIfNeeded(); w.setContentSize(v.fittingSize)
    try? await Task.sleep(nanoseconds: 200_000_000)
    let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(file))
    w.orderOut(nil)
  }
  Task {
    for _ in 0..<6 { await model.refresh(); if model.reachable { break }; try? await Task.sleep(nanoseconds: 2_000_000_000) }
    if let n = prefs.string(forKey: "previewName") { model.name = n }   // README screenshots: -previewName "KEF LSX II"
    discovery.scan()
    try? await Task.sleep(nanoseconds: 6_500_000_000)
    await shot(MainView(model: model) {}, "main-light.png", dark: false)
    let tabBefore = prefs.string(forKey: "settingsTab")
    for (t, suffix) in [(SettingsTab.speaker, ""), (.behaviour, "-behaviour"), (.about, "-about")] {
      prefs.set(t.rawValue, forKey: "settingsTab")
      await shot(SettingsView(model: model, discovery: discovery) {}, "settings\(suffix)-light.png", dark: false)
      await shot(SettingsView(model: model, discovery: discovery) {}, "settings\(suffix)-dark.png", dark: true)
    }
    prefs.set(tabBefore ?? SettingsTab.speaker.rawValue, forKey: "settingsTab")
    await shot(MainView(model: model) {}, "main-dark.png", dark: true)
    if let t = model.tune {
      await shot(TuningPanel(tune: t, onChange: { _ in }, selected: "Treble"), "tune-treble.png", dark: false)
      await shot(TuningPanel(tune: t, onChange: { _ in }, selected: "Desk"), "tune-desk-dark.png", dark: true)
      await shot(TuningPanel(tune: t, onChange: { _ in }, selected: "Bass"), "tune-bass.png", dark: false)
    }
    model.source = "standby"; model.handedOff = true; model.handoffTarget = "AirPods Pro"
    await shot(MainView(model: model) {}, "standby-light.png", dark: false)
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
    await shot(MainView(model: model) {}, "main-update.png", dark: false)
    um.phase = .upToDate; um.lastChecked = Date()
    await shot(UpdatesSettings(m: um), "settings-updates.png", dark: false)
    um.phase = .available; prefs.set(SettingsTab.behaviour.rawValue, forKey: "settingsTab")
    await shot(SettingsView(model: model, discovery: discovery) {}, "settings-badge.png", dark: false)
    prefs.set(tabBefore ?? SettingsTab.speaker.rawValue, forKey: "settingsTab")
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
    model.handedOff = false; model.away = true
    await shot(MainView(model: model) {}, "away-light.png", dark: false)
    model.away = false
    exit(0)
  }
}

enum SettingsTab: String, CaseIterable {
  case speaker, behaviour, about
  var title: String { switch self { case .speaker: "Speaker"; case .behaviour: "Behaviour"; case .about: "About" } }
  var symbol: String { switch self { case .speaker: "hifispeaker.fill"; case .behaviour: "switch.2"; case .about: "info.circle" } }
  var index: Int { Self.allCases.firstIndex(of: self)! }
  var key: KeyEquivalent { KeyEquivalent(Character(String(index + 1))) }
}

/// The menu bar symbol with an accent dot at its top right, the way the system badges an icon: the dot sits in
/// a clear gap cut out of the symbol (no painted ring, so it works on any wallpaper and a translucent menu bar).
/// Drawn at draw time, so the symbol follows the menu bar's own light or dark appearance.
func badgedStatusImage(_ base: NSImage, dot showDot: Bool = true) -> NSImage {
  let size = NSSize(width: base.size.width + 2, height: base.size.height)
  let img = NSImage(size: size, flipped: false) { rect in
    guard let ctx = NSGraphicsContext.current else { return false }
    let d: CGFloat = 5.5
    let dot = NSRect(x: rect.maxX - d, y: rect.maxY - d - 0.5, width: d, height: d)
    ctx.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
    base.draw(in: NSRect(x: 0, y: 0, width: base.size.width, height: base.size.height))
    NSColor.labelColor.set(); rect.fill(using: .sourceAtop)
    if showDot {
      ctx.compositingOperation = .destinationOut
      NSBezierPath(ovalIn: dot.insetBy(dx: -1.4, dy: -1.4)).fill()
    }
    ctx.cgContext.endTransparencyLayer()
    ctx.compositingOperation = .sourceOver
    if showDot { NSColor.controlAccentColor.setFill(); NSBezierPath(ovalIn: dot).fill() }
    return true
  }
  img.isTemplate = false
  return img
}

/// A closure as an NSMenuItem target (kept alive by the item's representedObject).
final class MenuAction: NSObject {
  let action: () -> Void
  init(_ action: @escaping () -> Void) { self.action = action }
  @objc func run() { action() }
}

/// Quit for real. With the LaunchAgent (KeepAlive SuccessfulExit=false) a clean quit stays quit.
@MainActor func quitApp() {
  log("quit from the menu")
  NSApp.terminate(nil)
}

/// The small volume readout under the menu bar icon while you scroll on it.
@MainActor
final class VolumeHUD {
  static let shared = VolumeHUD()
  private var panel: NSPanel?
  private var host: NSHostingView<VolumeHUDView>?
  private var hide: DispatchWorkItem?

  func show(_ v: Int, max: Int, muted: Bool, under button: NSStatusBarButton?) {
    guard let button, let bw = button.window else { return }
    let view = VolumeHUDView(value: v, max: max, muted: muted)
    if panel == nil {
      let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 132, height: 34), styleMask: [.borderless, .nonactivatingPanel],
                      backing: .buffered, defer: false)
      p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
      p.level = .popUpMenu; p.ignoresMouseEvents = true
      p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
      let h = NSHostingView(rootView: view); h.frame = p.contentView!.bounds; h.autoresizingMask = [.width, .height]
      p.contentView = h
      panel = p; host = h
    } else {
      host?.rootView = view
    }
    guard let panel else { return }
    let r = bw.convertToScreen(button.convert(button.bounds, to: nil))
    panel.setFrameOrigin(NSPoint(x: r.midX - panel.frame.width / 2, y: r.minY - panel.frame.height - 6))
    if !panel.isVisible { panel.alphaValue = 0; panel.orderFrontRegardless() }
    NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
    hide?.cancel()
    let w = DispatchWorkItem { [weak self] in
      guard let p = self?.panel else { return }
      NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; p.animator().alphaValue = 0 }) { p.orderOut(nil) }
    }
    hide = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: w)
  }
}

struct VolumeHUDView: View {
  let value: Int, max: Int, muted: Bool
  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: muted || value == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill",
            variableValue: Double(value) / Double(Swift.max(max, 1)))
        .font(.system(size: 11, weight: .medium)).frame(width: 18)
      Capsule().fill(.quaternary).frame(height: 4)
        .overlay(alignment: .leading) {
          GeometryReader { g in
            Capsule().fill(Color.accentColor).frame(width: g.size.width * CGFloat(value) / CGFloat(Swift.max(max, 1)))
          }
        }
        .frame(height: 4)
      Text("\(value)").font(.system(size: 11, weight: .semibold).monospacedDigit()).frame(width: 20, alignment: .trailing)
        .contentTransition(.numericText(value: Double(value)))
    }
    .padding(.horizontal, 10)
    .frame(width: 132, height: 34)
    .background(.regularMaterial, in: Capsule())
    .overlay(Capsule().strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
    .animation(.snappy(duration: 0.15), value: value)
  }
}
