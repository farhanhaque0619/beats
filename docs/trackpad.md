# Trackpad edges and corners

Overdrive turns the edges and corners of a trackpad into controls. This page covers how it works, what every action uses and needs, every setting, and a checklist for testing on real hardware.

## Architecture

```
MultitouchSupport ──frames──▶ MultitouchBridge ──▶ GestureController ──▶ GestureEngine (one per device)
   (private framework)        Trackpad/Multitouch      Trackpad/GestureController   Sources/EdgeGestures
                                                              │
                                     ┌────────────────────────┼─────────────────────────┐
                                     ▼                        ▼                         ▼
                              ControlStepper            SystemActions              PointerGuard, Haptics
                              (media keys, levels)      (corner actions)           (event tap, Taptic Engine)
                                                              │
                                                              ▼
                                                     TrackpadManager (main actor) ──▶ SwiftUI
```

| Module | Path | Job |
|---|---|---|
| Gesture engine | `Sources/EdgeGestures` | Pure Swift, no AppKit. Settings, the action catalog and the state machine that turns contact frames into events. Unit-tested with synthetic frames. |
| Touch ingestion | `Trackpad/Multitouch.swift` | Loads MultitouchSupport with `dlopen`/`dlsym`, lists devices, registers the contact-frame callback, parses `MTTouch` records, watches IOKit for devices coming and going. Also drives the Taptic Engine. |
| Dispatch | `Trackpad/GestureController.swift` | One serial queue. Feeds frames to each device's engine, runs engine timeouts, and turns events into key presses, actions, haptics and pointer holds. Never waits on the main thread. |
| System | `Trackpad/SystemControls.swift`, `Trackpad/PointerGuard.swift` | Media keys, level reading, the corner-action dispatch table, the pointer-hold event tap. |
| State and UI | `Trackpad/TrackpadManager.swift` and the views | Persists settings, tracks Accessibility permission, starts and stops listening, publishes live state. |

### Idle cost

MultitouchSupport only delivers frames while a finger is on a surface, the engine only arms a timer while a gesture is in progress, and the pointer event tap exists only during a slide (or for a moment after a corner's first tap). With gestures off and no Trackpad view open, Overdrive doesn't listen to the trackpad at all.

### MultitouchSupport

All symbols are resolved at runtime. If any of `MTDeviceCreateList`, `MTRegisterContactFrameCallback` or `MTDeviceStart` is missing, the feature reports "Not available" instead of Overdrive failing to launch. Optional symbols (`MTDeviceGetSensorSurfaceDimensions`, `MTDeviceGetFamilyID`, `MTDeviceIsBuiltIn`, the actuator functions) degrade individually.

Each `MTTouch` record is 96 bytes; Overdrive reads the identifier (offset 16), state (20) and normalized x and y (32, 36) by offset rather than through a Swift struct, whose layout Swift doesn't guarantee. States 3 and 4 count as touching. Positions are normalized (0 to 1, y = 0 nearest you) and converted to millimetres with the sensor's reported size, so every setting means the same thing on a 13-inch MacBook Air and a Magic Trackpad. The Touch Bar (very wide, only a few millimetres tall) is skipped. A Magic Mouse is recognized by its family ID or by a surface taller than it is wide, and is only listened to in Magic Mouse mode.

Devices are restarted after an IOKit attach or detach (debounced by a second, since Bluetooth devices can bounce while pairing), after wake, and when a user session becomes active again. Switching to another user stops listening.

### The state machine

Per device, in `GestureEngine`:

- **Idle** → **Candidate** when exactly one finger lands in an enabled edge strip (respecting the Active Area) or a corner square. Anything else, including a second finger already down, goes to **Spent**.
- **Candidate** →
  - **Tracking (slide)** once it moves the *slide start* distance along an edge and more along than across. This is where *Require Fn or Option* and "a mouse button is down" are checked; failing either goes to Spent. Movement wins over corners: a finger that starts in a corner and slides along an edge is a slide.
  - **Tracking (swipe)** on the bottom edge once it moves along it; it fires once at 12 mm.
  - **Spent** if it moves across the edge, a second finger lands, or (for a corner-only touch) it wanders further than a tap may.
  - A **tap** if it lifts within 0.3 s having moved less than the tap limit. Taps feed corner double-tap detection.
- **Tracking** converts movement along the edge into steps: the step distance comes from Sensitivity, divided by four for quarter steps (Precise Sliding, or Fine Control with ⇧⌥ held). The remainder carries over, so slow slides still step. A second finger ends the slide.
- **Lost**: trackpads sometimes drop a finger for a frame or two. The slide waits 180 ms for the same finger, or a new one within 8 mm, before ending.
- **Spent** ignores everything until every finger lifts.

A corner double tap is two taps in the same corner, the second starting within the double-tap interval of the first lift and within the double-tap distance of it, with nothing else touching. The action fires as the second tap lifts. A third tap starts a new pair. A single tap does nothing.

Any slide or swipe ends with an `ended` event, so the pointer hold is always released. Frames that stop arriving for 1.5 s end a gesture too.

### Firing actions

Steps go through `ControlStepper`:

- **Volume**: the system-defined media key event (`NX_KEYTYPE_SOUND_UP`/`DOWN`, subtype 8) posted with `CGEventPost`, exactly what the keyboard sends, so macOS draws its own volume display. Quarter steps add Shift and Option to the event, like the keyboard.
- **Brightness** and **keyboard light**: `NX_KEYTYPE_BRIGHTNESS_UP`/`DOWN` and `NX_KEYTYPE_ILLUMINATION_UP`/`DOWN`. On some Macs and macOS versions synthesized brightness keys are ignored; Overdrive checks half a second after the first use and, if the level didn't move, switches to setting it directly (DisplayServices for the built-in display, CoreBrightness's `KeyboardBrightnessClient` for the keyboard). Direct changes have no on-screen display.
- At the end of a range, nothing is sent and one softer tick is played, once.

