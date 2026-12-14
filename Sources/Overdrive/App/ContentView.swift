import AppKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: SoundModel
    @Environment(\.openSettings) private var openSettings
    @AppStorage(SettingsKey.accentStyle) private var accentStyle = AccentStyle.system.rawValue

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 320)
        } detail: {
            ZStack {
                AmbientBackground(tint: Theme.accent)
                detail
                    .id(model.selectedProfileID)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 14)).combined(with: .scale(scale: 0.985)),
                        removal: .opacity
                    ))
            }
            .animation(.smooth(duration: 0.35), value: model.selectedProfileID)
        }
        .tint(Theme.accent)
        .id(accentStyle)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    openSettings()
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("Settings")
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch model.selectedProfileID {
        case .some(Page.overview): OverviewView()
        case .some(Page.display): DisplayView()
        case .some(Page.performance): PerformanceView()
        case .some(Page.tools): ToolsView()
        case .some(Page.battery): BatteryView()
        case .some(SoundModel.appsSelectionID): AppsView()
        case .some(SoundModel.groupSelectionID): GroupView()
        case let id? where model.profile(id: id) != nil: ProfileDetailView(profileID: id)
        default:
            ContentUnavailableView(
                "Choose Something",
                systemImage: "sidebar.left",
                description: Text("Pick a section in the sidebar.")
            )
        }
    }
}

private struct Sidebar: View {
    @EnvironmentObject private var model: SoundModel
    @EnvironmentObject private var displays: DisplayManager
    @EnvironmentObject private var tools: ToolsManager
    @AppStorage(SettingsKey.equalizerOnly) private var equalizerOnly = false
    @AppStorage("sidebarSoundExpanded") private var soundExpanded = true
    @AppStorage("sidebarSavedExpanded") private var savedExpanded = false
    @State private var query = ""
    @State private var submissions = 0
    @FocusState private var isSearching: Bool

    var body: some View {
        VStack(spacing: 0) {
            FeatureSearchField(query: $query, isFocused: $isSearching) { submissions += 1 }
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 4)
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                sections
            } else {
                FeatureResults(query: query, submissions: submissions) {
                    query = ""
                    isSearching = false
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            EngineFooter()
                .padding(10)
        }
        .onReceive(NotificationCenter.default.publisher(for: Feature.focusSearch)) { _ in
            isSearching = true
        }
    }

    private var sections: some View {
        List(selection: $model.selectedProfileID) {
            Section {
                NavRow(title: "Overview", symbol: "square.grid.2x2", subtitle: "Everything at a glance").tag(Page.overview)
            }
            Section(isExpanded: $soundExpanded) {
                // The equalizer for whatever is playing, under a name you'd look for.
                if let current = model.activeProfile {
                    EqualizerRow(profile: current).tag(current.id)
                }
                MultiOutputRow().tag(SoundModel.groupSelectionID)
                AppSoundRow().tag(SoundModel.appsSelectionID)
                ForEach(otherConnectedProfiles) { profile in
                    DeviceRow(profile: profile).tag(profile.id)
                }
            } header: {
                Text("Sound")
            }
            if !savedProfiles.isEmpty {
                Section(isExpanded: $savedExpanded) {
                    ForEach(savedProfiles) { profile in
                        DeviceRow(profile: profile).tag(profile.id)
                    }
                } header: {
                    Text("Saved Sound Devices")
                }
            }
            Section("Display") {
                NavRow(title: "Displays", symbol: "sun.max", subtitle: displaySubtitle).tag(Page.display)
            }
            Section("System") {
                BatteryNavRow().tag(Page.battery)
                NavRow(title: "Performance", symbol: "gauge.with.dots.needle.50percent",
                       subtitle: equalizerOnly ? "Readings off" : "CPU, memory, heat, battery").tag(Page.performance)
                NavRow(title: "Tools", symbol: "wrench.and.screwdriver", subtitle: tools.isKeepingAwake ? "Keeping your Mac awake" : "Keep awake, Finder, quick fixes").tag(Page.tools)
            }
        }
        .listStyle(.sidebar)
        .animation(.smooth(duration: 0.3), value: otherConnectedProfiles.map(\.id))
    }

