import Foundation

/// The continuous controls an edge can drive.
public enum ContinuousControl: String, Sendable, CaseIterable {
    case volume, brightness, keyboardBacklight

    public var title: String {
        switch self {
        case .volume: "Volume"
        case .brightness: "Brightness"
        case .keyboardBacklight: "Keyboard Light"
        }
    }

    public var symbol: String {
        switch self {
        case .volume: "speaker.wave.2"
        case .brightness: "sun.max"
        case .keyboardBacklight: "keyboard"
        }
    }
}

/// What an edge is for, after Swap Sides and Media Strip are taken into account.
public enum EdgeRole: Equatable, Sendable {
    case control(ContinuousControl)
    case tracks
    case off

    public var title: String {
        switch self {
        case .control(let control): control.title
        case .tracks: "Tracks"
        case .off: "Off"
        }
    }

    public var symbol: String {
        switch self {
        case .control(let control): control.symbol
        case .tracks: "forward.end.alt"
        case .off: "circle.dashed"
        }
    }
}

public enum HapticStrength: String, Codable, CaseIterable, Identifiable, Sendable {
    case off, light, medium, strong
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
}

/// Where along the side edges a slide may begin, measured up from the bottom.
public enum ActiveArea: String, Codable, CaseIterable, Identifiable, Sendable {
    case anywhere, bottomThreeQuarters, bottomHalf, bottomQuarter

    public var id: String { rawValue }

    public var fraction: Double {
        switch self {
        case .anywhere: 1
        case .bottomThreeQuarters: 0.75
        case .bottomHalf: 0.5
        case .bottomQuarter: 0.25
        }
    }

    public var title: String {
        switch self {
        case .anywhere: "Anywhere"
        case .bottomThreeQuarters: "Bottom ¾"
        case .bottomHalf: "Bottom ½"
        case .bottomQuarter: "Bottom ¼"
        }
    }
}

public enum RequiredModifier: String, Codable, CaseIterable, Identifiable, Sendable {
    case off, fn, option
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: "Off"
        case .fn: "Fn"
        case .option: "Option"
        }
    }
}

public enum SwipeDirection: String, Codable, CaseIterable, Identifiable, Sendable {
    case rightIsNext, leftIsNext
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .rightIsNext: "Swipe right for next"
        case .leftIsNext: "Swipe left for next"
        }
    }
}

/// The kinds of touch surface Overdrive listens to.
public enum SurfaceKind: String, Sendable {
    case builtInTrackpad, magicTrackpad, magicMouse, unknown
}

/// Every Trackpad setting. Stored as one JSON value so presets and Reset apply atomically.
public struct TrackpadSettings: Codable, Equatable, Sendable {
    // Master switch
    public var isEnabled = false

    // Edges (physical sides; what each one does depends on Swap Sides and Media Strip)
    public var leftEdgeEnabled = true
    public var rightEdgeEnabled = true
    public var topEdgeEnabled = true
    public var bottomEdgeEnabled = true
    /// Brightness on the right, volume on the left.
    public var swapSides = false
    /// Bottom edge swipes skip tracks; optional double tap plays and pauses.
    public var mediaStrip = true
    public var swipeDirection = SwipeDirection.rightIsNext
    public var bottomDoubleTapPlayPause = false

    // Corners
    public var topLeft = CornerBinding(.screenshotToolbar)
    public var topRight = CornerBinding(.muteSound)
    public var bottomLeft = CornerBinding(.sleepDisplay)
    public var bottomRight = CornerBinding(.lockScreen)
    /// Master switch for corners set to Mute Sound.
    public var quickMute = true
    /// Shell commands run with your permissions, so they need a separate yes.
    public var allowShellCommands = false

    // Feel
    /// Strip width in millimetres.
    public var edgeWidth: Double = 7
    /// Corner zone side in millimetres.
    public var cornerSize: Double = 15
    /// 0 needs the most travel per step, 1 the least. See `stepDistance`.
    public var sensitivity: Double = 0.65
    public var activeArea = ActiveArea.anywhere
    public var doubleTapInterval: Double = 0.3
    public var doubleTapDistance: Double = 8
    public var slideThreshold: Double = 2.5
    public var haptics = HapticStrength.medium

    // Behavior
    public var fineControl = true
    public var preciseSliding = false
    public var holdPointer = true
    public var requiredModifier = RequiredModifier.off
    public var magicMouse = false

    public init() {}

