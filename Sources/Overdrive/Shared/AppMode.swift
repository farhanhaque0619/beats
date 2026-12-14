import AppKit
import SwiftUI

/// Equalizer Only: everything that reads or watches the Mac stops (system readings, battery
/// tracking, headphone battery levels, the menu bar readouts, the live spectrum and level
/// meters) and only the equalizer keeps running. Switches you turn on yourself, like Extra
/// Brightness or Keep Awake, keep working.
enum AppMode {
    /// Posted on the main thread when Equalizer Only is switched on or off.
    static let didChange = Notification.Name("overdrive.appModeDidChange")

    static var isEqualizerOnly: Bool { UserDefaults.standard.bool(forKey: SettingsKey.equalizerOnly) }

    @MainActor
    static func setEqualizerOnly(_ on: Bool) {
        guard on != isEqualizerOnly else { return }
        UserDefaults.standard.set(on, forKey: SettingsKey.equalizerOnly)
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    /// For toggles bound to the mode.
    @MainActor
    static var binding: Binding<Bool> {
        Binding(get: { isEqualizerOnly }, set: { setEqualizerOnly($0) })
    }
}

/// Shown in place of readings while Equalizer Only is on.
struct EqualizerOnlyNotice: View {
    var compact = false

    var body: some View {
        if compact {
            HStack(spacing: 8) {
                Image(systemName: "leaf")
                    .foregroundStyle(.green)
                Text("Readings are off")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button("Turn On") { AppMode.setEqualizerOnly(false) }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        } else {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "leaf.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Equalizer Only is on")
                        .font(.headline)
                    Text("Overdrive isn’t reading or watching anything on your Mac. Only the equalizer is running, plus any switch you turned on yourself, like Extra Brightness.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button("Turn Readings On") { AppMode.setEqualizerOnly(false) }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(cornerRadius: 22)
        }
    }
}
