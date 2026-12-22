# Changelog

## 1.6.2 (2026-12-22)

### Changed
- **A calmer menu.** The speaker's tuning folds into one line, **Sound**, that says how it's set ("Desk −6 dB · Extra bass"). Click it for placement, the desk or wall trim, bass and treble, each on its own labeled row. The placement presets, the Night button and the tiles did the same jobs twice, so they're gone (Night is **Bass → Less**).
- **Each thing is said once.** The audio format moved to the status line ("On · 48 kHz · 24-bit"), the source sits only in the source picker, and a headset pause reads "Paused for AirPods Pro" in the header, with **Use speaker** right below it.
- **When the speaker is turned off on the speaker itself** (or switched to another source), the menu now says so. Before, only the log did.

### Fixed
- **The speaker comes back after its own auto-standby, even if an app touched the sound.** KEFControl used to time the speaker's idle clock from the last time any app started or stopped playing. A call app or a muted video opening a silent stream reset that clock, so a real auto-standby looked like someone had turned the speaker off, and the sound moved to the Mac's own speakers. Now only the time since KEFControl turned the speaker on counts. If you did turn it off by hand, it may come back once; turn it off again and it stays off.

## 1.6.1 (2026-12-21)

### Fixed
- **AirPods no longer lose the sound right after they connect.** While AirPods connect, macOS can switch to the Mac's own speakers for a second. KEFControl took that as "headset gone", turned the speaker back on and took the sound back, which could stop playback. Now the speaker only comes back once the headset has really been gone for a few seconds, or once the sound has stayed on something else for a few seconds. While it waits, the menu says so.
- **The speaker comes back from a headset at the volume it had.** Before, it was reset to **Volume at power-on**, as if you had just unlocked.
- **A headset you pick while the speaker is still waking up counts.** Before, the speaker took the sound back as soon as it was ready. The same goes for a headset that connects while the Mac is locked: unlocking leaves the speaker off.
- **The speaker comes back when a headset dies.** If macOS then moved the sound to another USB or Bluetooth device, KEFControl took that as a new headset and left the speaker off.
- **Moving the sound to a device that isn't on your headset list ends the pause without taking the sound back.** The speaker wakes, and the sound stays where you put it.
- **First run on a laptop picks the desk display** when exactly one external display is connected, so the speaker doesn't turn on away from the desk. Change it in Settings.

### Changed
- **A new app icon:** an original two-way speaker, layered for Liquid Glass on macOS Tahoe.

## 1.6 (2026-12-19)

The biggest update yet, and all about how KEFControl looks and feels. On macOS Tahoe the menu is now made of Liquid Glass and sits alongside Control Center and the Sound menu. The controls are the system's own, so the keyboard and VoiceOver work everywhere. KEFControl now also explains itself: it tells you what it did and why, sets itself up in one click, and puts the speaker's sound a click away.

### Made for macOS Tahoe
- **Liquid Glass.** On macOS 26 the whole menu is one sheet of the system's glass, with the controls right on it, like Control Center. The power button is a glass button, and the volume bar that appears when you scroll on the menu bar icon is glass too. On macOS 15, or with **Reduce Transparency** on, the menu stays solid as before.
- **The system's own controls.** The volume and tuning sliders are now standard macOS sliders. The volume slider has a tick where the speaker starts at power-on, and treble fills out from 0 dB. Bass and the Settings tabs use the system's segmented control. That means arrow keys, focus rings and VoiceOver everywhere, and the new Tahoe look.
- **A right-click menu that matches the system.** Every item has a symbol, the sources sit under a section header, and the speaker's name heads the menu.

### Know what it's doing
- **See why the speaker did what it did.** The bottom of the menu says what KEFControl last did by itself, and when: "Turned on when you unlocked · 5 min ago", "Standby while AirPods Pro plays", "Turned back on after its auto-standby". **Settings → Behaviour → Recent activity** shows the last few. The automatic switching is never a mystery.
- **A source that doesn't switch says so.** The highlight slides back, the icon gives a small shake, and the header says "Couldn't switch to TV". The same goes for a tuning change the speaker didn't take. When a switch works, the new source's icon gives one small bounce once the speaker confirms it.
- **Playing from something else?** When the speaker is on Wi-Fi, Bluetooth, TV or Optical, the menu says so, with a **Use This Mac** button to bring it back.
- **Try Again** right in the menu when the speaker can't be reached, with what to check.

