import AppKit
import Combine
import CoreAudio
import Foundation

/// How large an audio buffer the equalizer uses. A larger one means the equalizer wakes up
/// half as often, which saves power, and adds about 20 milliseconds of delay.
enum AudioBufferPreference: String, CaseIterable, Identifiable {
    case automatic, lowestDelay, lowestPower

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .lowestDelay: "Lowest delay"
        case .lowestPower: "Lowest power"
        }
    }

    static var current: AudioBufferPreference {
        AudioBufferPreference(rawValue: UserDefaults.standard.string(forKey: SettingsKey.audioBuffer) ?? "") ?? .automatic
    }

    /// Frames to ask for with this main output, or nil for the device's own size.
    /// Bluetooth already adds far more delay than this, so Automatic saves power there.
    func frames(for main: OutputDevice) -> Int? {
        switch self {
        case .lowestDelay: nil
        case .lowestPower: 1_024
        case .automatic: main.isBluetooth ? 1_024 : nil
        }
    }
}

enum EngineStatus: Equatable {
    case idle
    case running(deviceName: String)
    /// Set up for this device, but resting because nothing is playing.
    case resting(deviceName: String)
    case failed(String)
    case unsupported
}

enum SettingsKey {
    static let limiter = "limiterEnabled"
    static let showInDock = "showInDock"
    static let showMenuBarIcon = "showMenuBarIcon"
    static let openWindowAtLaunch = "openWindowAtLaunch"
    static let autoCheckUpdates = "autoCheckUpdates"
    static let lastUpdateCheck = "lastUpdateCheck"
    static let dismissedPermissionNote = "hasDismissedPermissionNote"
    static let showSpectrum = "showSpectrum"
    static let extraOutputs = "extraOutputUIDs"
    static let outputDelays = "outputDelaysMs"
    static let userPresets = "userPresets.v1"
    static let appRules = "appRules.v1"
    static let outputRoles = "outputRoles"
    static let accentStyle = "accentStyle"
    static let menuBarStats = "menuBarStats"
    static let boostLevel = "displayBoostLevel"
    static let boostEnabled = "displayBoostEnabled"
    static let boostBatteryFloor = "displayBoostBatteryFloor"
    static let keepAwakeAllowsDisplaySleep = "keepAwakeAllowsDisplaySleep"
    static let restWhenQuiet = "eqRestsWhenQuiet"
    static let menuBarReadout = "menuBarReadout"
    static let batteryTracking = "batteryTracksInBackground"
    static let batteryTheme = "batteryTheme"
    static let batteryCustomAgents = "batteryCustomAgents"
    static let equalizerOnly = "equalizerOnly"
    static let startInEqualizerOnly = "startInEqualizerOnly"
    static let audioBuffer = "audioBufferPreference"
}

@MainActor
final class SoundModel: ObservableObject {
    /// Sidebar selection for the Multi-Output page.
    static let groupSelectionID = Page.multiOutput
    /// Sidebar selection for the App Sound page.
    static let appsSelectionID = Page.appSound
    static let maxGroupSize = EQProcessor.maxRoutes

    @Published private(set) var profiles: [DeviceProfile] = []
    @Published var selectedProfileID: String?
    @Published private(set) var currentOutput: OutputDevice?
    @Published private(set) var connectedDevices: [OutputDevice] = []
    @Published private(set) var engineStatus: EngineStatus = .idle

    /// Devices that play along with the Mac's sound output (by UID).
    @Published private(set) var extraOutputUIDs: [String] = []
    /// Sync delay per device UID, in milliseconds.
    @Published private(set) var outputDelays: [String: Double] = [:]
    /// While true (Hold to Compare), every device plays the original sound.
    @Published private(set) var isBypassed = false
    @Published private(set) var userPresets: [EQPreset] = []
    /// What each device plays in Multi-Output, by device UID.
    @Published private(set) var outputRoles: [String: SpeakerRole] = [:]
    /// Apps that use audio right now (or recently), playing apps first.
    @Published private(set) var audioApps: [AudioApp] = []
    /// Per-app volume and EQ choices, by app key.
    @Published private(set) var appRules: [String: AppRule] = [:]
    /// True while the EQ is set up for the current device but resting because nothing is
    /// playing. The audio stream is closed, so the Mac and the headphones can go idle.
    @Published private(set) var isResting = false
    /// Multi-Output is a service you switch on. It starts off every time Overdrive opens, and
    /// the devices you chose are remembered for when it's switched on again.
    @Published private(set) var isGroupEnabled = false
    /// App Sound is the same: off when Overdrive opens, with each app's settings remembered.
    /// While it's off, apps aren't scanned and no app gets its own tap.
    @Published private(set) var isAppSoundEnabled = false

