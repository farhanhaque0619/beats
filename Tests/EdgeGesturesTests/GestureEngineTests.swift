import XCTest
@testable import EdgeGestures

/// Drives an engine with synthetic frames on a 100 × 80 mm surface, so a touch at
/// (97, 20) means 97 mm from the left edge and 20 mm up from the bottom edge.
private final class Harness {
    let engine: GestureEngine
    var time: TimeInterval = 100
    private(set) var log: [GestureEvent] = []

    init(_ configure: (inout EngineConfig) -> Void = { _ in }) {
        var config = EngineConfig()
        configure(&config)
        engine = GestureEngine(config: config, surface: SurfaceSize(width: 100, height: 80))
    }

    func touch(_ id: Int32 = 1, _ x: Double, _ y: Double, touching: Bool = true) -> TouchPoint {
        TouchPoint(id: id, x: x / 100, y: y / 80, isTouching: touching)
    }

    @discardableResult
    func frame(_ touches: [TouchPoint], after dt: TimeInterval = 0.01, context: FrameContext = FrameContext()) -> [GestureEvent] {
        time += dt
        let events = engine.process(TouchFrame(time: time, touches: touches), context: context)
        log += events
        return events
    }

    /// One finger at (x, y).
    @discardableResult
    func at(_ x: Double, _ y: Double, id: Int32 = 1, after dt: TimeInterval = 0.01, context: FrameContext = FrameContext()) -> [GestureEvent] {
        frame([touch(id, x, y)], after: dt, context: context)
    }

    @discardableResult
    func lift(after dt: TimeInterval = 0.01) -> [GestureEvent] {
        frame([], after: dt)
    }

    @discardableResult
    func advance(by dt: TimeInterval) -> [GestureEvent] {
        time += dt
        let events = engine.advance(to: time)
        log += events
        return events
    }

    @discardableResult
    func cancel() -> [GestureEvent] {
        let events = engine.cancel()
        log += events
        return events
    }

    /// Moves one finger in small increments, like a real trackpad reports it.
    @discardableResult
    func slide(from start: (Double, Double), to end: (Double, Double), id: Int32 = 1, frames: Int = 20,
               context: FrameContext = FrameContext()) -> [GestureEvent] {
        var events = at(start.0, start.1, id: id, context: context)
        for i in 1...frames {
            let f = Double(i) / Double(frames)
            events += at(start.0 + (end.0 - start.0) * f, start.1 + (end.1 - start.1) * f, id: id, context: context)
        }
        return events
    }

    /// A quick tap: down, one more frame, up. 30 ms in all.
    @discardableResult
    func tap(_ x: Double, _ y: Double, id: Int32 = 1, after dt: TimeInterval = 0.01) -> [GestureEvent] {
        var events = at(x, y, id: id, after: dt)
        events += at(x, y, id: id)
        events += lift()
        return events
    }
}

private func steps(_ events: [GestureEvent], quarter: Bool? = nil) -> Int {
    events.reduce(0) { total, event in
        guard case .step(_, let direction, let isQuarter) = event else { return total }
        if let quarter, quarter != isQuarter { return total }
        return total + direction
    }
}

private func stepCount(_ events: [GestureEvent]) -> Int {
    events.filter { if case .step = $0 { return true } else { return false } }.count
}

private func count(_ events: [GestureEvent], _ match: (GestureEvent) -> Bool) -> Int {
    events.filter(match).count
}

final class GestureEngineTests: XCTestCase {

    // MARK: - Slides

    func testSlideCommitsAfterThresholdThenSteps() {
        let h = Harness()
        XCTAssertEqual(h.at(97, 20), [.touchBegan])
        XCTAssertEqual(h.at(97, 21), [], "1 mm is below the 2.5 mm commit distance")
        XCTAssertEqual(h.at(97, 23), [.began(.right)], "3 mm commits but is less than one 5 mm step")
        XCTAssertEqual(h.at(97, 28), [.step(.right, direction: 1, quarter: false)])
        XCTAssertEqual(steps(h.at(97, 38)), 2)
        XCTAssertEqual(h.lift(), [], "a lift waits briefly in case the finger was only dropped")
        XCTAssertEqual(h.advance(by: 0.2), [.ended(.right)])
        XCTAssertTrue(h.engine.isIdle)
    }

