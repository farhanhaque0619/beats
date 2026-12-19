import Foundation

/// Turns raw contact frames from one touch surface into edge slides, swipes and corner
/// double taps.
///
/// The engine is deliberately conservative. Only a touch that *starts* as the lone finger
/// inside an edge strip or a corner zone is considered at all; everything else (pointer
/// movement, scrolling, pinching, a palm) is ignored until every finger lifts.
///
/// ```
///  idle ──lone finger in a zone──▶ candidate ──moves along an edge──▶ tracking ◀─┐
///   ▲                                 │  │                               │        │ same finger
///   │                     lifts fast  │  └─moves across / 2nd finger─▶ spent     │ returns
///   │                     (a tap)     ▼                                   │       │
///   └──────────────────────────── (tap logic)          finger vanishes ─▶ lost ──┘
///                                                       └──grace expires──▶ ended
/// ```
///
/// Not thread-safe: feed it from one queue. It has no clock of its own; the host passes
/// frame times and calls `advance(to:)` at `nextDeadline` so timeouts fire without frames.
public final class GestureEngine {
    public var config: EngineConfig
    public var surface: SurfaceSize

    private var state: State = .idle
    private var pendingTap: PendingTap?
    private var lastFrameTime: TimeInterval = 0
    private var lastRelevantCount = 0

    public init(config: EngineConfig = EngineConfig(), surface: SurfaceSize = .standard) {
        self.config = config
        self.surface = surface
    }

    // MARK: - Public interface

    /// Nothing is in progress and no resources (pointer hold, click filter) are needed.
    public var isIdle: Bool {
        if case .idle = state { return true }
        return false
    }

    /// Whether the next frame's `FrameContext` matters. Sampling modifier keys and mouse buttons
    /// costs a little, so the host only does it while a touch is deciding what it is or sliding.
    public var needsContext: Bool {
        switch state {
        case .candidate, .tracking, .lost: true
        case .idle, .spent: false
        }
    }

    /// The edge of the slide or swipe in progress, if any.
    public var activeEdge: TrackpadEdge? {
        switch state {
        case .tracking(let t), .lost(let t, _): t.edge
        default: nil
        }
    }

    /// When the host should call `advance(to:)` if no frame arrives first.
    public var nextDeadline: TimeInterval? {
        switch state {
        case .idle, .spent:
            return nil
        case .lost(_, let since):
            return min(since + config.lostFingerGrace, lastFrameTime + config.staleTimeout)
        case .tracking:
            return lastFrameTime + config.staleTimeout
        case .candidate(let c):
            // Only a possible second tap holds anything (the host's click filter).
            guard c.secondTapZone != nil else { return nil }
            return c.startTime + config.maxTapDuration + 0.001
        }
    }

    /// Handles one frame and returns what happened, in order.
    public func process(_ frame: TouchFrame, context: FrameContext = FrameContext()) -> [GestureEvent] {
        var events = expire(at: frame.time)
        lastFrameTime = frame.time
        let relevant = relevantTouches(in: frame)
        lastRelevantCount = relevant.count
        let time = frame.time

        switch state {
        case .idle:
            begin(with: relevant, at: time, events: &events)

        case .spent:
            if relevant.isEmpty { state = .idle }

        case .candidate(var c):
            update(&c, with: relevant, at: time, context: context, events: &events)

        case .tracking(var t):
            if relevant.count > 1 {
                events.append(.ended(t.edge))
                state = .spent
            } else if let touch = relevant.first(where: { $0.id == t.id }) {
                move(&t, to: point(touch), context: context, events: &events)
                state = .tracking(t)
            } else if let touch = relevant.first {
                // A different lone finger: the same one under a new identifier, or a new touch.
                if distance(point(touch), t.last) <= config.reacquireDistance {
                    t.id = touch.id
                    move(&t, to: point(touch), context: context, events: &events)
                    state = .tracking(t)
                } else {
                    events.append(.ended(t.edge))
                    state = .spent
                }
            } else {
                state = .lost(t, since: time)
            }

        case .lost(var t, _):
            if relevant.isEmpty { break }
            if relevant.count == 1, let touch = relevant.first,
               touch.id == t.id || distance(point(touch), t.last) <= config.reacquireDistance {
                t.id = touch.id
                move(&t, to: point(touch), context: context, events: &events)
                state = .tracking(t)
            } else {
                events.append(.ended(t.edge))
                state = .spent
            }
        }
        return events
    }

