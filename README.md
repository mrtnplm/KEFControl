<p align="center">
  <img src="docs/icon.png" width="128" alt="KEFControl icon">
</p>

<h1 align="center">KEFControl</h1>

<p align="center">
  <b>Your KEF speaker, in step with your Mac.</b><br>
  A free menu bar app for KEF wireless speakers connected over USB. The speaker turns on when you sit down and off when you leave. No more crackle after silence, and every control is one click away.
</p>

<p align="center">
  <a href="https://github.com/mrtnplm/KEFControl/releases/latest"><img src="https://img.shields.io/github/v/release/mrtnplm/KEFControl?label=Download&style=for-the-badge&color=0A84FF" alt="Download the latest release"></a>
</p>

<p align="center">
  macOS 15 or later · Made for macOS Tahoe · Apple silicon and Intel · Notarized by Apple · Free and open source (MIT)<br>
  <a href="CHANGELOG.md">What's new in 1.6</a>
</p>

<p align="center">
  <img src="docs/screenshots/hero.png" width="900" alt="The KEFControl menu in light and dark mode, open under its menu bar icon">
</p>

## Why you'll like it

<table>
  <tr>
    <td width="33%" valign="top">
      <h3>🔌 It just turns on</h3>
      Unlock your Mac and the speaker wakes, switches to USB and becomes the sound output. Lock it, or let it sleep, and the speaker goes to standby. You never reach for the remote.
    </td>
    <td width="33%" valign="top">
      <h3>🤫 Silence, not crackle</h3>
      USB speakers often pop or crackle when sound starts after a quiet moment. KEFControl keeps the connection alive with silence, so the first note is as clean as the rest.
    </td>
    <td width="33%" valign="top">
      <h3>🎛️ Every control, one click</h3>
      Power, sources, the speaker's own volume, mute and its tuning (desk, wall, bass, treble) are all in the menu bar. Scroll on the icon for volume, or right-click it for quick controls.
    </td>
  </tr>
</table>

## A closer look

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/setup.png" alt="Choosing a speaker from the menu on first launch"></td>
    <td width="50%" valign="middle">
      <h3>Set up in one click</h3>
      Open the menu for the first time and it lists the KEF speakers on your network. Click <b>Use</b> and that's it. If there's only one, KEFControl picks it by itself. A short welcome then explains what it does on its own.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="middle">
      <h3>Always says why</h3>
      KEFControl acts by itself, so it tells you what it did: "Turned on when you unlocked", "Standby while AirPods Pro plays", "Turned back on after its auto-standby". The latest is at the bottom of the menu, and <b>Settings → Behaviour</b> keeps the last few.
    </td>
    <td width="50%"><img src="docs/screenshots/activity.png" alt="Settings, Behaviour tab, with Recent activity"></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/tuning.png" alt="Treble slider in the tuning panel"></td>
    <td width="50%" valign="middle">
      <h3>Your sound, saved on the speaker</h3>
      Tell it where the speaker stands with <b>Stand</b>, <b>Desk</b> or <b>Wall</b>, switch on <b>Night</b> for lighter bass after dark, and fine-tune desk, wall, bass and treble. Changes go straight to the speaker, so they hold for every source, and <b>Undo</b> is right there.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="middle">
      <h3>Steps aside for your headphones</h3>
      Pick AirPods or a headset as the output and the speaker goes to standby. Switch back and it's on again.
    </td>
    <td width="50%"><img src="docs/screenshots/handoff.png" alt="Standby while AirPods Pro is the output, with a Use speaker button"></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/settings.png" alt="Settings, Speaker tab, in dark mode"></td>
    <td width="50%" valign="middle">
      <h3>Settings that make sense</h3>
      Choose the speaker, the desk display it belongs to and the volume it starts at. Let the keyboard's volume keys control the speaker. Everything is laid out like System Settings, with a sensible default for each option.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="middle">
      <h3>Widgets, Control Center and Shortcuts</h3>
      A desktop widget shows the status and has a power button and the sources. On macOS 26 there's a power toggle for Control Center and the menu bar. Shortcuts and Siri can turn the speaker on or off and switch sources, and <b>⌃⌥⌘K</b> toggles it from anywhere.
    </td>
    <td width="50%"><img src="docs/screenshots/widget-medium.png" alt="Medium widget with power and sources"></td>
  </tr>
