import AppKit
import EdgeGestures
import SwiftUI
import UniformTypeIdentifiers

// Controls shared by the Trackpad page, the menu bar panel and Settings. Each control group is
// a flat list of rows, so it lays out as rows in a Settings form and as a stack on a card.

/// Names that scenes and views share, kept outside TrackpadManager's main-actor isolation.
enum TrackpadUI {
    static let symbol = "rectangle.and.hand.point.up.left"
    static let setupWindowID = "trackpad-setup"
}

/// Opens the setup window and brings Overdrive forward, even from the menu bar.
@MainActor
func openTrackpadSetup(_ openWindow: OpenWindowAction) {
    openWindow(id: TrackpadUI.setupWindowID)
    NSApp.activate(ignoringOtherApps: true)
}

// MARK: - Master switch

/// Turns gestures on or off. The first time, it opens setup instead.
struct TrackpadSwitch: View {
    @EnvironmentObject private var trackpad: TrackpadManager
    @Environment(\.openWindow) private var openWindow
    var title = "Trackpad gestures"
    var hidesLabel = false

    var body: some View {
        let toggle = Toggle(title, isOn: Binding(
            get: { trackpad.settings.isEnabled },
            set: { on in
                if on, trackpad.needsSetup {
                    openTrackpadSetup(openWindow)
                } else {
                    trackpad.setEnabled(on)
                }
            }
        ))
        .toggleStyle(.switch)
        .disabled(!trackpad.isSupported)

        if hidesLabel {
            toggle.labelsHidden()
        } else {
            toggle
        }
    }
}

/// What's stopping gestures, with the button that fixes it.
struct TrackpadStatusBanner: View {
    @EnvironmentObject private var trackpad: TrackpadManager
    @Environment(\.openWindow) private var openWindow
    var compact = false

    var body: some View {
        switch trackpad.status {
        case .needsPermission:
            banner(symbol: "lock.shield", text: compact ? "Needs Accessibility permission." : trackpad.statusDetail) {
                Button(compact ? "Allow…" : "Allow in System Settings…") { trackpad.requestAccessibility() }
            }
        case .unavailable, .noDevice:
            banner(symbol: "exclamationmark.triangle", text: trackpad.statusDetail) { EmptyView() }
        case .off where trackpad.needsSetup && !compact:
            banner(symbol: "hand.point.up.left", text: "Set up once to choose what your edges and corners do.") {
                Button("Set Up…") { openTrackpadSetup(openWindow) }
            }
        case .off, .active:
            EmptyView()
        }
    }

    private func banner<Action: View>(symbol: String, text: String, @ViewBuilder action: () -> Action) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.orange)
            Text(text)
                .font(compact ? Font.caption : Font.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            action()
                .controlSize(compact ? .small : .regular)
        }
        .padding(compact ? 8 : 14)
        .glassSurface(cornerRadius: compact ? 10 : 16, tint: .orange)
    }
}

// MARK: - Building blocks

/// A switch with a one-line explanation under its title.
struct SettingToggle: View {
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .toggleStyle(.switch)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A slider with its current value, end labels and an explanation.
struct SettingSlider: View {
    let title: String
    var detail: String? = nil
    @Binding var value: Double
    let range: ClosedRange<Double>
    let valueText: String
    var minLabel = ""
    var maxLabel = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(valueText)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if !minLabel.isEmpty { Text(minLabel).font(.caption).foregroundStyle(.secondary) }
                Slider(value: $value, in: range)
                    .labelsHidden()
                if !maxLabel.isEmpty { Text(maxLabel).font(.caption).foregroundStyle(.secondary) }
            }
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A picker with an explanation under it.
struct SettingPicker<Value: Hashable, Options: View>: View {
    let title: String
    var detail: String? = nil
    @Binding var selection: Value
    var segmented = false
    @ViewBuilder var options: Options

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if segmented {
                HStack {
                    Text(title)
                    Spacer(minLength: 12)
                    Picker(title, selection: $selection) { options }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                }
            } else {
                Picker(title, selection: $selection) { options }
            }
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Edges

struct TrackpadEdgeControls: View {
    @EnvironmentObject private var trackpad: TrackpadManager

    var body: some View {
        ForEach(TrackpadEdge.allCases) { edge in
            SettingToggle(title: title(of: edge), detail: detail(of: edge), isOn: Binding(
                get: { trackpad.settings.isEdgeEnabled(edge) },
                set: { trackpad.settings.setEdge(edge, enabled: $0) }
            ))
        }
        SettingToggle(
            title: "Swap sides",
            detail: "Brightness on the right edge and volume on the left, for left hands or habit.",
            isOn: $trackpad.settings.swapSides
        )
    }