    let engine = SystemEQEngine()
    private let storageKey = "profiles.v1"
    private var saveWork: DispatchWorkItem?
    private var pendingStop: Task<Void, Never>?
    private var quietTimer: Timer?
    private var quietSince: Date?
    /// Set when the device stayed busy after a rest, so resting isn't tried again until
    /// something has played.
    private var restBlocked = false
    private var restCheck: Task<Void, Never>?
    private var startRetry: Task<Void, Never>?
    private var lastStartFailure = Date.distantPast
    /// The devices the engine was resting on, to notice when the output changes meanwhile.
    private var restingDeviceUIDs: [String] = []
    /// A scan of the apps using sound, waiting to run.
    private var appScan: DispatchWorkItem?
    /// Devices that already tell us when something starts playing through them.
    private var soundWatchers: Set<AudioObjectID> = []

    init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            SettingsKey.limiter: true,
            SettingsKey.showInDock: true,
            SettingsKey.showMenuBarIcon: true,
            SettingsKey.openWindowAtLaunch: true,
            SettingsKey.autoCheckUpdates: true,
            SettingsKey.showSpectrum: true,
            SettingsKey.restWhenQuiet: true,
            SettingsKey.batteryTracking: true,
        ])

        profiles = Self.loadProfiles(key: storageKey)
        extraOutputUIDs = defaults.stringArray(forKey: SettingsKey.extraOutputs) ?? []
        outputDelays = (defaults.dictionary(forKey: SettingsKey.outputDelays) as? [String: Double]) ?? [:]
        if let data = defaults.data(forKey: SettingsKey.appRules),
           let rules = try? JSONDecoder().decode([String: AppRule].self, from: data) {
            appRules = rules
        }
        if let roles = defaults.dictionary(forKey: SettingsKey.outputRoles) as? [String: String] {
            outputRoles = roles.compactMapValues(SpeakerRole.init(rawValue:))
        }
        if let data = defaults.data(forKey: SettingsKey.userPresets),
           let presets = try? JSONDecoder().decode([EQPreset].self, from: data) {
            userPresets = presets
        }
        selectedProfileID = Page.overview

        HAL.observeSystem(kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in
            Task { @MainActor in self?.outputDidChange() }
        }
        // Browsers start and stop audio clients all the time, so changes are gathered up and
        // the apps are scanned once things settle.
        HAL.observeSystem(kAudioHardwarePropertyProcessObjectList) { [weak self] in
            Task { @MainActor in self?.scheduleAppScan() }
        }
        HAL.observeSystem(kAudioHardwarePropertyDevices) { [weak self] in
            Task { @MainActor in self?.devicesDidChange() }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.engine.stop() }
        }

        outputDidChange()
    }

    // MARK: - Queries

    /// The profile used for whatever the Mac is playing through right now.
    var activeProfile: DeviceProfile? {
        guard let currentOutput else { return nil }
        return profiles.first { $0.id == profileID(for: currentOutput) }
    }

    /// Tuned devices (Beats, AirPods, Marshall) that have connected to this Mac at least once.
    var knownProfiles: [DeviceProfile] {
        profiles.filter { $0.kind != .other && ($0.hasBeenSeen || isConnected($0)) }
    }

    /// Other outputs that are plugged in or paired right now.
    var connectedOtherProfiles: [DeviceProfile] {
        profiles.filter { $0.kind == .other && (isConnected($0) || isCurrentOutput($0)) }
    }

    /// Other outputs that aren't connected but have custom settings worth keeping.
    var savedOtherProfiles: [DeviceProfile] {
        profiles.filter { $0.kind == .other && !isConnected($0) && !isCurrentOutput($0) && !$0.isFlat }
    }

    var limiterEnabled: Bool { UserDefaults.standard.bool(forKey: SettingsKey.limiter) }

    /// Whether the equalizer closes its audio stream while nothing is playing.
    var restsWhenQuiet: Bool { UserDefaults.standard.bool(forKey: SettingsKey.restWhenQuiet) }

    func profile(id: String?) -> DeviceProfile? {
        profiles.first { $0.id == id }
    }

    func profile(for device: OutputDevice) -> DeviceProfile? {
        profile(id: profileID(for: device))
    }

    func isCurrentOutput(_ profile: DeviceProfile) -> Bool {
        activeProfile?.id == profile.id
    }

    func isConnected(_ profile: DeviceProfile) -> Bool {
        device(for: profile) != nil
    }

    func device(for profile: DeviceProfile) -> OutputDevice? {
        connectedDevices.first { profileID(for: $0) == profile.id }
    }

    /// True while the device is part of what the Mac is playing through.
    func isPlaying(_ profile: DeviceProfile) -> Bool {
        activeGroup.contains { profileID(for: $0) == profile.id }
    }

    func isProcessing(_ profile: DeviceProfile) -> Bool {
        isPlaying(profile) && engine.isRunning && shouldProcess(profile) && !isBypassed
    }

    /// The meter/route index for a profile's device in the running engine.
    func route(for profile: DeviceProfile) -> Int? {
        engine.routes.firstIndex { route in
            connectedDevices.first { $0.uid == route.deviceUID }.map { profileID(for: $0) } == profile.id
        }
    }

    func route(for device: OutputDevice) -> Int? {
        engine.routes.firstIndex { $0.deviceUID == device.uid }
    }

    // MARK: - Presets

    func presets(for profile: DeviceProfile) -> [EQPreset] {
        profile.presets + userPresets
    }

    @discardableResult
    func saveUserPreset(named rawName: String, from id: String) -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let profile = profile(id: id) else { return false }
        let taken = Set((profile.presets + userPresets).map { $0.name.lowercased() })
        guard !taken.contains(name.lowercased()), name != "Custom" else { return false }
        userPresets.append(EQPreset(name: name, gains: profile.gains, bassBoost: profile.bassBoost, isCustom: true))
        saveUserPresets()
        update(id) { $0.presetName = name }
        return true
    }

    func deleteUserPreset(_ preset: EQPreset) {
        userPresets.removeAll { $0.name == preset.name }
        saveUserPresets()
        for profile in profiles where profile.presetName == preset.name {
            update(profile.id) { $0.presetName = "Custom" }
        }
    }

    // MARK: - Editing

    func update(_ id: String, _ change: (inout DeviceProfile) -> Void) {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        change(&profiles[index])
        scheduleSave()
        if isPlaying(profiles[index]) { applyEngineState() }
    }

    func setGain(_ gain: Double, band: Int, for id: String) {
        update(id) { profile in
            profile.gains[band] = (gain * 10).rounded() / 10
            profile.presetName = "Custom"
        }
    }

    func apply(_ preset: EQPreset, to id: String) {
        update(id) { $0.apply(preset) }
    }

    func reset(_ id: String) {
        update(id) { profile in
            let fresh = profile.kind == .other
                ? DeviceProfile.other(uid: "", name: profile.displayName)
                : DeviceProfile.standard(for: profile.kind)
            profile.gains = fresh.gains
            profile.bassBoost = 0
            profile.preampDB = 0
            profile.preventsClipping = true
            profile.presetName = fresh.presetName
        }
    }

    func resetAllDevices() {
        for id in profiles.map(\.id) { reset(id) }
    }

    /// Keyboard shortcut: EQ on/off for whatever is playing.
    func toggleActiveEQ() {
        guard let id = activeProfile?.id else { return }
        update(id) { $0.isEnabled.toggle() }
    }

    /// Keyboard shortcut: nudge Bass Boost on whatever is playing.
    func nudgeBassBoost(by step: Double) {
        guard let id = activeProfile?.id else { return }
        update(id) { profile in
            profile.bassBoost = min(max(profile.bassBoost + step, EQBands.bassBoostRange.lowerBound), EQBands.bassBoostRange.upperBound)
            if !profile.isEnabled { profile.isEnabled = true }
        }
    }

    /// Removes settings for devices that aren't connected (the three tuned devices stay).
    func forgetDisconnectedDevices() {
        profiles.removeAll { $0.kind == .other && !isConnected($0) && !isCurrentOutput($0) }
        if let selected = selectedProfileID, !Page.all.contains(selected), profile(id: selected) == nil {
            selectedProfileID = activeProfile?.id ?? profiles.first?.id
        }
        scheduleSave()
    }

    func forget(_ id: String) {
        guard let profile = profile(id: id), profile.kind == .other, !isConnected(profile) else { return }
        profiles.removeAll { $0.id == id }
        if selectedProfileID == id { selectedProfileID = activeProfile?.id ?? profiles.first?.id }
        scheduleSave()
    }

    /// Hold to Compare: play the original sound while `bypassed` is true.
    func setBypass(_ bypassed: Bool) {
        guard isBypassed != bypassed else { return }
        isBypassed = bypassed
        pushSettings()
    }

    /// Switches the Mac's sound output to this device.
    func playThrough(_ profile: DeviceProfile) {
        guard let device = device(for: profile) else { return }
        playThrough(device)
    }

    func playThrough(_ device: OutputDevice) {
        HAL.setDefaultOutputDevice(device.id)
    }

    func retry() {
        applyEngineState(forceRestart: true)
    }

    /// Re-sends settings to the audio thread after a global setting changes.
    func settingsDidChange() {
        pushSettings()
    }

    /// Call after "Rest while nothing is playing" is switched on or off.
    func restPreferenceChanged() {
        if restsWhenQuiet {
            if engine.isRunning { startQuietWatch() }
        } else {
            stopQuietWatch()
            wake()
        }
    }

    // MARK: - Multi-Output

    /// Everything the Mac is playing through: the sound output first, then any extras.
    var activeGroup: [OutputDevice] {
        guard let currentOutput else { return [] }
        guard isGroupEnabled else { return [currentOutput] }
        let extras = extraOutputUIDs.compactMap { uid in
            connectedDevices.first { $0.uid == uid && $0.uid != currentOutput.uid }
        }
        return Array(([currentOutput] + extras).prefix(Self.maxGroupSize))
    }

    var isGroupActive: Bool { activeGroup.count > 1 }

    func isInGroup(_ device: OutputDevice) -> Bool {
        device.uid == currentOutput?.uid || (isGroupEnabled && extraOutputUIDs.contains(device.uid))
    }

    /// Devices chosen for Multi-Output and connected now, whether or not it's switched on.
    var chosenExtraCount: Int {
        extraOutputUIDs.filter { uid in uid != currentOutput?.uid && connectedDevices.contains { $0.uid == uid } }.count
    }

    /// Switches Multi-Output on, playing on the devices chosen last time, or off.
    func setGroupEnabled(_ on: Bool) {
        guard on != isGroupEnabled else { return }
        isGroupEnabled = on
        if on, chosenExtraCount > 0, extraOutputUIDs.contains(where: { outputDelays[$0] == nil }) { autoSync(save: true) }
        applyEngineState()
    }

    func canAddToGroup(_ device: OutputDevice) -> Bool {
        isInGroup(device) || activeGroup.count < Self.maxGroupSize
    }

    /// Adds or removes a device from Multi-Output. The sound output itself always plays.
    /// Adding a device switches Multi-Output on.
    func toggleGroupMember(_ device: OutputDevice) {
        guard device.uid != currentOutput?.uid else { return }
        if !isGroupEnabled {
            isGroupEnabled = true
            if !extraOutputUIDs.contains(device.uid) {
                guard activeGroup.count < Self.maxGroupSize else { return applyEngineState() }
                extraOutputUIDs.append(device.uid)
            }
            if outputDelays[device.uid] == nil { autoSync(save: false) }
            saveGroup()
            applyEngineState()
            return
        }
        if let index = extraOutputUIDs.firstIndex(of: device.uid) {
            extraOutputUIDs.remove(at: index)
        } else {
            guard activeGroup.count < Self.maxGroupSize else { return }
            extraOutputUIDs.append(device.uid)
            if outputDelays[device.uid] == nil { autoSync(save: false) }
        }
        saveGroup()
        applyEngineState()
    }

    /// Switches Multi-Output off. The chosen devices are kept for next time.
    func stopGroup() {
        setGroupEnabled(false)
    }

    func delay(for device: OutputDevice) -> Double {
        outputDelays[device.uid] ?? 0
    }

    func setDelay(_ milliseconds: Double, for device: OutputDevice) {
        outputDelays[device.uid] = (milliseconds).rounded()
        saveGroup()
        pushSettings()
    }

    /// Delays the faster devices so every device plays in time with the slowest one,
    /// using the latency each driver reports (Bluetooth includes its codec delay).
    func autoSync(save: Bool = true) {
        let members = currentOutput.map { [$0] } ?? []
        let devices = members + extraOutputUIDs.compactMap { uid in connectedDevices.first { $0.uid == uid } }
        guard !devices.isEmpty else { return }
        let latencies = devices.map { ($0.uid, HAL.outputLatency($0.id)) }
        let slowest = latencies.map(\.1).max() ?? 0
        for (uid, latency) in latencies {
            outputDelays[uid] = ((slowest - latency) * 1000).rounded()
        }
        if save { saveGroup() }
        pushSettings()
    }

    // MARK: - Speaker roles

    func role(for device: OutputDevice) -> SpeakerRole {
        outputRoles[device.uid] ?? .full
    }

    func setRole(_ role: SpeakerRole, for device: OutputDevice) {
        outputRoles[device.uid] = role == .full ? nil : role
        saveRoles()
        pushSettings()
    }

    /// The built-in (laptop) speakers in the group, which suit the Vocals role.
    var builtInGroupMembers: [OutputDevice] {
        activeGroup.filter { $0.transportType == kAudioDeviceTransportTypeBuiltIn }
    }

    /// Laptop speakers take the vocals; every other device takes the music and bass.
    func smartSplit() {
        let builtIn = Set(builtInGroupMembers.map(\.uid))
        guard !builtIn.isEmpty, isGroupActive else { return }
        for device in activeGroup {
            outputRoles[device.uid] = builtIn.contains(device.uid) ? .vocals : .music
        }
        saveRoles()
        pushSettings()
    }

    func resetRoles() {
        for device in activeGroup { outputRoles[device.uid] = nil }
        saveRoles()
        pushSettings()
    }

    // MARK: - Per-app sound

    func rule(for app: AudioApp) -> AppRule {
        appRules[app.id] ?? AppRule(name: app.name)
    }

    /// Switches App Sound on (scanning which apps use sound and applying their settings) or off.
    func setAppSoundEnabled(_ on: Bool) {
        guard on != isAppSoundEnabled else { return }
        isAppSoundEnabled = on
        if on {
            refreshApps()
        } else {
            appScan?.cancel()
            appScan = nil
        }
        applyEngineState()
    }

    /// Apps with saved settings, whether or not App Sound is on.
    var customisedAppCount: Int { appRules.values.filter { !$0.isDefault }.count }

    func setVolume(_ volume: Double, for app: AudioApp) {
        var rule = rule(for: app)
        rule.volume = min(max(volume, 0), 1)
        storeRule(rule, for: app)
    }

    func setUsesEQ(_ useEQ: Bool, for app: AudioApp) {
        var rule = rule(for: app)
        rule.useEQ = useEQ
        storeRule(rule, for: app)
    }

    func resetRule(for key: String) {
        appRules[key] = nil
        saveRules()
        applyEngineState()
    }

    /// Rules for apps that aren't running right now, so they can still be reset.
    var savedRulesForClosedApps: [(key: String, rule: AppRule)] {
        appRules.filter { key, rule in !rule.isDefault && !audioApps.contains { $0.id == key } }
            .map { (key: $0.key, rule: $0.value) }
            .sorted { $0.rule.name < $1.rule.name }
    }

    private func scheduleAppScan() {
        if isResting, HAL.isAnyOtherProcessPlaying() { wake() }
        // Nothing needs the list of apps while App Sound is off.
        guard isAppSoundEnabled else { return }
        appScan?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.refreshApps() }
        }
        appScan = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75, execute: work)
    }

    /// Call after the audio buffer setting changes.
    func audioBufferPreferenceChanged() {
        if engine.isRunning { applyEngineState(forceRestart: true) }
    }

    func refreshApps() {
        appScan?.cancel()
        appScan = nil
        if isResting, HAL.isAnyOtherProcessPlaying() { wake() }
        let apps = AudioAppScanner.scan()
        guard apps != audioApps else { return }
        audioApps = apps
        // A customised app may have started or stopped a process.
        if engine.runningAppTaps != activeAppTaps { applyEngineState() }
    }

    private func storeRule(_ rule: AppRule, for app: AudioApp) {
        appRules[app.id] = rule.isDefault ? nil : rule
        saveRules()
        if !isAppSoundEnabled { isAppSoundEnabled = true }
        applyEngineState()
    }

    /// Apps that need their own tap: customised and currently known to Core Audio.
    private var activeAppTaps: [SystemEQEngine.AppTap] {
        guard isAppSoundEnabled else { return [] }
        let taps = appRules.compactMap { key, rule -> SystemEQEngine.AppTap? in
            guard !rule.isDefault,
                  let app = audioApps.first(where: { $0.id == key }),
                  !app.processObjects.isEmpty else { return nil }
            return SystemEQEngine.AppTap(key: key, processes: app.processObjects.sorted())
        }
        return Array(taps.sorted { $0.key < $1.key }.prefix(EQProcessor.maxSources - 1))
    }

    // MARK: - Devices

    private func profileID(for device: OutputDevice) -> String {
        let kind = DeviceKind.detect(deviceName: device.name)
        return kind == .other ? "device:" + device.uid : kind.rawValue
    }

    private func refreshDevices() {
        connectedDevices = HAL.outputDevices()
        soundWatchers.formIntersection(HAL.allDeviceIDs())
        var changed = false
        for device in connectedDevices {
            if let index = profiles.firstIndex(where: { $0.id == profileID(for: device) }) {
                if profiles[index].seen == false {
                    profiles[index].seen = true
                    changed = true
                }
            } else {
                profiles.append(.other(uid: device.uid, name: device.name, transportType: device.transportType))
                changed = true
            }
        }
        if changed { scheduleSave() }
    }

    private func outputDidChange() {
        currentOutput = HAL.defaultOutputDevice()
        refreshDevices()
        applyEngineState()
    }

    private func devicesDidChange() {
        refreshDevices()
        // A device in the group may have come or gone.
        applyEngineState()
    }

    // MARK: - Engine

    private func shouldProcess(_ profile: DeviceProfile) -> Bool {
        profile.isEnabled && !profile.isFlat
    }

    /// Starts, restarts, or stops the engine to match what should be playing. Cheap to call
    /// repeatedly: when nothing changed it only refreshes the filter settings.
    private func applyEngineState(attempt: Int = 0, forceRestart: Bool = false) {
        guard SystemEQEngine.isSupported else {
            engineStatus = .unsupported
            return
        }
        let group = activeGroup
        let appTaps = activeAppTaps
        let needsEngine = group.count > 1 || (activeProfile.map(shouldProcess) ?? false) || !appTaps.isEmpty
        pendingStop?.cancel()
        pendingStop = nil
        guard needsEngine, let primary = group.first else {
            endRest()
            stopQuietWatch()
            startRetry?.cancel()
            if engine.isRunning, engine.runningDeviceUIDs == group.map(\.uid) {
                // Same device, EQ just went flat or off: pass audio through for a moment
                // before stopping, so dragging a band through 0 dB doesn't restart the engine.
                pushSettings()
                pendingStop = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(1.5))
                    guard let self, !Task.isCancelled else { return }
                    self.engine.stop()
                    self.engineStatus = .idle
                }
            } else {
                if engine.isRunning { engine.stop() }
                engineStatus = .idle
            }
            return
        }
        let statusName = group.count > 1 ? "\(group.count) devices" : (activeProfile?.displayName ?? primary.name)

        if isResting {
            // Nothing was playing when the engine went to rest, and the output device says
            // when that changes. So stay asleep unless resting no longer applies.
            if restsWhenQuiet, !forceRestart, !hasQuietenedApp {
                engineStatus = .resting(deviceName: statusName)
                // Every time, because a device that reconnects comes back as a new object.
                watchForSound(on: group)
                let uids = group.map(\.uid)
                if uids != restingDeviceUIDs {
                    // A different output: make sure nothing is already using it.
                    restingDeviceUIDs = uids
                    confirmQuiet(checkingAfter: [0.1, 3])
                }
                return
            }
            endRest()
        }

        let bufferFrames = AudioBufferPreference.current.frames(for: primary)
        if !forceRestart, engine.isRunning, engine.runningDeviceUIDs == group.map(\.uid), engine.runningAppTaps == appTaps,
           engine.requestedBufferFrames == bufferFrames {
            pushSettings()
            engineStatus = .running(deviceName: statusName)
            startQuietWatch()
            return
        }

        do {
            pushSettings()
            try engine.start(on: group, appTaps: appTaps, bufferFrames: bufferFrames)
            pushSettings() // routes and the real sample rate are known now
            engineStatus = .running(deviceName: statusName)
            startRetry?.cancel()
            startQuietWatch()
        } catch {
            engineStatus = .failed(error.localizedDescription)
            lastStartFailure = Date()
            stopQuietWatch()
            // Hear about it the next time something plays, and try again then.
            watchForSound(on: group)
            // A device that has only just connected or started playing can need a moment,
            // so try a few times quickly, then keep trying slowly while something is playing.
            startRetry?.cancel()
            guard attempt < 12 else { return }
            let delay: Double = attempt < 3 ? Double(attempt + 1) : 15
            startRetry = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, self.currentOutput == primary, !self.engine.isRunning, !self.isResting,
                      case .failed = self.engineStatus else { return }
                guard attempt < 3 || HAL.isAnyOtherProcessPlaying() else { return }
                self.applyEngineState(attempt: attempt + 1)
            }
        }
    }

    /// True while an app that has been turned down or muted is around. Its volume only
    /// applies while the engine is running, so the engine doesn't rest.
    private var hasQuietenedApp: Bool {
        activeAppTaps.contains { tap in (appRules[tap.key]?.volume ?? 1) < 0.995 }
    }

    // MARK: - Resting while nothing plays

    // A running audio stream keeps the sound hardware powered, keeps Bluetooth headphones
    // streaming silence and stops the Mac from going to sleep by itself. So while no app is
    // playing anything the engine closes its stream, and opens it again the moment the
    // output device reports that something started.

    private func startQuietWatch() {
        guard restsWhenQuiet else {
            stopQuietWatch()
            return
        }
        guard quietTimer == nil else { return }
        quietSince = nil
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkForQuiet() }
        }
        timer.tolerance = 3
        RunLoop.main.add(timer, forMode: .common)
        quietTimer = timer
    }

    private func stopQuietWatch() {
        quietTimer?.invalidate()
        quietTimer = nil
        quietSince = nil
    }

    /// Runs every ten seconds while the engine is on. After about half a minute with no app
    /// playing, the engine rests.
    private func checkForQuiet() {
        guard engine.isRunning, restsWhenQuiet else {
            stopQuietWatch()
            return
        }
        if HAL.isAnyOtherProcessPlaying() {
            quietSince = nil
            restBlocked = false
            return
        }
        guard !restBlocked, !hasQuietenedApp else { return }
        guard let quietSince else {
            self.quietSince = Date()
            return
        }
        if Date().timeIntervalSince(quietSince) >= 20 { rest() }
    }

    private func rest() {
        let group = activeGroup
        guard engine.isRunning, let primary = group.first else { return }
        stopQuietWatch()
        engine.stop()
        isResting = true
        let statusName = group.count > 1 ? "\(group.count) devices" : (activeProfile?.displayName ?? primary.name)
        engineStatus = .resting(deviceName: statusName)
        restingDeviceUIDs = group.map(\.uid)
        watchForSound(on: group)
        confirmQuiet(checkingAfter: [3])
    }

    /// Opens the audio stream again after a rest.
    private func wake() {
        guard isResting else { return }
        endRest()
        applyEngineState()
    }

    private func endRest() {
        restCheck?.cancel()
        restCheck = nil
        restingDeviceUIDs = []
        isResting = false
    }

    private func watchForSound(on devices: [OutputDevice]) {
        for device in devices where !soundWatchers.contains(device.id) {
            let watching = HAL.observe(device.id, kAudioDevicePropertyDeviceIsRunningSomewhere) { [weak self] in
                Task { @MainActor in self?.deviceActivityChanged() }
            }
            if watching { soundWatchers.insert(device.id) }
        }
    }

    /// The output device started or stopped somewhere on the Mac.
    private func deviceActivityChanged() {
        if case .failed = engineStatus, !isResting {
            // The last start failed. If something is playing now it's worth another go, but
            // not straight away: a failed start can itself make the device report a change.
            guard Date().timeIntervalSince(lastStartFailure) > 5 else { return }
            if HAL.isAnyOtherProcessPlaying() {
                applyEngineState()
                return
            }
            // An app can take a moment to show as playing after the device starts.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(0.6))
                guard let self, !self.isResting, !self.engine.isRunning, case .failed = self.engineStatus,
                      Date().timeIntervalSince(self.lastStartFailure) > 5, HAL.isAnyOtherProcessPlaying() else { return }
                self.applyEngineState()
            }
            return
        }
        guard isResting else { return }
        if HAL.isAnyOtherProcessPlaying() {
            wake()
        } else {
            confirmQuiet(checkingAfter: [0.3, 0.7, 2])
        }
    }

    /// Looks again after each delay. If an app turns out to be playing, the engine wakes. If
    /// none is but the device is still running at the end, something we can't see is using it,
    /// so the engine wakes and stays on until an app has played and stopped again.
    private func confirmQuiet(checkingAfter delays: [Double]) {
        restCheck?.cancel()
        restCheck = Task { @MainActor [weak self] in
            for delay in delays {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, self.isResting else { return }
                if HAL.isAnyOtherProcessPlaying() {
                    self.wake()
                    return
                }
            }
            guard let self, !Task.isCancelled, self.isResting,
                  let primary = self.activeGroup.first, HAL.isRunningSomewhere(primary.id) else { return }
            self.restBlocked = true
            self.wake()
        }
    }

    private func pushSettings() {
        let rate = engine.sampleRate
        let grouped = engine.routes.count > 1

        func settings(for profile: DeviceProfile?) -> (filters: [Biquad], gain: Double) {
            guard let profile, shouldProcess(profile), !isBypassed else { return ([], 1) }
            return (profile.filters(sampleRate: rate), pow(10, profile.effectivePreampDB / 20))
        }

        var routes: [EQProcessor.Route] = []
        if engine.isRunning, !engine.routes.isEmpty {
            for route in engine.routes {
                let device = connectedDevices.first { $0.uid == route.deviceUID }
                let eq = settings(for: device.flatMap(profile(for:)))
                let delayMs = grouped ? (outputDelays[route.deviceUID] ?? 0) : 0
                let role = grouped ? (outputRoles[route.deviceUID] ?? .full) : .full
                routes.append(EQProcessor.Route(
                    firstBuffer: route.firstBuffer,
                    bufferCount: route.bufferCount,
                    filters: role.filters(sampleRate: rate) + eq.filters,
                    gain: eq.gain,
                    delayFrames: Int(delayMs / 1000 * rate),
                    mixMode: role.mixMode,
                    centerReduction: role.centerReduction,
                    centerFilters: role.centerFilters(sampleRate: rate)
                ))
            }
        } else {
            let eq = settings(for: activeProfile)
            routes = [EQProcessor.Route(firstBuffer: 0, bufferCount: 64, filters: eq.filters, gain: eq.gain, delayFrames: 0)]
        }
        let sources = engine.sourceKeys.map { key -> EQProcessor.Source in
            guard let key, let rule = appRules[key] else { return EQProcessor.Source(gain: 1, useEQ: true) }
            return EQProcessor.Source(gain: rule.volume, useEQ: rule.useEQ)
        }
        engine.processor.update(routes: routes, sources: sources, limiter: limiterEnabled, sampleRate: rate)
    }

    // MARK: - Persistence

    private func scheduleSave() {
        saveWork?.cancel()
        let snapshot = profiles
        let key = storageKey
        let work = DispatchWorkItem {
            if let data = try? JSONEncoder().encode(snapshot) {
                UserDefaults.standard.set(data, forKey: key)
            }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func saveRoles() {
        UserDefaults.standard.set(outputRoles.mapValues(\.rawValue), forKey: SettingsKey.outputRoles)
    }

    private func saveRules() {
        if let data = try? JSONEncoder().encode(appRules) {
            UserDefaults.standard.set(data, forKey: SettingsKey.appRules)
        }
    }

    private func saveGroup() {
        UserDefaults.standard.set(extraOutputUIDs, forKey: SettingsKey.extraOutputs)
        UserDefaults.standard.set(outputDelays, forKey: SettingsKey.outputDelays)
    }

    private func saveUserPresets() {
        if let data = try? JSONEncoder().encode(userPresets) {
            UserDefaults.standard.set(data, forKey: SettingsKey.userPresets)
        }
    }

    private static func loadProfiles(key: String) -> [DeviceProfile] {
        var stored: [DeviceProfile] = []
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([DeviceProfile].self, from: data) {
            stored = decoded.filter { $0.gains.count == EQBands.frequencies.count }
        }
        let known = [DeviceKind.beatsStudioPro, .airPodsPro2, .marshallActon3].map { kind in
            stored.first { $0.id == kind.rawValue } ?? .standard(for: kind)
        }
        // Version 1.0 saved other devices switched off and without an icon.
        let others = stored.filter { $0.kind == .other }.map { profile -> DeviceProfile in
            var profile = profile
            if profile.iconName == nil {
                profile.iconName = DeviceKind.symbol(forName: profile.displayName, transportType: 0)
                if profile.isFlat { profile.isEnabled = true }
            }
            return profile
        }
        return known + others
    }
}
