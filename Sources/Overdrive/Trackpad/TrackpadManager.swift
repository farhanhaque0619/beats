import AppKit
import ApplicationServices
import AudioToolbox
import CoreAudio
import EdgeGestures
import SwiftUI

enum TrackpadStatus: Equatable {
    case off, needsPermission, unavailable, noDevice, active
}

/// Trackpad edges and corners: settings, permission, devices and live state for the UI.
///
/// Listening is event-driven. MultitouchSupport only delivers frames while a finger is down,
/// the gesture engines only set timers while a gesture is in progress, and the pointer guard's
/// event tap exists only during a slide. With gestures off and no Trackpad view open, nothing
/// runs at all.
@MainActor
final class TrackpadManager: ObservableObject {
    @Published var settings: TrackpadSettings {
        didSet { if settings != oldValue { settingsChanged(from: oldValue) } }
    }
    @Published private(set) var hasAccessibility: Bool
    @Published private(set) var hasCompletedSetup: Bool
    /// The setup window is open.
    @Published var isShowingSetup = false {
        didSet { updatePermissionPolling() }
    }
    @Published private(set) var devices: [MultitouchDevice] = []

    // Live state
    @Published private(set) var liveTouches = LiveTouches()
    @Published private(set) var activeEdge: TrackpadEdge?
    @Published private(set) var flashedCorner: Corner?
    @Published private(set) var lastAction: String?
    /// Volume steps since launch; the setup's "try it" step watches this.
    @Published private(set) var volumeSteps = 0
    @Published private(set) var volume: Double?
    @Published private(set) var isMuted = false
    @Published private(set) var brightness: Double?
    @Published private(set) var keyboardLight: Double?
    @Published private(set) var shortcutNames: [String] = []

    let isSupported = MultitouchBridge.shared.isAvailable