    func testSlideDownGivesNegativeSteps() {
        let h = Harness()
        let events = h.slide(from: (3, 60), to: (3, 29))
        XCTAssertEqual(events.first, .touchBegan)
        XCTAssertTrue(events.contains(.began(.left)))
        XCTAssertEqual(steps(events), -6, "31 mm down at 5 mm per step")
    }

    func testSlideAlongTopEdgeUsesHorizontalTravel() {
        let h = Harness()
        let events = h.slide(from: (30, 77), to: (61, 77))
        XCTAssertTrue(events.contains(.began(.top)))
        XCTAssertEqual(steps(events), 6)
    }

    func testJitterAroundAStepBoundaryDoesNotFlipSteps() {
        let h = Harness()
        h.slide(from: (97, 20), to: (97, 26))
        XCTAssertEqual(steps(h.log), 1)
        for y in [24.0, 27, 23.5, 27.5, 24, 26] { h.at(97, y) }
        XCTAssertEqual(stepCount(h.log), 1, "wobbling by less than a step does nothing")
    }

    func testReversingDirectionNeedsAFullStep() {
        let h = Harness()
        h.slide(from: (97, 20), to: (97, 26)) // one step up, 1 mm left over
        h.at(97, 22)
        XCTAssertEqual(stepCount(h.log), 1)
        h.at(97, 19.5)
        XCTAssertEqual(steps(h.log), 0, "5.5 mm back down from the last step boundary gives one step down")
    }

    func testSlideKeepsItsEdgeWhenItRunsIntoACornerOrAnotherEdge() {
        let h = Harness()
        h.slide(from: (97, 30), to: (97, 78))
        let up = steps(h.log)
        XCTAssertGreaterThan(up, 0)
        XCTAssertTrue(h.log.allSatisfy { event in
            if case .step(let edge, _, _) = event { return edge == .right }
            return true
        })
        h.slide(from: (97, 78), to: (60, 78))
        XCTAssertEqual(steps(h.log), up, "sideways travel along the top doesn't drive the right edge")
        XCTAssertFalse(h.log.contains(.began(.top)))
    }

    // MARK: - Taps near edges and false positives

    func testQuickTapNearAnEdgeStaysATap() {
        let h = Harness()
        h.at(97, 40)
        h.at(97, 41)
        h.lift(after: 0.05)
        XCTAssertEqual(h.log, [.touchBegan])
        XCTAssertTrue(h.engine.isIdle)
    }

    func testMovingAcrossAnEdgeIsPointerMovement() {
        let h = Harness()
        h.slide(from: (96, 40), to: (88, 40))
        h.slide(from: (88, 40), to: (96, 70))
        XCTAssertEqual(h.log, [.touchBegan], "moving inward first means this was never an edge slide")
        h.lift()
        XCTAssertTrue(h.engine.isIdle)
    }

    func testDiagonalMovementDoesNotCommit() {
        let h = Harness()
        h.slide(from: (97, 30), to: (89, 36))
        XCTAssertFalse(h.log.contains(.began(.right)))
    }

    func testTouchThatStartsOutsideTheStripsIsIgnoredEvenIfItEntersOne() {
        let h = Harness()
        h.slide(from: (50, 40), to: (97, 40))
        h.slide(from: (97, 40), to: (97, 70))
        XCTAssertEqual(h.log, [])
    }

    func testTwoFingersLandingTogetherAreIgnored() {
        let h = Harness()
        for y in stride(from: 20.0, through: 60, by: 2) {
            h.frame([h.touch(1, 96, y), h.touch(2, 88, y)])
        }
        XCTAssertEqual(h.log, [], "a two-finger scroll that starts near an edge changes nothing")
    }

    func testSecondFingerSpendsACandidateUntilEveryFingerLifts() {
        let h = Harness()
        XCTAssertEqual(h.at(97, 20), [.touchBegan])
        h.frame([h.touch(1, 97, 20), h.touch(2, 50, 40)])
        for y in stride(from: 22.0, through: 50, by: 2) { h.frame([h.touch(1, 97, y)]) }
        XCTAssertEqual(h.log, [.touchBegan])
        h.lift()
        XCTAssertTrue(h.engine.isIdle)
        h.slide(from: (97, 20), to: (97, 40))
        XCTAssertTrue(h.log.contains(.began(.right)), "the next clean touch works again")
    }

