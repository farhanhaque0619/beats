import AppKit
import Foundation

/// One row in the battery list: an app or agent and what it's using.
struct OwnerUsage: Identifiable, Equatable {
    let id: String
    let name: String
    let kind: OwnerKind
    let bundlePath: String?
    /// Average watts over the last minute or so.
    var watts: Double
    var processes: [ProcessShare]
}

struct ProcessShare: Identifiable, Equatable {
    let name: String
    let watts: Double
    var id: String { name }
}

/// What the Mac is using right now, split by app and agent.
struct UsageSnapshot: Equatable {
    /// Biggest user first.
    var owners: [OwnerUsage] = []
    /// Everything the Mac is drawing, when it can be measured.
    var totalWatts: Double?
    /// Screen, system and whatever can't be pinned on one app: the total minus the apps.
    var systemWatts: Double?
    /// What a full battery holds, for turning watts into percent per hour.
    var fullChargeWattHours: Double?
    /// False on chips that don't count energy per app, where processor time is used instead.
    var isMeasured = true
    var onBattery = false
    /// Seconds of activity these numbers cover.
    var seconds: Double = 0

    var isEmpty: Bool { seconds <= 0 }

    /// Percent of a full battery per hour that `watts` amounts to.
    func rate(_ watts: Double) -> Double? {
        guard let fullChargeWattHours, fullChargeWattHours > 0 else { return nil }
        return watts / fullChargeWattHours * 100
    }
}

/// An app or agent that is frozen for a minute.
struct PausedOwner: Identifiable, Equatable {
    let id: String
    let name: String
    let bundlePath: String?
    /// In the order they were stopped. They're woken in reverse.
    let processIDs: [pid_t]
    let until: Date
}

/// Tracks what is draining the battery.
///
/// It stays passive. macOS already counts the energy each process uses, so this only has to
/// read those counters now and then:
/// - while a window is showing battery numbers: every ten seconds;
/// - on battery, with nothing showing: once a minute, so "since unplugged" stays complete;
/// - on the charger, with nothing showing: never. Charge level and charger changes arrive
///   as notifications from macOS instead.
@MainActor
final class BatteryUsage: ObservableObject {
    static let pauseDuration: TimeInterval = 60

    @Published private(set) var reading: BatteryReading?
    @Published private(set) var usage = UsageSnapshot()
    @Published private(set) var session: BatterySession?
    @Published private(set) var history: [BatteryHistoryPoint] = []
    @Published private(set) var paused: [PausedOwner] = []
    @Published private(set) var isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Published private(set) var isChangingLowPowerMode = false
    @Published private(set) var skipsPassword = PowerModes.skipsPassword
    @Published private(set) var message: String?
    /// Names of apps the user chose to count as AI agents, lowercased.
    @Published private(set) var customAgents: Set<String>

    /// False on a Mac without a battery, where usage is shown in watts.
    let hasBattery: Bool

    private struct Slice {
        var seconds: Double
        var totalJoules: Double?
        var owners: [String: OwnerEnergy]
        var isMeasured: Bool
    }

    private let sampler = EnergySampler()
    private let queue = DispatchQueue(label: "overdrive.battery", qos: .utility)
    /// Who is showing battery numbers, and whether they need a visible window to count.
    private var viewers: [String: Bool] = [:]
    private var timer: Timer?
    private var activeInterval: TimeInterval = 0
    private var sampling = false
    private var lastSampleDate = Date.distantPast
    private var lastSampleWatts: Double?
    private var lastSampleOnBattery: Bool?
    private var window: [Slice] = []
    private var lastSaved = Date.distantPast
    private var lastUsagePoint = Date.distantPast
    private var pauseTimers: [String: Timer] = [:]
    private var watchdogs: [String: Process] = [:]
    private var messageTask: Task<Void, Never>?

    private static let pausedKey = "batteryPausedProcessIDs"

