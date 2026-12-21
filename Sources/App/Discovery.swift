// What's around: KEF speakers on the network (Bonjour), the Mac's outputs and displays.
import AppKit
import CommonCrypto
import ServiceManagement
import CoreAudio
import CryptoKit
import SwiftUI
import WidgetKit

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

/// Make `h` the speaker KEFControl controls (Settings, or the menu's first-run list). The one before goes to
/// standby, unless someone is using it on another source. A single KEF audio device is picked along with it.
@MainActor func selectSpeaker(_ h: String, label: String, discovery: Discovery, model: SpeakerModel) {
  let old = host
  guard h != old else { return }
  if !old.isEmpty, active, autoPower {
    Task {
      if (await KEF.get("settings:/kef/play/physicalSource", at: old) as? String) == "usb",
         await KEF.set("settings:/kef/play/physicalSource", "kefPhysicalSource", "standby", at: old) {
        log("previous speaker \(old) -> standby")
      }
    }
  }
  prefs.set(h, forKey: "speakerHost")
  prefs.set(label, forKey: "speakerLabel")
  let kefs = discovery.outputs.filter { $0.maker.uppercased().contains("KEF") }
  if kefs.count == 1 { prefs.set(kefs[0].name, forKey: "audioDevice") }
  if old.isEmpty { adoptDeskDisplayIfObvious() }   // first run only: a later speaker change keeps the desk as set
  identityChanged("speaker")
  model.reset()
}
