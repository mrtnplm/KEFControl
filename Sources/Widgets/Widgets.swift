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
  let entry: StatusEntry

  var status: KEFShared.Status? { entry.status }
  var on: Bool { status?.on ?? false }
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
      LinearGradient(colors: on ? [Color(red: 0.27, green: 0.45, blue: 0.86), Color(red: 0.19, green: 0.32, blue: 0.68)]
                                : [Color(nsColor: .windowBackgroundColor), Color(nsColor: .windowBackgroundColor)],
                     startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    .foregroundStyle(on ? Color.white : Color.primary)
  }

  var header: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(status?.name ?? "KEF speaker").font(.system(size: 13, weight: .semibold)).lineLimit(1)
      Text(line).font(.system(size: 11)).opacity(0.8).lineLimit(1)
    }
  }

  var power: some View {
    Button(intent: ToggleSpeakerIntent()) {
      Image(systemName: "power")
        .font(.system(size: 15, weight: .bold))
        .frame(width: 36, height: 36)
        .background(Circle().fill(on ? Color.white.opacity(0.22) : Color.accentColor))
        .foregroundStyle(Color.white)
    }
    .buttonStyle(.plain)
    .disabled(status?.reachable == false)
  }

  var small: some View {
    VStack(alignment: .leading) {
      HStack(alignment: .top) {
        Image(systemName: on ? "hifispeaker.fill" : "hifispeaker").font(.system(size: 22))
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
        Image(systemName: on ? "hifispeaker.fill" : "hifispeaker").font(.system(size: 22))
        header
        Spacer()
        power
      }
      HStack(spacing: 4) {
        ForEach(KEFShared.sources, id: \.id) { s in
          let current = on && status?.source == s.id
          Button(intent: SwitchSpeakerSourceIntent(source: SpeakerSource(rawValue: s.id)!)) {
            VStack(spacing: 3) {
              Image(systemName: s.icon).font(.system(size: 12, weight: .semibold))
              Text(s.label).font(.system(size: 9.5, weight: current ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
              .fill(current ? Color.white.opacity(on ? 0.28 : 0) : (on ? Color.white.opacity(0.1) : Color.primary.opacity(0.06))))
          }
          .buttonStyle(.plain)
        }
      }
      .disabled(status?.reachable == false)
    }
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
