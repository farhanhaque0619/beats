import Foundation

/// Everything a corner can do. Adding an action means adding a case here (with its title and
/// symbol) and one line in the app's dispatch table; the menus pick it up automatically.
public enum GestureAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    // Sound
    case muteSound
    case muteMicrophone
    // Media
    case playPause
    case nextTrack
    case previousTrack
    // Windows and spaces
    case missionControl
    case showDesktop
    case launchpad
    case notificationCenter
    // Screen and power
    case screenshotArea
    case screenshotToolbar
    case lockScreen
    case sleepDisplay
    case sleepMac
    // Your own
    case openApp
    case runShortcut
    case shellCommand

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: "Nothing"
        case .muteSound: "Mute Sound"
        case .muteMicrophone: "Mute Microphone"
        case .playPause: "Play or Pause"
        case .nextTrack: "Next Track"
        case .previousTrack: "Previous Track"
        case .missionControl: "Mission Control"
        case .showDesktop: "Show Desktop"
        case .launchpad: "Launchpad"
        case .notificationCenter: "Notification Center"
        case .screenshotArea: "Screenshot of an Area"
        case .screenshotToolbar: "Screenshot & Recording Toolbar"
        case .lockScreen: "Lock Screen"
        case .sleepDisplay: "Sleep Display"
        case .sleepMac: "Sleep Mac"
        case .openApp: "Open an App…"
        case .runShortcut: "Run a Shortcut…"
        case .shellCommand: "Run a Shell Command…"
        }
    }

    /// Fits inside a corner of the trackpad diagram.
    public var shortTitle: String {
        switch self {
        case .off: "Off"
        case .muteSound: "Mute"
        case .muteMicrophone: "Mic"
        case .playPause: "Play"
        case .nextTrack: "Next"
        case .previousTrack: "Back"
        case .missionControl: "Spaces"
        case .showDesktop: "Desktop"
        case .launchpad: "Apps"
        case .notificationCenter: "Alerts"
        case .screenshotArea: "Capture"
        case .screenshotToolbar: "Capture"
        case .lockScreen: "Lock"
        case .sleepDisplay: "Sleep"
        case .sleepMac: "Sleep Mac"
        case .openApp: "App"
        case .runShortcut: "Shortcut"
        case .shellCommand: "Command"
        }
    }

    /// An SF Symbol name.
    public var symbol: String {
        switch self {
        case .off: "circle.dashed"
        case .muteSound: "speaker.slash"
        case .muteMicrophone: "mic.slash"
        case .playPause: "playpause"
        case .nextTrack: "forward.end"
        case .previousTrack: "backward.end"
        case .missionControl: "rectangle.3.group"
        case .showDesktop: "desktopcomputer"
        case .launchpad: "square.grid.3x3"
        case .notificationCenter: "bell"
        case .screenshotArea: "camera.viewfinder"
        case .screenshotToolbar: "rectangle.dashed.badge.record"
        case .lockScreen: "lock"
        case .sleepDisplay: "moon"
        case .sleepMac: "powersleep"
        case .openApp: "arrow.up.forward.app"
        case .runShortcut: "wand.and.rays"
        case .shellCommand: "terminal"
        }
    }

    /// Actions that need something chosen: an app, a shortcut name or a command.
    public var needsArgument: Bool {
        self == .openApp || self == .runShortcut || self == .shellCommand
    }

    public enum Group: String, CaseIterable, Sendable {
        case sound = "Sound"
        case media = "Media"
        case windows = "Windows"
        case screen = "Screen & Power"
        case custom = "Your Own"
    }

    public var group: Group? {
        switch self {
        case .off: nil
        case .muteSound, .muteMicrophone: .sound
        case .playPause, .nextTrack, .previousTrack: .media
        case .missionControl, .showDesktop, .launchpad, .notificationCenter: .windows
        case .screenshotArea, .screenshotToolbar, .lockScreen, .sleepDisplay, .sleepMac: .screen
        case .openApp, .runShortcut, .shellCommand: .custom
        }
    }

    public static func actions(in group: Group) -> [GestureAction] {
        allCases.filter { $0.group == group }
    }
}

/// What a corner does, plus the app path, shortcut name or command some actions need.
public struct CornerBinding: Codable, Equatable, Sendable {
    public var action: GestureAction
    public var argument: String

    public init(_ action: GestureAction, argument: String = "") {
        self.action = action
        self.argument = argument
    }

    public static let off = CornerBinding(.off)

    enum CodingKeys: String, CodingKey { case action, argument }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // An action from a newer version decodes as "nothing" instead of failing the whole file.
        action = (try? c.decodeIfPresent(GestureAction.self, forKey: .action)) ?? .off
        argument = (try? c.decodeIfPresent(String.self, forKey: .argument)) ?? ""
    }

    /// The label for menus and the diagram: the app's or shortcut's own name when there is one.
    public var title: String {
        switch action {
        case .openApp where !argument.isEmpty:
            return "Open " + ((argument as NSString).lastPathComponent as NSString).deletingPathExtension
        case .runShortcut where !argument.isEmpty:
            return "Run “\(argument)”"
        default:
            return action.title
        }
    }

    public var shortTitle: String {
        switch action {
        case .openApp where !argument.isEmpty:
            return ((argument as NSString).lastPathComponent as NSString).deletingPathExtension
        default:
            return action.shortTitle
        }
    }

    /// False when the action needs an argument that hasn't been chosen.
    public var isComplete: Bool {
        !action.needsArgument || !argument.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
