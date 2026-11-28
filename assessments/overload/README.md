# Assessment: building an Overload-style battery tracker

> **Status:** built as the Battery section in Overdrive 2.1.0, without the MCP server or widgets. Charge limit opens macOS's own setting, because macOS offers no way for another app to set it. The notes below are the original assessment.

Source: [overloadmac.com](https://overloadmac.com/), the app shown in [@tudorxjh's post](https://x.com/tudorxjh/status/2126266606095581254) (27 Nov 2026). Read on 28 Nov 2026.

## What Overload does

A $3.99 menu bar app (macOS 14+, per-app numbers on Apple silicon only) that answers "what is draining my battery, and how fast?":

- Battery brief: charge, time left, and total drain split into "AI agents" vs "other apps", in % per hour.
- Per-app and per-process ranking by estimated battery use (%/hr).
- AI agent tracking: ChatGPT, Claude, Codex, Cursor and others, with each agent's helper processes grouped together. Local activity only; cloud work isn't counted.
- Usage since last charge, plus 24 hours of history.
- ⌘F search to find an app and see its drain.
- Quit an app, or pause it for 60 seconds (it resumes on its own).
- Low Power Mode toggle.
- Charge limit (Apple silicon MacBook on macOS 26.4+ with the built-in charge-limit feature).
- 8 colour themes.
- MCP server: a local stdio helper that lets Claude, Codex and other agents ask "which process is draining my battery?" (tools seen on the site: `get_battery_status`, `list_agent_usage`).
- Planned: desktop widgets.
- Commercial pieces: Polar licensing and Sparkle updates.

Their own FAQ explains the method: measure the Mac's total battery draw, then split it across processes by each one's share of activity. The numbers are estimates, not hardware readings for each app.

## Verdict

**Moderate.** None of it needs anything exotic. Most of the data sources are already wired up in Overdrive. The real work is in three places:

1. Getting believable numbers. That is the product, and it takes tuning against Activity Monitor and `powermetrics`.
2. Working out which processes belong to which AI agent, especially command-line agents running inside a terminal.
3. Low Power Mode and charge limit, which need root.

Rough effort for one developer who knows this codebase:

| Scope | Estimate |
|---|---|
| Core: per-app and per-agent %/hr, brief, quit/pause, search, menu bar | 4–6 days |
| Plus 24 h history, since-last-charge sessions, MCP helper, themes | +3–4 days (about 1.5–2 weeks in all) |
| Plus Low Power Mode and charge limit, done properly | +3–5 days, and possibly blocked by signing (see Risks) |
| Plus desktop widgets | +3–5 days, and needs an Xcode project |
| Starting from scratch instead of inside Overdrive | add about 1 week |

## Feature by feature

| Feature | How we'd build it | Difficulty | Already in Overdrive? |
|---|---|---|---|
| Charge, time left, health, cycles | `IOPSCopyPowerSourcesInfo` + `AppleSmartBattery` registry | Trivial | Yes: `Shared/PowerSource.swift`, `SystemMonitor.readBattery()` |
| Total drain in watts | `AppleSmartBattery` Voltage × Amperage on battery; SMC system power on AC | Trivial | Yes: `BatteryHealth.power`, `snapshot.systemPower` |
| Per-app %/hr | Take each process's change in `ri_energy_nj` from `proc_pid_rusage(RUSAGE_INFO_V6)` (confirmed in XNU `bsd/sys/resource.h`) and use it as a weight. App share = weight ÷ total × total watts. %/hr = watts ÷ full-charge Wh × 100. Spread shared system power (WindowServer, kernel, display) in proportion. | Moderate, 1–2 days plus tuning | Partly: the sampler already walks every process and groups helpers under their `.app` (`AppIdentity`), but reads `RUSAGE_INFO_V2` CPU time, not energy |
| AI agent grouping | Rule table: app bundle IDs (ChatGPT, Claude, Cursor, Codex app) plus command-line agents (`claude`, `codex`, `gemini`, and `node` processes matched on their arguments via `sysctl KERN_PROCARGS2`). Walk parent processes so Claude Code inside Terminal counts as Claude Code, not Terminal. | Moderate, 2–3 days plus upkeep as agents change | No |
| Hourly tracking, 24 h history, since last charge | Always-on sampler every 30–60 s. Save a ring buffer to Application Support and drop samples older than 24 h. Start a session at unplug. | Easy–moderate, 1–2 days | No. Overdrive deliberately samples only while a page is open |
| Quit app | `NSRunningApplication.terminate()` | Trivial | Yes: Busiest Apps |
| Pause for 60 s | `kill(pid, SIGSTOP)` on every process in the group, `SIGCONT` after 60 s. Save paused PIDs so a crash or relaunch resumes them. Never pause system processes or ourselves. | Easy, half a day, but needs care | No |
| ⌘F search | SwiftUI search field over the process list | Easy | No |
| Menu bar readout | `MenuBarExtra` panel | Easy | Yes: `App/MenuBarPanel.swift`, plus CPU/temperature in the menu bar |
| Themes | Colour tokens | Easy | Partly: `Shared/Glass.swift` |
| Low Power Mode toggle | Reading it is free (`ProcessInfo.isLowPowerModeEnabled`). Setting it means `pmset -a lowpowermode 1`, which needs root: either an admin password prompt each time (`osascript … with administrator privileges`) or a privileged helper (`SMAppService.daemon`) | Moderate–hard, because of root | No (`pmset displaysleepnow` doesn't need root, this does) |
| Charge limit | Overload uses macOS 26.4's built-in charge limit. We'd need to find the interface the system setting uses; it probably needs root too. The older AlDente-style route writes SMC keys, which needs a root helper and is riskier. | Hard; least known | Read-only SMC access exists (`System/SMC.swift`) |
| MCP server | A second executable target in `Package.swift`, bundled in the app. The app writes a snapshot JSON; the helper answers MCP JSON-RPC over stdio (`initialize`, `tools/list`, `tools/call`) with tools such as `get_battery_status`, `list_app_usage`, `list_agent_usage`, `get_battery_history`. Add a "copy config" button for Claude, Codex and Cursor. | Easy–moderate, 1–2 days | No, but SwiftPM makes the extra target easy |
| Desktop widgets | WidgetKit extension plus a shared App Group | Hard here: SwiftPM can't build app extensions, so this needs an Xcode project and real signing | No |
| Licensing, Sparkle | Not needed for our own app | Skip | Overdrive has its own GitHub-release update checker |

## Risks and unknowns

- **Accuracy is an estimate.** `ri_energy_nj` is an Apple silicon counter (Overload has the same limit). Intel Macs would fall back to CPU time as the weight, which is much rougher. Some processes owned by other users or by root may refuse `proc_pid_rusage` from a normal app. Those would go into a "System" bucket. Check on a Mac how much that hides.
- **Command-line agents are the fiddly part.** Claude Code, Codex CLI and similar tools run as `node` or native processes under a terminal. Telling them apart needs argument parsing and a process-tree walk, and the rules will drift as those tools change.
- **Root and signing.** Overdrive ships unsigned and not notarized (see the main README). A privileged helper through `SMAppService` realistically needs Developer ID signing. Without it, Low Power Mode falls back to a password prompt on every toggle, and the charge limit may not be doable cleanly.
- **Background cost.** Battery tracking only works if sampling never stops. This breaks Overdrive's "costs nothing in the background" promise, so the README would change. The sampler itself is cheap: one `proc_listallpids` plus one `proc_pid_rusage` per process every 30–60 s.
- **Pausing is blunt.** `SIGSTOP` can drop an app's network connections or audio, and anything waiting on the paused app hangs too. It needs a guaranteed resume, including after our own crash.
- **macOS 26.4 charge-limit interface:** not yet researched. Do a one-day spike before committing to it.

## Recommendation

Build it as a **Battery** page inside Overdrive, not as a separate app. The Performance section already has a Battery & Power tile, and the sampler, battery reader, app grouping, menu bar panel and Quit action all carry over. A standalone app would rebuild that plumbing for no gain.

Suggested order:

1. Switch the process sampler to `RUSAGE_INFO_V6` and add the energy-weight and %/hr maths. Compare against Activity Monitor's Energy tab and `sudo powermetrics`.
2. Add the agent rule table and the process-tree walk.
3. Build the Battery page: brief, ranked apps and agents, ⌘F search, pause and quit.
4. Add always-on sampling, 24 h history and since-last-charge sessions (with a setting to turn it off).
5. Add the MCP helper target.
6. Add a Low Power Mode toggle behind an admin prompt.
7. Spend a day researching the charge limit, then decide.
8. Skip widgets unless the project moves to Xcode.

Keep it our own product: don't reuse Overload's name, artwork or site copy.

## Still to check on a real Mac

These can't be tested from this Linux container:

- Does `ri_energy_nj` fill in for every process, and how much ends up in "System"?
- Do our per-app totals add up to the battery's actual drain over a few minutes?
- Which interface does macOS 26.4's charge-limit setting use, and does it need root?
- Can an ad-hoc-signed app register an `SMAppService` daemon at all?
