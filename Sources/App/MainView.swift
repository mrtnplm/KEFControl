// The menu: the root view (main page or Settings), the power button and the main page.
// Away from the desk the icon stays, dimmed, and the popover only says the speaker is left alone.
import AppKit
import CommonCrypto
import ServiceManagement
import CoreAudio
import CryptoKit
import SwiftUI
import WidgetKit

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
        MainView(model: model, discovery: discovery) { go(true) }.modifier(FadeIn())
      }
    }
    .padding(12)
    .frame(width: 340)
    // macOS 26: the popover is the glass, and the content sits right on it, like Control Center.
    // Before that (and with Reduce Transparency): solid, so the wallpaper never tints the text.
    .background(glassUI ? Color.clear : Color(nsColor: .windowBackgroundColor))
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
/// Power: a glass circle on macOS 26 (prominent, in the accent colour, when on). While a change is on its
/// way the glyph pulses; the status line says what's happening.
struct PowerButton: View {
  let isOn: Bool, busy: Bool, enabled: Bool
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button { Haptics.done(); action() } label: {
      if #available(macOS 26, *), !previewMode {
        Image(systemName: "power")
          .font(.system(size: 13, weight: .bold))
          .frame(width: 20, height: 20)
          .symbolEffect(.pulse, isActive: busy)
      } else {
        ZStack {
          Circle().fill(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(hover ? 0.1 : 0.06)))
          Image(systemName: "power")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(isOn ? Color.white : (hover ? Color.primary : Color.secondary))
            .symbolEffect(.pulse, isActive: busy)
        }
        .frame(width: 32, height: 32)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
      }
    }
    .modifier(PowerButtonStyleModifier(isOn: isOn))
    .controlSize(.large)
    .disabled(!enabled)
    .help(isOn ? "Put the speaker in standby" : "Turn the speaker on")
    .accessibilityLabel(isOn ? "Put the speaker in standby" : "Turn the speaker on")
    .animation(.snappy, value: isOn)
  }
}

struct MainView: View {
  @ObservedObject var model: SpeakerModel
  @ObservedObject var discovery: Discovery
  @AppStorage("tipsSeen", store: prefs) var tipsSeen = false
  @AppStorage("speakerHost", store: prefs) var speakerHost = ""   // redraws when a speaker is chosen here
  @State private var retrying = false
  /// Preview renders choose whether the one-time tips show, without touching the saved choice.
  var previewTips: Bool? = nil
  /// Preview renders: show the first-run state without forgetting the chosen speaker.
  var previewSetup = false
  var noSpeaker: Bool { previewSetup || speakerHost.isEmpty }
  var showsTips: Bool { (previewTips ?? !tipsSeen) && !noSpeaker && model.isOn }
  @AppStorage("startVolume", store: prefs) var startVolume = 50   // the tick on the volume slider
  @ObservedObject var updates = Updates.shared.model
  let openSettings: () -> Void
  @Namespace private var sourceNS
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var sourceLabel: String { sources.first { $0.id == model.source }?.label ?? model.source.capitalized }
  var shortFormat: String? { model.format?.components(separatedBy: " · ").first }
  var formatIsLocked: Bool { model.format == "48 kHz · 24-bit" }

  var statusText: String {
    if model.away { return deskSwitchedAway() ? "Monitor is on another computer" : "Away from your desk" }
    if noSpeaker { return "No speaker chosen" }
    if let n = model.notice { return n }
    if !model.loaded { return "Connecting…" }
    if model.pending == .waking { return "Waking up…" }
    if model.pending == .sleeping { return "Going to standby…" }
    if !model.reachable { return "Not reachable" }
    if model.isOn {
      if model.source == "usb" { return shortFormat.map { "On · USB · \($0)" } ?? "On · USB" }
      return "On · \(sourceLabel)"
    }
    if model.handedOff { return model.handoffParked ? "Paused · \(model.handoffTarget) still connected" : "Standby · \(model.handoffTarget)" }
    return "Standby"
  }
  /// Green on, gray at rest (standby, away), accent while busy, orange when something needs a look,
  /// red only when the speaker can't be reached.
  var statusColor: Color {
    if model.away { return .gray }
    if model.notice != nil { return .orange }
    if model.busy || !model.loaded { return .accentColor }
    if !model.reachable { return .red }
    return model.isOn ? .green : .gray
  }
  /// The standby panel has its own big "Use speaker": one power control on screen is enough.
  var showsStandbyPanel: Bool { !model.away && model.reachable && !model.isOn }