</table>

## Everything it does

- **Follows your Mac.** On when you unlock or wake the Mac, standby when you lock it or it sleeps. It switches the speaker to USB and makes it the sound output.
- **No crackle after silence.** It streams silence while the speaker is on, so its USB connection never drops out. It can also hold the stream at 48 kHz / 24-bit so apps can't switch it.
- **Stays on while you're there.** The speaker's own auto-standby turns it off after a while without sound, even while you're working. KEFControl turns it back on. If you've stepped away, it lets the speaker rest and wakes it the moment you're back. If you switch it off yourself, it stays off until you next unlock.
- **Only at your desk.** Optionally, it only acts when your desk display is connected (matched by serial number), so unlocking a laptop elsewhere never wakes a speaker you can't hear. A display that blinks off for a moment doesn't count.
- **Shared monitor (KVM).** If your monitor switches between computers and the speaker is on its USB, the speaker follows the monitor. See [Monitor with a KVM switch](#monitor-with-a-kvm-switch).
- **Two clear volumes.** The menu's slider is the speaker's own volume, live, even when you change it with the remote or KEF Connect. **Volume at power-on** is where it starts each time, shown as a small tick on the slider.
- **Headset handoff.** Standby while headphones are the output, back on when you switch back.
- **Speaker tuning.** Placement presets, Night, desk and wall compensation, bass extension and treble, saved on the speaker.
- **Sources.** USB, Wi-Fi, Bluetooth, TV and Optical. When something else is playing, **Use This Mac** brings it back in one click.
- **Quick control.** Right-click the menu bar icon for power, sources, mute and Quit. Scroll on it for volume. Optionally, the keyboard's volume keys set the speaker's volume.
- **Keeps itself up to date,** signed and notarized, with one click.
- **Light on your Mac.** It follows the speaker's own live updates instead of polling, and goes quiet while the Mac is locked or asleep.
- **Made for macOS Tahoe, and for everyone.** It has Liquid Glass and the system's own controls. VoiceOver, keyboard control, Reduce Motion, Increase Contrast and Reduce Transparency all work.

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

## Questions

<details>
<summary><b>Do I still need the KEF Connect app?</b></summary>

Only once, to put the speaker on your Wi-Fi. KEFControl talks to the speaker over your local network, so the speaker and the Mac need to be on the same network. KEF Connect, the remote and the speaker's buttons keep working, and KEFControl shows their changes live.
</details>

<details>
<summary><b>Does it work without the USB cable?</b></summary>

KEFControl is made for a speaker that plays from the Mac over USB: it switches the speaker to USB, makes it the Mac's output and keeps that connection free of crackle. If you only stream over Wi-Fi or Bluetooth, KEF Connect is the better fit.
</details>

<details>
<summary><b>Which speakers does it work with?</b></summary>

It's tested on the KEF LSX II. Other KEF speakers with a USB input and the same local API should work too. See [Supported speakers](#supported-speakers), and please [tell us](https://github.com/mrtnplm/KEFControl/issues/new?template=speaker_report.yml) how yours does.
</details>

<details>
<summary><b>Is it safe? What does it send, and where?</b></summary>

It talks only to the speaker you choose, on your own network. If you allow update checks, it also reads the update feed from this repository on GitHub about once a day. Nothing else leaves your Mac: no accounts, no analytics. The details are in [SECURITY.md](SECURITY.md).
</details>

<details>
<summary><b>Will it slow down my Mac or drain the battery?</b></summary>

No. It listens to the speaker's own live updates instead of asking over and over, and it goes quiet while the Mac is locked or asleep. The silent stream that prevents the crackle only runs while the speaker is on and connected to the Mac.
</details>

<details>
<summary><b>I use a laptop. Will it wake the speaker when I'm somewhere else?</b></summary>

Not if you choose your desk display in <b>Settings → Speaker</b>: then KEFControl only acts when that display is connected. Away from it, the menu bar icon dims and the speaker is left alone.
</details>

## Feedback

- 💡 [Request a feature](https://github.com/mrtnplm/KEFControl/issues/new?template=feature_request.yml)
- 🐞 [Report a bug](https://github.com/mrtnplm/KEFControl/issues/new?template=bug_report.yml)
- 🔊 [Tell us how it works with your speaker](https://github.com/mrtnplm/KEFControl/issues/new?template=speaker_report.yml)

Want to help with the code? See [CONTRIBUTING.md](CONTRIBUTING.md).

## Build it yourself

```sh
brew install xcodegen
git clone https://github.com/mrtnplm/KEFControl.git
cd KEFControl
./build.sh --install          # builds a universal app and installs it in /Applications
```

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The Xcode project is generated from `project.yml`. Without a signing identity, the app is signed ad hoc, which runs on your own Mac, but the widgets then can't read the app's status. Set `DEVELOPMENT_TEAM`, `SIGN_IDENTITY` and `INSTALL_DIR` in a git-ignored `local.env` to sign with your own team. `scripts/release.sh` makes the release DMG (it needs [dmgbuild](https://github.com/dmgbuild/dmgbuild): `pipx install dmgbuild`) and adds it to `appcast.xml` with `scripts/appcast.py`, using the release notes from `CHANGELOG.md`. `scripts/test.sh` runs the unit tests for the app's decisions (stay on, desk display grace, USB repair, volume at power-on, diagnostics redaction); they never start the app or touch a speaker. `scripts/test-update.sh` checks the whole update path on your Mac without any clicks: it installs the current version, lets it update itself from a newer DMG served on `localhost`, then puts it back. Both need Sparkle's signing key in your Keychain (`generate_keys --account kefcontrol`), and a build signed with a different key can't update the official app.

`KEFControl --render-preview <dir>` renders every screen to PNG without touching the speaker, and `tools/make-showcase.swift` places the renders on the backdrops you see above.

## How it talks to the speaker

KEF speakers have a local HTTP API (`/api/getData`, `/api/setData`). Power and source use `settings:/kef/play/physicalSource`, and volume uses `player:volume`. Changes made elsewhere arrive through the speaker's event queue (`/api/event/modifyQueue`, then a long-poll on `/api/event/pollQueue`). On current firmware, tuning changes (`kef:eqProfile/v2`) must be signed: an HMAC-SHA256 signature with an AES-256-encrypted value, keyed from the speaker's web password, which is empty by default. The signing scheme comes from the [Home Assistant KEF integration](https://github.com/EvotecIT/homeassistant-kef).

The widgets and Shortcuts actions don't talk to the speaker themselves. They ask the running app (by distributed notification), and the app shares its status with them through an app group.

On the audio side, it uses CoreAudio to choose the output device, hold the format and run a silent IOProc. It recognises displays by their EDID vendor, model and serial number.

The settings are in the `com.mrtnplm.kefcontrol` defaults domain, and a log is at `~/Library/Application Support/KEFControl/log.txt`. You can open it from Settings. For a bug report, use **Copy diagnostics** in **Settings → About**. It copies your settings and the recent log, with the speaker's name and address, display serials and your user and computer names removed.

## Uninstall

Turn off **Open at login** in **Settings → Behaviour**, quit the app (right-click the menu bar icon → **Quit KEFControl**), and move it to the Trash. To remove its settings too, run `defaults delete com.mrtnplm.kefcontrol`.

---

KEFControl is an independent project. It is not affiliated with or endorsed by KEF. KEF and LSX are trademarks of their respective owner.
