// Shortcuts / Siri actions, also used by the widget buttons and the Control Center control.
import AppIntents

enum SpeakerSource: String, AppEnum {
  case usb, wifi, bluetooth, tv, optic
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Speaker Source"
  static let caseDisplayRepresentations: [SpeakerSource: DisplayRepresentation] = [
    .usb: DisplayRepresentation(title: "USB", image: .init(systemName: "cable.connector")),
    .wifi: DisplayRepresentation(title: "Wi-Fi", image: .init(systemName: "wifi")),
    .bluetooth: DisplayRepresentation(title: "Bluetooth", image: .init(systemName: "dot.radiowaves.left.and.right")),
    .tv: DisplayRepresentation(title: "TV", image: .init(systemName: "tv")),
    .optic: DisplayRepresentation(title: "Optical", image: .init(systemName: "fibrechannel")),
  ]
  var command: KEFCommand { KEFCommand(rawValue: rawValue)! }
}

struct TurnOnSpeakerIntent: AppIntent {
  static let title: LocalizedStringResource = "Turn On KEF Speaker"
  static let description = IntentDescription("Wakes the speaker on USB and makes it this Mac's sound output.")
  func perform() async throws -> some IntentResult { await KEFCommand.on.send(); return .result() }
}

struct TurnOffSpeakerIntent: AppIntent {
  static let title: LocalizedStringResource = "Put KEF Speaker in Standby"
  static let description = IntentDescription("Puts the speaker in standby.")
  func perform() async throws -> some IntentResult { await KEFCommand.off.send(); return .result() }
}

struct ToggleSpeakerIntent: AppIntent {
  static let title: LocalizedStringResource = "Toggle KEF Speaker"
  static let description = IntentDescription("Turns the speaker on if it's in standby, otherwise puts it in standby.")
  func perform() async throws -> some IntentResult { await KEFCommand.toggle.send(); return .result() }
}

struct SwitchSpeakerSourceIntent: AppIntent {
  static let title: LocalizedStringResource = "Switch KEF Speaker Source"
  static let description = IntentDescription("Switches the speaker's input, waking it if needed.")
  @Parameter(title: "Source", default: .usb) var source: SpeakerSource
  init() {}
  init(source: SpeakerSource) { self.source = source }
  static var parameterSummary: some ParameterSummary { Summary("Switch KEF speaker to \(\.$source)") }
  func perform() async throws -> some IntentResult { await source.command.send(); return .result() }
}

/// For the Control Center toggle: the system passes the new on/off value.
@available(macOS 26.0, *)
struct SetSpeakerPowerIntent: SetValueIntent {
  static let title: LocalizedStringResource = "Set KEF Speaker Power"
  static let isDiscoverable = false
  @Parameter(title: "On") var value: Bool
  func perform() async throws -> some IntentResult { await (value ? KEFCommand.on : KEFCommand.off).send(); return .result() }
}