    /// Connected devices other than the one playing, which has the Equalizer row.
    private var otherConnectedProfiles: [DeviceProfile] {
        (model.knownProfiles + model.connectedOtherProfiles).filter { model.isConnected($0) && !model.isCurrentOutput($0) }
    }

    /// Devices with settings that aren't connected right now.
    private var savedProfiles: [DeviceProfile] {
        model.knownProfiles.filter { !model.isConnected($0) && !model.isCurrentOutput($0) } + model.savedOtherProfiles
    }

    private var displaySubtitle: String {
        guard displays.canBoost else { return "Brightness and resolution" }
        if displays.isBoostActive { return "Extra Brightness on" }
        return "Extra Brightness off"
    }
}

/// The equalizer for the device that's playing right now.
private struct EqualizerRow: View {
    @EnvironmentObject private var model: SoundModel
    let profile: DeviceProfile

    var body: some View {
        let status = model.status(of: profile)
        HStack(spacing: 10) {
            DeviceBadge(symbol: "slider.vertical.3", size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text("Equalizer")
                Text(subtitle(status))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if status == .equalizing {
                Image(systemName: "waveform")
                    .foregroundStyle(profile.tint)
                    .help("Equalizing now")
            }
        }
        .padding(.vertical, 3)
        .contextMenu {
            Button(profile.isEnabled ? "Turn Equalizer Off" : "Turn Equalizer On") {
                model.update(profile.id) { $0.isEnabled.toggle() }
            }
            Button("Reset EQ") {
                withAnimation(.smooth(duration: 0.45)) { model.reset(profile.id) }
            }
        }
    }

    private func subtitle(_ status: DeviceStatus) -> String {
        let device = model.currentOutput?.name ?? profile.displayName
        guard profile.isEnabled else { return "\(device) · Off" }
        return "\(device) · \(profile.isFlat ? "Flat" : profile.presetName)"
    }
}

/// Its own view, so a new battery reading redraws this one row and not the whole sidebar.
private struct BatteryNavRow: View {
    @EnvironmentObject private var usage: BatteryUsage
    @AppStorage(SettingsKey.equalizerOnly) private var equalizerOnly = false

    var body: some View {
        NavRow(title: "Battery", symbol: "battery.75percent", subtitle: subtitle)
    }

    private var subtitle: String {
        if equalizerOnly { return "Readings off" }
        guard let reading = usage.reading else { return "What each app is using" }
        if reading.isCharging { return "Charging · \(reading.percent)%" }
        if reading.onAC { return "Plugged in · \(reading.percent)%" }
        if let minutes = usage.minutesLeft { return "\(reading.percent)% · \(Format.minutes(minutes)) left" }
        return "\(reading.percent)% on battery"
    }
}

private struct NavRow: View {
    let title: String
    let symbol: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 10) {
            DeviceBadge(symbol: symbol, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
    }
}

private struct MultiOutputRow: View {
    @EnvironmentObject private var model: SoundModel

