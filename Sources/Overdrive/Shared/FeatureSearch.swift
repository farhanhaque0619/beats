import AppKit
import SwiftUI

/// Where a search result takes you.
enum FeatureDestination {
    case page(String)
    /// The equalizer for whatever is playing right now.
    case currentDevice
    case metric(Metric)
    /// A tab on the Tools page, by its title.
    case tools(String)
    case settings(SettingsTab)
}

/// The tabs of the Settings window, so a search result can open the right one.
enum SettingsTab: String {
    case general, sound, display, battery, updates, about

    static let storageKey = "settingsTab"
}

/// Something in Overdrive you might look for, and the words you might look for it with.
struct Feature: Identifiable {
    let title: String
    let place: String
    let symbol: String
    let keywords: [String]
    let destination: FeatureDestination

    var id: String { place + "/" + title }

    init(_ title: String, _ place: String, _ symbol: String, _ keywords: [String] = [], _ destination: FeatureDestination) {
        self.title = title
        self.place = place
        self.symbol = symbol
        self.keywords = keywords
        self.destination = destination
    }

    /// Everything, roughly in the order the sidebar shows it.
    static let all: [Feature] = [
        // Sound
        Feature("Equalizer", "Sound", "slider.vertical.3", ["eq", "sound", "music", "headphones", "speakers", "treble", "tone"], .currentDevice),
        Feature("Bass Boost", "Sound › Equalizer", "speaker.wave.3", ["bass", "boost", "low", "thump"], .currentDevice),
        Feature("Presets", "Sound › Equalizer", "list.bullet", ["preset", "save", "flat", "vocal"], .currentDevice),
        Feature("Hold to Compare", "Sound › Equalizer", "ear", ["compare", "original", "bypass", "before after"], .currentDevice),
        Feature("Fine-Tune bands and output level", "Sound › Equalizer", "slider.horizontal.3", ["10 band", "frequency", "preamp", "clipping", "distortion", "gain"], .currentDevice),
        Feature("Multi-Output", "Sound", "hifispeaker.2.fill", ["several", "two", "multiple", "both", "speakers", "airpods", "share", "group"], .page(Page.multiOutput)),
        Feature("Auto-Sync and delay", "Sound › Multi-Output", "timer", ["sync", "echo", "delay", "latency", "bluetooth lag"], .page(Page.multiOutput)),
        Feature("Speaker roles and Smart Split", "Sound › Multi-Output", "sparkles", ["vocals", "bass only", "split", "roles", "stereo"], .page(Page.multiOutput)),
        Feature("App Sound", "Sound", "square.stack.3d.up.fill", ["per app", "app volume", "mute app", "calls", "zoom", "facetime", "teams", "quieter"], .page(Page.appSound)),
        Feature("Soft limiter", "Settings › Sound", "waveform.path", ["crackle", "clipping", "peaks", "distortion"], .settings(.sound)),
        Feature("Live spectrum", "Settings › Sound", "waveform", ["visualizer", "frequencies", "spectrum"], .settings(.sound)),
        Feature("Rest while nothing is playing", "Settings › Sound", "moon.zzz", ["sleep", "idle", "silence", "power"], .settings(.sound)),
        Feature("Audio buffer", "Settings › Sound", "speedometer", ["latency", "delay", "power", "buffer"], .settings(.sound)),

        // Display
        Feature("Extra Brightness", "Display", "sun.max.fill", ["brighter", "xdr", "hdr", "boost", "nits", "outside"], .page(Page.display)),
        Feature("Brightness and Dim", "Display", "sun.min", ["dim", "darker", "below minimum", "night"], .page(Page.display)),
        Feature("Resolution and refresh rate", "Display", "rectangle.on.rectangle", ["scaled", "hz", "retina", "more space", "larger text"], .page(Page.display)),
        Feature("Pause Extra Brightness on battery", "Settings › Display", "battery.25percent", ["battery floor", "pause"], .settings(.display)),

        // Battery
        Feature("Battery", "System", "battery.75percent", ["drain", "energy", "power", "%/hr", "what's using"], .page(Page.battery)),
        Feature("AI agents' battery use", "System › Battery", "sparkles", ["ai", "agents", "claude", "chatgpt", "codex", "cursor", "gemini"], .page(Page.battery)),
        Feature("Pause or quit an app", "System › Battery", "pause.circle", ["freeze", "stop", "kill", "close app"], .page(Page.battery)),
        Feature("Low Power Mode", "System › Battery", "leaf", ["low power", "save battery", "power mode"], .page(Page.battery)),
        Feature("Charge Limit", "System › Battery", "battery.100percent.bolt", ["80%", "charge limit", "optimized charging", "battery health"], .page(Page.battery)),
        Feature("Since unplugged and 24-hour history", "System › Battery", "clock.arrow.circlepath", ["history", "chart", "session"], .page(Page.battery)),
        Feature("Battery health and cycles", "System › Battery", "heart", ["cycle count", "capacity", "condition"], .page(Page.battery)),

        // Performance
        Feature("Processor (CPU)", "System › Performance", "cpu", ["cpu", "cores", "load", "slow"], .metric(.cpu)),
        Feature("Graphics (GPU)", "System › Performance", "square.stack.3d.up", ["gpu", "graphics"], .metric(.gpu)),
        Feature("Memory", "System › Performance", "memorychip", ["ram", "swap", "pressure"], .metric(.memory)),
        Feature("Heat and fans", "System › Performance", "thermometer.medium", ["temperature", "hot", "fan", "rpm", "thermal"], .metric(.temperature)),
        Feature("Battery and power", "System › Performance", "bolt", ["watts", "charger", "adapter"], .metric(.power)),
        Feature("Network activity", "System › Performance", "network", ["download", "upload", "wifi", "speed"], .metric(.network)),
        Feature("Storage", "System › Performance", "internaldrive", ["disk", "space", "ssd", "free"], .metric(.storage)),
        Feature("Busiest apps", "System › Performance", "list.number", ["processes", "activity monitor", "top"], .metric(.apps)),

        // Tools
        Feature("Keep Awake", "System › Tools", "cup.and.saucer.fill", ["caffeinate", "sleep", "awake", "don't sleep"], .tools("Actions")),
        Feature("Mute microphone", "System › Tools", "mic.slash", ["mic", "microphone", "mute"], .tools("Actions")),
        Feature("Lock Screen", "System › Tools", "lock", ["lock"], .tools("Actions")),
        Feature("Screenshot", "System › Tools", "camera.viewfinder", ["screen capture", "record"], .tools("Actions")),
        Feature("Sleep displays", "System › Tools", "display", ["screen off", "sleep screen"], .tools("Actions")),
        Feature("Eject all disks", "System › Tools", "eject", ["usb", "drive", "unmount"], .tools("Actions")),
        Feature("Empty Trash", "System › Tools", "trash", ["trash", "bin", "delete"], .tools("Actions")),
        Feature("Restart the Dock, Finder or menu bar", "System › Tools", "arrow.clockwise", ["fix", "frozen", "stuck", "restart"], .tools("Actions")),
        Feature("Dark Mode", "System › Tools", "circle.lefthalf.filled", ["dark", "light", "appearance"], .tools("Switches")),
        Feature("Show hidden files", "System › Tools", "eye", ["dotfiles", "hidden", "finder"], .tools("Switches")),
        Feature("Show file extensions", "System › Tools", "doc", ["extensions", ".png", "finder"], .tools("Switches")),
        Feature("Hide desktop icons", "System › Tools", "menubar.dock.rectangle", ["desktop", "clean", "presentation"], .tools("Switches")),
        Feature("Hide the Dock automatically", "System › Tools", "dock.rectangle", ["dock", "autohide"], .tools("Switches")),
        Feature("Network address", "System › Tools", "network", ["ip", "address", "local", "public"], .tools("Network")),

        // Settings
        Feature("Equalizer Only", "Settings › General", "leaf.fill", ["power", "light", "save energy", "readings off", "quiet", "battery life"], .settings(.general)),
        Feature("Open at login", "Settings › General", "power", ["startup", "login", "launch"], .settings(.general)),
        Feature("Menu bar readout", "Settings › General", "menubar.rectangle", ["menu bar", "cpu in menu bar", "status bar"], .settings(.general)),
        Feature("Show in Dock or menu bar", "Settings › General", "dock.rectangle", ["dock icon", "hide icon"], .settings(.general)),
        Feature("Accent colour", "Settings › General", "paintpalette", ["theme", "color", "graphite"], .settings(.general)),
        Feature("Battery tracking and colour", "Settings › Battery", "battery.75percent", ["background", "tracking", "theme"], .settings(.battery)),
        Feature("Low Power Mode without a password", "Settings › Battery", "key", ["password", "sudo", "admin"], .settings(.battery)),
        Feature("Apps counted as AI agents", "Settings › Battery", "sparkles", ["custom agents"], .settings(.battery)),
        Feature("Updates", "Settings › Updates", "arrow.down.circle", ["update", "version", "new version", "download"], .settings(.updates)),
        Feature("Overdrive's own CPU use", "Settings › About", "info.circle", ["about", "performance", "usage", "version"], .settings(.about)),
    ]