    public static let edgeWidthRange: ClosedRange<Double> = 3...15
    public static let cornerSizeRange: ClosedRange<Double> = 8...25
    public static let doubleTapIntervalRange: ClosedRange<Double> = 0.15...0.6
    public static let doubleTapDistanceRange: ClosedRange<Double> = 3...15
    public static let slideThresholdRange: ClosedRange<Double> = 1...6

    /// Millimetres of travel per step: 10 mm at the lowest sensitivity, 2.5 mm at the highest.
    /// The default (about 5 mm) gives roughly 16 steps over the height of a MacBook trackpad,
    /// the same 16 steps the volume keys have.
    public var stepDistance: Double {
        10 - 7.5 * min(max(sensitivity, 0), 1)
    }

    // MARK: - Mapping

    public func isEdgeEnabled(_ edge: TrackpadEdge) -> Bool {
        switch edge {
        case .left: leftEdgeEnabled
        case .right: rightEdgeEnabled
        case .top: topEdgeEnabled
        case .bottom: bottomEdgeEnabled
        }
    }

    public mutating func setEdge(_ edge: TrackpadEdge, enabled: Bool) {
        switch edge {
        case .left: leftEdgeEnabled = enabled
        case .right: rightEdgeEnabled = enabled
        case .top: topEdgeEnabled = enabled
        case .bottom: bottomEdgeEnabled = enabled
        }
    }

    /// What `edge` does with the current settings.
    public func role(of edge: TrackpadEdge) -> EdgeRole {
        guard isEdgeEnabled(edge) else { return .off }
        switch edge {
        case .right: return .control(swapSides ? .brightness : .volume)
        case .left: return .control(swapSides ? .volume : .brightness)
        case .top: return .control(.keyboardBacklight)
        case .bottom: return mediaStrip ? .tracks : .off
        }
    }

    public func binding(for corner: Corner) -> CornerBinding {
        switch corner {
        case .topLeft: topLeft
        case .topRight: topRight
        case .bottomLeft: bottomLeft
        case .bottomRight: bottomRight
        }
    }

    public mutating func setBinding(_ binding: CornerBinding, for corner: Corner) {
        switch corner {
        case .topLeft: topLeft = binding
        case .topRight: topRight = binding
        case .bottomLeft: bottomLeft = binding
        case .bottomRight: bottomRight = binding
        }
    }

    /// Whether double-tapping `corner` will do something right now.
    public func isCornerActive(_ corner: Corner) -> Bool {
        let binding = binding(for: corner)
        switch binding.action {
        case .off: return false
        case .muteSound: return quickMute
        case .shellCommand: return allowShellCommands && binding.isComplete
        default: return binding.isComplete
        }
    }

    /// The engine configuration for one kind of surface.
    public func engineConfig(for surface: SurfaceKind) -> EngineConfig {
        var config = EngineConfig()
        config.edgeWidth = edgeWidth
        config.cornerSize = cornerSize
        config.stepDistance = stepDistance
        config.activeAreaFraction = activeArea.fraction
        config.slideStartDistance = slideThreshold
        config.doubleTapInterval = doubleTapInterval
        config.doubleTapDistance = doubleTapDistance
        config.fineControl = fineControl
        config.preciseSliding = preciseSliding
        config.requireModifier = requiredModifier != .off
        // A tap can drift a little further than a slide needs to commit, but never so far
        // that a deliberate short slide reads as a tap.
        config.maxTapMovement = max(3, slideThreshold)

        for edge in TrackpadEdge.allCases {
            switch role(of: edge) {
            case .control: config.setBehavior(.slide, for: edge)
            case .tracks: config.setBehavior(.swipe, for: edge)
            case .off: config.setBehavior(.off, for: edge)
            }
        }
        config.corners = Set(Corner.allCases.filter(isCornerActive))
        config.bottomEdgeDoubleTap = mediaStrip && bottomEdgeEnabled && bottomDoubleTapPlayPause

        if surface == .magicMouse {
            // On a mouse only the two long sides make sense, and fingers resting on the shell
            // are normal rather than a sign of a scroll.
            config.top = .off
            config.bottom = .off
            config.corners = []
            config.bottomEdgeDoubleTap = false
            config.ignoresContactsOutsideEdges = true
            config.activeAreaFraction = 1
        }
        return config
    }

    /// Whether a bottom-edge swipe in `direction` (+1 rightward) means the next track.
    public func swipeMeansNext(_ direction: Int) -> Bool {
        swipeDirection == .rightIsNext ? direction > 0 : direction < 0
    }

    // MARK: - Codable