    var body: some View {
        HStack(spacing: 10) {
            DeviceBadge(symbol: "hifispeaker.2.fill", tint: .multiOutput, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text("Multi-Output")
                Text(model.isGroupActive ? "Playing on \(model.activeGroup.count) devices" : (model.isGroupEnabled ? "On · choose devices" : "Off"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 0)
            if model.isGroupActive {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .foregroundStyle(Color.multiOutput)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.vertical, 3)
        .animation(.smooth(duration: 0.3), value: model.isGroupActive)
    }
}

private struct AppSoundRow: View {
    @EnvironmentObject private var model: SoundModel

    var body: some View {
        let customised = model.customisedAppCount
        HStack(spacing: 10) {
            DeviceBadge(symbol: "square.stack.3d.up.fill", tint: .appSound, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text("App Sound")
                Text(subtitle(customised))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
    }

    private func subtitle(_ customised: Int) -> String {
        let apps = "\(customised) app\(customised == 1 ? "" : "s")"
        if !model.isAppSoundEnabled { return customised == 0 ? "Off" : "Off · \(apps) saved" }
        return customised == 0 ? "On · volume and EQ per app" : "On · \(apps) customised"
    }
}

private struct DeviceRow: View {
    @EnvironmentObject private var model: SoundModel
    @EnvironmentObject private var battery: BatteryMonitor
    let profile: DeviceProfile

    var body: some View {
        let status = model.status(of: profile)
        HStack(spacing: 10) {
            DeviceBadge(symbol: profile.symbolName, tint: profile.tint, size: 28, dimmed: status == .disconnected)
            VStack(alignment: .leading, spacing: 1) {
                Text(profile.displayName)
                    .lineLimit(1)
                Text(rowSubtitle(status))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let info = battery.battery(for: model.device(for: profile)?.name), let level = info.headline {
                HStack(spacing: 2) {
                    Image(systemName: BatteryLabel.symbol(level))
                        .foregroundStyle(BatteryLabel.color(level))
                    Text("\(level)%")
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .help(batteryHelp(info))
            }
            if status == .equalizing {
                Image(systemName: "waveform")
                    .foregroundStyle(profile.tint)
                    .help("Equalizing now")
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.vertical, 3)
        .animation(.smooth(duration: 0.3), value: status)
        .contextMenu {
            if model.isConnected(profile) && !model.isCurrentOutput(profile) {
                Button("Play Through This Device") { model.playThrough(profile) }
                if let device = model.device(for: profile) {
                    Button(model.isInGroup(device) ? "Stop Playing Here Too" : "Also Play Here") {
                        model.toggleGroupMember(device)
                    }
                    .disabled(!model.canAddToGroup(device))
                }
            }
            Button("Reset EQ") {
                withAnimation(.smooth(duration: 0.45)) { model.reset(profile.id) }
            }
            if profile.kind == .other && !model.isConnected(profile) {
                Divider()
                Button("Forget This Device", role: .destructive) { model.forget(profile.id) }
            }
        }
    }

    private func batteryHelp(_ info: BatteryInfo) -> String {
        var parts: [String] = []
        if let left = info.left { parts.append("Left \(left)%") }
        if let right = info.right { parts.append("Right \(right)%") }
        if let caseLevel = info.caseLevel { parts.append("Case \(caseLevel)%") }
        if let main = info.main, parts.isEmpty { parts.append("Battery \(main)%") }
        return parts.joined(separator: ", ")
    }

    private func rowSubtitle(_ status: DeviceStatus) -> String {
        switch status {
        case .equalizing: return "Equalizing · \(profile.presetName)"
        case .resting: return "Ready · \(profile.presetName)"
        case .playingWithoutEQ: return profile.isEnabled ? "Playing · Flat" : "Playing · EQ off"
        default: return status.shortTitle
        }
    }
}

private struct EngineFooter: View {
    @EnvironmentObject private var model: SoundModel
    @AppStorage(SettingsKey.equalizerOnly) private var equalizerOnly = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "circle.fill")
                .font(.system(size: 8))
                .foregroundStyle(dotColor)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.callout.weight(.medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            // One click between "only the equalizer" and "readings on".
            Button {
                AppMode.setEqualizerOnly(!equalizerOnly)
            } label: {
                Image(systemName: equalizerOnly ? "leaf.fill" : "leaf")
                    .foregroundStyle(equalizerOnly ? AnyShapeStyle(Color.green) : AnyShapeStyle(.secondary))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(equalizerOnly ? "Equalizer Only is on: readings are off. Click to turn readings on." : "Click for Equalizer Only: stop every reading to save power.")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .glassSurface(cornerRadius: 14)
        .animation(.smooth(duration: 0.3), value: model.engineStatus)
    }

    private var dotColor: Color {
        switch model.engineStatus {
        case .running, .resting: .green
        case .idle: .gray
        case .failed, .unsupported: .orange
        }
    }

    private var title: String {
        switch model.engineStatus {
        case .running: "Equalizer on"
        case .resting: "Equalizer resting"
        case .idle: "Equalizer idle"
        case .failed: "Equalizer stopped"
        case .unsupported: "Unavailable"
        }
    }

    private var subtitle: String {
        if case .resting = model.engineStatus { return "Starts when something plays" }
        return "Output: \(model.currentOutput?.name ?? "None")"
    }
}