### Easier from the start
- **Set up in one click.** The first time you open the menu, it lists the KEF speakers on your network. Click one and you're done, without a trip to Settings.
- **A short welcome** explains what KEFControl does by itself and where the quick controls are. Click **Got It** and it doesn't come back.

### Your sound, faster
- **Placement presets.** Above the tuning tiles, **Stand**, **Desk** and **Wall** set the speaker's desk and wall compensation in one click. They keep the dB you fine-tuned. **Night** plays less deep bass for late hours or thin walls. Changed your mind? **Undo** stays for a few seconds.
- **Reset for treble.** A **Reset** button appears next to the value whenever treble isn't at 0 dB. It replaces the hidden double-click.
- **Volume keys can control the speaker** (Settings → Speaker, off until you turn it on). While the speaker is the Mac's output, the keyboard's volume and mute keys set the speaker's own volume and show the volume bar under the menu bar icon. Hold ⌥⇧ for finer steps. A headset or any other output keeps the keys as usual. macOS asks once for Accessibility permission.
- **Keys and scrolling in the menu.** **↑** and **↓** change the volume and **M** mutes. Scroll over the volume slider to change the volume, the same as on the menu bar icon.

### Feels right
- **Calmer motion.** Buttons no longer grow or spin under the pointer, and presses don't bounce. Panels fade in softly instead of sliding. The speaker symbol breathes while it wakes up.
- **Feedback where you're looking.** **Copy diagnostics** turns into "Copied ✓" on the button itself. Mute bounces its symbol and turns the volume bar gray, as Control Center does. "Connecting…" gets a living ellipsis. The "Ready to update" seal draws itself in and "Up to date" gives a small bounce (before, neither moved).
- **Haptics when you click,** not seconds later when the speaker answers. The widget, Shortcuts and the hotkey no longer tap your trackpad.
- **One power button at a time.** In standby, only the big **Use speaker** button shows.
- **Colours that mean something.** Standby is gray, not orange. Orange now means something needs a look, and red means the speaker can't be reached.

### Easier for everyone
- **Reduce Motion** turns the remaining movement into plain fades. **Increase Contrast** gives cards a clear edge. **Reduce Transparency** keeps the menu solid.
- **Easier to read.** No text is smaller than 10 pt, and information is no longer printed in faint gray. The release notes no longer fade out their last line.
- **VoiceOver** says which source and which tuning tile are selected, reads the tuning values in dB, and labels the refresh, stop-download and settings buttons.
- **Bigger targets** for mute, refresh and Settings.

### Widget and menu bar
- **The widget follows the tinted and clear desktop looks** in macOS 26 and uses your accent colour. Its text is larger, and it shows "Open KEFControl" instead of dead buttons when the app isn't running.
- **The menu bar icon** dims only when you're away from the desk. In standby it's simply the outline, as before, no longer grayed out as if unavailable.
- **Settings stays compact.** A waiting update no longer makes every tab taller.

### Fixed
- **The volume thumb stays under the pointer** (macOS 15). It used to drift by up to half its width toward the ends, and the power-on tick shifted when you touched the slider.

## 1.5 (2026-12-19)

This release makes KEFControl quicker to reach and lighter to run. The speaker is a click, a right-click or a scroll away, and the app now knows when you're actually at your Mac.

### New
- **Right-click the menu bar icon** for a quick menu: turn the speaker on or off, pick a source, mute, open Settings or quit. No need to open the full menu for the everyday things.
- **Scroll on the menu bar icon to change the volume.** One step per notch on a mouse wheel, smooth on a trackpad. A small volume bar appears under the icon while you scroll. Scrolling up is always louder, whatever your scroll direction setting.
- **Mute.** Click the speaker symbol next to the volume slider, or use the quick menu. The slider dims while muted, and moving it unmutes. Muting from the remote or KEF Connect shows up in the menu too.
- **Quit KEFControl.** There was no way to quit the app before. Now it's in the quick menu and in **Settings → About**. The speaker stays as it is.
- **The speaker knows when you've stepped away.** If you leave the Mac unlocked and walk away, the speaker's own auto-standby now gets to do its job. KEFControl used to switch it straight back on, all night if need be. Now it lets it rest and turns it back on the moment you touch the keyboard or mouse, or the displays wake. "Away" means no keyboard or mouse for 3 minutes, or the displays asleep. Music keeps the speaker on by itself, since its auto-standby only counts silence.

