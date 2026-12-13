// Shared between the app and the widget extension.
//
// The app owns the speaker: it talks to it, and the widgets and Shortcuts only ask the app to act.
//  * Status: the app writes a small snapshot into the app-group defaults; widgets and the Control Center
//    control read it. The group id comes from Info.plist (KEFAppGroup = $(TeamIdentifierPrefix)…).
//  * Commands: inside the app they run directly; from the sandboxed extension they go to the app
//    as distributed notifications (names only, no payload).
import Foundation

enum KEFShared {
  static let groupID = Bundle.main.object(forInfoDictionaryKey: "KEFAppGroup") as? String ?? ""
  static var defaults: UserDefaults? { groupID.isEmpty ? nil : UserDefaults(suiteName: groupID) }

  struct Status: Codable, Equatable {
    var name: String
    var reachable: Bool
    var on: Bool
    var pending: String?        // "waking" / "sleeping" while a power change is in flight
    var source: String          // usb, wifi, bluetooth, tv, optic, standby
    var handedOff: Bool
    var detail: String          // ready-made status line, e.g. "USB · 48 kHz", or why it's unreachable
    var pendingSince: Date?     // when `pending` started: an app that quit mid-change mustn't leave it stuck

    /// `pending`, unless it is old enough that the app clearly never finished it.
    var livePending: String? {
      guard let pending, let since = pendingSince, Date().timeIntervalSince(since) < 20 else { return nil }
      return pending
    }
  }

  static func read() -> Status? {
    guard let d = defaults?.data(forKey: "status") else { return nil }
    return try? JSONDecoder().decode(Status.self, from: d)
  }

  /// Returns true when the snapshot changed (so the caller reloads widgets).
  @discardableResult static func write(_ s: Status) -> Bool {
    guard let defaults, read() != s, let d = try? JSONEncoder().encode(s) else { return false }
    defaults.set(d, forKey: "status")
    return true
  }

  static let sources: [(id: String, label: String, icon: String)] = [
    ("usb", "USB", "cable.connector"), ("wifi", "Wi-Fi", "wifi"), ("bluetooth", "Bluetooth", "dot.radiowaves.left.and.right"),
    ("tv", "TV", "tv"), ("optic", "Optical", "fibrechannel"),
  ]
  static func label(_ source: String) -> String { sources.first { $0.id == source }?.label ?? source.capitalized }
}

enum KEFCommand: String, CaseIterable {
  case on, off, toggle, usb, wifi, bluetooth, tv, optic

  static let prefix = "com.mrtnplm.kefcontrol.command."
  var notification: Notification.Name { Notification.Name(KEFCommand.prefix + rawValue) }

  /// Set by the app at launch. Absent in the extension.
  @MainActor static var handler: ((KEFCommand) -> Void)?

  func send() async {
    let handled = await MainActor.run { () -> Bool in
      guard let h = KEFCommand.handler else { return false }
      h(self); return true
    }
    if !handled {
      DistributedNotificationCenter.default().postNotificationName(notification, object: nil, userInfo: nil, deliverImmediately: true)
    }
  }
}