    func testSecondFingerEndsASlide() {
        let h = Harness()
        h.slide(from: (97, 20), to: (97, 30))
        XCTAssertEqual(h.frame([h.touch(1, 97, 30), h.touch(2, 40, 40)]), [.ended(.right)])
        let before = stepCount(h.log)
        h.frame([h.touch(1, 97, 50), h.touch(2, 40, 40)])
        h.frame([h.touch(1, 97, 60)])
        XCTAssertEqual(stepCount(h.log), before)
    }

    func testHoveringContactsAreIgnored() {
        let h = Harness()
        h.frame([h.touch(1, 97, 20, touching: false)])
        h.frame([h.touch(1, 97, 40, touching: false)])
        XCTAssertEqual(h.log, [])
        XCTAssertTrue(h.engine.isIdle)
    }

    func testDisabledEdgeIsIgnored() {
        let h = Harness { $0.right = .off }
        h.slide(from: (97, 20), to: (97, 50))
        XCTAssertEqual(h.log, [])
    }

    func testRequireModifierBlocksSlidesWithoutIt() {
        let h = Harness { $0.requireModifier = true }
        h.slide(from: (97, 20), to: (97, 50), context: FrameContext(requiredModifierHeld: false))
        XCTAssertFalse(h.log.contains(.began(.right)))
        h.lift()
        h.slide(from: (97, 20), to: (97, 50), context: FrameContext(requiredModifierHeld: true))
        XCTAssertTrue(h.log.contains(.began(.right)))
    }

    func testMouseButtonDownMeansADragAndYields() {
        let h = Harness()
        h.slide(from: (97, 20), to: (97, 50), context: FrameContext(mouseButtonDown: true))
        XCTAssertFalse(h.log.contains(.began(.right)))
    }

    // MARK: - Active Area

    func testActiveAreaBlocksSlidesThatStartTooHigh() {
        let h = Harness { $0.activeAreaFraction = 0.5 }
        h.slide(from: (97, 60), to: (97, 30))
        XCTAssertEqual(h.log, [], "60 mm up is above the bottom half of an 80 mm edge")
        h.lift()
        h.slide(from: (97, 20), to: (97, 35))
        XCTAssertTrue(h.log.contains(.began(.right)))
    }

    func testActiveAreaOnlyLimitsWhereASlideStarts() {
        let h = Harness { $0.activeAreaFraction = 0.25 }
        h.slide(from: (97, 10), to: (97, 71))
        XCTAssertEqual(steps(h.log), 12, "once started, a slide can run the whole edge")
    }

    func testActiveAreaDoesNotAffectCorners() {
        let h = Harness { $0.activeAreaFraction = 0.25 }
        h.tap(96, 76)
        h.tap(96, 76, after: 0.1)
        XCTAssertTrue(h.log.contains(.doubleTapped(.corner(.topRight))))
    }

    // MARK: - Step size

    func testPreciseSlidingGivesQuarterSteps() {
        let h = Harness { $0.preciseSliding = true }
        h.at(97, 20)
        h.at(97, 22.5)
        XCTAssertEqual(steps(h.log, quarter: true), 2, "2.5 mm at commit is two 1.25 mm quarter steps")
        h.at(97, 27.5)
        XCTAssertEqual(steps(h.log, quarter: true), 6)
        XCTAssertEqual(steps(h.log, quarter: false), 0)
    }

    func testFineControlNeedsShiftOptionAndTheSetting() {
        let held = FrameContext(fineModifiersHeld: true)

        let fine = Harness()
        fine.slide(from: (97, 20), to: (97, 30.5), context: held)
        XCTAssertEqual(steps(fine.log, quarter: true), 8)

        let plain = Harness()
        plain.slide(from: (97, 20), to: (97, 30.5))
        XCTAssertEqual(steps(plain.log, quarter: false), 2)

        let off = Harness { $0.fineControl = false }
        off.slide(from: (97, 20), to: (97, 30.5), context: held)
        XCTAssertEqual(steps(off.log, quarter: false), 2)
        XCTAssertEqual(steps(off.log, quarter: true), 0)
    }