    /// The best matches for what was typed: every word has to appear somewhere, and titles
    /// that start with it come first.
    static func search(_ text: String) -> [Feature] {
        let words = text.lowercased().split(separator: " ").map(String.init)
        guard let first = words.first else { return [] }
        let scored = all.enumerated().compactMap { index, feature -> (feature: Feature, score: Int, index: Int)? in
            let title = feature.title.lowercased()
            let everything = ([title, feature.place.lowercased()] + feature.keywords).joined(separator: " ")
            guard words.allSatisfy({ everything.contains($0) }) else { return nil }
            var score = 0
            if title.hasPrefix(first) { score += 4 }
            if title.split(separator: " ").contains(where: { $0.hasPrefix(first) }) { score += 2 }
            if words.allSatisfy({ title.contains($0) }) { score += 2 }
            if feature.keywords.contains(where: { $0.hasPrefix(first) }) { score += 1 }
            return (feature, score, index)
        }
        return scored
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
            .prefix(14)
            .map(\.feature)
    }

    /// Posted to put the cursor in the sidebar's search field (⌘K).
    static let focusSearch = Notification.Name("overdrive.focusFeatureSearch")
}

/// The search field at the top of the sidebar.
struct FeatureSearchField: View {
    @Binding var query: String
    var isFocused: FocusState<Bool>.Binding
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Find a feature", text: $query)
                .textFieldStyle(.plain)
                .focused(isFocused)
                .onSubmit(onSubmit)
                .onExitCommand {
                    query = ""
                    isFocused.wrappedValue = false
                }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear")
            } else {
                Text("⌘K")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

/// Search results in place of the sidebar's sections. Picking one goes straight there.
struct FeatureResults: View {
    @EnvironmentObject private var model: SoundModel
    @EnvironmentObject private var monitor: SystemMonitor
    @Environment(\.openSettings) private var openSettings
    let query: String
    /// Goes up by one each time Return is pressed in the search field.
    let submissions: Int
    let onPick: () -> Void

    var body: some View {
        let results = Feature.search(query)
        List {
            if results.isEmpty {
                Text("Nothing matches “\(query)”. Try a word like bass, brightness, battery or awake.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Section("Results") {
                    ForEach(results) { feature in
                        Button {
                            go(feature)
                        } label: {
                            HStack(spacing: 10) {
                                DeviceBadge(symbol: feature.symbol, size: 26)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(feature.title)
                                        .lineLimit(1)
                                    Text(feature.place)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .onChange(of: submissions) { _, _ in
            if let first = results.first { go(first) }
        }
    }

    private func go(_ feature: Feature) {
        switch feature.destination {
        case .page(let page):
            model.selectedProfileID = page
        case .currentDevice:
            model.selectedProfileID = model.activeProfile?.id ?? Page.overview
        case .metric(let metric):
            model.selectedProfileID = Page.performance
            monitor.focusedMetric = metric
        case .tools(let tab):
            UserDefaults.standard.set(tab, forKey: "toolsTab")
            model.selectedProfileID = Page.tools
        case .settings(let tab):
            UserDefaults.standard.set(tab.rawValue, forKey: SettingsTab.storageKey)
            openSettings()
            NSApp.activate(ignoringOtherApps: true)
        }
        onPick()
    }
}