    private func control(of edge: TrackpadEdge) -> ContinuousControl? {
        let swap = trackpad.settings.swapSides
        switch edge {
        case .right: return swap ? .brightness : .volume
        case .left: return swap ? .volume : .brightness
        case .top: return .keyboardBacklight
        case .bottom: return nil
        }
    }

    private func title(of edge: TrackpadEdge) -> String {
        "\(edge.title): \(control(of: edge)?.title ?? "Tracks")"
    }

    private func detail(of edge: TrackpadEdge) -> String {
        switch edge {
        case .left, .right:
            "Slide up for more \(control(of: edge)?.title.lowercased() ?? ""), down for less."
        case .top:
            "Slide right to brighten the keyboard, left to dim it."
        case .bottom:
            trackpad.settings.mediaStrip
                ? "Swipe left or right to skip tracks."
                : "Turn on Media Strip to use this edge."
        }
    }
}

struct TrackpadMediaControls: View {
    @EnvironmentObject private var trackpad: TrackpadManager

    var body: some View {
        SettingToggle(
            title: "Media Strip",
            detail: "The bottom edge skips tracks in Music, Spotify, a browser or whatever’s playing.",
            isOn: $trackpad.settings.mediaStrip
        )
        SettingPicker(title: "Direction", selection: $trackpad.settings.swipeDirection) {
            ForEach(SwipeDirection.allCases) { Text($0.title).tag($0) }
        }
        .disabled(!trackpad.settings.mediaStrip)
        SettingToggle(
            title: "Double-tap the bottom edge to play or pause",
            detail: "Two quick taps in the middle of the bottom edge.",
            isOn: $trackpad.settings.bottomDoubleTapPlayPause
        )
        .disabled(!trackpad.settings.mediaStrip)
    }
}

// MARK: - Corners

struct TrackpadCornerControls: View {
    @EnvironmentObject private var trackpad: TrackpadManager

    var body: some View {
        ForEach(Corner.allCases) { corner in
            CornerRow(corner: corner)
        }
        SettingToggle(
            title: "Quick Mute",
            detail: "Lets a corner set to Mute Sound work. Turn off to silence every mute corner at once.",
            isOn: $trackpad.settings.quickMute
        )
    }
}

/// The preset buttons for corners.
struct CornerPresetPicker: View {
    @EnvironmentObject private var trackpad: TrackpadManager
    var chips = true

