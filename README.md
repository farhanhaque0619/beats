# Overdrive

A control center for your Mac: sound, display, performance and power-user tools in one quiet, native app. Overdrive started life as **Bassline**, a per-device equalizer. Everything Bassline did lives in the Sound section.

<img src="Resources/AppIcon.png" width="128" alt="Overdrive icon">

## Sections

Every page starts with a short summary. Click a tile, chip or ⓘ for the details and what they mean.

**Can't find something?** Type in the search field at the top of the sidebar (⌘K): "bass", "brighter", "awake", "ip address", "low power" and so on. Return opens the first result.

**Only the equalizer runs when Overdrive opens.** Readings (CPU, temperature, battery and the rest) start when you turn them on, with the leaf button at the bottom of the sidebar, the switch in the menu bar panel, or ⌥⌘E. Multi-Output, App Sound and Extra Brightness are also off each time Overdrive opens, remember your choices, and start when you switch them on.

### Overview
A health strip that says whether anything needs attention, then the state of your Mac at a glance: what's playing and where, CPU, memory, GPU and temperature gauges, Extra Brightness, Keep Awake and the microphone. Each tile jumps to its page.

### Menu bar
Sound output and presets, battery charge with the three biggest drains, a six-number system readout, and quick actions: Extra Brightness, Keep Awake, microphone, Dark Mode, Eject All, Lock, Screenshot and Sleep Screen. The menu bar item itself can show just the icon, CPU and temperature, or how fast the battery is draining.

### Sound
- **Equalizer**, at the top of the Sound section, is the EQ for whatever is playing right now. Other connected devices are listed under it, and devices that aren't connected are tucked into Saved Sound Devices.
- **An EQ for every output**: built-in speakers, displays, USB, AirPlay and Bluetooth. Beats Studio Pro, AirPods Pro 2 and Marshall Acton III get tuned bass-forward starting points. The right EQ switches on as soon as your Mac plays through a device.
- **10-band EQ** with a draggable response curve, a live spectrum, Bass Boost, Hold to Compare, saved presets and distortion protection.
- **Multi-Output** (switch it on, or tick a device): play on up to four devices at once, each with its own EQ, volume and sync delay. **Auto-Sync** lines devices up. **Speaker roles** split the music: Vocals, Music & Bass, Bass Only or Full Sound, with **Smart Split** for MacBook speakers plus a bigger speaker.
- **App Sound** (switch it on, or change an app): a volume for each app, and a switch to let calls skip the EQ. Settings for each app are kept while it's off.
- **Battery levels** for AirPods, Beats and other Bluetooth headphones.

### Display
- **Extra Brightness** (off each time Overdrive opens) for XDR displays (14- and 16-inch MacBook Pro, Pro Display XDR): goes past the normal brightness limit using the panel's HDR headroom. This is the same technique BrightIntosh and Vivid use, and it has guard rails:
  - Capped at +60%, the level those apps treat as the safe maximum.
  - Pauses automatically when macOS reports the Mac is running hot, and when the battery drops below a level you choose.
  - The change lives in the display's colour table, which macOS restores the moment Overdrive quits, even after a crash. The panel's firmware keeps enforcing its own power and heat limits.
- **Brightness** and **Dim** (below the normal minimum) for every display.
- **Resolution**: every scaled resolution and refresh rate your display supports.

### Battery
What's draining your battery, in percent of a full charge per hour.
- **AI agents on their own list**: ChatGPT, Claude, Claude Code, Codex, Cursor, Gemini, Copilot, Ollama and others, each with everything it started. A build that Claude Code kicks off counts toward Claude Code, not Terminal. Right-click any app to count it as an agent too.
- **Every app ranked**, helper processes included, with a breakdown by process. What can't be pinned on one app (the screen, graphics, macOS itself) is shown as Screen & System.
- **A one-line brief**: charge, time left, and how the drain splits between agents, apps and the system.
- **Find an app** with ⌘F, including running apps that use too little to be listed.
- **Pause or Quit**: Pause freezes an app for 60 seconds, then it carries on by itself. Quit closes it the normal way.
- **Since Unplugged**: a running total of what used the battery, and a 24-hour charge chart. Both stay on your Mac.
- **Low Power Mode** switch. macOS asks for your password each time, or once if you allow a password-free rule in Settings › Battery.
- **Charge Limit** opens macOS's own setting (macOS 26.4 or later). macOS doesn't let other apps set it.
- Eight colours for the page.

The numbers are estimates. macOS counts the energy each app's processor work uses, and the battery reports how fast it's draining; Overdrive compares the two. Per-app energy needs Apple silicon. Intel Macs get rougher figures from processor time.

### Performance
Eight tiles (Processor, Graphics, Memory, Heat & Fans, Battery & Power, Network, Storage, Busiest Apps), each with one number and a plain status. Click one for its own page: a 3-minute chart, the breakdown, and an explanation. Busiest Apps can quit an app. Covers CPU (per core), GPU, memory and memory pressure, CPU/GPU/battery temperatures (performance and efficiency cores separately where the chip reports them), fan speeds, how much power the Mac is using and how much goes into the battery, battery health and cycle count, network and disk activity, free space, and the busiest apps with plain-English descriptions of common system processes. Every number has a short explanation. It only samples while its window is on screen, so it costs nothing in the background. Settings can also put CPU and temperature in the menu bar.