  var body: some View {
    VStack(spacing: 10) {
      header
      if model.away {
        awayPanel.panelTransition()
      } else {
      if noSpeaker {
        setupPanel.panelTransition()
      } else if model.loaded && !model.reachable && !model.busy {
        notFoundPanel.panelTransition()
      }
      if showsTips {
        tipsCard.panelTransition()
      }
      if showsStandbyPanel && !noSpeaker {
        standbyPanel.panelTransition()
      }
      if model.isOn && !noSpeaker {
        Group {
          sourcePicker
          volumeRow
          audioCard
        }
        .panelTransition()
      }
      }
      footer
      // The very last thing, under the footer: an update never moves what your hand reaches for
      // (the icon's dot says it's here).
      if UpdateCard.shows(updates.phase) {
        UpdateCard(m: updates).panelTransition()
      }
    }
    .background { keyboard }
    .animation(.snappy(duration: 0.3), value: model.away)
    .animation(.snappy(duration: 0.35), value: updates.phase)
    .animation(.snappy(duration: 0.3), value: model.isOn)
    .animation(.snappy(duration: 0.3), value: model.reachable)
    .animation(.snappy(duration: 0.3), value: model.handedOff)
    .animation(.snappy(duration: 0.3), value: speakerHost)
    .animation(.snappy(duration: 0.3), value: tipsSeen)
    .animation(.snappy(duration: 0.3), value: discovery.speakers)
  }

  /// Keys while the menu is open: ↑ ↓ volume, M mute (only while on, from anywhere on the page).
  @ViewBuilder var keyboard: some View {
    if model.isOn && !model.away {
      Group {
        Button("") { nudgeVolume(1) }.keyboardShortcut(.upArrow, modifiers: [])
        Button("") { nudgeVolume(-1) }.keyboardShortcut(.downArrow, modifiers: [])
        Button("") { Haptics.tick(); model.setMuted(!model.muted) }.keyboardShortcut("m", modifiers: [])
      }
      .opacity(0).accessibilityHidden(true)
    }
  }
  func nudgeVolume(_ by: Int) {
    let v = max(0, min(Int(model.maxVolume), model.volume + by))
    if v != model.volume { model.setVolume(v) }
  }

  var header: some View {
    HStack(spacing: 12) {
      IconTile(symbol: model.isOn ? "hifispeaker.fill" : "hifispeaker", color: model.isOn ? .accentColor : .gray, size: 40)
        .symbolEffect(.breathe, isActive: model.pending == .waking && !reduceMotion)
      VStack(alignment: .leading, spacing: 3) {
        Text(model.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).contentTransition(.opacity)
        HStack(spacing: 4) {
          StatusDot(color: statusColor, pulsing: model.busy || !model.loaded)
          statusLine
        }
        .accessibilityElement(children: .combine)
      }
      Spacer(minLength: 4)
      if !model.away && !showsStandbyPanel && !noSpeaker {
        PowerButton(isOn: model.isOn || model.pending == .waking, busy: model.busy, enabled: model.reachable && !model.busy) {
          model.setPower(!model.isOn)
        }
        .transition(.opacity)
      }
    }
    .padding(.horizontal, 4).padding(.top, 2)
  }

  /// Sentences cross-fade (rolling digits are for numbers). "Connecting…" gets a living ellipsis.
  var statusLine: some View {
    let text = statusText, working = text.hasSuffix("…") && model.notice == nil
    return HStack(spacing: 1) {
      Text(working ? String(text.dropLast()) : text)
        .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
        .contentTransition(.opacity)
      if working {
        Image(systemName: "ellipsis").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
          .symbolEffect(.variableColor.iterative, isActive: !reduceMotion)
          .baselineOffset(-1)
          .transition(.opacity)
          .accessibilityHidden(true)
      }
    }
    .animation(.snappy, value: text)
  }

  /// Away from the desk: nothing here switches the speaker at home; Settings stay reachable.
  var awayPanel: some View {
    HStack(spacing: 10) {
      Image(systemName: deskSwitchedAway() ? "display.2" : "figure.walk")
        .font(.system(size: 18)).foregroundStyle(.secondary).frame(width: 28)
      VStack(alignment: .leading, spacing: 2) {
        Text("The speaker is left alone").font(.system(size: 12, weight: .medium))
        Text(deskSwitchedAway() ? "The other computer has it now." : (dockDisplay.isEmpty ? "Not at the desk." : "Your desk display isn't connected."))
          .font(.system(size: 11)).foregroundStyle(.secondary)
      }
      Spacer()
    }
    .padding(12)
    .cardBackground()
  }

