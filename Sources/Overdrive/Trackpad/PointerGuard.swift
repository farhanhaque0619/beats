import CoreGraphics
import Foundation

/// A short-lived event tap that keeps the pointer still while an edge slide is under way, and
/// swallows the click that tap-to-click makes for the second tap of a corner double tap (so a
/// double tap never double-clicks whatever is under the pointer).
///
/// The tap exists only while one of those is needed and is removed the moment it isn't, so
/// when nothing is happening there is no tap at all. It runs on its own thread: a tap at the
/// HID level sits in front of every mouse event on the system, and must never wait on a busy
/// main thread.
///
/// Needs Accessibility permission. Without it the tap can't be created and slides simply
/// don't hold the pointer.
final class PointerGuard: @unchecked Sendable {
    // Everything below is touched only on the tap thread, through `perform`.
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var tapIsHIDLevel = false
    private var holdAnchor: CGPoint?
    private var isHolding = false
    private var clickFilterArmed = false
    private var clickFilterGeneration = 0
    private var swallowedMouseDown = false

    private let thread = TapThread()

    // MARK: Pointer hold

    /// Freezes the pointer. `anchor` is where it was when the finger landed; it goes back there
    /// if the first millimetres of the slide nudged it.
    func hold(at anchor: CGPoint?) {
        thread.perform { [self] in
            isHolding = true
            holdAnchor = anchor
            updateTap()
            warpBackIfNeeded()
        }
    }

    func release() {
        thread.perform { [self] in
            guard isHolding else { return }
            warpBackIfNeeded()
            isHolding = false
            holdAnchor = nil
            updateTap()
        }
    }

    // MARK: Click filter

    /// Swallow the next tap-to-click: a touch may be about to complete a double tap.
    func armClickFilter() {
        thread.perform { [self] in
            clickFilterArmed = true
            clickFilterGeneration += 1
            updateTap()
        }
        // Never leave it armed by accident.
        disarmClickFilter(after: 1.5)
    }

    /// Stop swallowing clicks after `delay`, which gives the second tap's click time to arrive.
    func disarmClickFilter(after delay: TimeInterval) {
        thread.perform { [self] in
            let generation = clickFilterGeneration
            let work = { [self] in
                guard clickFilterGeneration == generation else { return }
                clickFilterArmed = false
                swallowedMouseDown = false
                updateTap()
            }
            if delay <= 0 { work() } else { thread.perform(after: delay, work) }
        }
    }

    // MARK: The tap

    private func updateTap() {
        let needed = isHolding || clickFilterArmed
        if needed, tap == nil {
            install()
        } else if !needed, let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source { CFRunLoopRemoveSource(thread.runLoop, source, .commonModes) }
            CFMachPortInvalidate(tap)
            self.tap = nil
            source = nil
        }
    }

    private func install() {
        let types: [CGEventType] = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel,
            .leftMouseDown, .leftMouseUp,
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        // The HID level is in front of the window server, so swallowing a movement there keeps
        // the cursor itself still. Fall back to the session level, which needs pinning instead.
        var created = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: Self.callback, userInfo: context)
        tapIsHIDLevel = created != nil
        if created == nil {
            created = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: Self.callback, userInfo: context)
        }
        guard let created, let runLoopSource = CFMachPortCreateRunLoopSource(nil, created, 0) else { return }
        CFRunLoopAddSource(thread.runLoop, runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        tap = created
        source = runLoopSource
    }

    private static let callback: CGEventTapCallBack = { _, type, event, context in
        guard let context else { return Unmanaged.passUnretained(event) }
        return Unmanaged<PointerGuard>.fromOpaque(context).takeUnretainedValue().filter(type, event)
    }

    /// Runs on the tap thread for every mouse event while the tap exists.
    private func filter(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel:
            if isHolding {
                if !tapIsHIDLevel { warpBackIfNeeded() }
                return nil
            }
        case .leftMouseDown:
            if clickFilterArmed {
                swallowedMouseDown = true
                return nil
            }
        case .leftMouseUp:
            if swallowedMouseDown {
                swallowedMouseDown = false
                return nil
            }
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    private func warpBackIfNeeded() {
        guard let anchor = holdAnchor, let current = CGEvent(source: nil)?.location else { return }
        guard abs(current.x - anchor.x) > 0.5 || abs(current.y - anchor.y) > 0.5 else { return }
        CGWarpMouseCursorPosition(anchor)
        // A warp normally ignores the mouse for a quarter of a second; this cancels that.
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}

/// A thread that does nothing but run a run loop, for event taps.
private final class TapThread: @unchecked Sendable {
    private(set) var runLoop: CFRunLoop!
    private let ready = DispatchSemaphore(value: 0)

    init() {
        let thread = Thread { [unowned self] in
            self.runLoop = CFRunLoopGetCurrent()
            // A run loop with nothing in it returns immediately; a port keeps it alive.
            RunLoop.current.add(NSMachPort(), forMode: .default)
            self.ready.signal()
            while true {
                RunLoop.current.run(mode: .default, before: .distantFuture)
            }
        }
        thread.name = "Overdrive Pointer Guard"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    func perform(_ work: @escaping () -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, work)
        CFRunLoopWakeUp(runLoop)
    }

    func perform(after delay: TimeInterval, _ work: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + delay) { [self] in
            perform(work)
        }
    }
}