### Tools
- **Keep Awake** for 15 minutes up to indefinitely, with or without letting the display sleep.
- **Dark Mode**, **Lock Screen**, **Screenshot** and **Empty Trash** in one click. Dark Mode and Empty Trash ask once for permission to control System Events and Finder.
- **Network address** on your local network and, on request, on the internet, with copy buttons.
- **Microphone mute** for every app at once.
- **Finder and Dock**: show hidden files, show all file extensions, hide desktop icons, hide the Dock automatically.
- **Quick actions**: sleep displays, eject all disks, restart the Dock, Finder or the menu bar, open Activity Monitor.

### Keyboard shortcuts
⌘K find a feature · ⌘1 Overview · ⌘2 Equalizer · ⌘3 Displays · ⌘4 Performance · ⌘5 Tools · ⌘6 Battery · ⌘F find an app (Battery) · ⇧⌘M Multi-Output · ⇧⌘A App Sound · ⇧⌘E EQ on/off · ⌥⌘↑/↓ Bass Boost · ⌥⌘B Extra Brightness · ⌥⌘K Keep Awake · ⌥⌘M mute microphone · ⌥⌘L Low Power Mode · ⌥⌘E Equalizer Only.

## Install

1. Download **Overdrive.dmg** from the [latest release](https://github.com/farhanhaque0619/beats/releases/latest).
2. Open it and drag **Overdrive** into **Applications**.
3. The app isn't notarized, so the first launch is blocked. Open **System Settings › Privacy & Security** and click **Open Anyway**, or run `xattr -dr com.apple.quarantine /Applications/Overdrive.app`.
4. Allow system audio access when asked; the equalizer needs it. Audio is never recorded or saved.

**Coming from Bassline?** Use **Settings › Updates › Install and Relaunch** in Bassline. It installs Overdrive, which renames itself from Bassline.app to Overdrive.app and keeps all your settings.

Requires macOS Sonoma 14.2 or later.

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

## Staying out of the way

Overdrive is built to sit idle unless you're using it.
- **Equalizer Only.** One switch (menu bar panel, Settings › General, or ⌥⌘E) stops every reading: CPU, memory and temperature, battery tracking, headphone battery levels, the menu bar readout, and the live spectrum and level meters. Only the equalizer runs, plus any switch you turned on yourself, like Extra Brightness.
- **A larger audio buffer** (Settings › Sound › Audio buffer) wakes the equalizer half as often for about 20 ms more delay. Automatic uses it for Bluetooth headphones, which already add far more delay than that.
- **Overdrive shows its own cost.** On the Battery page, Overdrive's row splits into the equalizer and the window and readings. Settings › About shows how much of Overdrive's processor use is the equalizer. While the Battery page is open, Overdrive reads your Mac every ten seconds, so it measures itself working harder than usual.
- **Nothing redraws that doesn't need to.** Live numbers and bars change without animating, and each live reading redraws only the small part of the window that shows it. The menu bar icon and the closed menu bar panel don't redraw at all.
- **The equalizer rests in silence.** After half a minute with nothing playing it closes its audio stream, so the Mac can idle and sleep and Bluetooth headphones aren't kept streaming. It reopens within a moment of sound starting. You can turn this off in Settings › Sound.
- **Readings stop when you can't see them.** CPU, memory, temperature and the rest are only read while an Overdrive window is on screen. Closed, minimised, covered or on another Space all count as not looking.
- **Slow things are read slowly.** Battery health, free disk space and fan speeds are read far less often than CPU load.
- **Battery tracking is one reading a minute**, only while unplugged. macOS already counts each app's energy, so there's nothing to watch continuously. On the charger, nothing is read unless the Battery page is open.
- **No background polling.** Charge level and charger changes arrive as notifications from macOS. Headphone battery levels are read when headphones connect, or when you open Overdrive and the last reading is over 15 minutes old, not on a timer. Bursts of apps starting and stopping sound are gathered up and checked once.
- **Animations are short and capped.** The spectrum draws 30 times a second in front and 8 in the background, and nothing animates continuously.

Extra Brightness is the exception by nature: a brighter screen uses more power and makes more heat for as long as it's on. It can pause by itself on battery (Settings › Display).

## How it works

- **Sound** uses Core Audio process taps (macOS 14.2+). The Mac's output is tapped and muted, run through per-device biquad filter chains, and played to the real devices through a private aggregate device. Nothing is installed in the system.
- **Extra Brightness** keeps a 2-pixel EDR (HDR) surface on screen, hidden under the display's rounded corner, so the panel enters HDR mode. It then scales the display's gamma table into the extra headroom.
- **Battery** reads the per-process energy counters macOS keeps (`proc_pid_rusage`), groups processes by the app or agent that started them, and scales the result against the battery's own current and voltage. Pause sends `SIGSTOP`, and a small watchdog sends `SIGCONT` after a minute even if Overdrive has quit.
- **Temperatures and fans** are read from the System Management Controller, falling back to the HID temperature sensors on newer chips. **GPU load** comes from the GPU driver's performance statistics, and **memory** from the kernel's VM statistics, using Activity Monitor's definition of "Memory Used".

## Build from source

```bash
./scripts/build-app.sh   # build/Overdrive.app (universal)
./scripts/make-dmg.sh    # build/Overdrive.dmg
```

Every push builds on GitHub Actions and updates the release.
