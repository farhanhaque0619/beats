import XCTest
@testable import EdgeGestures

final class TrackpadSettingsTests: XCTestCase {

    // MARK: - Edge roles

    func testDefaultGestureMap() {
        let s = TrackpadSettings()
        XCTAssertEqual(s.role(of: .right), .control(.volume))
        XCTAssertEqual(s.role(of: .left), .control(.brightness))
        XCTAssertEqual(s.role(of: .top), .control(.keyboardBacklight))
        XCTAssertEqual(s.role(of: .bottom), .tracks)
        XCTAssertFalse(s.isEnabled, "gestures stay off until set up")
    }

    func testDefaultCorners() {
        let s = TrackpadSettings()
        XCTAssertEqual(s.topRight.action, .muteSound)
        XCTAssertEqual(s.topLeft.action, .screenshotToolbar)
        XCTAssertEqual(s.bottomRight.action, .lockScreen)
        XCTAssertEqual(s.bottomLeft.action, .sleepDisplay)
        XCTAssertEqual(CornerPreset.matching(s), .standard)
    }

    func testSwapSides() {
        var s = TrackpadSettings()
        s.swapSides = true
        XCTAssertEqual(s.role(of: .right), .control(.brightness))
        XCTAssertEqual(s.role(of: .left), .control(.volume))
    }

    func testMediaStripOffTurnsTheBottomEdgeOff() {
        var s = TrackpadSettings()
        s.bottomDoubleTapPlayPause = true
        XCTAssertTrue(s.engineConfig(for: .builtInTrackpad).bottomEdgeDoubleTap)
        s.mediaStrip = false
        XCTAssertEqual(s.role(of: .bottom), .off)
        let config = s.engineConfig(for: .builtInTrackpad)
        XCTAssertEqual(config.bottom, .off)
        XCTAssertFalse(config.bottomEdgeDoubleTap)
    }

    func testEachEdgeCanBeTurnedOff() {
        for edge in TrackpadEdge.allCases {
            var s = TrackpadSettings()
            s.setEdge(edge, enabled: false)
            XCTAssertEqual(s.role(of: edge), .off)
            XCTAssertEqual(s.engineConfig(for: .builtInTrackpad).behavior(of: edge), .off)
            for other in TrackpadEdge.allCases where other != edge {
                XCTAssertNotEqual(s.engineConfig(for: .builtInTrackpad).behavior(of: other), .off)
            }
        }
    }

    func testBehaviorsForEachRole() {
        let config = TrackpadSettings().engineConfig(for: .builtInTrackpad)
        XCTAssertEqual(config.left, .slide)
        XCTAssertEqual(config.right, .slide)
        XCTAssertEqual(config.top, .slide)
        XCTAssertEqual(config.bottom, .swipe)
    }

    // MARK: - Corners

    func testQuickMuteOffDisablesOnlyMuteCorners() {
        var s = TrackpadSettings()
        s.quickMute = false
        XCTAssertFalse(s.isCornerActive(.topRight))
        XCTAssertTrue(s.isCornerActive(.topLeft))
        XCTAssertEqual(s.engineConfig(for: .builtInTrackpad).corners, [.topLeft, .bottomLeft, .bottomRight])
    }

    func testOffCornersAreInactive() {
        var s = TrackpadSettings()
        CornerPreset.allOff.apply(to: &s)
        XCTAssertTrue(s.engineConfig(for: .builtInTrackpad).corners.isEmpty)
    }

    func testShellCommandsNeedTheirOwnOptIn() {
        var s = TrackpadSettings()
        s.bottomLeft = CornerBinding(.shellCommand, argument: "say hello")
        XCTAssertFalse(s.isCornerActive(.bottomLeft))
        s.allowShellCommands = true
        XCTAssertTrue(s.isCornerActive(.bottomLeft))
    }

    func testActionsWithoutTheirArgumentAreInactive() {
        var s = TrackpadSettings()
        s.topLeft = CornerBinding(.openApp)
        XCTAssertFalse(s.isCornerActive(.topLeft))
        s.topLeft.argument = "/System/Applications/Calculator.app"
        XCTAssertTrue(s.isCornerActive(.topLeft))
        XCTAssertEqual(s.topLeft.shortTitle, "Calculator")
        XCTAssertEqual(s.topLeft.title, "Open Calculator")
    }

    func testPresets() {
        var s = TrackpadSettings()
        s.bottomRight = CornerBinding(.launchpad)
        CornerPreset.classic.apply(to: &s)
        XCTAssertEqual(s.topLeft.action, .missionControl)
        XCTAssertEqual(s.topRight.action, .muteSound)
        XCTAssertEqual(s.bottomLeft.action, .lockScreen)
        XCTAssertEqual(s.bottomRight.action, .launchpad, "Classic leaves bottom right as it was")
        XCTAssertEqual(CornerPreset.matching(s), .classic)

        CornerPreset.standard.apply(to: &s)
        XCTAssertEqual(CornerPreset.matching(s), .standard)

        CornerPreset.allOff.apply(to: &s)
        XCTAssertEqual(CornerPreset.matching(s), .allOff)

        s.topLeft = CornerBinding(.showDesktop)
        XCTAssertNil(CornerPreset.matching(s))
    }

    func testEveryActionHasATitleAndSymbol() {
        for action in GestureAction.allCases {
            XCTAssertFalse(action.title.isEmpty)
            XCTAssertFalse(action.shortTitle.isEmpty)
            XCTAssertFalse(action.symbol.isEmpty)
        }
        let grouped = GestureAction.Group.allCases.flatMap(GestureAction.actions(in:))
        XCTAssertEqual(grouped.count, GestureAction.allCases.count - 1, "every action except Off is in a menu group")
    }