    var body: some View {
        let current = CornerPreset.matching(trackpad.settings)
        HStack(spacing: 8) {
            ForEach(CornerPreset.allCases) { preset in
                if chips {
                    PresetChip(title: preset.title, isSelected: current == preset, tint: Theme.accent, compact: true) {
                        withAnimation(.smooth) { trackpad.apply(preset) }
                    }
                    .help(preset.detail)
                } else {
                    Button(preset.title) { trackpad.apply(preset) }
                        .help(preset.detail)
                }
            }
            if current == nil {
                Text("Custom")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// One corner: what a double tap does, and the app, shortcut or command it needs.
struct CornerRow: View {
    @EnvironmentObject private var trackpad: TrackpadManager
    let corner: Corner
    @State private var confirmingShell = false

    private var binding: Binding<CornerBinding> {
        Binding(
            get: { trackpad.settings.binding(for: corner) },
            set: { trackpad.settings.setBinding($0, for: corner) }
        )
    }

    private var action: Binding<GestureAction> {
        Binding(
            get: { binding.wrappedValue.action },
            set: { newAction in
                guard newAction != binding.wrappedValue.action else { return }
                binding.wrappedValue = CornerBinding(newAction)
                // After the menu closes, so the panel isn't opened from inside it.
                if newAction == .openApp { DispatchQueue.main.async { chooseApp() } }
                if newAction == .runShortcut, trackpad.shortcutNames.isEmpty { trackpad.loadShortcutNames() }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                CornerGlyph(corner: corner, isOn: trackpad.settings.isCornerActive(corner))
                Text(corner.title)
                Spacer(minLength: 12)
                Picker(corner.title, selection: action) {
                    Label(GestureAction.off.title, systemImage: GestureAction.off.symbol).tag(GestureAction.off)
                    ForEach(GestureAction.Group.allCases, id: \.self) { group in
                        Section(group.rawValue) {
                            ForEach(GestureAction.actions(in: group)) { action in
                                Label(action.title, systemImage: action.symbol).tag(action)
                            }
                        }
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            argumentEditor
            if let note {
                Label(note, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.leading, 34)
            }
        }
        .confirmationDialog("Let corners run shell commands?", isPresented: $confirmingShell) {
            Button("Allow Shell Commands", role: .destructive) { trackpad.settings.allowShellCommands = true }
        } message: {
            Text("A command runs with your permissions every time you double-tap the corner. Only use commands you wrote or fully understand.")
        }
    }

    @ViewBuilder
    private var argumentEditor: some View {
        switch binding.wrappedValue.action {
        case .openApp:
            HStack(spacing: 8) {
                if !binding.wrappedValue.argument.isEmpty {
                    Image(nsImage: IconCache.icon(forFile: binding.wrappedValue.argument))
                        .resizable()
                        .frame(width: 18, height: 18)
                    Text(binding.wrappedValue.shortTitle)
                        .foregroundStyle(.secondary)
                }
                Button(binding.wrappedValue.argument.isEmpty ? "Choose App…" : "Change…", action: chooseApp)
                    .controlSize(.small)
            }
            .padding(.leading, 34)
        case .runShortcut:
            HStack(spacing: 8) {
                TextField("Shortcut name", text: argument)
                    .textFieldStyle(.roundedBorder)
                Menu("Choose") {
                    if trackpad.shortcutNames.isEmpty {
                        Text("No shortcuts found")
                    }
                    ForEach(trackpad.shortcutNames, id: \.self) { name in
                        Button(name) { argument.wrappedValue = name }
                    }
                }
                .fixedSize()
                .controlSize(.small)
                .onAppear { if trackpad.shortcutNames.isEmpty { trackpad.loadShortcutNames() } }
            }
            .padding(.leading, 34)
        case .shellCommand:
            VStack(alignment: .leading, spacing: 6) {
                TextField("Command, for example: open ~/Downloads", text: argument)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                if !trackpad.settings.allowShellCommands {
                    HStack(spacing: 8) {
                        Text("Shell commands are off. They run with your permissions, so they need your OK first.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Allow…") { confirmingShell = true }
                            .controlSize(.small)
                    }
                }
            }
            .padding(.leading, 34)
        default:
            EmptyView()
        }
    }

    private var argument: Binding<String> {
        Binding(
            get: { binding.wrappedValue.argument },
            set: { binding.wrappedValue.argument = $0 }
        )
    }

    private var note: String? {
        let value = binding.wrappedValue
        switch value.action {
        case .muteSound where !trackpad.settings.quickMute:
            return "Quick Mute is off, so this corner does nothing."
        case .openApp, .runShortcut, .shellCommand:
            return value.isComplete ? nil : "Does nothing until you choose what to run."
        default:
            return nil
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the app to open from the \(corner.title.lowercased()) corner."
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            binding.wrappedValue = CornerBinding(.openApp, argument: url.path)
        }
    }
}

/// A small trackpad outline with a dot in one corner.
struct CornerGlyph: View {
    let corner: Corner
    var isOn = true

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1.2)
            .frame(width: 24, height: 16)
            .overlay(alignment: alignment) {
                Circle()
                    .fill(isOn ? Theme.accent : Color.secondary.opacity(0.4))
                    .frame(width: 5, height: 5)
                    .padding(3)
            }
            .accessibilityHidden(true)
    }

    private var alignment: Alignment {
        switch corner {
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        }
    }
}

// MARK: - Feel

struct TrackpadFeelControls: View {
    @EnvironmentObject private var trackpad: TrackpadManager

    var body: some View {
        SettingSlider(
            title: "Sensitivity",
            detail: "How far a finger travels along an edge for one step. Volume has 16 steps, like the keys.",
            value: $trackpad.settings.sensitivity,
            range: 0...1,
            valueText: String(format: "%.1f mm a step", trackpad.settings.stepDistance),
            minLabel: "Low",
            maxLabel: "High"
        )
        SettingPicker(
            title: "Haptic ticks",
            detail: trackpad.devices.isEmpty || trackpad.hasHaptics
                ? "A tick under your finger for every step, and a double tick when a corner fires."
                : "This trackpad can’t make ticks. A Force Touch trackpad can.",
            selection: $trackpad.settings.haptics,
            segmented: true
        ) {
            ForEach(HapticStrength.allCases) { Text($0.title).tag($0) }
        }
        SettingToggle(
            title: "Fine Control",
            detail: "Hold Shift-Option while sliding for quarter steps, just like with the keyboard.",
            isOn: $trackpad.settings.fineControl
        )
        SettingToggle(
            title: "Precise Sliding",
            detail: "Quarter steps all the time, without holding keys.",
            isOn: $trackpad.settings.preciseSliding
        )
    }
}

struct TrackpadZoneControls: View {
    @EnvironmentObject private var trackpad: TrackpadManager

    var body: some View {
        SettingSlider(
            title: "Edge width",
            detail: "How far in from the edge a slide can start. Narrower means fewer accidents.",
            value: $trackpad.settings.edgeWidth,
            range: TrackpadSettings.edgeWidthRange,
            valueText: String(format: "%.0f mm", trackpad.settings.edgeWidth),
            minLabel: "Thin",
            maxLabel: "Wide"
        )
        SettingSlider(
            title: "Corner size",
            detail: "The square in each corner that listens for a double tap.",
            value: $trackpad.settings.cornerSize,
            range: TrackpadSettings.cornerSizeRange,
            valueText: String(format: "%.0f mm", trackpad.settings.cornerSize),
            minLabel: "Small",
            maxLabel: "Large"
        )
    }
}

// MARK: - Accidental touches

struct TrackpadAccidentControls: View {
    @EnvironmentObject private var trackpad: TrackpadManager

    var body: some View {
        SettingPicker(
            title: "Require a key",
            detail: "Slides only count while you hold this key, so a resting thumb never changes anything.",
            selection: $trackpad.settings.requiredModifier,
            segmented: true
        ) {
            ForEach(RequiredModifier.allCases) { Text($0.title).tag($0) }
        }
        SettingPicker(
            title: "Active Area",
            detail: "Where on the left and right edges a slide may begin. Lower keeps palms near the keyboard from counting.",
            selection: $trackpad.settings.activeArea
        ) {
            ForEach(ActiveArea.allCases) { Text($0.title).tag($0) }
        }
        SettingSlider(
            title: "Slide start",
            detail: "How far a finger moves along an edge before it’s a slide and not a tap.",
            value: $trackpad.settings.slideThreshold,
            range: TrackpadSettings.slideThresholdRange,
            valueText: String(format: "%.1f mm", trackpad.settings.slideThreshold),
            minLabel: "Eager",
            maxLabel: "Patient"
        )
        SettingSlider(
            title: "Double-tap speed",
            detail: "The longest gap between the two taps on a corner.",
            value: $trackpad.settings.doubleTapInterval,
            range: TrackpadSettings.doubleTapIntervalRange,
            valueText: "\(Int((trackpad.settings.doubleTapInterval * 1000).rounded())) ms",
            minLabel: "Fast",
            maxLabel: "Slow"
        )
        SettingSlider(
            title: "Double-tap distance",
            detail: "How far apart the two taps may land.",
            value: $trackpad.settings.doubleTapDistance,
            range: TrackpadSettings.doubleTapDistanceRange,
            valueText: String(format: "%.0f mm", trackpad.settings.doubleTapDistance),
            minLabel: "Close",
            maxLabel: "Loose"
        )
    }
}

// MARK: - Behavior

struct TrackpadBehaviorControls: View {
    @EnvironmentObject private var trackpad: TrackpadManager
    @State private var confirmingShell = false

    var body: some View {
        SettingToggle(
            title: "Pointer stays put",
            detail: "The pointer doesn’t drift while you slide along an edge.",
            isOn: $trackpad.settings.holdPointer
        )
        SettingToggle(
            title: "Magic Mouse",
            detail: "Slide along the sides of a Magic Mouse for volume and brightness. Experimental.",
            isOn: $trackpad.settings.magicMouse
        )
        SettingToggle(
            title: "Let corners run shell commands",
            detail: "Off unless you turn it on. A command runs with your permissions.",
            isOn: Binding(
                get: { trackpad.settings.allowShellCommands },
                set: { on in
                    if on { confirmingShell = true } else { trackpad.settings.allowShellCommands = false }
                }
            )
        )
        .confirmationDialog("Let corners run shell commands?", isPresented: $confirmingShell) {
            Button("Allow Shell Commands", role: .destructive) { trackpad.settings.allowShellCommands = true }
        } message: {
            Text("A command runs with your permissions every time you double-tap its corner. Only use commands you wrote or fully understand.")
        }
    }
}

/// Resets every trackpad setting, after asking.
struct TrackpadResetButton: View {
    @EnvironmentObject private var trackpad: TrackpadManager
    @State private var confirming = false

    var body: some View {
        Button("Reset Trackpad Settings…", role: .destructive) { confirming = true }
            .confirmationDialog("Reset every trackpad setting?", isPresented: $confirming) {
                Button("Reset", role: .destructive) {
                    withAnimation(.smooth) { trackpad.resetToDefaults() }
                }
            } message: {
                Text("Edges, corners, feel and accident settings go back to their defaults. Gestures stay \(trackpad.settings.isEnabled ? "on" : "off").")
            }
    }
}