### Improved
- **Much less traffic to the speaker, and less energy.** The menu now relies on the speaker's own live updates and only double-checks every few minutes, instead of asking two or three times every 20 seconds all day. While your Mac is locked or asleep, KEFControl doesn't talk to the speaker at all, and it picks up again the moment you unlock.
- **The menu always opens on the controls,** even if you last closed it while in Settings.
- **VoiceOver** can read and adjust the volume and tuning sliders.
- **The log keeps its history.** When it grows past 1 MB, the old part moves to `log.1.txt` instead of being deleted, so it's still there right after an update or a problem.

### Fixed
- **Install in the update notification** now works even after KEFControl or the Mac has restarted since the notification arrived. It checks again first, then installs.
- **Turning the speaker off from the menu** now cancels a power-on that's still on its way, so it can't switch back on a moment later.
- **If the speaker's live updates fail right away** (possible on other KEF models or firmware), KEFControl now waits before trying again instead of retrying in a tight loop.
- **Choosing the speaker again after a headset** resumes the silence stream at once, instead of up to 10 seconds later, when "Follow lock and unlock" is off.
- **The format lock and the saved Mac volume** keep working if macOS reuses the speaker's audio device after an audio-system restart.
- **Two copies writing the log at once,** for example while one is quitting, no longer overwrite each other's lines.

### Under the hood
- The app's decisions (keeping the speaker on, the desk display grace, the USB self-repair check, volume at power-on, removing personal details from diagnostics) now live as plain functions with unit tests (`scripts/test.sh`).
- The menu bar code is split into files by what they do, and all of the app's blocking requests to the speaker now go through one small client.

## 1.4.1 (2026-12-19)

### New
- **Updates in one click.** Click **Install** and that's it: KEFControl downloads the update, checks it, and restarts by itself in about a second. The speaker isn't touched. Before, you had to click **Restart Now** as well.
- **A notification when an update is out.** When KEFControl finds a new version on its own, it tells you once in Notification Center, with the main change and an **Install** button right in the notification. Click the notification to open the menu instead. macOS asks once whether KEFControl may send notifications, the first time there's an update. If you say no, the dot on the menu bar icon still shows it.

### Fixed
- **Settings no longer jumps around.** Switching tabs used to resize the menu and slide the page sideways, and the tab icons bounced. Now every tab has the same height, so the menu stays still, and the page simply fades to the next tab.

## 1.4 (2026-12-19)

### New
- **Updates inside the app.** KEFControl now finds new versions on its own and installs them in two clicks. When one is out, a small dot appears on the menu bar icon, and the update waits at the bottom of the menu: what's new, then **Install**, a download ring, **Restart Now**. It never interrupts you with a window. On its second launch it asks once whether to check automatically. Every update is checked against the project's signing key before it's installed.
- **Settings in three tabs.** Settings had grown long. It's now split into **Speaker** (connection and sound), **Behaviour** (power, shortcut, headset handoff) and **About** (version, updates, diagnostics, log, reset). ⌘1, ⌘2 and ⌘3 switch tabs, and Settings opens where you left it.
- **Livelier volume icon.** The speaker next to the volume slider fills its waves with the level, like Control Center.

## 1.3 (2026-12-19)

This release is about trust: the speaker is on when you're at the Mac and off when you're not, the volume does what you expect, and the menu always shows what the speaker is actually doing.