    /// Fires timeouts that are due. Call at `nextDeadline` when no frame has arrived.
    public func advance(to time: TimeInterval) -> [GestureEvent] {
        expire(at: time)
    }

    /// Ends whatever is in progress, for example when gestures are paused or the device goes
    /// away. Fingers still down are ignored until they lift.
    public func cancel() -> [GestureEvent] {
        var events: [GestureEvent] = []
        switch state {
        case .tracking(let t), .lost(let t, _):
            events.append(.ended(t.edge))
        case .candidate(let c):
            if let zone = c.secondTapZone { events.append(.doubleTapCancelled(zone)) }
        case .idle, .spent:
            break
        }
        pendingTap = nil
        state = lastRelevantCount == 0 ? .idle : .spent
        return events
    }

    // MARK: - States

    private enum State {
        case idle
        case candidate(Candidate)
        case tracking(Tracking)
        case lost(Tracking, since: TimeInterval)
        case spent
    }

    private struct Point {
        var x: Double
        var y: Double
    }

    /// A lone finger that landed in a zone and hasn't decided what it is yet.
    private struct Candidate {
        var id: Int32
        var start: Point
        var startTime: TimeInterval
        var furthest: Double = 0
        var edges: [TrackpadEdge]
        var tapZone: TapZone?
        /// Set while this touch could be the second tap of a double tap.
        var secondTapZone: TapZone?
    }

    /// A committed slide or swipe.
    private struct Tracking {
        var id: Int32
        var edge: TrackpadEdge
        var behavior: EdgeBehavior
        var last: Point
        /// Slide travel since the last step, in millimetres.
        var residual: Double = 0
        /// Swipe travel since the touch landed.
        var travel: Double = 0
        var hasSwiped = false
    }

    private struct PendingTap {
        var zone: TapZone
        var position: Point
        var liftTime: TimeInterval
    }

    // MARK: - Transitions

    private func begin(with relevant: [TouchPoint], at time: TimeInterval, events: inout [GestureEvent]) {
        guard let touch = relevant.first else { return }
        guard relevant.count == 1 else {
            // Two or more fingers at once: scrolling, pinching, a system gesture.
            pendingTap = nil
            state = .spent
            return
        }
        let p = point(touch)
        let corner = corner(at: p)
        let edges = edges(at: p)
        let tapZone: TapZone? = corner.map(TapZone.corner)
            ?? ((config.bottomEdgeDoubleTap && isInStrip(p, .bottom)) ? .edge(.bottom) : nil)

        guard tapZone != nil || !edges.isEmpty else {
            // An ordinary touch. Ignore it, and it breaks any double tap in progress.
            pendingTap = nil
            state = .spent
            return
        }

        var candidate = Candidate(id: touch.id, start: p, startTime: time, edges: edges, tapZone: tapZone)
        events.append(.touchBegan)
        if let zone = tapZone, let pending = pendingTap, pending.zone == zone,
           time - pending.liftTime <= config.doubleTapInterval,
           distance(pending.position, p) <= config.doubleTapDistance {
            candidate.secondTapZone = zone
            events.append(.possibleDoubleTap(zone))
        } else {
            pendingTap = nil
        }
        state = .candidate(candidate)
    }

