import AppKit
import EdgeGestures

/// What the UI hears about from the gesture path.
enum GestureActivity: Equatable, Sendable {
    case began(TrackpadEdge)
    case stepped(TrackpadEdge, ContinuousControl, Result)
    case swiped(next: Bool)
    case ended(TrackpadEdge)
    case fired(Corner?, CornerBinding)

    enum Result: Sendable { case moved, atLimit }
}

/// Fingers on one device, for the live view.
struct LiveTouches: Equatable, Sendable {
    var deviceID: UInt64 = 0
    var aspectRatio: Double = SurfaceSize.standard.aspectRatio
    var points: [TouchPoint] = []
}

/// Connects MultitouchSupport to the gesture engines and the engines to the system.
///
/// All gesture work happens on one serial queue: frames arrive from MultitouchSupport's thread
/// and are processed in order, the engines' timeouts fire on the same queue, and nothing on the
/// path from finger to key press waits for the main thread.
final class GestureController: @unchecked Sendable {
    /// Called on the gesture queue. The receiver hops to the main actor itself.
    var onActivity: (@Sendable (GestureActivity) -> Void)?
    var onLiveTouches: (@Sendable (LiveTouches) -> Void)?

    private let queue = DispatchQueue(label: "com.farhanhaque.overdrive.gestures", qos: .userInteractive)
    private let pointerGuard = PointerGuard()
    private let haptics = TrackpadHaptics()
    private lazy var stepper = ControlStepper(queue: queue)
    private lazy var timer: DispatchSourceTimer = {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.setEventHandler { [weak self] in self?.fireDeadlines() }
        timer.schedule(deadline: .distantFuture)
        timer.resume()
        return timer
    }()

    // Confined to `queue`.
    private var settings = TrackpadSettings()
    private var isActive = false
    private var wantsLiveTouches = false
    private var engines: [UInt64: GestureEngine] = [:]
    private var devices: [UInt64: MultitouchDevice] = [:]
    private var pointerAnchor: CGPoint?
    private var holdingDevices: Set<UInt64> = []
    private var atLimit: Set<TrackpadEdge> = []
    private var lastLivePublish: TimeInterval = 0

    init() {
        MultitouchBridge.shared.frameHandler = { [weak self] device, touches in
            let time = ProcessInfo.processInfo.systemUptime
            self?.queue.async { self?.process(touches, from: device, at: time) }
        }
    }

    // MARK: - Control (any thread)

    func update(settings: TrackpadSettings) {
        queue.async { [self] in
            self.settings = settings
            for (id, engine) in engines {
                engine.config = settings.engineConfig(for: devices[id]?.kind ?? .unknown)
            }
            if !settings.holdPointer, !holdingDevices.isEmpty {
                holdingDevices = []
                pointerGuard.release()
            }
        }
    }

    /// Whether gestures act. When inactive, frames still reach the live view if it's open.
    func setActive(_ active: Bool) {
        queue.async { [self] in
            guard active != isActive else { return }
            isActive = active
            if !active { cancelAll() }
        }
    }

    func setWantsLiveTouches(_ wants: Bool) {
        queue.async { [self] in
            wantsLiveTouches = wants
            if !wants { onLiveTouches?(LiveTouches()) }
        }
    }

    /// The devices MultitouchBridge is now listening to.
    func devicesChanged(_ list: [MultitouchDevice]) {
        queue.async { [self] in
            cancelAll()
            haptics.reset()
            devices = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
            engines = devices.mapValues { device in
                GestureEngine(config: settings.engineConfig(for: device.kind), surface: device.surface)
            }
        }
    }

    // MARK: - Frames (gesture queue)

    private func process(_ touches: [TouchPoint], from device: MultitouchDevice, at time: TimeInterval) {
        if wantsLiveTouches { publishLive(touches, device: device, time: time) }
        guard isActive, let engine = engines[device.id] else { return }
        let context = engine.needsContext ? currentContext() : FrameContext()
        handle(engine.process(TouchFrame(time: time, touches: touches), context: context), from: device.id)
        scheduleDeadline()
    }

    private func fireDeadlines() {
        let now = ProcessInfo.processInfo.systemUptime
        for (id, engine) in engines {
            if let deadline = engine.nextDeadline, deadline <= now + 0.001 {
                handle(engine.advance(to: now), from: id)
            }
        }
        scheduleDeadline()
    }

