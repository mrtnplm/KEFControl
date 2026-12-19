// The Mac-side volume (the menu bar slider) for the KEF's USB device.
//
// Seen 2026-12-19: each time the speaker comes out of standby, its USB device shows up at 100%, and
// macOS puts the saved level back about a second later. We make it the default output in that
// second, so sound playing then (or for longer, if macOS doesn't catch up) comes out at full
// volume. Coming back from a headset sounded like "volume at max".
//
// So we remember the level the user sets, and when the device appears at full volume we set it
// back at once, before it becomes the output, and look again over the next few seconds.
// Only ever lowered: never raises the volume, and only fixes the "came up at 100%" case.
import CoreAudio
import AudioToolbox
import Foundation

private func volumeAddr() -> AudioObjectPropertyAddress {
  AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                             mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
}
func macVolume(_ dev: AudioObjectID) -> Float32? {
  var a = volumeAddr(); var v: Float32 = 0; var s = UInt32(MemoryLayout<Float32>.size)
  guard AudioObjectHasProperty(dev, &a), AudioObjectGetPropertyData(dev, &a, 0, nil, &s, &v) == noErr else { return nil }
  return v
}
private func setMacVolume(_ dev: AudioObjectID, _ v: Float32) {
  var a = volumeAddr(); var val = v
  AudioObjectSetPropertyData(dev, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &val)
}

/// Changes in the first seconds after the device appears are macOS settling, not the user.
private let settle: TimeInterval = 3
private var appearedAt = Date.distantPast
private var volListener: (dev: AudioObjectID, block: AudioObjectPropertyListenerBlock)?
private var savedVolume: Double? { prefs.object(forKey: "kefMacVolume") as? Double }

private func saveVolume(_ dev: AudioObjectID) {
  guard Date().timeIntervalSince(appearedAt) > settle, let v = macVolume(dev) else { return }
  // First run and still at 100%: maybe macOS hasn't put its level back yet. Don't learn the spike.
  if savedVolume == nil && v >= 0.99 { return }
  prefs.set(Double(v), forKey: "kefMacVolume")
}

/// Back to the saved level if the device came up at full volume.
private func guardVolume(_ dev: AudioObjectID) {
  guard let saved = savedVolume, let now = macVolume(dev), now >= 0.99, Double(now) > saved + 0.01 else { return }
  setMacVolume(dev, Float32(saved))
  log(String(format: "Mac volume for %@ came up at %.0f%%: set back to %.0f%%", deviceName, now * 100, saved * 100))
}

/// The KEF's audio device appeared (power-on, start, replug). Call before it becomes the output.
func kefAppeared(_ dev: AudioObjectID) {
  appearedAt = Date()
  guardVolume(dev)
  for t in [0.3, 1.0, 2.0, settle] {
    DispatchQueue.main.asyncAfter(deadline: .now() + t) { if findDevice() == dev { guardVolume(dev) } }
  }
  // First run (nothing saved yet): take the level once it has settled.
  DispatchQueue.main.asyncAfter(deadline: .now() + settle + 0.5) { if findDevice() == dev { saveVolume(dev) } }
  watchVolume(dev)
}

/// The KEF's device vanished: drop its listener (see reconcile).
func kefDeviceGone() {
  guard let l = volListener else { return }
  var a = volumeAddr(); AudioObjectRemovePropertyListenerBlock(l.dev, &a, DispatchQueue.main, l.block)
  volListener = nil
}

private func watchVolume(_ dev: AudioObjectID) {
  if let l = volListener {
    if l.dev == dev { return }
    var a = volumeAddr(); AudioObjectRemovePropertyListenerBlock(l.dev, &a, DispatchQueue.main, l.block)
    volListener = nil
  }
  let block: AudioObjectPropertyListenerBlock = { _, _ in saveVolume(dev) }
  var a = volumeAddr()
  if AudioObjectAddPropertyListenerBlock(dev, &a, DispatchQueue.main, block) == noErr { volListener = (dev, block) }
}
