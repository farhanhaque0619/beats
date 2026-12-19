import EdgeGestures
import SwiftUI

/// Trackpad in the menu bar panel: the master switch always, quick settings when expanded.
struct TrackpadPanelSection: View {
    @EnvironmentObject private var trackpad: TrackpadManager
    @EnvironmentObject private var model: SoundModel
    @Environment(\.openWindow) private var openWindow
    @AppStorage("panelTrackpadExpanded") private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.smooth(duration: 0.25)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        SectionLabel("Trackpad")
                        Image(systemName: "circle.fill")
                            .font(.system(size: 6))
                            .foregroundStyle(trackpad.statusColor)
                        Text(trackpad.statusTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isExpanded ? "Hide trackpad settings" : "Show trackpad settings")
                Spacer()
                TrackpadSwitch(title: "Trackpad gestures", hidesLabel: true)
                    .controlSize(.small)
                    .help("Turn trackpad edges and corners on or off")
            }

            TrackpadStatusBanner(compact: true)

            if isExpanded {
                expanded
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .onAppear { trackpad.beginViewing("panel", touches: isExpanded) }
        .onDisappear { trackpad.endViewing("panel") }
        .onChange(of: isExpanded) { _, expanded in trackpad.beginViewing("panel", touches: expanded) }
    }

    private var expanded: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Button {
                    model.selectedProfileID = Page.trackpad
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    TrackpadDiagram(
                        settings: trackpad.settings,
                        surface: trackpad.surface,
                        activeEdge: trackpad.activeEdge,
                        flashedCorner: trackpad.flashedCorner,
                        touches: trackpad.liveTouches.points,
                        compact: true,
                        isLive: trackpad.settings.isEnabled
                    )
                    .frame(width: 128, height: 84)
                }
                .buttonStyle(.plain)
                .help("Open the Trackpad page")

                VStack(spacing: 6) {
                    LevelRow(title: "Volume", symbol: trackpad.isMuted ? "speaker.slash" : "speaker.wave.2",
                             value: trackpad.volume, dimmed: trackpad.isMuted, compact: true)
                    LevelRow(title: "Brightness", symbol: "sun.max", value: trackpad.brightness, compact: true)
                    LevelRow(title: "Keys", symbol: "keyboard", value: trackpad.keyboardLight, compact: true)
                }
            }

            HStack(spacing: 14) {
                Toggle("Quick Mute", isOn: $trackpad.settings.quickMute)
                Toggle("Media Strip", isOn: $trackpad.settings.mediaStrip)
            }
            .toggleStyle(.checkbox)
            .font(.callout)

            HStack(spacing: 8) {
                Text("Haptics").font(.callout)
                Spacer(minLength: 4)
                Picker("Haptics", selection: $trackpad.settings.haptics) {
                    ForEach(HapticStrength.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }

            compactSlider("Sensitivity", value: $trackpad.settings.sensitivity, range: 0...1)
            compactSlider("Edge width", value: $trackpad.settings.edgeWidth, range: TrackpadSettings.edgeWidthRange,
                          text: String(format: "%.0f mm", trackpad.settings.edgeWidth))
        }
        .padding(.top, 2)
    }

    private func compactSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, text: String? = nil) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.callout)
                .frame(width: 78, alignment: .leading)
            Slider(value: value, in: range) { Text(title) }
                .labelsHidden()
                .controlSize(.small)
            if let text {
                Text(text)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)
            }
        }
    }
}
