import EdgeGestures
import SwiftUI

/// The Trackpad page: edges and corners of the trackpad as controls and shortcuts.
struct TrackpadView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case corners = "Corners"
        case edges = "Edges"
        case feel = "Feel"
        case behavior = "Behavior"
        var id: String { rawValue }
    }

    @EnvironmentObject private var trackpad: TrackpadManager
    @AppStorage("trackpadTab") private var tab: Tab = .overview

    var body: some View {
        PageScroll {
            PageHeader(
                symbol: TrackpadUI.symbol,
                title: "Trackpad",
                subtitle: "Slide along an edge for volume, brightness and keyboard light. Double-tap a corner for a shortcut."
            ) {
                VStack(alignment: .trailing, spacing: 6) {
                    TrackpadSwitch(hidesLabel: true)
                        .controlSize(.large)
                    HStack(spacing: 5) {
                        Image(systemName: "circle.fill")
                            .font(.system(size: 7))
                            .foregroundStyle(trackpad.statusColor)
                        Text(trackpad.statusTitle)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            TrackpadStatusBanner()

            Picker("Section", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)

            if let message = trackpad.lastAction {
                Label(message, systemImage: "hand.tap")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassSurface(cornerRadius: 100)
                    .frame(maxWidth: .infinity)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Group {
                switch tab {
                case .overview: overview
                case .corners: corners
                case .edges: edges
                case .feel: feel
                case .behavior: behavior
                }
            }
            .transition(.opacity)
        }
        .navigationTitle("Trackpad")
        .animation(.smooth(duration: 0.3), value: trackpad.lastAction)
        .animation(.smooth(duration: 0.25), value: tab)
        .animation(.smooth(duration: 0.3), value: trackpad.status)
        .onAppear { trackpad.beginViewing("page", touches: true) }
        .onDisappear { trackpad.endViewing("page") }
    }

    // MARK: Overview

    private var diagram: some View {
        TrackpadDiagram(
            settings: trackpad.settings,
            surface: trackpad.surface,
            activeEdge: trackpad.activeEdge,
            flashedCorner: trackpad.flashedCorner,
            touches: trackpad.liveTouches.points,
            isLive: trackpad.settings.isEnabled
        )
    }

    @ViewBuilder
    private var overview: some View {
        HStack(alignment: .top, spacing: 16) {
            Card(title: "Your Trackpad", symbol: "hand.point.up.left",
                 info: "The strips along the edges and the squares in the corners are drawn to scale. Touch your trackpad to see your fingers here.") {
                diagram
                    .frame(minHeight: 220, maxHeight: 340)
                Explainer(trackpad.settings.isEnabled
                    ? "Touch your trackpad to see your fingers on the map."
                    : "Gestures are off. Touch your trackpad to see your fingers anyway.")
            }
            VStack(spacing: 16) {
                levelsCard
                devicesCard
            }
            .frame(width: 290)
        }

        Card(title: "How It Works", symbol: "questionmark.circle") {
            VStack(alignment: .leading, spacing: 10) {
                HowRow(symbol: "arrow.up.and.down", title: "Slide along an edge",
                       detail: "Volume, brightness and keyboard light move in the same steps as their keys, with the same on-screen display. Hold Shift-Option for quarter steps.")
                HowRow(symbol: "arrow.left.and.right", title: "Swipe along the bottom",
                       detail: "Skips to the next or previous track.")
                HowRow(symbol: "hand.tap", title: "Double-tap a corner",
                       detail: "Runs that corner’s shortcut. A single tap does nothing, so clicking works as usual.")
                HowRow(symbol: "hand.raised", title: "Everything else is untouched",
                       detail: "Only a single finger that starts in an edge strip counts. Scrolling, pinching, dragging and system swipes work as always.")
                HowRow(symbol: "lock", title: "Private",
                       detail: "Touches are read on your Mac and never leave it. Nothing is recorded.")
            }
        }
    }

    private var levelsCard: some View {
        Card(title: "Levels", symbol: "slider.horizontal.3") {
            LevelRow(title: trackpad.isMuted ? "Volume (muted)" : "Volume",
                     symbol: trackpad.isMuted ? "speaker.slash" : "speaker.wave.2",
                     value: trackpad.volume, dimmed: trackpad.isMuted)
            LevelRow(title: "Brightness", symbol: "sun.max", value: trackpad.brightness)
            LevelRow(title: "Keyboard Light", symbol: "keyboard", value: trackpad.keyboardLight)
        }
    }

    private var devicesCard: some View {
        Card(title: "Devices", symbol: "rectangle.and.hand.point.up.left") {
            if trackpad.devices.isEmpty {
                Text(trackpad.isSupported ? "No trackpad is being listened to." : "Not available on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(trackpad.devices) { device in
                HStack(spacing: 10) {
                    DeviceBadge(symbol: device.symbol, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.name)
                        Text("\(Int(device.surface.width.rounded())) × \(Int(device.surface.height.rounded())) mm"
                             + (device.hasActuator ? " · Haptics" : ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: Tabs

    private var corners: some View {
        Card(title: "Corners", symbol: "square.dashed",
             info: "Double-tap inside a corner square to run its action. Taps must be quick and land close together; a single tap is left alone.",
             trailing: { CornerPresetPicker() }) {
            VStack(alignment: .leading, spacing: 14) {
                TrackpadCornerControls()
            }
        }
    }

    @ViewBuilder
    private var edges: some View {
        Card(title: "Edges", symbol: "rectangle.portrait.and.arrow.right",
             info: "A slide starts with one finger in an edge strip and moves along it. If it starts in a corner and slides, the slide wins.") {
            VStack(alignment: .leading, spacing: 14) {
                TrackpadEdgeControls()
            }
        }
        Card(title: "Media Strip", symbol: "forward.end.alt") {
            VStack(alignment: .leading, spacing: 14) {
                TrackpadMediaControls()
            }
        }
    }

    @ViewBuilder
    private var feel: some View {
        Card(title: "Feel", symbol: "hand.point.up") {
            VStack(alignment: .leading, spacing: 16) {
                TrackpadFeelControls()
            }
        }
        Card(title: "Zones", symbol: "square.split.2x2") {
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 16) {
                    TrackpadZoneControls()
                }
                diagram
                    .frame(width: 260, height: 180)
            }
        }
    }

    @ViewBuilder
    private var behavior: some View {
        Card(title: "Avoid Accidental Touches", symbol: "hand.raised",
             info: "A palm or a resting thumb is the usual cause of an unwanted change. These settings decide what counts.") {
            VStack(alignment: .leading, spacing: 16) {
                TrackpadAccidentControls()
            }
        }
        Card(title: "Behavior", symbol: "gearshape") {
            VStack(alignment: .leading, spacing: 14) {
                TrackpadBehaviorControls()
            }
        }
        Card(title: "Permission & Privacy", symbol: "lock.shield") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(trackpad.hasAccessibility ? "Accessibility is allowed" : "Accessibility isn’t allowed yet",
                          systemImage: trackpad.hasAccessibility ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(trackpad.hasAccessibility ? AnyShapeStyle(.green) : AnyShapeStyle(.orange))
                    Spacer()
                    Button(trackpad.hasAccessibility ? "Open Settings" : "Allow…") {
                        if trackpad.hasAccessibility {
                            trackpad.openAccessibilitySettings()
                        } else {
                            trackpad.requestAccessibility()
                        }
                    }
                    .controlSize(.small)
                }
                Explainer("Accessibility lets Overdrive press the volume, brightness and media keys and hold the pointer still while you slide. Input Monitoring isn’t needed. Touches are read on your Mac and never leave it.")
                Explainer("After an update, macOS sometimes forgets the permission. If gestures stop, remove Overdrive from the Accessibility list and allow it again.")
            }
        }
        HStack {
            Spacer()
            TrackpadResetButton()
        }
    }
}

private struct HowRow: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .frame(width: 20)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A level with its icon, a meter and a percentage. nil means this Mac can't report it.
struct LevelRow: View {
    let title: String
    let symbol: String
    let value: Double?
    var dimmed = false
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 5) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .frame(width: 16)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(compact ? Font.caption : Font.callout)
                Spacer()
                Text(value.map(Format.percent) ?? "—")
                    .font((compact ? Font.caption : Font.callout).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            MeterBar(value: value ?? 0, height: compact ? 4 : 6)
                .opacity(dimmed || value == nil ? 0.4 : 1)
        }
        .animation(.smooth(duration: 0.2), value: value)
    }
}