    private func update(
        _ c: inout Candidate, with relevant: [TouchPoint], at time: TimeInterval,
        context: FrameContext, events: inout [GestureEvent]
    ) {
        guard relevant.count <= 1 else {
            cancelSecondTap(&c, events: &events)
            pendingTap = nil
            state = .spent
            return
        }
        guard let touch = relevant.first(where: { $0.id == c.id }) else {
            if relevant.isEmpty {
                finishTap(&c, at: time, events: &events)
                state = .idle
            } else {
                cancelSecondTap(&c, events: &events)
                pendingTap = nil
                state = .spent
            }
            return
        }

        let p = point(touch)
        let dx = p.x - c.start.x
        let dy = p.y - c.start.y
        c.furthest = max(c.furthest, (dx * dx + dy * dy).squareRoot())
        if c.furthest > config.maxTapMovement || time - c.startTime > config.maxTapDuration {
            cancelSecondTap(&c, events: &events)
        }

        // Movement wins: a touch that starts in a corner and slides along an edge is a slide.
        if let edge = c.edges.first(where: { edge in
            let (along, across) = components(dx, dy, for: edge)
            return abs(along) >= config.slideStartDistance && abs(along) > abs(across)
        }) {
            cancelSecondTap(&c, events: &events)
            pendingTap = nil
            guard context.requiredModifierHeld || !config.requireModifier, !context.mouseButtonDown else {
                state = .spent
                return
            }
            let along = components(dx, dy, for: edge).along
            var t = Tracking(id: c.id, edge: edge, behavior: config.behavior(of: edge), last: p)
            events.append(.began(edge))
            if t.behavior == .swipe {
                t.travel = along
                checkSwipe(&t, events: &events)
            } else {
                t.residual = along
                emitSteps(&t, context: context, events: &events)
            }
            state = .tracking(t)
            return
        }

        // Moved the wrong way for every edge it could belong to: an ordinary pointer movement.
        let movedAcross = c.edges.isEmpty
            ? c.furthest > config.maxTapMovement
            : c.edges.allSatisfy { abs(components(dx, dy, for: $0).across) >= config.slideStartDistance }
        if movedAcross {
            cancelSecondTap(&c, events: &events)
            pendingTap = nil
            state = .spent
            return
        }
        state = .candidate(c)
    }

    private func finishTap(_ c: inout Candidate, at time: TimeInterval, events: inout [GestureEvent]) {
        let isTap = time - c.startTime <= config.maxTapDuration && c.furthest <= config.maxTapMovement
        guard isTap, let zone = c.tapZone else {
            cancelSecondTap(&c, events: &events)
            pendingTap = nil
            return
        }
        if c.secondTapZone == zone {
            events.append(.doubleTapped(zone))
            // A third tap starts a new double tap instead of pairing with the second.
            pendingTap = nil
        } else {
            pendingTap = PendingTap(zone: zone, position: c.start, liftTime: time)
        }
    }

    private func cancelSecondTap(_ c: inout Candidate, events: inout [GestureEvent]) {
        guard let zone = c.secondTapZone else { return }
        events.append(.doubleTapCancelled(zone))
        c.secondTapZone = nil
    }

    private func move(_ t: inout Tracking, to p: Point, context: FrameContext, events: inout [GestureEvent]) {
        // Only travel along the original edge counts, even if the finger wanders into a corner
        // or onto another edge.
        let delta = t.edge.isVertical ? p.y - t.last.y : p.x - t.last.x
        t.last = p
        switch t.behavior {
        case .swipe:
            t.travel += delta
            checkSwipe(&t, events: &events)
        case .slide, .off:
            t.residual += delta
            emitSteps(&t, context: context, events: &events)
        }
    }

