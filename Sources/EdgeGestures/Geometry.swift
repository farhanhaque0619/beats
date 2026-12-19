import Foundation

/// One of the four sides of a trackpad.
public enum TrackpadEdge: String, CaseIterable, Codable, Sendable, Identifiable {
    case left, right, top, bottom

    public var id: String { rawValue }

    /// Left and right run up and down; slides along them move on the y axis.
    public var isVertical: Bool { self == .left || self == .right }

    public var title: String {
        switch self {
        case .left: "Left edge"
        case .right: "Right edge"
        case .top: "Top edge"
        case .bottom: "Bottom edge"
        }
    }
}

/// One of the four corners of a trackpad.
public enum Corner: String, CaseIterable, Codable, Sendable, Identifiable {
    case topLeft, topRight, bottomLeft, bottomRight

    public var id: String { rawValue }
    public var isTop: Bool { self == .topLeft || self == .topRight }
    public var isLeft: Bool { self == .topLeft || self == .bottomLeft }

    public var title: String {
        switch self {
        case .topLeft: "Top left"
        case .topRight: "Top right"
        case .bottomLeft: "Bottom left"
        case .bottomRight: "Bottom right"
        }
    }
}

/// Where a double tap can land.
public enum TapZone: Hashable, Sendable {
    case corner(Corner)
    case edge(TrackpadEdge)
}

/// The physical size of a touch surface in millimetres. Every distance the engine uses is in
/// millimetres so a setting feels the same on a 13-inch MacBook Air and a Magic Trackpad.
public struct SurfaceSize: Equatable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    /// Used when a device doesn't report its dimensions: roughly a 14-inch MacBook Pro.
    public static let standard = SurfaceSize(width: 140, height: 90)

    public var aspectRatio: Double { height > 0 ? width / height : 1.6 }
}

/// One finger in a frame, in normalized coordinates.
public struct TouchPoint: Equatable, Sendable {
    /// Stable for as long as the finger stays down.
    public var id: Int32
    /// 0 at the left edge, 1 at the right edge.
    public var x: Double
    /// 0 at the bottom edge (nearest you), 1 at the top edge (nearest the keyboard).
    public var y: Double
    /// False while the finger is hovering, lifting or already gone.
    public var isTouching: Bool

    public init(id: Int32, x: Double, y: Double, isTouching: Bool = true) {
        self.id = id
        self.x = x
        self.y = y
        self.isTouching = isTouching
    }
}

/// Everything one device reported at one moment.
public struct TouchFrame: Sendable {
    /// Seconds on a monotonic clock. Only differences matter.
    public var time: TimeInterval
    public var touches: [TouchPoint]

    public init(time: TimeInterval, touches: [TouchPoint]) {
        self.time = time
        self.touches = touches
    }
}

/// Keyboard and mouse state sampled alongside a frame.
public struct FrameContext: Sendable {
    /// Shift and Option are both held: the keyboard's quarter-step chord.
    public var fineModifiersHeld: Bool
    /// The modifier that "Require Fn or Option" asks for is held. True when nothing is required.
    public var requiredModifierHeld: Bool
    /// A mouse button is down, so a one-finger movement is a drag that belongs to the system.
    public var mouseButtonDown: Bool

    public init(fineModifiersHeld: Bool = false, requiredModifierHeld: Bool = true, mouseButtonDown: Bool = false) {
        self.fineModifiersHeld = fineModifiersHeld
        self.requiredModifierHeld = requiredModifierHeld
        self.mouseButtonDown = mouseButtonDown
    }
}

/// What the engine reports. The host turns these into key presses, haptics and UI.
public enum GestureEvent: Equatable, Sendable {
    /// A lone finger landed in an edge strip or a corner zone. The host can note where the
    /// pointer is now, so it can hold it there if this becomes a slide.
    case touchBegan
    /// The touch committed to a slide (or a swipe, on a swipe edge). Hold the pointer still.
    case began(TrackpadEdge)
    /// One step along the edge. +1 is up on the side edges and right on the top and bottom.
    case step(TrackpadEdge, direction: Int, quarter: Bool)
    /// A swipe edge crossed its swipe distance. Fires once per touch.
    case swiped(TrackpadEdge, direction: Int)
    /// The slide or swipe is over. Release the pointer.
    case ended(TrackpadEdge)
    /// A touch landed where it could complete a double tap. Tap-to-click is about to make a
    /// click; the host can swallow it so a double tap never turns into a double click.
    case possibleDoubleTap(TapZone)
    /// The touch announced by `possibleDoubleTap` turned out not to be a tap.
    case doubleTapCancelled(TapZone)
    case doubleTapped(TapZone)
}
