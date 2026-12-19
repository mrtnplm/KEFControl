// Settings, in three tabs: Speaker (connection, sound), Behaviour (power, handoff), About (updates, help).
import AppKit
import CommonCrypto
import ServiceManagement
import CoreAudio
import CryptoKit
import SwiftUI
import WidgetKit

// MARK: settings view
struct SettingsView: View {
  @ObservedObject var model: SpeakerModel
  @ObservedObject var discovery: Discovery
  /// Preview renders show a tab without touching the saved one.
  var previewTab: SettingsTab? = nil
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
  @AppStorage("volumeKeys", store: prefs) private var volumeKeysPref = false
  @State private var keysTrusted = VolumeKeys.trusted
  @State var handoffList: [String] = handoffDevices
  @State private var chooseHeadsets = false
  @State private var toast: String?
  @State private var toastID = 0
  @State private var speakerOK: Bool?
  @State private var confirmReset = false
  @State private var openAtLogin = SMAppService.mainApp.status == .enabled
  @State private var copied = false
  @AppStorage("settingsTab", store: prefs) private var tabPref = SettingsTab.speaker.rawValue
  @ObservedObject private var updates = Updates.shared.model
  private var tab: SettingsTab { previewTab ?? SettingsTab(rawValue: tabPref) ?? .speaker }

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
      // the panes just cross-fade in place. A waiting update card is the exception: it's only laid out
      // while About is showing, so it doesn't make every tab taller.
      ZStack(alignment: .top) {
        pane(.speaker) { VStack(spacing: 12) { speakerGroup; soundGroup } }
        pane(.behaviour) { VStack(spacing: 12) { powerGroup; handoffGroup; activityGroup } }
        pane(.about) { VStack(spacing: 12) { UpdatesSettings(m: updates, showsCard: tab == .about); helpGroup } }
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
            Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold))
              .symbolEffect(.rotate, options: .repeat(.continuous), isActive: discovery.searching && tab == .speaker)
              .foregroundStyle(.secondary).frame(width: 24, height: 24).hoverBackground(radius: 6)
          }
          .buttonStyle(PressScale()).disabled(discovery.searching)
          .help(discovery.searching ? "Searching the network…" : "Search the network again")
          .accessibilityLabel("Search the network again")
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
    selectSpeaker(h, label: discovery.speakers.first { $0.host == h }?.label ?? h, discovery: discovery, model: model)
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
    log("settings: handoff devices \(l.isEmpty ? "any" : l.joined(separator: ", "))")
    saved(l.isEmpty ? "Any headset counts" : String(AttributedString(localized: "^[\(l.count) device](inflect: true) chosen").characters))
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
  /// The system segmented control (keyboard, VoiceOver and the Liquid Glass look for free); ⌘1–3 switch too.
  var tabBar: some View {
    Picker("Settings section", selection: Binding(get: { tab }, set: { t in withAnimation(.easeInOut(duration: 0.18)) { tabPref = t.rawValue } })) {
      ForEach(SettingsTab.allCases, id: \.self) { t in
        Text(t.title).tag(t)
      }
    }
    .pickerStyle(.segmented)
    .labelsHidden()
    .frame(maxWidth: .infinity)
    .overlay(alignment: .topTrailing) {
      // An update (or the one-time question) waits on the About pane, the last segment.
      if updates.needsAttention && tab != .about {
        Circle().fill(Color.accentColor).frame(width: 7, height: 7).offset(x: -3, y: -2)
          .transition(.scale.combined(with: .opacity))
          .accessibilityLabel("Update waiting in About")
      }
    }
    .background {
      ForEach(SettingsTab.allCases, id: \.self) { t in
        Button("") { withAnimation(.easeInOut(duration: 0.18)) { tabPref = t.rawValue } }
          .keyboardShortcut(t.key, modifiers: .command)
      }
      .opacity(0).accessibilityHidden(true)
    }
    .help("Speaker ⌘1 · Behaviour ⌘2 · About ⌘3")
    .animation(.snappy, value: updates.needsAttention)
  }

  // MARK: Speaker pane: sound
  var soundGroup: some View {
    SettingsGroup(title: "Sound") {
      levelRow
      SRow(symbol: "keyboard", color: .gray, title: "Volume keys control the speaker",
           subtitle: !volumeKeysPref ? "Off: the keys set the Mac's volume"
             : keysTrusted ? "While the speaker is the Mac's output" : "Allow KEFControl in Accessibility",
           dot: volumeKeysPref && !keysTrusted ? .orange : nil) {
        HStack(spacing: 6) {
          if volumeKeysPref && !keysTrusted {
            Button("Open…") {
              NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
            .controlSize(.small)
          }
          MiniSwitch(isOn: $volumeKeysPref).onChange(of: volumeKeysPref) {
            VolumeKeys.apply(prompt: true)
            saved(volumeKeysPref ? "Volume keys control the speaker" : "Volume keys back to the Mac")
          }
        }
      }
      .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
        if volumeKeysPref && !keysTrusted { keysTrusted = VolumeKeys.trusted }
      }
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

  // MARK: Behaviour pane: what happened
  /// The last few things KEFControl did by itself, so the automatic switching can always be explained.
  /// Three at most: this pane must not become the tallest (all tabs share its height).
  var activityGroup: some View {
    SettingsGroup(title: "Recent activity") {
      if model.activity.isEmpty {
        Text("Nothing yet. KEFControl lists here what it does by itself, and why.")
          .font(.system(size: 11)).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 10).padding(.vertical, 9)
      } else {
        ForEach(model.activity.prefix(3)) { a in
          TimelineView(.periodic(from: .now, by: 30)) { ctx in
            HStack(spacing: 10) {
              Image(systemName: a.symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).frame(width: 20)
              Text(a.text).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
              Spacer(minLength: 6)
              Text(agoText(a.date, now: ctx.date)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
          }
          .accessibilityElement(children: .combine)
        }
      }
    }
    .animation(.snappy, value: model.activity)
  }

  // MARK: About pane: help
  var helpGroup: some View {
    SettingsGroup(title: "Help") {
      SRow(symbol: "stethoscope", color: .teal, title: "Copy diagnostics", subtitle: "Names and addresses removed") {
        // The answer shows on the button you just clicked: "Copied ✓" for a moment.
        Button {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(diagnostics(speakerName: model.name), forType: .string)
          Haptics.done()
          withAnimation(.snappy) { copied = true }
          Task { try? await Task.sleep(nanoseconds: 1_600_000_000); withAnimation(.snappy) { copied = false } }
        } label: {
          HStack(spacing: 4) {
            if copied { Image(systemName: "checkmark").symbolAppear() }
            Text(copied ? "Copied" : "Copy").contentTransition(.opacity)
          }
        }
        .controlSize(.small).fixedSize()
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
            .accessibilityHidden(true)
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .contentTransition(.numericText(value: Double(startVolumePref)))
            .animation(.snappy(duration: 0.15), value: startVolumePref)
        }
        // Only the starting point: dragging here doesn't change what you hear (that's the menu's slider).
        LevelSlider(value: $startVolumePref, max: Int(model.maxVolume),
                    help: "The speaker starts at this volume each time it turns on. All the way left keeps the volume it had.",
                    label: "Volume at power-on", zeroText: "Keep last") { _ in }
        Text(startVolumePref == 0 ? "Keeps the volume it had last time" : "Where it starts each time it turns on")
          .font(.system(size: 10.5)).foregroundStyle(.secondary)
          .contentTransition(.opacity).animation(.snappy, value: startVolumePref == 0)
      }
    }
    .padding(.horizontal, 10).padding(.vertical, 8)
  }

  func resetBehaviour() {
    for k in ["autoPower", "keepAlive", "setOutput", "lockFormat", "startVolume", "handoff", "handoffDevices", "hotkey", "volumeKeys"] { prefs.removeObject(forKey: k) }
    VolumeKeys.apply()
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

enum SettingsTab: String, CaseIterable {
  case speaker, behaviour, about
  var title: String { switch self { case .speaker: "Speaker"; case .behaviour: "Behaviour"; case .about: "About" } }
  var symbol: String { switch self { case .speaker: "hifispeaker.fill"; case .behaviour: "switch.2"; case .about: "info.circle" } }
  var index: Int { Self.allCases.firstIndex(of: self)! }
  var key: KeyEquivalent { KeyEquivalent(Character(String(index + 1))) }
}