  /// The speaker's own volume, live (events) and set as you drag, scroll or press ↑ ↓.
  var volumeRow: some View {
    HStack(spacing: 8) {
      // The waves fill with the level, like Control Center's sound slider. Click: mute / unmute.
      Button { Haptics.tick(); model.setMuted(!model.muted) } label: {
        Image(systemName: model.muted || model.volume == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill",
              variableValue: Double(model.volume) / Double(max(Int(model.maxVolume), 1)))
          .font(.system(size: 12)).foregroundStyle(model.muted ? Color.orange : .secondary)
          .contentTransition(.symbolEffect(.replace))
          .symbolEffect(.bounce, value: model.muted)
          .frame(width: 28, height: 28)
          .hoverBackground(radius: 7)
          .contentShape(Rectangle())
      }
      .buttonStyle(PressScale())
      .help(model.muted ? "Unmute the speaker (M)" : "Mute the speaker (M)")
      .accessibilityLabel(model.muted ? "Unmute" : "Mute")
      // Muted: the fill goes gray, the way Control Center shows it, instead of the whole slider fading.
      LevelSlider(value: Binding(get: { model.volume }, set: { _ in }), max: Int(model.maxVolume),
                  tint: model.muted ? .gray : .accentColor,
                  help: startVolume > 0
                    ? "The speaker's volume now. Each time it turns on, it starts at \(startVolume) (the tick; change that in Settings → Volume at power-on)."
                    : "The speaker's volume now.",
                  marker: startVolume > 0 ? startVolume : nil) { model.setVolume($0) }
        .animation(.snappy(duration: 0.2), value: model.muted)
      Text("\(model.volume)")
        .font(.system(size: 12, weight: .semibold).monospacedDigit())
        .foregroundStyle(model.muted ? .tertiary : .secondary)
        .strikethrough(model.muted, color: .secondary)
        .frame(width: 26, alignment: .trailing)
        .contentTransition(.numericText(value: Double(model.volume)))
        .animation(.snappy(duration: 0.15), value: model.volume)
        .animation(.snappy(duration: 0.2), value: model.muted)
        .accessibilityHidden(true)
    }
    .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 5)
    .cardBackground()
    .onScrollSteps { steps in nudgeVolume(steps) }
  }

  /// The speaker doesn't answer: what to check, and a way to try again right here.
  var notFoundPanel: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        Image(systemName: "wifi.exclamationmark")
          .font(.system(size: 18)).foregroundStyle(.secondary).frame(width: 28)
          .symbolEffect(.pulse, isActive: !reduceMotion)
        VStack(alignment: .leading, spacing: 2) {
          Text("Can't reach the speaker").font(.system(size: 12, weight: .medium))
          Text("Check that it has power and is on the same network as this Mac.")
            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
      }
      HStack(spacing: 8) {
        Spacer()
        Button("Settings", action: openSettings).controlSize(.small)
        Button {
          retrying = true
          Task { await model.refresh(); try? await Task.sleep(nanoseconds: 400_000_000); retrying = false }
        } label: {
          HStack(spacing: 5) {
            Image(systemName: "arrow.clockwise")
              .symbolEffect(.rotate, options: .repeat(.continuous), isActive: retrying && !reduceMotion)
            Text("Try Again")
          }
        }
        .controlSize(.small).buttonStyle(.borderedProminent).disabled(retrying)
        .keyboardShortcut(.defaultAction)
      }
    }
    .padding(12)
    .cardBackground()
  }

  /// First run: the speakers on this network, right here. One click and it's set up.
  var setupPanel: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        Image(systemName: "hifispeaker.badge.plus")
          .font(.system(size: 18)).foregroundStyle(Color.accentColor).frame(width: 28)
        VStack(alignment: .leading, spacing: 2) {
          Text("Choose your speaker").font(.system(size: 12, weight: .medium))
          Text("KEF speakers on this network:").font(.system(size: 11)).foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
        if discovery.searching { ProgressView().controlSize(.small) }
      }
      if discovery.speakers.isEmpty {
        HStack(spacing: 8) {
          Text(discovery.searching ? "Looking…" : "None found. Is the speaker on and on this network?")
            .font(.system(size: 11)).foregroundStyle(.secondary).contentTransition(.opacity)
          Spacer(minLength: 0)
          if !discovery.searching {
            Button("Search Again") { discovery.scan() }.controlSize(.small)
          }
        }
        .padding(.leading, 38)
      } else {
        VStack(spacing: 2) {
          ForEach(discovery.speakers) { s in
            Button {
              Haptics.done()
              selectSpeaker(s.host, label: s.label, discovery: discovery, model: model)
            } label: {
              HStack(spacing: 10) {
                IconTile(symbol: "hifispeaker.fill", color: .accentColor, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                  Text(s.label).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                  Text(s.model).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text("Use").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color.accentColor)
              }
              .padding(.horizontal, 8).padding(.vertical, 6)
              .hoverBackground(radius: 8)
              .contentShape(Rectangle())
            }
            .buttonStyle(PressScale())
            .accessibilityLabel("Use \(s.label), \(s.model)")
            .transition(.opacity)
          }
        }
      }
    }
    .padding(12)
    .cardBackground()
    .onAppear { if discovery.speakers.isEmpty && !discovery.searching { discovery.scan() } }
  }

  /// Once, after setup: what KEFControl now does by itself, and where the quick controls are.
  var tipsCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("KEFControl takes care of the speaker").font(.system(size: 12.5, weight: .semibold))
      VStack(alignment: .leading, spacing: 8) {
        tip("lock.open", "On when you unlock, standby when you lock or the Mac sleeps.")
        if handoffEnabled { tip("headphones", "Pauses while a headset is the Mac's output.") }
        tip("cursorarrow.click.2", "Right-click the menu bar icon for quick controls. Scroll on it for volume.")
      }
      HStack {
        Spacer()
        Button("Got It") { tipsSeen = true }.controlSize(.small).buttonStyle(.borderedProminent)
      }
    }
    .padding(12)
    .cardBackground(tint: .accentColor)
  }
  func tip(_ symbol: String, _ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(systemName: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.accentColor).frame(width: 18)
      Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
  }

  var standbyPanel: some View {
    VStack(spacing: 8) {
      if model.handedOff {
        HStack(spacing: 8) {
          Image(systemName: "headphones").foregroundStyle(.secondary)
            .bounceOnAppear(when: Date().timeIntervalSince(model.handedOffAt) < 5)   // only just handed off, not on every open
          Text(model.handoffParked ? "Paused: \(model.handoffTarget) is still connected" : "Paused while \(model.handoffTarget) is the output").font(.system(size: 11.5)).foregroundStyle(.secondary)
            .lineLimit(1).truncationMode(.middle)
          Spacer()
        }
      }
      Button { Haptics.done(); model.setPower(true) } label: {
        HStack(spacing: 8) {
          if model.pending == .waking {
            ProgressView().controlSize(.small)
            Text("Waking speaker…")
          } else {
            Image(systemName: "hifispeaker.fill")
            Text("Use speaker")
          }
        }
        .font(.system(size: 13, weight: .semibold))
        .frame(maxWidth: .infinity)
        .animation(.snappy, value: model.pending)
      }
      .buttonStyle(.borderedProminent)
      .controlSize(.large)
      .disabled(model.busy)
      .keyboardShortcut(.defaultAction)
    }
    .padding(12)
    .cardBackground()
  }

  var sourcePicker: some View {
    let pad: CGFloat = 4
    return HStack(spacing: 4) {
      ForEach(sources) { s in
        let selected = model.shownSource == s.id
        let waiting = model.pendingSource == s.id
        Button { if !selected { Haptics.tick() }; model.setSource(s.id) } label: {
          VStack(spacing: 3) {
            ZStack {
              Image(systemName: s.icon).font(.system(size: 13, weight: .medium)).opacity(waiting ? 0 : 1)
                .symbolEffect(.bounce, value: model.sourceConfirmations[s.id, default: 0])
                .symbolEffect(.wiggle, value: model.sourceFailures[s.id, default: 0])
              if waiting { ProgressView().controlSize(.mini).tint(.white) }
            }
            .frame(height: 15)
            Text(s.label).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
          }
          .frame(maxWidth: .infinity, minHeight: 38)
          .foregroundStyle(selected ? Color.white : .primary)
          .background {
            if selected {
              RoundedRectangle(cornerRadius: Radius.inner(padding: pad), style: .continuous).fill(Color.accentColor)
                .matchedGeometryEffect(id: "sourceHighlight", in: sourceNS)
            }
          }
          .hoverBackground(radius: Radius.inner(padding: pad), enabled: !selected)
          .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .help(s.id == "usb" ? "Play from this Mac" : "Switch the speaker to \(s.label)")
        .accessibilityLabel(s.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .padding(pad)
    .cardBackground()
  }

  var audioCard: some View {
    Card(title: "Audio") {
      if model.source != "usb" {
        // Playing from something else: say so, and offer the way back in one click.
        SettingRow(symbol: sources.first { $0.id == model.source }?.icon ?? "hifispeaker", color: .gray,
                   title: "Playing from \(sourceLabel)", detail: "Sound from this Mac isn't playing") {
          Button("Use This Mac") { Haptics.tick(); model.setSource("usb") }
            .controlSize(.small).disabled(model.pendingSource != nil)
        }
      }
      if model.source == "usb" {
        SettingRow(symbol: "waveform", color: .blue, title: "Signal from this Mac",
                   detail: formatIsLocked ? (lockFormat ? "Locked · apps can't change the rate" : "Clean 24-bit stream") : "An app changed the format") {
          Button { if !formatIsLocked { openSettings() } } label: {
            HStack(spacing: 4) {
              Text(model.format ?? "–")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .contentTransition(.numericText())
              if !formatIsLocked { Text("Fix").font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange) }
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill((formatIsLocked ? Color.green : Color.orange).opacity(0.18)))
            .animation(.snappy, value: model.format)
          }
          .buttonStyle(PressScale())
          .disabled(formatIsLocked)
          .help(formatIsLocked ? "What the Mac sends the speaker over USB" : "Turn on Lock to 48 kHz · 24-bit in Settings")
          .accessibilityLabel(formatIsLocked ? "Format \(model.format ?? "unknown")" : "Format changed. Open Settings to fix")
        }
      }
      if let tune = model.tune {
        TuningPanel(tune: tune) { model.setTune($0) }
      }
    }
  }

  /// Left: what KEFControl last did by itself and when ("Turned on when you unlocked · 2 min ago"), so the
  /// automatic switching is never a mystery. Before anything happened: the keep-alive state.
  var footer: some View {
    HStack(spacing: 6) {
      if let a = model.activity.first, !model.away, !noSpeaker {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
          HStack(spacing: 5) {
            Image(systemName: a.symbol).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
              .frame(width: 14)
              .contentTransition(.symbolEffect(.replace))
            Text("\(a.text) · \(agoText(a.date, now: ctx.date))")
              .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
              .contentTransition(.opacity)
          }
        }
        .help(model.streaming ? "Keep-alive is running: the speaker gets silence when nothing plays, so it never crackles." : "")
        .accessibilityElement(children: .combine)
      } else {
        if model.streaming { StatusDot(color: .green, pulsing: true) }
        else { Image(systemName: "moon.zzz").font(.system(size: 10)).foregroundStyle(.secondary) }
        Text(model.streaming ? "Keep-alive running" : (model.isOn ? "Keep-alive off" : "Idle"))
          .font(.system(size: 11)).foregroundStyle(.secondary).contentTransition(.opacity)
      }
      Spacer(minLength: 4)
      Button(action: openSettings) {
        Image(systemName: "gearshape").font(.system(size: 13))
          .frame(width: 28, height: 26)
        .hoverBackground(radius: 7)
      }
      .buttonStyle(PressScale())
      .help("Settings (⌘,)")
      .accessibilityLabel("Settings")
    }
    .padding(.horizontal, 6)
  }
}

// MARK: scroll to adjust
/// Scroll (wheel or two fingers) over a view: whole steps, the same feel as on the menu bar icon.
/// A local monitor, active only while the pointer is over the view, so nothing else loses its scrolling.
private final class ScrollState { var monitor: Any?; var rest: CGFloat = 0 }
struct ScrollSteps: ViewModifier {
  let onSteps: (Int) -> Void
  @State private var state = ScrollState()
  func body(content: Content) -> some View {
    content.onHover { inside in
      if inside, state.monitor == nil {
        let s = state, handler = onSteps
        s.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
          let n = scrollSteps(rest: &s.rest, deltaY: e.scrollingDeltaY, inverted: e.isDirectionInvertedFromDevice,
                              precise: e.hasPreciseScrollingDeltas)
          if n != 0 { handler(n) }
          return nil
        }
      } else if !inside, let m = state.monitor {
        NSEvent.removeMonitor(m); state.monitor = nil; state.rest = 0
      }
    }
    .onDisappear { if let m = state.monitor { NSEvent.removeMonitor(m); state.monitor = nil } }
  }
}
extension View {
  func onScrollSteps(_ handler: @escaping (Int) -> Void) -> some View { modifier(ScrollSteps(onSteps: handler)) }
}
