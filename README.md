# Overdrive

A control center for your Mac: sound, display, performance, trackpad gestures and power-user tools in one quiet, native app. Overdrive started life as **Bassline**, a per-device equalizer. Everything Bassline did lives in the Sound section.

<img src="Resources/AppIcon.png" width="128" alt="Overdrive icon">

## Sections

Every page starts with a short summary. Click a tile, chip or ⓘ for the details and what they mean.

### Overview
A health strip that says whether anything needs attention, then the state of your Mac at a glance: what's playing and where, CPU, memory, GPU and temperature gauges, Extra Brightness, Keep Awake, the microphone and trackpad gestures. Each tile jumps to its page.

### Menu bar
Sound output and presets, a six-number system readout, a Trackpad section (on/off switch, map, levels, Quick Mute, Media Strip, haptics, sensitivity and edge width), and quick actions: Extra Brightness, Keep Awake, microphone, Dark Mode, Eject All, Lock, Screenshot and Sleep Screen.

### Sound
- **An EQ for every output**: built-in speakers, displays, USB, AirPlay and Bluetooth. Beats Studio Pro, AirPods Pro 2 and Marshall Acton III get tuned bass-forward starting points. The right EQ switches on as soon as your Mac plays through a device.
- **10-band EQ** with a draggable response curve, a live spectrum, Bass Boost, Hold to Compare, saved presets and distortion protection.
- **Multi-Output**: play on up to four devices at once, each with its own EQ, volume and sync delay. **Auto-Sync** lines devices up. **Speaker roles** split the music: Vocals, Music & Bass, Bass Only or Full Sound, with **Smart Split** for MacBook speakers plus a bigger speaker.
- **App Sound**: a volume for each app, and a switch to let calls skip the EQ.
- **Battery levels** for AirPods, Beats and other Bluetooth headphones.

### Display
- **Extra Brightness** for XDR displays (14- and 16-inch MacBook Pro, Pro Display XDR): goes past the normal brightness limit using the panel's HDR headroom. This is the same technique BrightIntosh and Vivid use, and it has guard rails:
  - Capped at +60%, the level those apps treat as the safe maximum.
  - Pauses automatically when macOS reports the Mac is running hot, and when the battery drops below a level you choose.
  - The change lives in the display's colour table, which macOS restores the moment Overdrive quits, even after a crash. The panel's firmware keeps enforcing its own power and heat limits.
- **Brightness** and **Dim** (below the normal minimum) for every display.
- **Resolution**: every scaled resolution and refresh rate your display supports.

### Performance
Eight tiles (Processor, Graphics, Memory, Heat & Fans, Battery & Power, Network, Storage, Busiest Apps), each with one number and a plain status. Click one for its own page: a 3-minute chart, the breakdown, and an explanation. Busiest Apps can quit an app. Covers CPU (per core), GPU, memory and memory pressure, CPU/GPU/battery temperatures (performance and efficiency cores separately where the chip reports them), fan speeds, how much power the Mac is using and how much goes into the battery, battery health and cycle count, network and disk activity, free space, and the busiest apps with plain-English descriptions of common system processes. Every number has a short explanation. It only samples while you're looking, so it costs nothing in the background. Settings can also put CPU and temperature in the menu bar.

### Tools
- **Keep Awake** for 15 minutes up to indefinitely, with or without letting the display sleep.
- **Dark Mode**, **Lock Screen**, **Screenshot** and **Empty Trash** in one click. Dark Mode and Empty Trash ask once for permission to control System Events and Finder.
- **Network address** on your local network and, on request, on the internet, with copy buttons.
- **Microphone mute** for every app at once.
- **Finder and Dock**: show hidden files, show all file extensions, hide desktop icons, hide the Dock automatically.
- **Quick actions**: sleep displays, eject all disks, restart the Dock, Finder or the menu bar, open Activity Monitor.

### Trackpad
The four edges and four corners of your trackpad become controls. Off until you turn it on; the first time, a three-step setup explains it, asks for permission and lets you try it.

| Where | Gesture | Does |
|---|---|---|
| Right edge | Slide up / down | Volume, in the same 16 steps and with the same on-screen display as the keys |
| Left edge | Slide up / down | Screen brightness |
| Top edge | Slide left / right | Keyboard light dimmer / brighter |
| Bottom edge | Swipe left / right | Previous / next track (direction can be flipped) |
| Bottom edge | Double-tap (off by default) | Play / pause |
| Top-right corner | Double-tap | Mute sound |
| Top-left corner | Double-tap | Screenshot & recording toolbar |
| Bottom-right corner | Double-tap | Lock screen |
| Bottom-left corner | Double-tap | Sleep display |

