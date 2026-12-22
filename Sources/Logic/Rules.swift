// The app's decisions as plain functions of their inputs: no speaker, no CoreAudio, no clock, no prefs.
// The app calls these; Tests/ checks them (the test target compiles only Sources/Logic, never the app).
import CoreGraphics
import Foundation

// MARK: stay on (see StayOn.swift)
/// What to do when the speaker went to standby by itself while we're on.
enum StandbyVerdict: Equatable {
  /// Its own auto-standby, and someone is at the Mac: turn it back on.
  case rewake
  /// Its own auto-standby, but nobody is at the Mac: let it rest, back on when someone is.
  case rest
  /// Sooner than its auto-standby could have fired (or none is set): someone turned it off.
  case byHand
  /// Off again within 2 minutes of our re-wake: they mean it.
  case again
}

/// - onFor: seconds since our last power-on (the hard floor: its idle clock restarts there).
/// - autoMinutes: the speaker's auto-standby, nil for never or unknown.
/// - sinceRewake: seconds since our last re-wake, nil if none.
/// - present: someone is at the Mac (see isPresent).
///
/// Sound from other apps is no evidence either way: an app opening or closing a silent stream (calls,
/// muted video, Windows App) looks like sound to us but not to the speaker, and made a real auto-standby
/// look "by hand" (2026-12-22, after 22 "quiet" minutes). Being wrong that way leaves the speaker dead and
/// the sound on the Mac's own speakers; being wrong the other way costs one more press (then `.again`).
func judgeStandby(onFor: TimeInterval, autoMinutes: Int?, sinceRewake: TimeInterval?, present: Bool) -> StandbyVerdict {
  if let r = sinceRewake, r < 120 { return .again }
  // A minute of slack: its clock and ours don't start at the same instant.
  guard let mins = autoMinutes, onFor >= Double(mins) * 60 - 60 else { return .byHand }
  return present ? .rewake : .rest
}