| Corner action | Mechanism | Needs |
|---|---|---|
| Mute sound | `NX_KEYTYPE_MUTE` media key | Accessibility |
| Mute microphone | Core Audio: the default input's mute property, or its volume if it has none (shared with Tools) | none |
| Play/pause, next, previous | `NX_KEYTYPE_PLAY`, `NX_KEYTYPE_FAST`, `NX_KEYTYPE_REWIND` | Accessibility |
| Mission Control, Show Desktop, Launchpad | `CoreDockSendNotification`, as the system's hot corners use; the Mission Control app as a fallback | none |
| Notification Center | Presses the menu bar clock (Control Center) through the Accessibility API | Accessibility |
| Screenshot of an area | Synthesized ⇧⌘4 | Accessibility; Screen Recording is asked by macOS's screenshot tool, not Overdrive |
| Screenshot & recording toolbar | Opens Screenshot.app (⇧⌘5 as a fallback) | none |
| Lock screen | `SACLockScreenImmediate` from login.framework, as Control Center uses; ⌃⌘Q as a fallback | none |
| Sleep display | `pmset displaysleepnow`: there is no public API that sleeps only the displays | none |
| Sleep Mac | `IOPMSleepSystem`, with `pmset sleepnow` as a fallback | none |
| Open an app | `NSWorkspace.openApplication` | none |
| Run a Shortcut | `/usr/bin/shortcuts run <name>` | Whatever the shortcut asks for |
| Run a shell command | `/bin/zsh -c <command>`, only after the user turns on shell commands and confirms a warning | Whatever the command does |

Focus or Do Not Disturb has no public API; make a Shortcut with "Set Focus" and choose Run a Shortcut.

### Holding the pointer still

While a slide is under way, `PointerGuard` installs an active event tap at the HID level that swallows mouse-moved, drag and scroll events, and warps the pointer back to where the finger first touched. It's removed the moment the slide ends. If the HID tap can't be created it falls back to a session tap. The same tap swallows the click that tap-to-click would otherwise produce for the second tap of a corner double tap, for at most 1.5 s.

### Permissions

- **Accessibility** is required: it allows posting key events and installing the event tap. Overdrive asks once with the system prompt, then links to System Settings › Privacy & Security › Accessibility. It re-checks when the app becomes active, when the Accessibility list changes, and every 1.5 s while it's waiting (and only then). If permission is revoked while running, gestures stop at once and the menu bar icon shows a warning.
- **Input Monitoring** isn't needed. MultitouchSupport doesn't require it, and an event tap that Accessibility allows doesn't either.
- Touches never leave the Mac. Nothing is logged or recorded. The only network access in Overdrive is the optional daily update check against GitHub releases.

Overdrive is ad-hoc signed, so macOS ties the permission to the exact build. After an update the switch in System Settings can look on while macOS ignores it. Remove Overdrive from the list with − and allow it again.

## Settings