    enum CodingKeys: String, CodingKey {
        case isEnabled, leftEdgeEnabled, rightEdgeEnabled, topEdgeEnabled, bottomEdgeEnabled
        case swapSides, mediaStrip, swipeDirection, bottomDoubleTapPlayPause
        case topLeft, topRight, bottomLeft, bottomRight, quickMute, allowShellCommands
        case edgeWidth, cornerSize, sensitivity, activeArea, doubleTapInterval, doubleTapDistance
        case slideThreshold, haptics, fineControl, preciseSliding, holdPointer, requiredModifier, magicMouse
    }

    /// Missing or unreadable values fall back to their defaults, so settings saved by an older
    /// or newer version never fail to load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        let d = TrackpadSettings()
        isEnabled = value(.isEnabled, d.isEnabled)
        leftEdgeEnabled = value(.leftEdgeEnabled, d.leftEdgeEnabled)
        rightEdgeEnabled = value(.rightEdgeEnabled, d.rightEdgeEnabled)
        topEdgeEnabled = value(.topEdgeEnabled, d.topEdgeEnabled)
        bottomEdgeEnabled = value(.bottomEdgeEnabled, d.bottomEdgeEnabled)
        swapSides = value(.swapSides, d.swapSides)
        mediaStrip = value(.mediaStrip, d.mediaStrip)
        swipeDirection = value(.swipeDirection, d.swipeDirection)
        bottomDoubleTapPlayPause = value(.bottomDoubleTapPlayPause, d.bottomDoubleTapPlayPause)
        topLeft = value(.topLeft, d.topLeft)
        topRight = value(.topRight, d.topRight)
        bottomLeft = value(.bottomLeft, d.bottomLeft)
        bottomRight = value(.bottomRight, d.bottomRight)
        quickMute = value(.quickMute, d.quickMute)
        allowShellCommands = value(.allowShellCommands, d.allowShellCommands)
        edgeWidth = Self.clamp(value(.edgeWidth, d.edgeWidth), Self.edgeWidthRange)
        cornerSize = Self.clamp(value(.cornerSize, d.cornerSize), Self.cornerSizeRange)
        sensitivity = Self.clamp(value(.sensitivity, d.sensitivity), 0...1)
        activeArea = value(.activeArea, d.activeArea)
        doubleTapInterval = Self.clamp(value(.doubleTapInterval, d.doubleTapInterval), Self.doubleTapIntervalRange)
        doubleTapDistance = Self.clamp(value(.doubleTapDistance, d.doubleTapDistance), Self.doubleTapDistanceRange)
        slideThreshold = Self.clamp(value(.slideThreshold, d.slideThreshold), Self.slideThresholdRange)
        haptics = value(.haptics, d.haptics)
        fineControl = value(.fineControl, d.fineControl)
        preciseSliding = value(.preciseSliding, d.preciseSliding)
        holdPointer = value(.holdPointer, d.holdPointer)
        requiredModifier = value(.requiredModifier, d.requiredModifier)
        magicMouse = value(.magicMouse, d.magicMouse)
    }

    private static func clamp(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : range.lowerBound
    }
}

/// One-click corner layouts.
public enum CornerPreset: String, CaseIterable, Identifiable, Sendable {
    /// Mute top right, screenshot toolbar top left, lock bottom right, sleep display bottom left.
    case standard
    /// Mission Control top left, mute top right, lock bottom left. Bottom right stays as it is.
    case classic
    case allOff

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .standard: "Default"
        case .classic: "Classic"
        case .allOff: "All Off"
        }
    }

    public var detail: String {
        switch self {
        case .standard: "Mute, Screenshot toolbar, Lock Screen and Sleep Display."
        case .classic: "Mission Control, Mute and Lock Screen. Bottom right stays your choice."
        case .allOff: "Turn every corner off."
        }
    }

    public func apply(to settings: inout TrackpadSettings) {
        switch self {
        case .standard:
            settings.topLeft = CornerBinding(.screenshotToolbar)
            settings.topRight = CornerBinding(.muteSound)
            settings.bottomLeft = CornerBinding(.sleepDisplay)
            settings.bottomRight = CornerBinding(.lockScreen)
        case .classic:
            settings.topLeft = CornerBinding(.missionControl)
            settings.topRight = CornerBinding(.muteSound)
            settings.bottomLeft = CornerBinding(.lockScreen)
        case .allOff:
            for corner in Corner.allCases { settings.setBinding(.off, for: corner) }
        }
    }

    /// The preset the corners currently match, if any.
    public static func matching(_ settings: TrackpadSettings) -> CornerPreset? {
        allCases.first { preset in
            var copy = settings
            preset.apply(to: &copy)
            return Corner.allCases.allSatisfy { copy.binding(for: $0) == settings.binding(for: $0) }
        }
    }
}
