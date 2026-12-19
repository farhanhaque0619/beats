import EdgeGestures
import SwiftUI

/// First-run setup in three steps: what it does, the permission it needs, and a try.
struct TrackpadSetupView: View {
    enum Step: Int, CaseIterable {
        case welcome, permission, tryIt
    }

    @EnvironmentObject private var trackpad: TrackpadManager
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.welcome
    @State private var finished = false
    @State private var stepsAtStart = 0

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .welcome: welcome
                case .permission: permission
                case .tryIt: tryIt
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(28)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))

            Divider()
            footer
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
        }
        .frame(width: 560, height: 520)
        .animation(.smooth(duration: 0.3), value: step)
        .animation(.smooth(duration: 0.3), value: trackpad.hasAccessibility)
        .onAppear {
            trackpad.isShowingSetup = true
            trackpad.beginViewing("setup", touches: true)
        }
        .onDisappear {
            trackpad.endViewing("setup")
            trackpad.isShowingSetup = false
            if !finished { trackpad.cancelSetup() }
            step = .welcome
            finished = false
        }
        .onChange(of: step) { _, newStep in
            if newStep == .tryIt {
                stepsAtStart = trackpad.volumeSteps
                trackpad.enableForTrial()
            }
        }
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 18) {
            Text("Your trackpad has edges")
                .font(.system(size: 26, weight: .semibold, design: .rounded))
            Text("Slide a finger along an edge to change volume, brightness or keyboard light. Swipe along the bottom to skip tracks. Double-tap a corner for a shortcut.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TrackpadDiagram(settings: trackpad.settings, surface: trackpad.surface, isLive: true)
                .frame(height: 230)
            Text("Clicking, scrolling and every other gesture work just as before. Touches never leave your Mac.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var permission: some View {
        VStack(spacing: 18) {
            Image(systemName: trackpad.hasAccessibility ? "checkmark.shield.fill" : "lock.shield")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(trackpad.hasAccessibility ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .contentTransition(.symbolEffect(.replace))
            Text(trackpad.hasAccessibility ? "Permission granted" : "One permission")
                .font(.system(size: 26, weight: .semibold, design: .rounded))
            Text("macOS asks before an app can press keys for you. Overdrive needs Accessibility permission to press the volume, brightness and media keys, so you see the same on-screen display as the keyboard, and to hold the pointer still while you slide.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if trackpad.hasAccessibility {
                Label("You’re all set.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                VStack(spacing: 10) {
                    Button("Allow in System Settings…") { trackpad.requestAccessibility() }
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                    Text("Turn on Overdrive in Privacy & Security › Accessibility, then come back. This page updates by itself.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if trackpad.hasCompletedSetup || UserDefaults.standard.bool(forKey: SettingsKey.trackpadPrompted) {
                        Text("Already on but not working? Remove Overdrive from the list with the minus button and add it again.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                    }
                }
            }
            Spacer(minLength: 0)
            Text("Input Monitoring isn’t needed. Nothing is recorded or sent anywhere.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private var tryIt: some View {
        let tried = trackpad.volumeSteps > stepsAtStart
        return VStack(spacing: 16) {
            Text(tried ? "That’s it" : "Try it")
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .contentTransition(.opacity)
            Text(tried
                 ? "You just changed the volume from the edge of your trackpad. Corners, sensitivity and more are on the Trackpad page."
                 : "Put one finger on the right edge of your trackpad and slide it up and down.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TrackpadDiagram(
                settings: trackpad.settings,
                surface: trackpad.surface,
                activeEdge: trackpad.activeEdge,
                flashedCorner: trackpad.flashedCorner,
                touches: trackpad.liveTouches.points
            )
            .frame(height: 220)
            LevelRow(title: trackpad.isMuted ? "Volume (muted)" : "Volume",
                     symbol: trackpad.isMuted ? "speaker.slash" : "speaker.wave.2",
                     value: trackpad.volume, dimmed: trackpad.isMuted)
                .frame(maxWidth: 320)
            if !trackpad.hasAccessibility {
                Label("Gestures start once Accessibility is allowed.", systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            } else if trackpad.devices.isEmpty {
                Label(trackpad.statusDetail, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
        .animation(.smooth(duration: 0.3), value: tried)
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { s in
                    Circle()
                        .fill(s == step ? Color.primary.opacity(0.7) : Color.primary.opacity(0.18))
                        .frame(width: 7, height: 7)
                }
            }
            Spacer()
            if step != .welcome {
                Button("Back") { move(by: -1) }
            }
            switch step {
            case .welcome:
                Button("Continue") { move(by: 1) }
                    .keyboardShortcut(.defaultAction)
            case .permission:
                Button(trackpad.hasAccessibility ? "Continue" : "Skip for Now") { move(by: 1) }
                    .keyboardShortcut(trackpad.hasAccessibility ? KeyboardShortcut.defaultAction : KeyboardShortcut.cancelAction)
            case .tryIt:
                Button("Done") {
                    finished = true
                    trackpad.completeSetup()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func move(by offset: Int) {
        if let next = Step(rawValue: step.rawValue + offset) { step = next }
    }
}