All settings save immediately (`trackpadSettings.v1` in Overdrive's defaults) and apply without a restart. Unknown or out-of-range values from another version fall back to defaults.

| Setting | Default | Range | Notes |
|---|---|---|---|
| Trackpad gestures | Off | | Master switch. Turning it on the first time opens setup. ⌥⌘T. |
| Left, right, top, bottom edge | On | | Each edge can be turned off. |
| Swap sides | Off | | Brightness right, volume left. |
| Media Strip | On | | Bottom-edge swipes skip tracks. |
| Direction | Swipe right for next | | |
| Double-tap bottom edge to play/pause | Off | | Only with Media Strip on. |
| Corners | Mute · Screenshot toolbar · Lock · Sleep display | 17 actions or nothing | Presets: Default, Classic, All Off. |
| Quick Mute | On | | Off makes every Mute Sound corner do nothing. |
| Shell commands | Off | | Turning on asks for confirmation. |
| Sensitivity | 65% | 10 mm to 2.5 mm a step | |
| Haptic ticks | Medium | Off, light, medium, strong | |
| Fine Control | On | | ⇧⌥ while sliding for quarter steps. |
| Precise Sliding | Off | | Quarter steps always. |
| Edge width | 7 mm | 3 to 15 mm | |
| Corner size | 15 mm | 8 to 25 mm | |
| Require a key | Off | Off, Fn, Option | Checked when a slide commits. |
| Active Area | Anywhere | Anywhere, bottom ¾, ½, ¼ | Left and right edges only: it keeps palms resting near the keyboard from starting a slide. Top and bottom edges have no along-the-edge position that palms favour, so it doesn't apply to them. |
| Slide start | 2.5 mm | 1 to 6 mm | Also the most a tap may move. |
| Double-tap speed | 300 ms | 150 to 600 ms | |
| Double-tap distance | 8 mm | 3 to 15 mm | |
| Pointer stays put | On | | |
| Magic Mouse | Off | | Experimental. |

Open at Login and Appearance (Follow System, Light, Dark) are in Settings › General and apply to all of Overdrive.

## Edge cases and decisions

- **Corner or slide?** Movement wins: a finger that starts in a corner square and slides along an edge is a slide, and cancels any pending double tap.
- **Crossing into another edge or a corner** keeps the original edge's control until the finger lifts.
- **At the end of the range** nothing is sent (no repeated display) and one softer tick marks the wall.
- **Rapid corner double taps**: each pair fires once; a third tap starts a new pair, so mute can be toggled as fast as you can double-tap.
- **System gestures**: anything with two or more fingers is left alone, a touch that moves across an edge is given up, and nothing starts while a mouse button is held (three-finger drag, click-drag).
- **Several trackpads** each get their own engine; the pointer is held while any of them is sliding.
- **Clamshell with a Magic Trackpad** works like any external trackpad. Magic Mouse mode listens along its sides only, ignores fingers resting on its middle, and has no corners or top and bottom edges.

## Hardware test checklist

Gestures on, Accessibility allowed, haptics Medium unless noted.

**Basics**
- [ ] Right edge up and down: volume moves in single steps with the system volume display; one tick per step.
- [ ] ⇧⌥ held while sliding: quarter steps. Precise Sliding on: quarter steps without keys.
- [ ] Left edge: brightness with the system display. Top edge: keyboard light, right brighter.
- [ ] Bottom edge swipe each way: one track each; direction setting flips it.
- [ ] Each corner double tap fires its action once with a double tick; a single tap does nothing and clicks still work.
- [ ] The pointer doesn't move during a slide and is free immediately after.

**Accidental touches (none of these may change anything)**
- [ ] Two-finger scroll starting at the right edge.
- [ ] Pinch and rotate near an edge; three- and four-finger swipes from an edge.
- [ ] A palm resting at the bottom while typing; a thumb resting on the left edge while clicking.
- [ ] Tap, click and click-drag that start in an edge strip.
- [ ] Notification Center two-finger swipe from the right edge (if enabled in System Settings).
- [ ] Three-finger drag (Accessibility › Pointer Control) starting in a strip.
- [ ] With Require Fn: slides do nothing without Fn and work with it.
- [ ] With Active Area bottom ½: a slide starting in the top half of a side edge does nothing.

**Devices**
- [ ] External Magic Trackpad: everything above; connect and disconnect while Overdrive runs.
- [ ] Two trackpads at once, sliding on each.
- [ ] Clamshell mode with only a Magic Trackpad.
- [ ] Magic Mouse mode: slide along each side; resting fingers on the middle do nothing.
- [ ] A Mac without Force Touch: no ticks, no errors.

**System**
- [ ] Revoke Accessibility while running: gestures stop, the menu bar icon shows a warning, re-allowing resumes without relaunching.
- [ ] Sleep and wake, then slide.
- [ ] Fast user switching: the other user's sliding doesn't change this user's volume.
- [ ] Turn gestures off: Activity Monitor shows Overdrive idle while touching the trackpad.
- [ ] At maximum volume, sliding up: no repeated display, one soft tick.

## Limitations

- MultitouchSupport is private. Apple can change it in any macOS update; the feature then shows "Not available" until Overdrive is updated.
- The haptic patterns and `MTTouch` offsets match what current Macs report and haven't been tested on every model.
- On Macs that ignore synthesized brightness keys, brightness falls back to a direct change of the built-in display, without an on-screen display. External displays' brightness is on Overdrive's Display page.
- Magic Mouse mode is experimental.