    init() {
        let defaults = UserDefaults.standard
        customAgents = Set(defaults.stringArray(forKey: SettingsKey.batteryCustomAgents) ?? [])
        let first = BatteryReader.read()
        hasBattery = first != nil
        reading = first

        // Anything left frozen by a crash gets going again.
        for pid in (defaults.array(forKey: Self.pausedKey) as? [Int] ?? []).reversed() { kill(pid_t(pid), SIGCONT) }
        defaults.removeObject(forKey: Self.pausedKey)

        let stored = BatteryStore.load()
        history = stored.history
        restoreSession(stored.session, now: first)
        if let first { recordLevel(first) }

        PowerSource.startNotifications()
        let center = NotificationCenter.default
        center.addObserver(forName: PowerSource.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.powerSourceChanged() }
        }
        center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
                self?.reschedule()
            }
        }
        center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.resumeAll()
                self?.save()
            }
        }
        center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reschedule() }
        }
        center.addObserver(forName: AppMode.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !AppMode.isEqualizerOnly { self.powerSourceChanged() }
                self.reschedule()
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
        Presence.onChange { [weak self] in self?.reschedule() }
        reschedule()
    }

    // MARK: - Who is looking

    /// Whether the once-a-minute reading on battery is switched on in Settings.
    var tracksInBackground: Bool { UserDefaults.standard.bool(forKey: SettingsKey.batteryTracking) }

    /// Asks for live numbers on behalf of `viewer`. Viewers inside a window only count
    /// while that window can be seen; the menu bar readout always counts.
    func start(_ viewer: String, needsWindow: Bool = true) {
        viewers[viewer] = needsWindow
        reschedule()
    }

    func stop(_ viewer: String) {
        viewers[viewer] = nil
        reschedule()
    }

    private func reschedule() {
        let looking = Presence.isLooking
        let isWatched = viewers.values.contains { needsWindow in needsWindow && looking }
        let hasReadout = viewers.values.contains(false)
        let onBattery = reading?.onAC == false

        var interval: TimeInterval?
        if AppMode.isEqualizerOnly {
            interval = nil
        } else if isWatched {
            interval = 10
        } else if onBattery, tracksInBackground || hasReadout {
            interval = isLowPowerMode ? 120 : 60
        }
        guard let interval else {
            timer?.invalidate()
            timer = nil
            activeInterval = 0
            return
        }
        guard timer == nil || activeInterval != interval else { return }
        timer?.invalidate()
        activeInterval = interval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = interval * 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        // Someone just started looking: read now, and again shortly if there's nothing
        // recent to compare with.
        if isWatched {
            let isStale = Date().timeIntervalSince(lastSampleDate) > 150
            sample()
            if isStale {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                    MainActor.assumeIsolated { self?.sample() }
                }
            }
        } else if Date().timeIntervalSince(lastSampleDate) > interval {
            sample()
        }
    }

    private func tick() {
        // A safety net in case a window vanished without telling anyone.
        if activeInterval < 30, !Presence.isLooking {
            reschedule()
            return
        }
        sample()
    }

    private func sample() {
        guard !sampling else { return }
        sampling = true
        let sampler = self.sampler
        queue.async {
            let sample = sampler.sample()
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.sampling = false
                    self?.ingest(sample)
                }
            }
        }
    }

    // MARK: - Turning readings into numbers

    private func ingest(_ sample: EnergySample) {
        let previousWatts = lastSampleWatts
        let elapsed = sample.date.timeIntervalSince(lastSampleDate)
        if let battery = sample.battery { adopt(battery) }
        // Read after `adopt`, which clears it when the charger changed or a new session began.
        let wasOnBattery = lastSampleOnBattery

        let onBattery = sample.battery?.onAC == false
        // On battery the battery itself says what's leaving it. On the charger the power
        // controller's figure for the whole Mac stands in.
        let watts = onBattery ? (sample.battery?.drainWatts ?? sample.systemWatts) : sample.systemWatts
        lastSampleDate = sample.date
        lastSampleWatts = watts
        lastSampleOnBattery = onBattery

        guard let interval = sample.interval, interval.seconds > 0.5 else { return }
        // Average the draw across the interval when both ends are known and comparable.
        var average = watts
        if let watts, let previousWatts, wasOnBattery == onBattery, elapsed <= 150 { average = (watts + previousWatts) / 2 }

        var owners = interval.owners
        if !interval.isMeasured {
            // No energy counters: the amounts are seconds of processor time. Share out the
            // processor's power in proportion, or half the Mac's if that isn't known either.
            let busy = owners.values.reduce(0) { $0 + $1.joules }
            let processorWatts = sample.processorWatts ?? average.map { $0 * 0.5 } ?? 8
            let scale = busy > 0 ? processorWatts * interval.seconds / busy : 0
            owners = owners.mapValues { Self.scaled($0, by: scale) }
        }
        let totalJoules = average.map { $0 * interval.seconds }
        let attributed = owners.values.reduce(0) { $0 + $1.joules }
        if let total = totalJoules, attributed > total * 0.97, attributed > 0 {
            // Apps can't have used more than the whole Mac did. Readings taken a moment
            // apart can disagree, so scale the apps down to fit.
            let scale = total * 0.97 / attributed
            owners = owners.mapValues { Self.scaled($0, by: scale) }
        }

        // "Right now" is the last minute or so of readings.
        if elapsed > 150 { window = [] }
        if interval.seconds <= 150 {
            window.append(Slice(seconds: interval.seconds, totalJoules: totalJoules, owners: owners, isMeasured: interval.isMeasured))
            var covered = 0.0
            var keep = 0
            for slice in window.reversed() {
                keep += 1
                covered += slice.seconds
                if covered >= 45 { break }
            }
            window.removeFirst(window.count - keep)
            usage = summary(onBattery: onBattery, fullCharge: sample.battery?.fullChargeWattHours)
        }

        if onBattery, wasOnBattery == true, interval.seconds <= 900, elapsed < 3_600 {
            accumulate(owners, totalJoules: totalJoules, seconds: interval.seconds, battery: sample.battery)
        }
        if onBattery, let battery = sample.battery, sample.date.timeIntervalSince(lastUsagePoint) >= 55, !usage.isEmpty {
            lastUsagePoint = sample.date
            let total = usage.totalWatts.flatMap(usage.rate)
            let agents = usage.rate(agentWatts)
            appendHistory(BatteryHistoryPoint(date: sample.date, percent: battery.percent, plugged: false, drain: total, agents: agents))
        }
        if sample.date.timeIntervalSince(lastSaved) > 300 { save() }
    }

    private static func scaled(_ energy: OwnerEnergy, by scale: Double) -> OwnerEnergy {
        var energy = energy
        energy.joules *= scale
        energy.processes = energy.processes.mapValues { $0 * scale }
        return energy
    }

    private func summary(onBattery: Bool, fullCharge: Double?) -> UsageSnapshot {
        let seconds = window.reduce(0) { $0 + $1.seconds }
        guard seconds > 0 else { return UsageSnapshot() }
        var merged: [String: OwnerEnergy] = [:]
        for slice in window {
            for (key, energy) in slice.owners {
                if var existing = merged[key] {
                    existing.joules += energy.joules
                    existing.processes.merge(energy.processes, uniquingKeysWith: +)
                    merged[key] = existing
                } else {
                    merged[key] = energy
                }
            }
        }
        let owners = merged.values
            .map { energy in
                OwnerUsage(
                    id: energy.owner.key,
                    name: energy.owner.name,
                    kind: energy.owner.kind,
                    bundlePath: energy.owner.bundlePath,
                    watts: energy.joules / seconds,
                    processes: energy.processes
                        .map { ProcessShare(name: $0.key, watts: $0.value / seconds) }
                        .sorted { $0.watts > $1.watts }
                )
            }
            .sorted { $0.watts > $1.watts }

        var snapshot = UsageSnapshot(owners: owners)
        snapshot.seconds = seconds
        snapshot.onBattery = onBattery
        snapshot.fullChargeWattHours = fullCharge
        snapshot.isMeasured = window.allSatisfy(\.isMeasured)
        if window.allSatisfy({ $0.totalJoules != nil }) {
            let total = window.reduce(0) { $0 + ($1.totalJoules ?? 0) } / seconds
            snapshot.totalWatts = total
            snapshot.systemWatts = max(total - owners.reduce(0) { $0 + $1.watts }, 0)
        }
        return snapshot
    }

    // MARK: - Reading the numbers

    func isAgent(_ owner: OwnerUsage) -> Bool {
        owner.kind == .agent || customAgents.contains(owner.name.lowercased())
    }

    /// AI agents, biggest user first.
    var agents: [OwnerUsage] { usage.owners.filter(isAgent) }

    /// Everything that isn't an AI agent, biggest user first.
    var apps: [OwnerUsage] { usage.owners.filter { !isAgent($0) } }

    var agentWatts: Double { agents.reduce(0) { $0 + $1.watts } }
    var appWatts: Double { apps.reduce(0) { $0 + $1.watts } }

    /// Minutes of battery left: macOS's own estimate, or one worked out from the drain.
    var minutesLeft: Int? {
        guard let reading, !reading.onAC else { return nil }
        if let minutes = reading.minutesRemaining { return minutes }
        guard let total = usage.totalWatts, let rate = usage.rate(total), rate > 0.5 else { return nil }
        return Int(Double(reading.percent) / rate * 60)
    }

    /// "4.2%/hr" on a MacBook, "3.1 W" on a Mac without a battery.
    func format(_ watts: Double) -> String {
        guard let rate = usage.rate(watts) else { return Format.watts(watts) }
        return Self.formatRate(rate)
    }

    static func formatRate(_ rate: Double) -> String {
        if rate < 0.05 { return "<0.1%/hr" }
        return String(format: rate < 10 ? "%.1f%%/hr" : "%.0f%%/hr", rate)
    }

    func setCountsAsAgent(_ name: String, _ counts: Bool) {
        let key = name.lowercased()
        if counts { customAgents.insert(key) } else { customAgents.remove(key) }
        UserDefaults.standard.set(customAgents.sorted(), forKey: SettingsKey.batteryCustomAgents)
    }

    /// Forgets the 24-hour history and the current session.
    func clearHistory() {
        history = []
        if let reading { startSession(reading) }
        save()
    }

    // MARK: - Battery level, sessions and history

    /// macOS says the battery level or the charger changed.
    private func powerSourceChanged() {
        guard !AppMode.isEqualizerOnly, let status = PowerSource.current() else { return }
        if let reading, reading.percent == status.percent, reading.onAC == status.onAC, reading.isCharging == status.isCharging {
            if reading.minutesRemaining != status.minutesRemaining { self.reading?.minutesRemaining = status.minutesRemaining }
            return
        }
        guard let fresh = BatteryReader.read() else { return }
        adopt(fresh)
    }

    /// Takes in a new battery reading, starting or ending a session when the charger changes.
    private func adopt(_ fresh: BatteryReading) {
        let old = reading
        guard old != fresh else { return }
        reading = fresh
        if let old, old.onAC != fresh.onAC {
            if fresh.onAC {
                session?.ended = Date()
            } else {
                startSession(fresh)
            }
            window = []
            // The reading in progress spans the change, so it mustn't count toward the session.
            lastSampleOnBattery = nil
            save()
        } else if !fresh.onAC, let current = session, current.ended == nil, fresh.percent > current.lastPercent + 1 {
            // The battery went up without a charger being seen: it was charged while the Mac
            // slept or Overdrive wasn't running. That's a fresh start.
            startSession(fresh)
            window = []
            lastSampleOnBattery = nil
        }
        if session?.ended == nil, !fresh.onAC {
            session?.lastPercent = fresh.percent
            session?.lastSeen = Date()
            if let full = fresh.fullChargeWattHours { session?.fullChargeWattHours = full }
        }
        if old?.percent != fresh.percent || old?.onAC != fresh.onAC {
            recordLevel(fresh)
            reschedule()
        }
    }

    private func startSession(_ battery: BatteryReading) {
        guard !battery.onAC else {
            session = nil
            return
        }
        session = BatterySession(
            started: Date(), startPercent: battery.percent, lastPercent: battery.percent, lastSeen: Date(),
            fullChargeWattHours: battery.fullChargeWattHours
        )
    }

    /// Picks up the saved session if the Mac has plainly been on battery the whole time.
    private func restoreSession(_ stored: BatterySession?, now: BatteryReading?) {
        guard let now else { return }
        guard var stored else {
            startSession(now)
            return
        }
        if now.onAC {
            if stored.ended == nil { stored.ended = stored.lastSeen }
            session = stored
        } else if stored.ended == nil, Date().timeIntervalSince(stored.lastSeen) < 12 * 3_600, now.percent <= stored.lastPercent + 1 {
            session = stored
        } else {
            startSession(now)
        }
    }

    private func accumulate(_ owners: [String: OwnerEnergy], totalJoules: Double?, seconds: Double, battery: BatteryReading?) {
        guard var session, session.ended == nil else { return }
        session.awakeSeconds += seconds
        var attributed = 0.0
        for (key, energy) in owners {
            attributed += energy.joules
            var entry = session.entries[key] ?? BatterySession.Entry(
                name: energy.owner.name, kind: energy.owner.kind, bundlePath: energy.owner.bundlePath, wattHours: 0
            )
            if entry.bundlePath == nil { entry.bundlePath = energy.owner.bundlePath }
            entry.wattHours += energy.joules / 3_600
            session.entries[key] = entry
        }
        if let totalJoules { session.systemWattHours += max(totalJoules - attributed, 0) / 3_600 }
        if let battery {
            session.lastPercent = battery.percent
            if let full = battery.fullChargeWattHours { session.fullChargeWattHours = full }
        }
        session.lastSeen = Date()
        self.session = session
    }

    private func recordLevel(_ battery: BatteryReading) {
        if let last = history.last, last.percent == battery.percent, last.plugged == battery.onAC,
           Date().timeIntervalSince(last.date) < 600 { return }
        appendHistory(BatteryHistoryPoint(date: Date(), percent: battery.percent, plugged: battery.onAC))
    }

    private func appendHistory(_ point: BatteryHistoryPoint) {
        var updated = history
        updated.append(point)
        if let first = updated.first, point.date.timeIntervalSince(first.date) > BatteryStore.historyLength {
            updated = BatteryStore.trimmed(updated)
        }
        history = updated
    }

    private func save() {
        lastSaved = Date()
        BatteryStore.save(BatteryStore.Contents(history: history, session: session))
    }

    // MARK: - Pause and quit

    /// Whether this row can be paused or quit. System pieces and Overdrive itself can't.
    func canControl(_ owner: OwnerUsage) -> Bool {
        switch owner.kind {
        case .agent:
            return true
        case .app:
            guard let path = owner.bundlePath else { return false }
            return !path.hasPrefix("/System/Library/") && path != Bundle.main.bundlePath
        case .process, .other:
            return false
        }
    }

    func isPaused(_ key: String) -> Bool { paused.contains { $0.id == key } }

    /// Freezes an app or agent for a minute. It uses no processor while frozen, then
    /// carries on where it left off.
    func pause(_ owner: OwnerUsage) {
        guard canControl(owner), !isPaused(owner.id) else { return }
        let sampler = self.sampler
        let key = owner.id
        let ownID = getpid()
        queue.async {
            let order = sampler.pauseOrder(for: key)?.filter { $0 > 1 && $0 != ownID }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let order else {
                        self?.show("\(owner.name) is running inside tmux or screen, which would wake it straight away. Pause it from there instead.")
                        return
                    }
                    self?.freeze(owner, processIDs: order)
                }
            }
        }
    }

    private func freeze(_ owner: OwnerUsage, processIDs: [pid_t]) {
        guard !isPaused(owner.id) else { return }
        let stopped = processIDs.filter { kill($0, SIGSTOP) == 0 }
        guard !stopped.isEmpty else {
            show("Couldn’t pause \(owner.name).")
            return
        }
        // A tiny separate process wakes them up again even if Overdrive quits or crashes.
        let watchdog = Process()
        watchdog.executableURL = URL(fileURLWithPath: "/bin/sh")
        let list = stopped.reversed().map { String($0) }.joined(separator: " ")
        watchdog.arguments = ["-c", "sleep \(Int(Self.pauseDuration) + 3); kill -CONT \(list)"]
        watchdog.standardInput = FileHandle.nullDevice
        watchdog.standardOutput = FileHandle.nullDevice
        watchdog.standardError = FileHandle.nullDevice
        try? watchdog.run()
        watchdogs[owner.id] = watchdog

        let key = owner.id
        let timer = Timer(timeInterval: Self.pauseDuration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.resume(key) }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        pauseTimers[key] = timer

        paused.append(PausedOwner(
            id: key, name: owner.name, bundlePath: owner.bundlePath, processIDs: stopped,
            until: Date().addingTimeInterval(Self.pauseDuration)
        ))
        rememberPaused()
    }

    func resume(_ key: String) {
        guard let index = paused.firstIndex(where: { $0.id == key }) else { return }
        let entry = paused.remove(at: index)
        for pid in entry.processIDs.reversed() { kill(pid, SIGCONT) }
        pauseTimers[key]?.invalidate()
        pauseTimers[key] = nil
        if let watchdog = watchdogs[key], watchdog.isRunning { watchdog.terminate() }
        watchdogs[key] = nil
        rememberPaused()
    }

    private func resumeAll() {
        for entry in paused { resume(entry.id) }
    }

    private func rememberPaused() {
        let all = paused.flatMap(\.processIDs).map { Int($0) }
        UserDefaults.standard.set(all, forKey: Self.pausedKey)
    }

    /// Quits an app the normal way, so it can ask to save. Command-line agents are asked
    /// to stop.
    func quit(_ owner: OwnerUsage) {
        guard canControl(owner) else { return }
        resume(owner.id)
        if let path = owner.bundlePath, let app = Self.runningApp(at: path) {
            if !app.terminate() { show("\(owner.name) didn’t quit.") }
            return
        }
        let sampler = self.sampler
        let key = owner.id
        let name = owner.name
        let ownID = getpid()
        queue.async {
            let processIDs = sampler.rootProcessIDs(ownedBy: key).filter { $0 > 1 && $0 != ownID }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    var asked = 0
                    for pid in processIDs {
                        if let app = NSRunningApplication(processIdentifier: pid) {
                            if app.activationPolicy == .regular, app.terminate() { asked += 1 }
                        } else if kill(pid, SIGTERM) == 0 {
                            asked += 1
                        }
                    }
                    if asked == 0 { self?.show("Couldn’t find \(name) to quit.") }
                }
            }
        }
    }

    private static func runningApp(at path: String) -> NSRunningApplication? {
        let wanted = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return NSWorkspace.shared.runningApplications.first { app in
            guard app.processIdentifier != getpid(), let url = app.bundleURL else { return false }
            return url.path == path || url.resolvingSymlinksInPath().path == wanted
        }
    }

    // MARK: - Low Power Mode

    func setLowPowerMode(_ on: Bool) {
        guard !isChangingLowPowerMode else { return }
        isChangingLowPowerMode = true
        Task {
            let changed = await Task.detached(priority: .userInitiated) { PowerModes.setLowPowerMode(on) }.value
            isChangingLowPowerMode = false
            isLowPowerMode = changed ? on : ProcessInfo.processInfo.isLowPowerModeEnabled
            if changed {
                // macOS takes a moment to report the new state.
                try? await Task.sleep(for: .seconds(1.5))
                isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        }
    }

    /// Adds or removes the rule that lets Low Power Mode switch without a password.
    func setSkipsPassword(_ skip: Bool) {
        Task {
            let done = await Task.detached(priority: .userInitiated) {
                skip ? PowerModes.installRule() : PowerModes.removeRule()
            }.value
            skipsPassword = PowerModes.skipsPassword
            if !done { show(skip ? "The password-free switch wasn’t set up." : "The rule wasn’t removed.") }
        }
    }

    private func show(_ text: String) {
        message = text
        messageTask?.cancel()
        messageTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.message = nil
        }
    }
}
