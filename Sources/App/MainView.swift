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
