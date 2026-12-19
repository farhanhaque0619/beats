import Foundation

/// What an edge does when a finger moves along it.
public enum EdgeBehavior: Equatable, Sendable {
    case off
    /// Continuous: one step per `stepDistance` of travel, in either direction.
    case slide
    /// Discrete: one event once the finger travels `swipeDistance`, then nothing until it lifts.
    case swipe
}

/// The engine's tuning. Distances are millimetres, times are seconds.
public struct EngineConfig: Equatable, Sendable {
    public var left: EdgeBehavior = .slide
    public var right: EdgeBehavior = .slide
    public var top: EdgeBehavior = .slide
    public var bottom: EdgeBehavior = .swipe
    /// Corners that have an action. Others don't take part in tap detection.
    public var corners: Set<Corner> = Set(Corner.allCases)
    /// Double-tapping the bottom edge (outside the corners) is its own gesture.
    public var bottomEdgeDoubleTap = false

    /// How far in from each side the edge strips reach.
    public var edgeWidth: Double = 7
    /// The side of each square corner zone.
    public var cornerSize: Double = 15
    /// Travel along an edge for one full step.
    public var stepDistance: Double = 5
    /// On the side edges, a slide may only begin in this fraction of the edge, measured from
    /// the bottom. 1 means anywhere. Keeps thumbs resting near the keyboard from counting.
    public var activeAreaFraction: Double = 1
    /// Travel along the edge before a touch commits to being a slide.
    public var slideStartDistance: Double = 2.5
    /// Travel along a swipe edge before the swipe fires.
    public var swipeDistance: Double = 12

    /// Longest a touch can last and still be a tap.
    public var maxTapDuration: TimeInterval = 0.3
    /// Furthest a touch can wander and still be a tap.
    public var maxTapMovement: Double = 3
    /// Longest gap between the first tap lifting and the second landing.
    public var doubleTapInterval: TimeInterval = 0.3
    /// Furthest apart the two taps of a double tap can land.
    public var doubleTapDistance: Double = 8

    /// Trackpads drop a finger for a frame or two. A slide waits this long for it to return.
    public var lostFingerGrace: TimeInterval = 0.18
    /// A new finger this close to where a lost one vanished is treated as the same finger.
    public var reacquireDistance: Double = 8
    /// If frames stop arriving mid-slide (the device went away), end the slide after this long.
    public var staleTimeout: TimeInterval = 1.5

    /// Shift+Option while sliding splits each step into four quarter steps.
    public var fineControl = true
    /// Quarter steps all the time.
    public var preciseSliding = false
    /// Slides only start while `FrameContext.requiredModifierHeld` is true.
    public var requireModifier = false
    /// For a Magic Mouse: fingers resting on the shell outside the edge strips are ignored
    /// instead of cancelling the gesture.
    public var ignoresContactsOutsideEdges = false

    public init() {}

    public func behavior(of edge: TrackpadEdge) -> EdgeBehavior {
        switch edge {
        case .left: left
        case .right: right
        case .top: top
        case .bottom: bottom
        }
    }

    public mutating func setBehavior(_ behavior: EdgeBehavior, for edge: TrackpadEdge) {
        switch edge {
        case .left: left = behavior
        case .right: right = behavior
        case .top: top = behavior
        case .bottom: bottom = behavior
        }
    }

    /// True when nothing at all can trigger, so the host can stop listening.
    public var isInert: Bool {
        TrackpadEdge.allCases.allSatisfy { behavior(of: $0) == .off } && corners.isEmpty && !bottomEdgeDoubleTap
    }
}