    func testStepDistanceSetsTheStepCount() {
        let h = Harness { $0.stepDistance = 2.5 }
        h.slide(from: (97, 10), to: (97, 61))
        XCTAssertEqual(steps(h.log), 20)
    }

    // MARK: - Lost fingers

    func testDroppedFingerThatReturnsContinuesTheSlide() {
        let h = Harness()
        h.slide(from: (97, 20), to: (97, 36))
        let before = steps(h.log)
        XCTAssertEqual(before, 3)
        h.lift(after: 0.03)
        h.lift(after: 0.03)
        h.at(97, 41, after: 0.03)
        h.at(97, 51)
        XCTAssertFalse(h.log.contains(.ended(.right)))
        XCTAssertEqual(steps(h.log), before + 3)
        h.lift()
        XCTAssertEqual(h.advance(by: 0.2), [.ended(.right)])
        XCTAssertEqual(count(h.log) { $0 == .ended(.right) }, 1)
    }

    func testDroppedFingerThatDoesNotReturnEndsAfterTheGracePeriod() {
        let h = Harness()
        h.slide(from: (97, 20), to: (97, 35))
        h.lift()
        let liftTime = h.time
        XCTAssertEqual(h.engine.nextDeadline ?? 0, liftTime + 0.18, accuracy: 0.0001)
        XCTAssertEqual(h.advance(by: 0.17), [])
        XCTAssertEqual(h.advance(by: 0.02), [.ended(.right)])
        XCTAssertNil(h.engine.nextDeadline)
    }

    func testFingerThatReturnsUnderANewIdentifierNearbyIsTheSameFinger() {
        let h = Harness()
        h.slide(from: (97, 20), to: (97, 36))
        h.lift(after: 0.02)
        h.at(97, 38, id: 9, after: 0.02)
        h.at(97, 47, id: 9)
        XCTAssertFalse(h.log.contains(.ended(.right)))
        XCTAssertEqual(steps(h.log), 5)
    }

    func testDifferentFingerFarAwayEndsTheLostSlide() {
        let h = Harness()
        h.slide(from: (97, 20), to: (97, 36))
        h.lift(after: 0.02)
        XCTAssertEqual(h.at(30, 40, id: 4, after: 0.02), [.ended(.right)])
        h.at(30, 60, id: 4)
        XCTAssertEqual(stepCount(h.log), 3)
    }

    func testFramesStoppingMidSlideEndTheSlide() {
        let h = Harness()
        h.slide(from: (97, 20), to: (97, 35))
        XCTAssertEqual(h.engine.nextDeadline ?? 0, h.time + 1.5, accuracy: 0.0001)
        XCTAssertEqual(h.advance(by: 1.6), [.ended(.right)])
        XCTAssertTrue(h.engine.isIdle)
    }

    // MARK: - Swipes

    func testBottomSwipeFiresOncePerTouch() {
        let h = Harness()
        h.slide(from: (40, 3), to: (90, 3))
        XCTAssertEqual(count(h.log) { if case .swiped = $0 { return true } else { return false } }, 1)
        XCTAssertTrue(h.log.contains(.swiped(.bottom, direction: 1)))
        XCTAssertEqual(stepCount(h.log), 0)
        h.lift()
        h.advance(by: 0.2)
        XCTAssertEqual(h.log.last, .ended(.bottom))
    }

    func testShortBottomMovementDoesNotSwipe() {
        let h = Harness()
        h.slide(from: (50, 3), to: (42, 3))
        XCTAssertTrue(h.log.contains(.began(.bottom)))
        XCTAssertFalse(h.log.contains { if case .swiped = $0 { return true } else { return false } })
    }

    func testLeftwardSwipe() {
        let h = Harness()
        h.slide(from: (70, 4), to: (40, 4))
        XCTAssertTrue(h.log.contains(.swiped(.bottom, direction: -1)))
    }

    // MARK: - Corners

    func testCornerDoubleTap() {
        let h = Harness()
        XCTAssertEqual(h.tap(95, 75), [.touchBegan])
        XCTAssertEqual(h.at(95, 75, after: 0.1), [.touchBegan, .possibleDoubleTap(.corner(.topRight))])
        h.at(95.5, 75)
        XCTAssertEqual(h.lift(), [.doubleTapped(.corner(.topRight))])
        XCTAssertTrue(h.engine.isIdle)
    }