- **Corners** can each do any of: mute sound, mute microphone, play/pause, next or previous track, Mission Control, Show Desktop, Launchpad, Notification Center, area screenshot, the screenshot toolbar, lock screen, sleep display, sleep the Mac, open an app, run a Shortcut, run a shell command, or nothing. Presets: **Default** (above), **Classic** (Mission Control, Mute and Lock Screen; bottom right stays yours) and **All Off**. Shell commands stay off until you allow them.
- **Feel**: sensitivity, haptic ticks (off, light, medium, strong) with one tick per step and a double tick when a corner fires, **Fine Control** (hold ⇧⌥ for quarter steps, like the keys) and **Precise Sliding** (quarter steps always).
- **Avoid accidental touches**: edge width, corner size, **Active Area** (where on the side edges a slide may start), **Require Fn or Option**, slide start distance, and double-tap speed and distance.
- **Behavior**: swap volume and brightness sides, turn each edge off, Quick Mute and Media Strip master switches, keep the pointer still while sliding, and an experimental **Magic Mouse** mode (slide along its sides).
- Only a single finger that *starts* in an edge strip, or a quick double tap in a corner, is used. Clicks, scrolling, pinching, dragging and system swipes behave exactly as before.
- Needs **Accessibility** permission, to press the media keys and hold the pointer still. Touches are read on your Mac and never leave it. See [docs/trackpad.md](docs/trackpad.md) for how it works, what each action uses, and a hardware test checklist.

### Keyboard shortcuts
⌘1 Overview · ⌘2 current sound device · ⌘3 Displays · ⌘4 Performance · ⌘5 Tools · ⌘6 Trackpad · ⇧⌘M Multi-Output · ⇧⌘A App Sound · ⇧⌘E EQ on/off · ⌥⌘↑/↓ Bass Boost · ⌥⌘B Extra Brightness · ⌥⌘K Keep Awake · ⌥⌘M mute microphone · ⌥⌘T trackpad gestures on/off.

## Install

1. Download **Overdrive.dmg** from the [latest release](https://github.com/farhanhaque0619/beats/releases/latest).
2. Open it and drag **Overdrive** into **Applications**.
3. The app isn't notarized, so the first launch is blocked. Open **System Settings › Privacy & Security** and click **Open Anyway**, or run `xattr -dr com.apple.quarantine /Applications/Overdrive.app`.
4. Allow system audio access when asked; the equalizer needs it. Audio is never recorded or saved.
5. Trackpad gestures ask for Accessibility permission when you turn them on. Overdrive is ad-hoc signed, so after an update macOS can stop honouring the permission even though the switch still looks on. If gestures stop working after an update, select Overdrive in **System Settings › Privacy & Security › Accessibility**, remove it with **−**, and allow it again.

**Coming from Bassline?** Use **Settings › Updates › Install and Relaunch** in Bassline. It installs Overdrive, which renames itself from Bassline.app to Overdrive.app and keeps all your settings.

Requires macOS Sonoma 14.2 or later.

With Homebrew, `brew install --cask ./Casks/overdrive.rb` from a clone of this repository installs the latest release.

## Updating from Terminal

```bash
osascript -e 'quit app "Overdrive"' -e 'quit app "Bassline"' 2>/dev/null
curl -L -o /tmp/Overdrive.dmg https://github.com/farhanhaque0619/beats/releases/latest/download/Overdrive.dmg
hdiutil attach /tmp/Overdrive.dmg -nobrowse -quiet -mountpoint /tmp/OverdriveDMG
rm -rf /Applications/Overdrive.app /Applications/Bassline.app
ditto /tmp/OverdriveDMG/Overdrive.app /Applications/Overdrive.app
hdiutil detach /tmp/OverdriveDMG -quiet
xattr -dr com.apple.quarantine /Applications/Overdrive.app
open /Applications/Overdrive.app
```

## How it works

- **Sound** uses Core Audio process taps (macOS 14.2+). The Mac's output is tapped and muted, run through per-device biquad filter chains, and played to the real devices through a private aggregate device. Nothing is installed in the system.
- **Extra Brightness** keeps a 2-pixel EDR (HDR) surface on screen, hidden under the display's rounded corner, so the panel enters HDR mode. It then scales the display's gamma table into the extra headroom.
- **Trackpad** reads raw finger positions from the private MultitouchSupport framework, the same source macOS's own gesture recognizers use, loaded at runtime so a future macOS that changes it disables the feature instead of crashing. A tested state machine (`Sources/EdgeGestures`) turns them into slides, swipes and double taps; steps are sent as the same media-key events the keyboard sends. An event tap holds the pointer still only while a slide is under way.
- **Temperatures and fans** are read from the System Management Controller, falling back to the HID temperature sensors on newer chips. **GPU load** comes from the GPU driver's performance statistics, and **memory** from the kernel's VM statistics, using Activity Monitor's definition of "Memory Used".

## Build from source

```bash
swift test               # gesture engine unit tests
./scripts/build-app.sh   # build/Overdrive.app (universal)
./scripts/make-dmg.sh    # build/Overdrive.dmg
```

Every push runs the tests, builds on GitHub Actions and updates the release.

### Signing and notarizing

The release build is ad-hoc signed. With an Apple Developer ID, `scripts/notarize.sh` signs `build/Overdrive.app` with the hardened runtime and `Resources/Overdrive.entitlements`, notarizes and staples it, then rebuilds the DMG:

```bash
./scripts/build-app.sh
DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=overdrive ./scripts/notarize.sh
```

`NOTARY_PROFILE` is a keychain profile created once with `xcrun notarytool store-credentials`.