    private let controller = GestureController()
    private let bridge = MultitouchBridge.shared
    private var isListening = false
    private var listeningIncludesMice = false
    private var viewers: [String: Bool] = [:]
    private var sessionActive = true
    private var watcher: MultitouchDeviceWatcher?
    private var restartTask: Task<Void, Never>?
    private var permissionTimer: Timer?
    private var flashTask: Task<Void, Never>?
    private var messageTask: Task<Void, Never>?
    private var levelsTask: Task<Void, Never>?
    private var volumeListener: (device: AudioObjectID, block: AudioObjectPropertyListenerBlock)?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: SettingsKey.trackpad),
           let saved = try? JSONDecoder().decode(TrackpadSettings.self, from: data) {
            settings = saved
        } else {
            settings = TrackpadSettings()
        }
        hasCompletedSetup = defaults.bool(forKey: SettingsKey.trackpadSetupDone)
        hasAccessibility = AXIsProcessTrusted()

        controller.onActivity = { [weak self] activity in
            Task { @MainActor in self?.apply(activity) }
        }
        controller.onLiveTouches = { [weak self] touches in
            Task { @MainActor in self?.liveTouches = touches }
        }
        controller.update(settings: settings)
        observeSystem()
        updateListening()
    }

    // MARK: - Status

    var status: TrackpadStatus {
        if !isSupported { return .unavailable }
        if !settings.isEnabled { return .off }
        if !hasAccessibility { return .needsPermission }
        if devices.isEmpty { return .noDevice }
        return .active
    }

    var statusTitle: String {
        switch status {
        case .off: "Off"
        case .needsPermission: "Needs permission"
        case .unavailable: "Not available"
        case .noDevice: "No trackpad found"
        case .active: "On"
        }
    }

    var statusDetail: String {
        switch status {
        case .off: "Edges and corners do nothing until you turn them on."
        case .needsPermission: "Overdrive needs Accessibility permission to press keys and hold the pointer still."
        case .unavailable: "This version of macOS doesn’t let apps read the trackpad’s raw touches."
        case .noDevice: "Connect a Magic Trackpad, or turn on Magic Mouse in the settings below."
        case .active:
            devices.count == 1 ? "Listening to your \(devices[0].name)." : "Listening to \(devices.count) touch surfaces."
        }
    }

    var statusColor: Color {
        switch status {
        case .active: .green
        case .off: .secondary
        case .needsPermission, .unavailable, .noDevice: .orange
        }
    }

    /// The trackpad drawn in the diagram: the first one connected, or a typical size.
    var surface: SurfaceSize {
        devices.first { $0.kind != .magicMouse }?.surface ?? .standard
    }

    var hasHaptics: Bool { devices.contains(where: \.hasActuator) }

    // MARK: - Turning on and off

    /// The master switch. Views open setup instead while `needsSetup` is true; setup turns
    /// gestures on at its end.
    func setEnabled(_ on: Bool) {
        settings.isEnabled = on
        if on, !hasAccessibility { requestAccessibility() }
    }

    var needsSetup: Bool { !hasCompletedSetup }

    func completeSetup() {
        hasCompletedSetup = true
        UserDefaults.standard.set(true, forKey: SettingsKey.trackpadSetupDone)
        settings.isEnabled = true
    }

    /// Turns gestures on for the setup's "try it" step without marking setup complete.
    func enableForTrial() {
        if !settings.isEnabled { settings.isEnabled = true }
    }

    /// Closing setup before the end leaves gestures off, as they were.
    func cancelSetup() {
        if !hasCompletedSetup { settings.isEnabled = false }
    }

    func apply(_ preset: CornerPreset) {
        preset.apply(to: &settings)
    }

    /// Every setting back to its default. Gestures stay on or off as they were.
    func resetToDefaults() {
        var fresh = TrackpadSettings()
        fresh.isEnabled = settings.isEnabled
        settings = fresh
    }

    // MARK: - Permission

    /// Asks macOS for Accessibility permission. The system's own prompt only ever appears once,
    /// so after that this opens the right page of System Settings instead.
    func requestAccessibility() {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: SettingsKey.trackpadPrompted) {
            defaults.set(true, forKey: SettingsKey.trackpadPrompted)
            hasAccessibility = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        } else {
            openAccessibilitySettings()
        }
        updatePermissionPolling()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func checkAccessibility() {
        let trusted = AXIsProcessTrusted()
        guard trusted != hasAccessibility else { return }
        hasAccessibility = trusted
        // Granted: start. Revoked while running: stop intercepting at once.
        updateListening()
    }

    /// macOS has no notification for being granted permission, so while Overdrive is waiting
    /// for it, it checks every second and a half. Nothing polls once permission is settled.
    private func updatePermissionPolling() {
        let waiting = !hasAccessibility && (settings.isEnabled || isShowingSetup)
        if waiting, permissionTimer == nil {
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.checkAccessibility() }
            }
        } else if !waiting {
            permissionTimer?.invalidate()
            permissionTimer = nil
        }
    }

    // MARK: - Viewing

    /// A view that shows levels (and, with `touches`, live finger positions) is on screen.
    func beginViewing(_ id: String, touches: Bool = false) {
        viewers[id] = touches
        checkAccessibility()
        refreshLevels()
        startVolumeListener()
        updateListening()
    }

    func endViewing(_ id: String) {
        viewers[id] = nil
        if viewers.isEmpty { stopVolumeListener() }
        updateListening()
    }

    func refreshLevels() {
        volume = SystemLevels.volume()
        isMuted = SystemLevels.isMuted()
        brightness = SystemLevels.brightness()
        keyboardLight = SystemLevels.keyboardLight()
    }

    func loadShortcutNames() {
        Task {
            let names = await SystemActions.shortcutNames()
            shortcutNames = names
        }
    }

    // MARK: - Listening

    private var wantsGestures: Bool {
        isSupported && settings.isEnabled && hasAccessibility && sessionActive
    }

    private func updateListening() {
        let wantsTouches = viewers.values.contains(true)
        let listen = isSupported && sessionActive && (wantsGestures || wantsTouches)
        if listen {
            if !isListening || listeningIncludesMice != settings.magicMouse { startDevices() }
        } else if isListening {
            isListening = false
            restartTask?.cancel()
            bridge.stop()
            devices = []
            controller.devicesChanged([])
            watcher?.stop()
        }
        controller.setActive(wantsGestures)
        controller.setWantsLiveTouches(wantsTouches)
        updatePermissionPolling()
    }

    private func startDevices() {
        let list = bridge.start(includeMice: settings.magicMouse)
        isListening = true
        listeningIncludesMice = settings.magicMouse
        devices = list
        controller.devicesChanged(list)
        if watcher == nil {
            watcher = MultitouchDeviceWatcher { [weak self] in
                MainActor.assumeIsolated { self?.scheduleRestart(after: 1) }
            }
        }
        watcher?.start()
    }

    /// Picks up connected and disconnected devices. Debounced: a Bluetooth trackpad can come
    /// and go several times while it pairs.
    private func scheduleRestart(after delay: TimeInterval) {
        restartTask?.cancel()
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.isListening else { return }
            self.startDevices()
        }
    }

    private func settingsChanged(from old: TrackpadSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: SettingsKey.trackpad)
        }
        controller.update(settings: settings)
        if old.isEnabled != settings.isEnabled || old.magicMouse != settings.magicMouse {
            updateListening()
        }
    }

    private func observeSystem() {
        let distributed = DistributedNotificationCenter.default()
        // Posted when the Accessibility list changes. TCC updates a moment later.
        observers.append((distributed, distributed.addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                self?.checkAccessibility()
            }
        }))

        let center = NotificationCenter.default
        observers.append((center, center.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkAccessibility() }
        }))

        let workspace = NSWorkspace.shared.notificationCenter
        // Devices can stop reporting after sleep; start them again.
        observers.append((workspace, workspace.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRestart(after: 1.5) }
        }))
        // Fast user switching: another user's session shouldn't drive this one's keys.
        observers.append((workspace, workspace.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sessionActive = false
                self?.updateListening()
            }
        }))
        observers.append((workspace, workspace.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sessionActive = true
                self?.updateListening()
            }
        }))
    }

    // MARK: - Activity

    private func apply(_ activity: GestureActivity) {
        switch activity {
        case .began(let edge):
            activeEdge = edge
        case .ended(let edge):
            if activeEdge == edge { activeEdge = nil }
        case .stepped(_, let control, let result):
            if control == .volume, result == .moved { volumeSteps += 1 }
            if result == .atLimit { show("\(control.title) is at its limit") }
            scheduleLevelsRefresh()
        case .swiped(let next):
            show(next ? "Next track" : "Previous track")
        case .fired(let corner, let binding):
            show(binding.title)
            flashedCorner = corner
            flashTask?.cancel()
            flashTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled else { return }
                self?.flashedCorner = nil
            }
        }
    }

    private func show(_ message: String) {
        lastAction = message
        messageTask?.cancel()
        messageTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.lastAction = nil
        }
    }

    private func scheduleLevelsRefresh() {
        guard levelsTask == nil else { return }
        levelsTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            self?.refreshLevels()
            self?.levelsTask = nil
        }
    }

    // MARK: - Volume changes from elsewhere

    private func startVolumeListener() {
        guard volumeListener == nil, let device = HAL.defaultOutputDeviceID() else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.scheduleLevelsRefresh() }
        }
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
            var address = HAL.address(selector, kAudioObjectPropertyScopeOutput)
            AudioObjectAddPropertyListenerBlock(device, &address, DispatchQueue.main, block)
        }
        volumeListener = (device, block)
    }

    private func stopVolumeListener() {
        guard let listener = volumeListener else { return }
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
            var address = HAL.address(selector, kAudioObjectPropertyScopeOutput)
            AudioObjectRemovePropertyListenerBlock(listener.device, &address, DispatchQueue.main, listener.block)
        }
        volumeListener = nil
    }
}
