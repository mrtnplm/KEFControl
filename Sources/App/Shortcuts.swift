// Suggested Shortcuts / Siri phrases, and the global keyboard shortcut.
import AppIntents
import Carbon.HIToolbox

struct KEFShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(intent: TurnOnSpeakerIntent(), phrases: ["Turn on speaker with \(.applicationName)", "\(.applicationName) on"],
                shortTitle: "Turn On", systemImageName: "hifispeaker.fill")
    AppShortcut(intent: TurnOffSpeakerIntent(), phrases: ["Turn off speaker with \(.applicationName)", "\(.applicationName) off"],
                shortTitle: "Standby", systemImageName: "hifispeaker")
    AppShortcut(intent: ToggleSpeakerIntent(), phrases: ["Toggle speaker with \(.applicationName)"],
                shortTitle: "Toggle", systemImageName: "power")
    AppShortcut(intent: SwitchSpeakerSourceIntent(), phrases: ["Switch speaker source with \(.applicationName)"],
                shortTitle: "Switch Source", systemImageName: "arrow.left.arrow.right")
  }
}

/// ⌃⌥⌘K toggles the speaker from anywhere. Carbon hot keys need no Accessibility permission.
enum Hotkey {
  static let display = "⌃⌥⌘K"
  private static var ref: EventHotKeyRef?
  private static var installed = false

  static func apply() {
    if prefs.bool(forKey: "hotkey") { register() } else { unregister() }
  }

  private static func register() {
    guard ref == nil else { return }
    if !installed {
      var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
        DispatchQueue.main.async { Task { await KEFCommand.toggle.send() } }
        return noErr
      }, 1, &spec, nil, nil)
      installed = true
    }
    let id = EventHotKeyID(signature: OSType(0x4B454643), id: 1)   // 'KEFC'
    let status = RegisterEventHotKey(UInt32(kVK_ANSI_K), UInt32(cmdKey | optionKey | controlKey), id,
                                     GetApplicationEventTarget(), 0, &ref)
    log(status == noErr ? "hotkey \(display) on" : "hotkey \(display) unavailable (\(status))")
  }

  private static func unregister() {
    if let ref { UnregisterEventHotKey(ref); log("hotkey off") }
    ref = nil
  }
}
