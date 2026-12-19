<p align="center">
  <img src="docs/icon.png" width="128" alt="KEFControl icon">
</p>

<h1 align="center">KEFControl</h1>

<p align="center">
  A small menu bar app for KEF wireless speakers connected to a Mac over USB.<br>
  It turns the speaker on and off with your Mac, stops the crackle when sound starts after silence, and gives you the speaker's controls in the menu bar.
</p>

<p align="center">
  <a href="https://github.com/mrtnplm/KEFControl/releases/latest"><b>Download the latest release</b></a> · <a href="CHANGELOG.md">What's new</a> · macOS 15 or later · Apple silicon and Intel
</p>

<p align="center">
  <img src="docs/screenshots/main-light.png" width="340" alt="KEFControl menu, light mode">
  &nbsp;
  <img src="docs/screenshots/main-dark.png" width="340" alt="KEFControl menu, dark mode">
</p>

## What it does

- **Follows your Mac.** When you unlock or wake the Mac, the speaker turns on, switches to USB and becomes the sound output. When you lock it or it sleeps, the speaker goes to standby.
- **No crackle after silence.** Many USB DACs lose their lock when nothing plays and pop when sound starts again. KEFControl sends silence to the speaker while it's on, so the connection stays locked. It can also hold the stream at 48 kHz / 24-bit so apps don't switch it.
- **Stays on while you use it.** The speaker's own auto-standby turns it off after a while without sound, even with the Mac in use. KEFControl turns it back on. If you've stepped away from an unlocked Mac, it lets the speaker rest and turns it on again the moment you're back. If you switch it off yourself (remote, KEF Connect, the speaker's button or the menu), it stays off until you next unlock.
- **Quick control from the menu bar.** Right-click the icon for power, sources, mute and Quit. Scroll on it to change the volume. Click the speaker symbol next to the volume slider to mute.
- **Two clear volumes.** The menu's slider is the speaker's own volume right now. It follows changes made anywhere else (remote, KEF Connect) within a second. **Volume at power-on** in Settings (50 by default) is where the speaker starts each time it turns on, so the Mac's volume keys always have room. It shows as a small tick on the menu's slider. Set it all the way left to keep the last volume.
- **Headset handoff.** Choose headphones as the output and the speaker goes to standby. Switch back and it comes back on.
- **Only at your desk.** Optionally, it only acts when a chosen display is connected, matched by serial number. Unlocking somewhere else won't power on a speaker you can't hear. Away from the desk the menu bar icon is dimmed and the speaker is left alone. A display that blinks off for a moment doesn't count as leaving.
- **Shared monitor (KVM).** If your monitor switches between computers and the speaker is on its USB, the speaker follows the monitor. See [Monitor with a KVM switch](#monitor-with-a-kvm-switch).
- **Speaker tuning.** Change desk mode, wall mode, bass extension and treble right in the menu. The settings are saved on the speaker.
- **Source switching.** Switch between USB, Wi-Fi, Bluetooth, TV and optical.
- **Widgets and Control Center.** A desktop widget with status, a power button and the sources, and a power toggle for Control Center or the menu bar (macOS 26).
- **Shortcuts and Siri.** Turn on, standby, toggle and switch source, for Shortcuts, Siri and Spotlight.
- **Keyboard shortcut.** Press ⌃⌥⌘K anywhere to turn the speaker on or off.
- **Light on your Mac.** It follows the speaker's own live updates instead of polling, and goes quiet while the Mac is locked or asleep.

<p align="center">
  <img src="docs/screenshots/tune-treble.png" width="300" alt="Treble slider">
  &nbsp;
  <img src="docs/screenshots/tune-desk-dark.png" width="300" alt="Desk mode, dark mode">
</p>

<p align="center">
  <img src="docs/screenshots/widget-medium.png" width="364" alt="Medium widget">
  &nbsp;
  <img src="docs/screenshots/widget-small-dark.png" width="170" alt="Small widget in standby, dark mode">
</p>

<p align="center">
  <img src="docs/screenshots/settings-light.png" width="340" alt="Settings">
  &nbsp;
  <img src="docs/screenshots/standby-light.png" width="340" alt="Standby while a headset is in use">
</p>

## Install

1. Download `KEFControl-<version>.dmg` from [Releases](https://github.com/mrtnplm/KEFControl/releases/latest) and open it.
2. Drag **KEFControl** onto **Applications**, then open it from your Applications folder.
3. Allow **Local Network** access when macOS asks. The app needs it to talk to the speaker.

The app lives only in the menu bar, with no Dock icon. It adds itself to **Open at login** on first launch; you can turn that off in Settings. If exactly one KEF speaker is on your network, it is picked automatically. Otherwise, choose yours in **Settings → Speaker**.

Releases from 1.4 on are notarized by Apple and open straight away.

> **Installing 1.3 or older and macOS says "Apple could not verify KEFControl"?** Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. You only need to do this once.

### Updates

From 1.4 on, KEFControl can update itself. On its second launch it asks once whether to check automatically (about once a day). When a new version is out, you get one notification, a small dot appears on the menu bar icon, and the update waits at the bottom of the menu. Click **Install** (in the notification or the menu) and KEFControl updates and restarts by itself in about a second. The speaker stays as it is. You can check by hand, or turn automatic checks off, in **Settings → About**.

Updates use [Sparkle](https://sparkle-project.org). An update is installed only if it is signed with the project's update key and with the same Developer ID as the app you have.

## Monitor with a KVM switch

Some monitors switch their USB hub between two computers along with the picture. If the speaker is plugged into that hub, it moves with it. Turn on **Settings → Shared monitor (KVM)** on **every Mac** connected to the monitor, and the speaker follows:

- The Mac the monitor is switched to has the speaker: it turns the speaker on when unlocked, and puts it in standby when locked or asleep.
- The Mac you switched away from lets go without turning the speaker off, because the other Mac is using it now. Its hotkey, widget and Control Center toggle do nothing until the monitor comes back.
- Each Mac keeps its own volume. Switch back and you get the volume you left with, not the **Volume at power-on** setting.

Many monitors still report their display to a computer after switching away, so KEFControl doesn't go by the display. It checks the USB hub the speaker is plugged into. It learns that hub the first time it sees the speaker over USB, so turn the speaker on once on each Mac with the monitor switched to it. Settings shows whether the monitor is on this Mac.

If the monitor seems to be switching between computers while KVM mode is off, KEFControl asks once whether to turn it on.

Good to know:
- Turn KVM mode on for every Mac on the monitor. A Mac without it may still think it's at the desk and turn the speaker on or off.
- If you unplug a laptop and leave, KEFControl can't tell that apart from a switch, so the speaker stays on. The speaker's own auto-standby turns it off later.
- KVM mode doesn't work if the speaker is plugged straight into a Mac. Settings says so.

## Supported speakers

Built and tested with the **KEF LSX II** on firmware 3.1. It should work with other speakers on KEF's W2 platform that have USB audio input and the same local API, such as the LSX II LT, LS50 Wireless II and LS60 Wireless, but those haven't been tested. Reports are welcome.

## Feedback

- 💡 [Request a feature](https://github.com/mrtnplm/KEFControl/issues/new?template=feature_request.yml)
- 🐞 [Report a bug](https://github.com/mrtnplm/KEFControl/issues/new?template=bug_report.yml)
- 🔊 [Tell us how it works with your speaker](https://github.com/mrtnplm/KEFControl/issues/new?template=speaker_report.yml)

## Build it yourself

```sh
brew install xcodegen
git clone https://github.com/mrtnplm/KEFControl.git
cd KEFControl
./build.sh --install          # builds a universal app and installs it in /Applications
```

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The Xcode project is generated from `project.yml`. Without a signing identity, the app is signed ad hoc, which runs on your own Mac, but the widgets then can't read the app's status. Set `DEVELOPMENT_TEAM`, `SIGN_IDENTITY` and `INSTALL_DIR` in a git-ignored `local.env` to sign with your own team. `scripts/release.sh` makes the release DMG (it needs [dmgbuild](https://github.com/dmgbuild/dmgbuild): `pipx install dmgbuild`) and adds it to `appcast.xml` with `scripts/appcast.py`, using the release notes from `CHANGELOG.md`. `scripts/test.sh` runs the unit tests for the app's decisions (stay on, desk display grace, USB repair, volume at power-on, diagnostics redaction); they never start the app or touch a speaker. `scripts/test-update.sh` checks the whole update path on your Mac without any clicks: it installs the current version, lets it update itself from a newer DMG served on `localhost`, then puts it back. Both need Sparkle's signing key in your Keychain (`generate_keys --account kefcontrol`), and a build signed with a different key can't update the official app.

`KEFControl --render-preview <dir>` renders every screen to PNG without touching the speaker. That is how the screenshots above were made.

## How it talks to the speaker

KEF speakers have a local HTTP API (`/api/getData`, `/api/setData`). Power and source use `settings:/kef/play/physicalSource`, and volume uses `player:volume`. Changes made elsewhere arrive through the speaker's event queue (`/api/event/modifyQueue`, then a long-poll on `/api/event/pollQueue`). On current firmware, tuning changes (`kef:eqProfile/v2`) must be signed: an HMAC-SHA256 signature with an AES-256-encrypted value, keyed from the speaker's web password, which is empty by default. The signing scheme comes from the [Home Assistant KEF integration](https://github.com/EvotecIT/homeassistant-kef).

The widgets and Shortcuts actions don't talk to the speaker themselves. They ask the running app (by distributed notification), and the app shares its status with them through an app group.

On the audio side, it uses CoreAudio to choose the output device, hold the format and run a silent IOProc. It recognises displays by their EDID vendor, model and serial number.

The settings are in the `com.mrtnplm.kefcontrol` defaults domain, and a log is at `~/Library/Application Support/KEFControl/log.txt`. You can open it from Settings. For a bug report, use **Copy diagnostics** in **Settings → About**. It copies your settings and the recent log, with the speaker's name and address, display serials and your user and computer names removed.

## Uninstall

Turn off **Open at login** in **Settings → Behaviour**, quit the app (right-click the menu bar icon → **Quit KEFControl**), and move it to the Trash. To remove its settings too, run `defaults delete com.mrtnplm.kefcontrol`.

---

KEFControl is an independent project. It is not affiliated with or endorsed by KEF. KEF and LSX are trademarks of their respective owner.
