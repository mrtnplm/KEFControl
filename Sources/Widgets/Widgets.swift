// KEFControl widgets: a desktop / Notification Center widget and a Control Center control.
// They show what the app last wrote to the app group and send commands back to the app.
import AppIntents
import SwiftUI
import WidgetKit

struct StatusEntry: TimelineEntry {
  let date: Date
  let status: KEFShared.Status?
}

struct StatusProvider: TimelineProvider {
  static let sample = KEFShared.Status(name: "KEF LSX II", reachable: true, on: true, pending: nil,
                                       source: "usb", handedOff: false, detail: "USB · 48 kHz")
  func placeholder(in context: Context) -> StatusEntry { StatusEntry(date: .now, status: Self.sample) }
  func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) {
    completion(StatusEntry(date: .now, status: context.isPreview ? Self.sample : KEFShared.read() ?? Self.sample))
  }
  func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
    // The app reloads us on every change; this is only a fallback.
    completion(Timeline(entries: [StatusEntry(date: .now, status: KEFShared.read())], policy: .after(.now.addingTimeInterval(15 * 60))))
  }
}

struct StatusWidgetView: View {
  @Environment(\.widgetFamily) var family
  /// Full colour, or tinted / clear (the desktop's accented and glass looks), where the system flattens
  /// colours and drops the background: state then rides on accentable marks and fill strength.
  @Environment(\.widgetRenderingMode) var mode
  let entry: StatusEntry

  var status: KEFShared.Status? { entry.status }
  var on: Bool { status?.on ?? false }
  var fullColor: Bool { mode == .fullColor }
  /// No app answering (never ran, or quit): no dead buttons, just the way back. A tap opens the app.
  var appMissing: Bool { status == nil || status?.detail == "KEFControl isn't running" }
  var line: String {
    guard let s = status else { return "Open KEFControl" }
    if !s.reachable { return s.detail.isEmpty ? "Not reachable" : s.detail }
    if s.livePending == "waking" { return "Waking up…" }
    if s.livePending == "sleeping" { return "Going to standby…" }
    if s.handedOff { return "Standby · headset" }
    return s.on ? s.detail : "Standby"
  }

  var body: some View {
    Group {
      if family == .systemMedium { medium } else { small }
    }
    .containerBackground(for: .widget) {
      if on { Rectangle().fill(Color.accentColor.gradient) } else { Color(nsColor: .windowBackgroundColor) }
    }
    .foregroundStyle(on && fullColor ? Color.white : Color.primary)
  }

  var header: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(status?.name ?? "KEF speaker").font(.headline).lineLimit(1)
      Text(line).font(.subheadline).opacity(0.8).lineLimit(1)
        .contentTransition(.opacity)
        .invalidatableContent()
    }
  }

  var speakerGlyph: some View {
    Image(systemName: on ? "hifispeaker.fill" : "hifispeaker").font(.system(size: 22))
      .contentTransition(.symbolEffect(.replace))
      .widgetAccentable()
  }

  @ViewBuilder var power: some View {
    if appMissing {
      Image(systemName: "arrow.up.forward.app").font(.system(size: 15, weight: .semibold))
        .frame(width: 36, height: 36)
        .background(Circle().fill(.fill.tertiary))
        .accessibilityLabel("Open KEFControl")
    } else {
      Button(intent: ToggleSpeakerIntent()) {
        Image(systemName: "power")
          .font(.system(size: 15, weight: .bold))
          .frame(width: 36, height: 36)
          .background(Circle().fill(powerFill))
          .foregroundStyle(fullColor ? Color.white : Color.primary)
          .invalidatableContent()
      }
      .buttonStyle(.plain)
      .widgetAccentable(on)
      .disabled(status?.reachable == false)
      .accessibilityLabel(on ? "Put the speaker in standby" : "Turn the speaker on")
    }
  }
  var powerFill: AnyShapeStyle {
    if !fullColor { return on ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(.fill.tertiary) }
    return on ? AnyShapeStyle(Color.white.opacity(0.22)) : AnyShapeStyle(Color.accentColor)
  }

  var small: some View {
    VStack(alignment: .leading) {
      HStack(alignment: .top) {
        speakerGlyph
        Spacer()
        power
      }
      Spacer()
      header
    }
  }

  var medium: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 10) {
        speakerGlyph
        header
        Spacer()
        power
      }
      if !appMissing {
        HStack(spacing: 4) {
          ForEach(KEFShared.sources, id: \.id) { s in
            let current = on && status?.source == s.id
            Button(intent: SwitchSpeakerSourceIntent(source: SpeakerSource(rawValue: s.id)!)) {
              VStack(spacing: 3) {
                Image(systemName: s.icon).font(.system(size: 12, weight: .semibold))
                Text(s.label).font(.system(size: 10, weight: current ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
              }
              .frame(maxWidth: .infinity, minHeight: 40)
              .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(sourceFill(current)))
              .invalidatableContent()
            }
            .buttonStyle(.plain)
            .widgetAccentable(current)
            .accessibilityLabel(s.label)
            .accessibilityAddTraits(current ? .isSelected : [])
          }
        }
        .disabled(status?.reachable == false)
      } else {
        Text("Click to open KEFControl").font(.subheadline).foregroundStyle(.secondary)
      }
    }
  }
  func sourceFill(_ current: Bool) -> AnyShapeStyle {
    if !fullColor { return current ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(.fill.quaternary) }
    return current ? AnyShapeStyle(Color.white.opacity(on ? 0.28 : 0)) : AnyShapeStyle(on ? Color.white.opacity(0.1) : Color.primary.opacity(0.06))
  }
}

struct KEFStatusWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "KEFStatus", provider: StatusProvider()) { StatusWidgetView(entry: $0) }
      .configurationDisplayName("KEF Speaker")
      .description("See whether the speaker is on, turn it on or off, and switch its source.")
      .supportedFamilies([.systemSmall, .systemMedium])
  }
}

struct PowerValueProvider: ControlValueProvider {
  var previewValue: Bool { true }
  /// While a power change is in flight, report where it's going, so the toggle doesn't flip back.
  func currentValue() async throws -> Bool {
    guard let s = KEFShared.read() else { return false }
    switch s.livePending { case "waking": return true; case "sleeping": return false; default: return s.on }
  }
}

struct KEFPowerControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "com.mrtnplm.kefcontrol.power", provider: PowerValueProvider()) { on in
      ControlWidgetToggle("KEF Speaker", isOn: on, action: SetSpeakerPowerIntent()) { isOn in
        Label(isOn ? "On" : "Standby", systemImage: isOn ? "hifispeaker.fill" : "hifispeaker")
      }
      .tint(.blue)   // without a tint the "on" state draws a white symbol on a white circle
    }
    .displayName("KEF Speaker")
    .description("Turn the speaker on or put it in standby.")
  }
}

@main
struct KEFWidgets: WidgetBundle {
  var body: some Widget {
    KEFStatusWidget()
    KEFPowerControl()
  }
}
