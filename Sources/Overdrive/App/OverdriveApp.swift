import AppKit
import SwiftUI

@main
struct OverdriveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = SoundModel()
    @StateObject private var updater = UpdateChecker()
    @StateObject private var battery = BatteryMonitor()
    @StateObject private var displays = DisplayManager()
    @StateObject private var monitor = SystemMonitor()
    @StateObject private var tools = ToolsManager()
    @StateObject private var usage = BatteryUsage()
    @AppStorage(SettingsKey.showMenuBarIcon) private var showMenuBarIcon = true

    init() {
        // An update from Bassline 1.x lands as Bassline.app; rename and relaunch first.
        if LegacyMigration.runIfNeeded() { exit(0) }
        // Version 2.0 had a single switch for the CPU and temperature readout.
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            SettingsKey.batteryTracking: true,
            SettingsKey.restWhenQuiet: true,
            SettingsKey.startInEqualizerOnly: true,
        ])
        // Overdrive opens with only the equalizer running. Readings start when you ask.
        if defaults.bool(forKey: SettingsKey.startInEqualizerOnly) {
            defaults.set(true, forKey: SettingsKey.equalizerOnly)
        }
        if defaults.object(forKey: SettingsKey.menuBarReadout) == nil, defaults.bool(forKey: SettingsKey.menuBarStats) {
            defaults.set(MenuBarReadout.system.rawValue, forKey: SettingsKey.menuBarReadout)
        }
    }

    var body: some Scene {
        Window("Overdrive", id: "main") {
            ContentView()
                .environmentObjects(model, updater, battery, displays, monitor, tools)
                .environmentObject(usage)
                .frame(minWidth: 940, minHeight: 700)
                .task {
                    updater.checkIfDue()
                    appDelegate.displays = displays
                }
        }
        .defaultSize(width: 1080, height: 820)
        .windowToolbarStyle(.unified)
        .commands { OverdriveCommands(model: model, displays: displays, tools: tools, usage: usage) }

        Settings {
            SettingsView()
                .environmentObjects(model, updater, battery, displays, monitor, tools)
                .environmentObject(usage)
        }

        MenuBarExtra(isInserted: $showMenuBarIcon) {
            MenuBarPanel()
                .environmentObjects(model, updater, battery, displays, monitor, tools)
                .environmentObject(usage)
                .task {
                    updater.checkIfDue()
                    appDelegate.displays = displays
                }
        } label: {
            MenuBarLabel()
                .environmentObject(monitor)
                .environmentObject(usage)
        }
        .menuBarExtraStyle(.window)
    }
}

extension View {
    func environmentObjects(
        _ model: SoundModel, _ updater: UpdateChecker, _ battery: BatteryMonitor,
        _ displays: DisplayManager, _ monitor: SystemMonitor, _ tools: ToolsManager
    ) -> some View {
        environmentObject(model)
            .environmentObject(updater)
            .environmentObject(battery)
            .environmentObject(displays)
            .environmentObject(monitor)
            .environmentObject(tools)
    }
}

/// What the menu bar item shows next to (or instead of) Overdrive's icon.
enum MenuBarReadout: String, CaseIterable, Identifiable {
    case icon, system, battery

    var id: String { rawValue }

    var title: String {
        switch self {
        case .icon: "Icon only"
        case .system: "CPU and temperature"
        case .battery: "Battery use"
        }
    }
}

/// The menu bar item: the icon alone, or a small live readout.
///
/// Each readout is its own view, so the plain icon doesn't redraw when readings change,
/// and nothing is measured for a readout that isn't showing.
struct MenuBarLabel: View {
    @AppStorage(SettingsKey.menuBarReadout) private var readoutName = MenuBarReadout.icon.rawValue
    @AppStorage(SettingsKey.equalizerOnly) private var equalizerOnly = false

    var body: some View {
        let readout: MenuBarReadout = equalizerOnly ? .icon : (MenuBarReadout(rawValue: readoutName) ?? .icon)
        switch readout {
        case .icon: Image(systemName: "slider.vertical.3")
        case .system: SystemReadout()
        case .battery: BatteryReadout()
        }
    }
}

private struct SystemReadout: View {
    @EnvironmentObject private var monitor: SystemMonitor

    var body: some View {
        let s = monitor.snapshot
        HStack(spacing: 4) {
            Image(systemName: "gauge.with.dots.needle.50percent")
            Text(text(s)).monospacedDigit()
        }
        .onAppear { monitor.start("menubar-label", .glance) }
        .onDisappear { monitor.stop("menubar-label") }
    }

    private func text(_ s: SystemSnapshot) -> String {
        var text = Format.percent(s.cpu)
        if let temperature = s.cpuTemperature { text += " " + Format.temperature(temperature) }
        return text
    }
}

private struct BatteryReadout: View {
    @EnvironmentObject private var usage: BatteryUsage

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text(text).monospacedDigit()
        }
        .onAppear { usage.start("menubar-label", needsWindow: false) }
        .onDisappear { usage.stop("menubar-label") }
    }

    private var symbol: String {
        guard let reading = usage.reading else { return "bolt" }
        return reading.onAC ? "bolt.fill" : BatteryLabel.symbol(reading.percent)
    }

    /// The drain rate on battery, the charge level on the charger.
    private var text: String {
        guard let reading = usage.reading else {
            return usage.usage.totalWatts.map(Format.watts) ?? "—"
        }
        if !reading.onAC, let total = usage.usage.totalWatts, let rate = usage.usage.rate(total) {
            return BatteryUsage.formatRate(rate)
        }
        return "\(reading.percent)%"
    }
}

struct OverdriveCommands: Commands {
    let model: SoundModel
    let displays: DisplayManager
    let tools: ToolsManager
    let usage: BatteryUsage

