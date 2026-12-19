// Copy diagnostics: settings and the recent log for a bug report, with personal details removed.
import AppKit
import CommonCrypto
import ServiceManagement
import CoreAudio
import CryptoKit
import SwiftUI
import WidgetKit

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
  let text = header + "\n" + lines
  var secrets = [host, prefs.string(forKey: "speakerLabel") ?? "", prefs.string(forKey: "dockDisplayName") ?? "",
                 dockDisplay, NSHomeDirectory(), NSUserName(), NSFullUserName(), Host.current().localizedName ?? ""]
  if speakerName != deviceName { secrets.append(speakerName) }
  secrets += dockDisplay.split(separator: ":").dropFirst(2).map(String.init)   // vendor:model:SERIAL[:text serial]
  return redact(text, secrets: secrets)
}