    // MARK: - Feel

    func testSensitivityMapsToStepDistance() {
        var s = TrackpadSettings()
        s.sensitivity = 0
        XCTAssertEqual(s.stepDistance, 10, accuracy: 0.0001)
        s.sensitivity = 1
        XCTAssertEqual(s.stepDistance, 2.5, accuracy: 0.0001)
        s.sensitivity = 0.65
        XCTAssertEqual(s.engineConfig(for: .builtInTrackpad).stepDistance, 5.125, accuracy: 0.0001)
    }

    func testEngineConfigCarriesTheTuning() {
        var s = TrackpadSettings()
        s.edgeWidth = 9
        s.cornerSize = 20
        s.activeArea = .bottomHalf
        s.doubleTapInterval = 0.45
        s.doubleTapDistance = 11
        s.slideThreshold = 4
        s.preciseSliding = true
        s.fineControl = false
        s.requiredModifier = .fn
        let c = s.engineConfig(for: .builtInTrackpad)
        XCTAssertEqual(c.edgeWidth, 9)
        XCTAssertEqual(c.cornerSize, 20)
        XCTAssertEqual(c.activeAreaFraction, 0.5)
        XCTAssertEqual(c.doubleTapInterval, 0.45)
        XCTAssertEqual(c.doubleTapDistance, 11)
        XCTAssertEqual(c.slideStartDistance, 4)
        XCTAssertEqual(c.maxTapMovement, 4)
        XCTAssertTrue(c.preciseSliding)
        XCTAssertFalse(c.fineControl)
        XCTAssertTrue(c.requireModifier)
    }

    func testMagicMouseUsesOnlyTheSides() {
        var s = TrackpadSettings()
        s.activeArea = .bottomQuarter
        let c = s.engineConfig(for: .magicMouse)
        XCTAssertEqual(c.left, .slide)
        XCTAssertEqual(c.right, .slide)
        XCTAssertEqual(c.top, .off)
        XCTAssertEqual(c.bottom, .off)
        XCTAssertTrue(c.corners.isEmpty)
        XCTAssertTrue(c.ignoresContactsOutsideEdges)
        XCTAssertEqual(c.activeAreaFraction, 1)
    }

    func testSwipeDirection() {
        var s = TrackpadSettings()
        XCTAssertTrue(s.swipeMeansNext(1))
        XCTAssertFalse(s.swipeMeansNext(-1))
        s.swipeDirection = .leftIsNext
        XCTAssertTrue(s.swipeMeansNext(-1))
        XCTAssertFalse(s.swipeMeansNext(1))
    }

    // MARK: - Storage

    func testRoundTrip() throws {
        var s = TrackpadSettings()
        s.isEnabled = true
        s.swapSides = true
        s.topLeft = CornerBinding(.runShortcut, argument: "Focus")
        s.haptics = .strong
        s.edgeWidth = 10
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(TrackpadSettings.self, from: data), s)
    }

    func testEmptyStoredValueGivesDefaults() throws {
        let s = try JSONDecoder().decode(TrackpadSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(s, TrackpadSettings())
    }

    func testMissingAndUnknownValuesFallBackIndividually() throws {
        let json = """
        {"isEnabled": true, "haptics": "thunderous", "topRight": {"action": "teleport"},
         "bottomLeft": {"action": "openApp", "argument": "/Applications/Notes.app"}, "swapSides": "yes"}
        """
        let s = try JSONDecoder().decode(TrackpadSettings.self, from: Data(json.utf8))
        XCTAssertTrue(s.isEnabled)
        XCTAssertEqual(s.haptics, .medium, "an unknown strength falls back to the default")
        XCTAssertEqual(s.topRight.action, .off, "an unknown action reads as off, not as an error")
        XCTAssertEqual(s.bottomLeft, CornerBinding(.openApp, argument: "/Applications/Notes.app"))
        XCTAssertFalse(s.swapSides, "a value of the wrong type falls back to the default")
        XCTAssertEqual(s.bottomRight.action, .lockScreen)
    }

    func testOutOfRangeValuesAreClamped() throws {
        let json = #"{"edgeWidth": 500, "cornerSize": -3, "sensitivity": 9, "doubleTapInterval": 0}"#
        let s = try JSONDecoder().decode(TrackpadSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.edgeWidth, TrackpadSettings.edgeWidthRange.upperBound)
        XCTAssertEqual(s.cornerSize, TrackpadSettings.cornerSizeRange.lowerBound)
        XCTAssertEqual(s.sensitivity, 1)
        XCTAssertEqual(s.doubleTapInterval, TrackpadSettings.doubleTapIntervalRange.lowerBound)
    }

    // MARK: - End to end

    func testSwappedSidesStillSlideOnBothEdges() {
        var s = TrackpadSettings()
        s.swapSides = true
        let engine = GestureEngine(config: s.engineConfig(for: .builtInTrackpad), surface: SurfaceSize(width: 100, height: 80))
        var events: [GestureEvent] = []
        var t = 0.0
        for y in stride(from: 20.0, through: 41, by: 1) {
            t += 0.01
            events += engine.process(TouchFrame(time: t, touches: [TouchPoint(id: 1, x: 0.97, y: y / 80)]))
        }
        XCTAssertTrue(events.contains(.began(.right)))
    }
}