    var body: some Commands {
        CommandMenu("Go") {
            Button("Find a Feature…") { NotificationCenter.default.post(name: Feature.focusSearch, object: nil) }
                .keyboardShortcut("k", modifiers: .command)
            Divider()
            Button("Overview") { model.selectedProfileID = Page.overview }
                .keyboardShortcut("1", modifiers: .command)
            Button("Equalizer") {
                if let id = model.activeProfile?.id { model.selectedProfileID = id }
            }
            .keyboardShortcut("2", modifiers: .command)
            Button("Multi-Output") { model.selectedProfileID = SoundModel.groupSelectionID }
                .keyboardShortcut("m", modifiers: [.command, .shift])
            Button("App Sound") { model.selectedProfileID = SoundModel.appsSelectionID }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Button("Displays") { model.selectedProfileID = Page.display }
                .keyboardShortcut("3", modifiers: .command)
            Button("Performance") { model.selectedProfileID = Page.performance }
                .keyboardShortcut("4", modifiers: .command)
            Button("Tools") { model.selectedProfileID = Page.tools }
                .keyboardShortcut("5", modifiers: .command)
            Button("Battery") { model.selectedProfileID = Page.battery }
                .keyboardShortcut("6", modifiers: .command)
        }
        CommandMenu("Controls") {
            Button("Turn Equalizer On or Off") { model.toggleActiveEQ() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            Button("More Bass Boost") { model.nudgeBassBoost(by: 1) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("Less Bass Boost") { model.nudgeBassBoost(by: -1) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Button("Auto-Sync Multi-Output") { model.autoSync() }
            Divider()
            Button("Turn Extra Brightness On or Off") { displays.setBoostEnabled(!displays.boostEnabled) }
                .keyboardShortcut("b", modifiers: [.command, .option])
                .disabled(!displays.canBoost)
            Button("Keep Awake On or Off") {
                if tools.isKeepingAwake { tools.stopKeepingAwake() } else { tools.keepAwake(minutes: nil) }
            }
            .keyboardShortcut("k", modifiers: [.command, .option])
            Button("Mute or Unmute Microphone") { tools.setMicMuted(!tools.isMicMuted) }
                .keyboardShortcut("m", modifiers: [.command, .option])
            Button("Low Power Mode On or Off") { usage.setLowPowerMode(!usage.isLowPowerMode) }
                .keyboardShortcut("l", modifiers: [.command, .option])
            Divider()
            Button("Equalizer Only On or Off") { AppMode.setEqualizerOnly(!AppMode.isEqualizerOnly) }
                .keyboardShortcut("e", modifiers: [.command, .option])
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var displays: DisplayManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: SettingsKey.showInDock) as? Bool == false {
            NSApp.setActivationPolicy(.accessory)
        }
        if defaults.object(forKey: SettingsKey.openWindowAtLaunch) as? Bool == false {
            DispatchQueue.main.async {
                for window in NSApp.windows where window.identifier?.rawValue.hasPrefix("main") == true {
                    window.close()
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { displays?.restoreAll() }
    }

    /// Closing the window leaves Overdrive running in the menu bar so everything keeps working.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

extension SoundModel {
    /// A binding to one field of a profile that writes through `update`.
    func binding<Value>(
        _ id: String,
        _ keyPath: WritableKeyPath<DeviceProfile, Value>,
        fallback: Value,
        animation: Animation? = nil
    ) -> Binding<Value> {
        Binding(
            get: { self.profile(id: id)?[keyPath: keyPath] ?? fallback },
            set: { newValue in
                withAnimation(animation) { self.update(id) { $0[keyPath: keyPath] = newValue } }
            }
        )
    }

    func presetBinding(_ id: String) -> Binding<String> {
        Binding(
            get: { self.profile(id: id)?.presetName ?? EQPreset.flat.name },
            set: { name in
                guard let profile = self.profile(id: id),
                      let preset = self.presets(for: profile).first(where: { $0.name == name }) else { return }
                withAnimation(.smooth(duration: 0.5)) { self.apply(preset, to: id) }
            }
        )
    }

    func status(of profile: DeviceProfile) -> DeviceStatus {
        if isPlaying(profile) {
            if case .failed(let message) = engineStatus, profile.isEnabled { return .failed(message) }
            if case .unsupported = engineStatus { return .unsupported }
            if isResting, profile.isEnabled, !profile.isFlat { return .resting }
            return isProcessing(profile) ? .equalizing : .playingWithoutEQ
        }
        return isConnected(profile) ? .connected : .disconnected
    }
}

enum DeviceStatus: Equatable {
    case equalizing, resting, playingWithoutEQ, connected, disconnected, unsupported
    case failed(String)

    var title: String {
        switch self {
        case .equalizing: "Equalizing now"
        case .resting: "EQ ready, nothing is playing"
        case .playingWithoutEQ: "Playing without EQ"
        case .connected: "Connected, not the sound output"
        case .disconnected: "Not connected"
        case .unsupported: "Needs macOS 14.2 or later"
        case .failed: "EQ couldn’t start"
        }
    }

    var shortTitle: String {
        switch self {
        case .equalizing: "EQ On"
        case .resting: "EQ Ready"
        case .playingWithoutEQ: "EQ Off"
        case .connected: "Connected"
        case .disconnected: "Not connected"
        case .unsupported: "Unsupported"
        case .failed: "Error"
        }
    }

    var color: Color {
        switch self {
        case .equalizing, .resting: .green
        case .playingWithoutEQ, .connected: .secondary
        case .disconnected: .secondary.opacity(0.6)
        case .unsupported, .failed: .orange
        }
    }
}