    func testEveryCornerIsRecognised() {
        let positions: [(Corner, Double, Double)] = [
            (.topLeft, 4, 76), (.topRight, 96, 76), (.bottomLeft, 4, 4), (.bottomRight, 96, 4),
        ]
        for (corner, x, y) in positions {
            let h = Harness()
            h.tap(x, y)
            h.tap(x, y, after: 0.1)
            XCTAssertTrue(h.log.contains(.doubleTapped(.corner(corner))), "\(corner)")
        }
    }

    func testSingleCornerTapDoesNothing() {
        let h = Harness()
        h.tap(96, 76)
        h.advance(by: 1)
        XCTAssertEqual(h.log, [.touchBegan])
    }

    func testSlowSecondTapIsNotADoubleTap() {
        let h = Harness()
        h.tap(96, 76)
        h.tap(96, 76, after: 0.35)
        XCTAssertFalse(h.log.contains { if case .possibleDoubleTap = $0 { return true } else { return false } })
        XCTAssertFalse(h.log.contains(.doubleTapped(.corner(.topRight))))
    }

    func testTapsTooFarApartAreNotADoubleTap() {
        let h = Harness()
        h.tap(99, 79)
        h.tap(87, 67, after: 0.1)
        XCTAssertFalse(h.log.contains(.doubleTapped(.corner(.topRight))))
    }

    func testTapsInDifferentCornersAreNotADoubleTap() {
        let h = Harness()
        h.tap(96, 76)
        h.tap(4, 76, after: 0.1)
        XCTAssertFalse(h.log.contains { if case .doubleTapped = $0 { return true } else { return false } })
    }

    func testLongPressIsNotATap() {
        let h = Harness()
        h.at(96, 76)
        h.at(96, 76, after: 0.4)
        h.lift()
        h.tap(96, 76, after: 0.05)
        XCTAssertFalse(h.log.contains(.doubleTapped(.corner(.topRight))))
    }

    func testThirdTapStartsANewDoubleTap() {
        let h = Harness()
        for _ in 0..<4 { h.tap(96, 76, after: 0.08) }
        XCTAssertEqual(count(h.log) { $0 == .doubleTapped(.corner(.topRight)) }, 2)
        h.tap(96, 76, after: 0.08)
        XCTAssertEqual(count(h.log) { $0 == .doubleTapped(.corner(.topRight)) }, 2, "a fifth tap alone does nothing")
    }

    func testOrdinaryTouchBetweenTapsBreaksTheDoubleTap() {
        let h = Harness()
        h.tap(96, 76)
        h.tap(50, 40, after: 0.05)
        h.tap(96, 76, after: 0.05)
        XCTAssertFalse(h.log.contains(.doubleTapped(.corner(.topRight))))
    }

    func testSecondTapHeldTooLongIsCancelled() {
        let h = Harness()
        h.tap(96, 76)
        h.at(96, 76, after: 0.1)
        let down = h.time
        XCTAssertEqual(h.engine.nextDeadline ?? 0, down + 0.301, accuracy: 0.0001)
        XCTAssertEqual(h.advance(by: 0.31), [.doubleTapCancelled(.corner(.topRight))])
        XCTAssertNil(h.engine.nextDeadline)
        h.lift()
        XCTAssertFalse(h.log.contains(.doubleTapped(.corner(.topRight))))
    }

    func testSecondTapThatTurnsIntoASlideIsCancelledFirst() {
        let h = Harness()
        h.tap(97, 5)
        h.at(97, 5, after: 0.1)
        let events = h.at(97, 8)
        XCTAssertEqual(events, [.doubleTapCancelled(.corner(.bottomRight)), .began(.right)])
    }

    func testEveryPossibleDoubleTapIsResolvedExactlyOnce() {
        // A second tap that ends every way it can: as a double tap, held too long, slid,
        // moved away, joined by a finger, or cancelled from outside.
        let endings: [(Harness) -> Void] = [
            { $0.lift() },
            { $0.advance(by: 0.4); $0.lift() },
            { $0.at(97, 9); $0.lift() },
            { $0.at(90, 4); $0.lift() },
            { h in h.frame([h.touch(1, 97, 5), h.touch(2, 40, 40)]); h.lift() },
            { $0.cancel() },
        ]
        for (index, ending) in endings.enumerated() {
            let h = Harness()
            h.tap(97, 5)
            h.at(97, 5, after: 0.1)
            ending(h)
            let log = h.log
            let opened = count(log) { if case .possibleDoubleTap = $0 { return true } else { return false } }
            let closed = count(log) {
                switch $0 {
                case .doubleTapped, .doubleTapCancelled: return true
                default: return false
                }
            }
            XCTAssertEqual(opened, 1, "ending \(index)")
            XCTAssertEqual(closed, 1, "ending \(index)")
        }
    }