    private func scheduleDeadline() {
        guard let next = engines.values.compactMap(\.nextDeadline).min() else {
            timer.schedule(deadline: .distantFuture)
            return
        }
        let delay = max(next - ProcessInfo.processInfo.systemUptime, 0)
        timer.schedule(deadline: .now() + delay, leeway: .milliseconds(4))
    }

    private func cancelAll() {
        for (id, engine) in engines { handle(engine.cancel(), from: id) }
        if !holdingDevices.isEmpty {
            holdingDevices = []
            pointerGuard.release()
        }
        scheduleDeadline()
    }

    /// Keyboard and mouse state, sampled only while a touch is deciding what it is.
    private func currentContext() -> FrameContext {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let required: Bool = switch settings.requiredModifier {
        case .off: true
        case .fn: flags.contains(.maskSecondaryFn)
        case .option: flags.contains(.maskAlternate)
        }
        let anyButton = CGEventSource.buttonState(.combinedSessionState, button: .left)
            || CGEventSource.buttonState(.combinedSessionState, button: .right)
        return FrameContext(
            fineModifiersHeld: flags.contains(.maskShift) && flags.contains(.maskAlternate),
            requiredModifierHeld: required,
            mouseButtonDown: anyButton
        )
    }

    // MARK: - Events (gesture queue)

    private func handle(_ events: [GestureEvent], from deviceID: UInt64) {
        for event in events {
            switch event {
            case .touchBegan:
                if settings.holdPointer { pointerAnchor = CGEvent(source: nil)?.location }

            case .began(let edge):
                atLimit.remove(edge)
                if settings.holdPointer, holdingDevices.insert(deviceID).inserted, holdingDevices.count == 1 {
                    pointerGuard.hold(at: pointerAnchor)
                }
                onActivity?(.began(edge))

            case .step(let edge, let direction, let quarter):
                guard case .control(let control) = settings.role(of: edge) else { continue }
                switch stepper.step(control, direction: direction, quarter: quarter) {
                case .moved:
                    atLimit.remove(edge)
                    haptics.play(.step, strength: settings.haptics, deviceID: deviceID)
                    onActivity?(.stepped(edge, control, .moved))
                case .atLimit:
                    // One softer tick at the end of the range, then silence.
                    if atLimit.insert(edge).inserted {
                        haptics.play(.wall, strength: settings.haptics, deviceID: deviceID)
                        onActivity?(.stepped(edge, control, .atLimit))
                    }
                }

            case .swiped(let edge, let direction):
                guard settings.role(of: edge) == .tracks else { continue }
                let next = settings.swipeMeansNext(direction)
                (next ? MediaKey.fast : MediaKey.rewind).press()
                haptics.play(.swipe, strength: settings.haptics, deviceID: deviceID)
                onActivity?(.swiped(next: next))

            case .ended(let edge):
                atLimit.remove(edge)
                if holdingDevices.remove(deviceID) != nil, holdingDevices.isEmpty {
                    pointerGuard.release()
                }
                onActivity?(.ended(edge))

            case .possibleDoubleTap:
                pointerGuard.armClickFilter()

            case .doubleTapCancelled:
                pointerGuard.disarmClickFilter(after: 0)

            case .doubleTapped(let zone):
                // Keep swallowing for a moment: the second tap's click can trail the lift.
                pointerGuard.disarmClickFilter(after: 0.3)
                let corner: Corner?
                let binding: CornerBinding
                switch zone {
                case .corner(let c):
                    corner = c
                    binding = settings.binding(for: c)
                case .edge:
                    corner = nil
                    binding = CornerBinding(.playPause)
                }
                SystemActions.perform(binding, allowShellCommands: settings.allowShellCommands)
                haptics.play(.fire, strength: settings.haptics, deviceID: deviceID)
                onActivity?(.fired(corner, binding))
            }
        }
    }

    private func publishLive(_ touches: [TouchPoint], device: MultitouchDevice, time: TimeInterval) {
        let points = touches.filter(\.isTouching)
        // 30 updates a second is plenty for dots on a diagram; always send the final lift.
        guard points.isEmpty || time - lastLivePublish >= 1.0 / 30 else { return }
        lastLivePublish = time
        onLiveTouches?(LiveTouches(deviceID: device.id, aspectRatio: device.surface.aspectRatio, points: points))
    }
}