/// "standby_20mins", "standby_30mins", "standby_60mins" → minutes; "standby_none" or anything else → nil.
func autoStandbyMinutes(fromMode mode: String?) -> Int? {
  guard let mode, let r = mode.range(of: #"\d+"#, options: .regularExpression) else { return nil }
  return Int(mode[r])
}

/// Nobody at the Mac: the displays sleep, or no keyboard or mouse for `awayAfter` seconds.
func isPresent(displaysAsleep: Bool, secondsSinceInput: TimeInterval, awayAfter: TimeInterval = 180) -> Bool {
  !displaysAsleep && secondsSinceInput < awayAfter
}

// MARK: desk display grace (see main.swift)
/// A desk display that blinks off for a moment (monitor input switch, a cable wiggle) mustn't put the speaker in
/// standby: while we're on, it counts as here for `grace` seconds after it went. Never docks early.
struct DisplayGrace {
  let grace: TimeInterval
  private(set) var missingSince: Date?
  init(grace: TimeInterval = 3) { self.grace = grace }

  enum Event: Equatable { case gone, back(after: TimeInterval) }

  /// Whether the desk counts as here now, and what changed (to log, and to schedule a decision for `.gone`).
  /// The clock stays set until we're off: the app asks more than once per decision.
  mutating func check(displayHere: Bool, active: Bool, now: Date) -> (here: Bool, event: Event?) {
    if displayHere {
      let event = missingSince.map { Event.back(after: now.timeIntervalSince($0)) }
      missingSince = nil
      return (true, active ? event : nil)
    }
    guard active else { missingSince = nil; return (false, nil) }
    if let since = missingSince { return (now.timeIntervalSince(since) < grace, nil) }
    missingSince = now
    return (true, .gone)
  }
}

// MARK: headset handoff (see main.swift)
/// While handed off, the output moved from the headset to something that doesn't count as one.
enum HeadsetLeave: Equatable {
  /// Not decided yet: a blip while AirPods connect, or a headset that may be back in a moment.
  case wait
  /// The headset itself has been gone for 3 s: the speaker comes back and takes the output.
  case headsetGone
  /// The headset is still connected, but the output has stayed elsewhere: a choice. The speaker comes back.
  case movedAway
}
/// - sinceOnHeadset: seconds since the output last arrived on the headset (or the handoff started).
/// - headsetPresent: the handoff's headset is still connected.
/// - onOtherFor: seconds the output has been on the other device.
/// - headsetGoneFor: seconds the headset has been missing (0 while it's here).
/// AirPods blip through the Mac's own speakers for a second or two while they connect: within `blip`
/// seconds of reaching the headset that's not a choice. Later, `settle` seconds elsewhere is.
func judgeHeadsetLeave(sinceOnHeadset: TimeInterval, headsetPresent: Bool, onOtherFor: TimeInterval,
                       headsetGoneFor: TimeInterval, blip: TimeInterval = 15, settle: TimeInterval = 5) -> HeadsetLeave {
  if !headsetPresent { return headsetGoneFor >= 3 ? .headsetGone : .wait }
  return sinceOnHeadset >= blip && onOtherFor >= settle ? .movedAway : .wait
}

// MARK: USB self-repair (see USBRecovery.swift)
let savitechVendorID = 0x262A
/// The speaker's USB chip (Savitech Bravo HD) stuck in its firmware loader: "Bravo HD FW Update", or any
/// "… FW Update" device from Savitech.
func isStuckLoader(product: String, vendorID: Int) -> Bool {
  let p = product.lowercased()
  return p.contains("fw update") && (p.contains("bravo") || vendorID == savitechVendorID)
}

// MARK: volume at power-on (see KVM.swift)
/// - Returns: the speaker volume to set at power-on; 0 = leave it alone.
/// - kvmVolume: this Mac's own volume, saved when the desk went to the other computer.
func powerOnVolume(kvmMode: Bool, hubLearned: Bool, handedOver: Bool, kvmVolume: Int, startVolume: Int) -> Int {
  // Hub not learned: this power-on may be the display fooling us while the other Mac plays. Don't touch it.
  if kvmMode && !hubLearned { return 0 }
  if kvmMode && handedOver && kvmVolume > 0 { return kvmVolume }
  return startVolume
}

// MARK: diagnostics (see Diagnostics.swift)
/// Personal details out of a bug report: each secret (3+ characters, longest first so a name inside a
/// longer one doesn't leave a tail), then IPv4 addresses and .local host names.
func redact(_ text: String, secrets: [String]) -> String {
  var t = text
  for s in Set(secrets).sorted(by: { $0.count > $1.count }) where s.count >= 3 {
    t = t.replacingOccurrences(of: s, with: "‹redacted›")
  }
  for (pattern, with) in [(#"\b\d{1,3}(\.\d{1,3}){3}\b"#, "‹ip›"), (#"[A-Za-z0-9-]+\.local\b"#, "‹host›.local")] {
    t = t.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
  }
  return t
}

// MARK: scroll on the menu bar icon (see MenuBar.swift)
/// Volume steps from one scroll event. `rest` carries the fraction to the next event, so slow trackpad
/// scrolling still moves. Positive = up = louder, whatever "natural scrolling" is set to.
func scrollSteps(rest: inout CGFloat, deltaY: CGFloat, inverted: Bool, precise: Bool) -> Int {
  let d = inverted ? -deltaY : deltaY
  rest += precise ? d / 8 : d   // trackpads send many small deltas, a wheel one per notch
  let steps = Int(rest.rounded(.towardZero))
  rest -= CGFloat(steps)
  return steps
}

// MARK: activity (the menu's "why" line and Settings → Recent activity)
/// What the user reads after KEFControl switched the speaker by itself: the reason from update(), in words.
/// Returns the sentence and an SF Symbol for it.
func activityText(on: Bool, why: String) -> (text: String, symbol: String) {
  if on {
    switch why {
    case "unlocked": return ("Turned on when you unlocked", "lock.open")
    case "wake": return ("Turned on when the Mac woke", "sun.max")
    case "start": return ("Turned on when KEFControl started", "power")
    case "use speaker": return ("Turned on from the menu", "hifispeaker")
    case "speaker chosen", "headset gone": return ("Back on after the headset", "headphones")
    case "user switched in": return ("Turned on when you switched back", "person.crop.circle")
    case "speaker", "audio device", "desk display": return ("Turned on for the new \(why)", "slider.horizontal.3")
    default: return ("Turned on at your desk", "display")
    }
  }
  if why.hasPrefix("output -> ") {
    return ("Standby while \(why.dropFirst("output -> ".count)) plays", "headphones")
  }
  switch why {
  case "locked": return ("Standby when you locked", "lock")
  case "sleep": return ("Standby when the Mac slept", "moon")
  case "user switched out": return ("Standby when you switched users", "person.crop.circle")
  case "undocked", "poll": return ("Standby when you left the desk", "figure.walk")
  default: return ("Standby", "moon")
  }
}