    func testTouchInACornerThatSlidesBecomesASlide() {
        let up = Harness()
        up.slide(from: (97, 5), to: (97, 20))
        XCTAssertTrue(up.log.contains(.began(.right)), "movement wins over the corner")
        XCTAssertGreaterThan(steps(up.log), 0)

        let sideways = Harness()
        sideways.slide(from: (97, 5), to: (70, 5))
        XCTAssertTrue(sideways.log.contains(.began(.bottom)))
        XCTAssertTrue(sideways.log.contains(.swiped(.bottom, direction: -1)))
    }

    func testCornerOutsideTheEdgeStripsIsOnlyACorner() {
        let h = Harness()
        // 12 mm in from both sides: inside the 15 mm corner, outside the 7 mm strips.
        h.slide(from: (88, 68), to: (88, 50))
        XCTAssertEqual(h.log, [.touchBegan])
    }

    func testDisabledCornerDoesNothing() {
        let h = Harness { $0.corners = [.topLeft] }
        h.tap(96, 76)
        h.tap(96, 76, after: 0.1)
        XCTAssertFalse(h.log.contains { if case .doubleTapped = $0 { return true } else { return false } })
    }

    func testBottomEdgeDoubleTap() {
        let h = Harness { $0.bottomEdgeDoubleTap = true }
        h.tap(50, 3)
        h.tap(51, 3, after: 0.1)
        XCTAssertTrue(h.log.contains(.doubleTapped(.edge(.bottom))))
    }

    func testBottomEdgeDoubleTapIsOffByDefault() {
        let h = Harness()
        h.tap(50, 3)
        h.tap(51, 3, after: 0.1)
        XCTAssertFalse(h.log.contains { if case .doubleTapped = $0 { return true } else { return false } })
    }

    // MARK: - Cancelling and deadlines

    func testCancelEndsASlideAndWaitsForTheFingerToLift() {
        let h = Harness()
        h.slide(from: (97, 20), to: (97, 30))
        XCTAssertEqual(h.cancel(), [.ended(.right)])
        let before = stepCount(h.log)
        h.at(97, 50)
        XCTAssertEqual(stepCount(h.log), before)
        h.lift()
        h.slide(from: (97, 20), to: (97, 30))
        XCTAssertGreaterThan(stepCount(h.log), before)
    }

    func testCancelWithNoFingersDownLeavesTheEngineReady() {
        let h = Harness()
        h.tap(50, 40)
        h.cancel()
        XCTAssertTrue(h.engine.isIdle)
        h.slide(from: (97, 20), to: (97, 30))
        XCTAssertTrue(h.log.contains(.began(.right)))
    }

    func testNoDeadlineWhileIdleOrForAPlainCandidate() {
        let h = Harness()
        XCTAssertNil(h.engine.nextDeadline)
        h.at(97, 20)
        XCTAssertNil(h.engine.nextDeadline, "a resting finger needs no timer")
    }

    // MARK: - Magic Mouse

    func testMagicMouseIgnoresFingersRestingOnTheShell() {
        let h = Harness {
            $0.top = .off
            $0.bottom = .off
            $0.corners = []
            $0.ignoresContactsOutsideEdges = true
        }
        let resting = h.touch(5, 50, 40)
        h.frame([resting])
        for y in stride(from: 20.0, through: 41, by: 1) {
            h.frame([resting, h.touch(1, 97, y)])
        }
        XCTAssertTrue(h.log.contains(.began(.right)))
        XCTAssertEqual(steps(h.log), 4)
        h.frame([resting])
        h.advance(by: 0.2)
        XCTAssertEqual(h.log.last, .ended(.right))
        XCTAssertTrue(h.engine.isIdle, "resting fingers don't keep the engine busy")
    }
}