### New
- **The speaker stays on while you use it.** The speaker has its own auto-standby that turns it off after a set time without sound (20 to 60 minutes, depending on its settings), even while you're working at the Mac (the silence KEFControl sends doesn't count as sound). KEFControl now notices and turns it straight back on.
  - If you switch it off yourself (remote, KEF Connect, the speaker's button, or the menu, hotkey or Shortcuts), it stays off until you next unlock or wake the Mac. KEFControl tells the two apart by how long it has been since anything played.
- **Volume in the menu.** A slider sets the speaker's own volume. It follows changes made anywhere else (remote, KEF Connect) within a second.
- **Clearer volume settings.** "Speaker level" in Settings is now called **Volume at power-on**, which is what it always was: where the speaker starts each time it turns on. Dragging it no longer changes what you hear. A small tick on the menu's volume slider shows where that is. All the way left keeps the last volume.
- **Live status.** The menu, menu bar icon and widgets update within a second when something changes on the speaker, through the speaker's own event feed. Before, they caught up every 20 seconds.
- **Away from your desk, the icon stays.** It used to disappear. Now it's dimmed, the menu says the speaker is left alone, and Settings are always reachable. Opening KEFControl again (for example from Applications, if you dragged the icon out of the menu bar) shows the menu.
- **Copy diagnostics.** The stethoscope button in Settings copies your settings and the recent log for a bug report. The speaker's name and address, display serial numbers and your user and computer names are removed. `KEFControl --diagnostics` prints the same thing in Terminal.
- **USB self-repair.** Sometimes the speaker's USB chip starts in its firmware-update mode instead of as a speaker. The Mac then sees a device called "Bravo HD FW Update" and has nothing to play to. This was seen after a monitor's KVM switch handed the speaker back. KEFControl now restarts the speaker to fix it (up to twice), then asks you to replug the USB cable if that didn't help.

### Fixed
- **Full volume after standby.** When the speaker came out of standby, macOS sometimes saw its volume at 100% for about a second, and sound played in that moment came out at full volume. Coming back from a headset was the usual way to hit it. KEFControl now puts your volume back before the speaker becomes the output.
- **A monitor that blinks off for a moment** no longer turns the speaker off and on. The desk display has to be gone for 3 seconds.
- **Restarting the app** (an update, a login) no longer resets the speaker's volume, and no longer takes the sound back from a headset you're using.
- **Unlocking no longer cuts off someone else.** If someone is playing over Wi-Fi, Bluetooth, TV or optical, unlocking leaves them alone, as locking already did. "Use speaker" still takes it over.
- **A slow power-on can't land after sleep.** A newer decision now cancels a request that's still on its way, so the speaker can't end up on while the Mac sleeps.
- **Widgets and Control Center** say "KEFControl isn't running" when the app has quit, instead of showing an old "On".
- **Turning on "Follow lock and unlock"** acts right away instead of at the next unlock.
- **One missed answer** from the speaker (while it boots, or a Wi-Fi hiccup) no longer shows "Not reachable".
- **Away from the desk,** the hotkey, widgets and Shortcuts no longer contact the speaker at all.
- **If you drag the icon out of the menu bar,** it stays out.

## 1.2 (2026-12-13)

### New
- **Shared monitor (KVM):** if your monitor switches between computers and the speaker is plugged into the monitor's USB, the speaker follows the monitor. Turn it on in **Settings → Shared monitor (KVM)** on every Mac connected to the monitor.
- **Per-Mac volume:** switch the monitor back and you get the volume you left with.
- Switch the monitor to a Mac that's locked or asleep, and that Mac puts the speaker in standby.
- If the monitor looks like it switches between computers while KVM mode is off, KEFControl asks once whether to turn it on.

### Fixed
- The widget says "Not reachable" when the speaker can't be reached, and "Monitor is on another computer" while the monitor is switched away.
- The Control Center toggle no longer shows On while you're away from your desk.
- After switching speakers, the header no longer keeps the old speaker's name.
- Commands from the widget or Shortcuts while the speaker is waking up are ignored, so the power-on can't undo them.
- Locking or sleeping right after "Use speaker" can no longer wake the speaker again.
- Settings no longer stutters while you drag the level slider.
- The app passes Apple's strict signature check.

## 1.1 (2026-12-13)

### New
- **Widgets:** a desktop and Notification Center widget with status, a power button and the five sources.
- **Control Center:** a power toggle for Control Center or the menu bar.
- **Shortcuts and Siri:** Turn On, Put in Standby, Toggle and Switch Source actions.
- **Keyboard shortcut:** ⌃⌥⌘K turns the speaker on or off from anywhere.

### Changed
- The bundle ID is now `com.mrtnplm.kefcontrol`. Settings from 1.0 move over automatically.

### Fixed
- Sleep no longer waits behind a slow power-on, and standby always goes out before the Mac sleeps.
- After a quick lock and unlock, the KEF becomes the sound output again.
- Locking or sleeping leaves the speaker on when someone is playing Bluetooth, Wi-Fi, TV or optical on it.
- Monitors that report no serial number are recognised by the serial on their sticker.
- Choosing a different speaker in Settings puts the previous one in standby.
- Widgets, Shortcuts and the keyboard shortcut do nothing while you're away from your desk display.
- Tuning changes can't be undone by a refresh that was already in progress.
- Moving the app to Applications replaces the old copy safely.
- The app finds the speaker on first launch more reliably.

## 1.0 (2026-12-13)

First release: power follows unlock, lock and sleep; silence against the idle crackle; headset handoff; desk display; source switching and speaker tuning.