    private func emitSteps(_ t: inout Tracking, context: FrameContext, events: inout [GestureEvent]) {
        let quarter = config.preciseSliding || (config.fineControl && context.fineModifiersHeld)
        let unit = max(config.stepDistance, 0.5) / (quarter ? 4 : 1)
        // A step needs a full unit of travel in one direction, so jitter around a boundary
        // can't flick up and down.
        while t.residual >= unit {
            t.residual -= unit
            events.append(.step(t.edge, direction: 1, quarter: quarter))
        }
        while t.residual <= -unit {
            t.residual += unit
            events.append(.step(t.edge, direction: -1, quarter: quarter))
        }
    }

    private func checkSwipe(_ t: inout Tracking, events: inout [GestureEvent]) {
        guard !t.hasSwiped, abs(t.travel) >= config.swipeDistance else { return }
        t.hasSwiped = true
        events.append(.swiped(t.edge, direction: t.travel > 0 ? 1 : -1))
    }

    private func expire(at time: TimeInterval) -> [GestureEvent] {
        var events: [GestureEvent] = []
        switch state {
        case .lost(let t, let since):
            if time - since >= config.lostFingerGrace || time - lastFrameTime >= config.staleTimeout {
                events.append(.ended(t.edge))
                state = .idle
            }
        case .tracking(let t):
            if time - lastFrameTime >= config.staleTimeout {
                events.append(.ended(t.edge))
                state = .idle
            }
        case .candidate(var c):
            if c.secondTapZone != nil, time - c.startTime > config.maxTapDuration {
                cancelSecondTap(&c, events: &events)
                state = .candidate(c)
            }
        case .idle, .spent:
            break
        }
        return events
    }

    // MARK: - Geometry

    private func point(_ touch: TouchPoint) -> Point {
        Point(x: touch.x * surface.width, y: touch.y * surface.height)
    }

    private func distance(_ a: Point, _ b: Point) -> Double {
        let dx = a.x - b.x
        let dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Movement split into along-the-edge and across-the-edge parts.
    private func components(_ dx: Double, _ dy: Double, for edge: TrackpadEdge) -> (along: Double, across: Double) {
        edge.isVertical ? (dy, dx) : (dx, dy)
    }

    private var stripWidth: Double {
        min(max(config.edgeWidth, 0.5), min(surface.width, surface.height) / 3)
    }

    private var cornerSide: Double {
        min(max(config.cornerSize, 1), min(surface.width, surface.height) / 2)
    }

    private func isInStrip(_ p: Point, _ edge: TrackpadEdge) -> Bool {
        switch edge {
        case .left: p.x <= stripWidth
        case .right: p.x >= surface.width - stripWidth
        case .bottom: p.y <= stripWidth
        case .top: p.y >= surface.height - stripWidth
        }
    }

    /// Edges whose strip contains `p` and where a slide may begin.
    private func edges(at p: Point) -> [TrackpadEdge] {
        TrackpadEdge.allCases.filter { edge in
            guard config.behavior(of: edge) != .off, isInStrip(p, edge) else { return false }
            if edge.isVertical, config.activeAreaFraction < 1 {
                return p.y <= config.activeAreaFraction * surface.height
            }
            return true
        }
    }

    private func corner(at p: Point) -> Corner? {
        let side = cornerSide
        return config.corners.first { corner in
            let inX = corner.isLeft ? p.x <= side : p.x >= surface.width - side
            let inY = corner.isTop ? p.y >= surface.height - side : p.y <= side
            return inX && inY
        }
    }

    private func relevantTouches(in frame: TouchFrame) -> [TouchPoint] {
        let down = frame.touches.filter(\.isTouching)
        guard config.ignoresContactsOutsideEdges else { return down }
        let tracked: Int32? = {
            switch state {
            case .candidate(let c): c.id
            case .tracking(let t), .lost(let t, _): t.id
            default: nil
            }
        }()
        return down.filter { touch in
            if touch.id == tracked { return true }
            let p = point(touch)
            return TrackpadEdge.allCases.contains { config.behavior(of: $0) != .off && isInStrip(p, $0) }
        }
    }
}
