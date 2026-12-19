import AppKit
import EdgeGestures
import Foundation
import IOKit

/// A touch surface MultitouchSupport reports: the built-in trackpad, a Magic Trackpad or a
/// Magic Mouse.
struct MultitouchDevice: Identifiable, Equatable, Sendable {
    let id: UInt64
    let kind: SurfaceKind
    let surface: SurfaceSize
    let hasActuator: Bool

    var name: String {
        switch kind {
        case .builtInTrackpad: "Built-in Trackpad"
        case .magicTrackpad: "Magic Trackpad"
        case .magicMouse: "Magic Mouse"
        case .unknown: "Trackpad"
        }
    }

    var symbol: String {
        switch kind {
        case .builtInTrackpad: "laptopcomputer"
        case .magicTrackpad, .unknown: "rectangle.and.hand.point.up.left"
        case .magicMouse: "magicmouse"
        }
    }
}

/// Raw access to the private MultitouchSupport framework, the same source of finger data the
/// system's own gesture recognizers use. NSEvent can't say that a finger rests 3 mm from the
/// right edge; this can.
///
/// Everything is looked up at runtime with dlopen/dlsym. If Apple renames or removes a symbol,
/// `isAvailable` turns false and Trackpad shows that instead of Overdrive failing to launch.
///
/// Threading: `start` and `stop` run on the main thread. Frames arrive on a thread that
/// MultitouchSupport owns, and are handed straight to `frameHandler`.
final class MultitouchBridge: @unchecked Sendable {
    static let shared = MultitouchBridge()

    /// Called on MultitouchSupport's thread for every frame from a known device.
    var frameHandler: (@Sendable (_ device: MultitouchDevice, _ touches: [TouchPoint]) -> Void)? {
        get { lock.withLock { _frameHandler } }
        set { lock.withLock { _frameHandler = newValue } }
    }

    // MARK: Symbols

    /// `int callback(MTDeviceRef, MTTouch *touches, int count, double timestamp, int frame)`.
    /// Older headers declare the counts as size_t and the return as void; declaring them as
    /// 32-bit ints is safe for both, since only the low 32 bits are read and the return value
    /// is ignored by callers that expect void.
    typealias ContactCallback = @convention(c) (
        UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32
    ) -> Int32

    private typealias CreateListFn = @convention(c) () -> UnsafeMutableRawPointer?
    private typealias RegisterFn = @convention(c) (UnsafeMutableRawPointer?, ContactCallback?) -> Void
    private typealias StartFn = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Int32
    private typealias StopFn = @convention(c) (UnsafeMutableRawPointer?) -> Int32
    private typealias DeviceIDFn = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutablePointer<UInt64>?) -> Int32
    private typealias BoolFn = @convention(c) (UnsafeMutableRawPointer?) -> Bool
    private typealias DimensionsFn = @convention(c) (
        UnsafeMutableRawPointer?, UnsafeMutablePointer<Int32>?, UnsafeMutablePointer<Int32>?
    ) -> Int32
    private typealias FamilyFn = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutablePointer<Int32>?) -> Int32

    static let frameworkPath = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
    private static let handle = dlopen(frameworkPath, RTLD_NOW)
    private let createList: CreateListFn? = MultitouchBridge.symbol("MTDeviceCreateList")
    private let register: RegisterFn? = MultitouchBridge.symbol("MTRegisterContactFrameCallback")
    private let unregister: RegisterFn? = MultitouchBridge.symbol("MTUnregisterContactFrameCallback")
    private let startDevice: StartFn? = MultitouchBridge.symbol("MTDeviceStart")
    private let stopDevice: StopFn? = MultitouchBridge.symbol("MTDeviceStop")
    private let deviceID: DeviceIDFn? = MultitouchBridge.symbol("MTDeviceGetDeviceID")
    private let isBuiltIn: BoolFn? = MultitouchBridge.symbol("MTDeviceIsBuiltIn")
    private let dimensions: DimensionsFn? = MultitouchBridge.symbol("MTDeviceGetSensorSurfaceDimensions")
    private let familyID: FamilyFn? = MultitouchBridge.symbol("MTDeviceGetFamilyID")

    /// The functions needed to read touches are all present.
    var isAvailable: Bool {
        createList != nil && register != nil && startDevice != nil
    }

    private static func symbol<T>(_ name: String) -> T? {
        guard let handle, let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }

    private init() {}

    // MARK: State

    private let lock = NSLock()
    private var _frameHandler: (@Sendable (MultitouchDevice, [TouchPoint]) -> Void)?
    /// Keeps the device objects alive while their callbacks are registered.
    private var deviceList: CFArray?
    private var running: [UnsafeMutableRawPointer] = []
    /// Devices by the address of their MTDeviceRef, read on the callback thread.
    private var devicesByRef: [UInt: MultitouchDevice] = [:]

    var isRunning: Bool { lock.withLock { !running.isEmpty } }

    /// Starts listening to every touch surface. Magic Mice are skipped unless asked for.
    /// Returns the devices now being listened to.
    @discardableResult
    func start(includeMice: Bool) -> [MultitouchDevice] {
        stop()
        guard isAvailable, let createList, let register, let startDevice,
              let raw = createList() else { return [] }
        let list = Unmanaged<CFArray>.fromOpaque(raw).takeRetainedValue()

        var started: [UnsafeMutableRawPointer] = []
        var byRef: [UInt: MultitouchDevice] = [:]
        for index in 0..<CFArrayGetCount(list) {
            guard let value = CFArrayGetValueAtIndex(list, index) else { continue }
            let ref = UnsafeMutableRawPointer(mutating: value)
            guard let device = describe(ref), device.kind != .magicMouse || includeMice else { continue }
            register(ref, Self.callback)
            _ = startDevice(ref, 0)
            started.append(ref)
            byRef[UInt(bitPattern: ref)] = device
        }
        lock.withLock {
            deviceList = list
            running = started
            devicesByRef = byRef
        }
        return started.compactMap { byRef[UInt(bitPattern: $0)] }
    }

    /// Stops every device and unregisters every callback.
    func stop() {
        let (refs, list) = lock.withLock { () -> ([UnsafeMutableRawPointer], CFArray?) in
            defer {
                running = []
                devicesByRef = [:]
                deviceList = nil
            }
            return (running, deviceList)
        }
        for ref in refs {
            unregister?(ref, Self.callback)
            _ = stopDevice?(ref)
        }
        withExtendedLifetime(list) {}
    }

    // MARK: Devices

    private func describe(_ ref: UnsafeMutableRawPointer) -> MultitouchDevice? {
        var id: UInt64 = 0
        if let deviceID, deviceID(ref, &id) != 0 { return nil }

        // Sensor dimensions come in hundredths of a millimetre.
        var width: Int32 = 0
        var height: Int32 = 0
        var surface = SurfaceSize.standard
        if let dimensions, dimensions(ref, &width, &height) == 0, width > 1_000, height > 1_000 {
            surface = SurfaceSize(width: Double(width) / 100, height: Double(height) / 100)
        }
        // The Touch Bar is a multitouch device too: very wide and only a few millimetres tall.
        if surface.height < 25 || surface.aspectRatio > 4 { return nil }

        var family: Int32 = 0
        _ = familyID?(ref, &family)
        let builtIn = isBuiltIn?(ref) ?? false
        let kind: SurfaceKind
        if builtIn {
            kind = .builtInTrackpad
        } else if Self.mouseFamilies.contains(family) || surface.width < surface.height {
            // A mouse's touch surface is longer than it is wide; a trackpad's is the reverse.
            kind = .magicMouse
        } else {
            kind = .magicTrackpad
        }
        return MultitouchDevice(id: id, kind: kind, surface: surface, hasActuator: TrackpadHaptics.hasActuator(deviceID: id))
    }

    /// Family identifiers MultitouchSupport uses for the Magic Mouse generations.
    private static let mouseFamilies: Set<Int32> = [112, 113]

    // MARK: Frames

    /// The C callback. It can't capture anything, so it goes through `shared`.
    private static let callback: ContactCallback = { device, touches, count, _, _ in
        MultitouchBridge.shared.deliver(device: device, touches: touches, count: count)
        return 0
    }

    private func deliver(device: UnsafeMutableRawPointer?, touches: UnsafeMutableRawPointer?, count: Int32) {
        guard let device else { return }
        let (info, handler) = lock.withLock { (devicesByRef[UInt(bitPattern: device)], _frameHandler) }
        guard let info, let handler else { return }
        handler(info, Self.parse(touches, count: count))
    }

    /// Reads MultitouchSupport's 96-byte `MTTouch` records by byte offset. A Swift struct
    /// mirroring the C layout would work in practice, but Swift doesn't guarantee its layout,
    /// so the offsets are spelled out:
    ///
    ///     0  int32  frame            16 int32 identifier     32 float x  (normalized, 0 = left)
    ///     8  double timestamp        20 int32 state          36 float y  (normalized, 0 = bottom)
    ///                                24 int32 finger         40 float x velocity
    ///                                28 int32 hand           44 float y velocity
    ///                                                        48 float size ... 96 end
    static func parse(_ touches: UnsafeMutableRawPointer?, count: Int32) -> [TouchPoint] {
        guard let touches, count > 0 else { return [] }
        let n = min(Int(count), 20)
        var result: [TouchPoint] = []
        result.reserveCapacity(n)
        for index in 0..<n {
            let base = touches + index * 96
            let id = base.load(fromByteOffset: 16, as: Int32.self)
            let state = base.load(fromByteOffset: 20, as: Int32.self)
            let x = Double(base.load(fromByteOffset: 32, as: Float.self))
            let y = Double(base.load(fromByteOffset: 36, as: Float.self))
            guard x.isFinite, y.isFinite else { continue }
            // States: 1-2 hovering, 3 touching down, 4 touching, 5 lifting, 6-7 leaving.
            result.append(TouchPoint(id: id, x: min(max(x, 0), 1), y: min(max(y, 0), 1), isTouching: state == 3 || state == 4))
        }
        return result
    }
}

// MARK: - Haptics

/// Ticks through the trackpad's Taptic Engine, using MultitouchSupport's actuator functions:
/// the same ones the system uses for Force Touch clicks. Silent on hardware without one.
final class TrackpadHaptics: @unchecked Sendable {
    enum Tick {
        case step, wall, swipe, fire
    }

    private typealias CreateFn = @convention(c) (UInt64) -> UnsafeMutableRawPointer?
    private typealias OpenCloseFn = @convention(c) (UnsafeMutableRawPointer?) -> Int32
    private typealias ActuateFn = @convention(c) (UnsafeMutableRawPointer?, Int32, UInt32, Float, Float) -> Int32

    private static let handle = dlopen(MultitouchBridge.frameworkPath, RTLD_NOW)
    private static let create: CreateFn? = handle.flatMap { dlsym($0, "MTActuatorCreateFromDeviceID") }.map { unsafeBitCast($0, to: CreateFn.self) }
    private static let open: OpenCloseFn? = handle.flatMap { dlsym($0, "MTActuatorOpen") }.map { unsafeBitCast($0, to: OpenCloseFn.self) }
    private static let close: OpenCloseFn? = handle.flatMap { dlsym($0, "MTActuatorClose") }.map { unsafeBitCast($0, to: OpenCloseFn.self) }
    private static let actuate: ActuateFn? = handle.flatMap { dlsym($0, "MTActuatorActuate") }.map { unsafeBitCast($0, to: ActuateFn.self) }

    private let queue = DispatchQueue(label: "com.farhanhaque.overdrive.haptics", qos: .userInteractive)
    private var actuators: [UInt64: UnsafeMutableRawPointer] = [:]

    /// Whether this device has a Taptic Engine Overdrive can drive.
    static func hasActuator(deviceID: UInt64) -> Bool {
        guard let create, actuate != nil, let actuator = create(deviceID) else { return false }
        Unmanaged<AnyObject>.fromOpaque(actuator).release()
        return true
    }

    func play(_ tick: Tick, strength: HapticStrength, deviceID: UInt64) {
        guard strength != .off else { return }
        queue.async { [self] in
            guard let actuator = actuator(for: deviceID), let actuate = Self.actuate else { return }
            // Actuation patterns 1-6 run from faintest to firmest; 3, 4 and 6 are the light,
            // medium and strong clicks used elsewhere in macOS.
            let base: Int32 = switch strength {
            case .light: 3
            case .medium: 4
            case .strong, .off: 6
            }
            switch tick {
            case .step:
                _ = actuate(actuator, base, 0, 1, 2)
            case .wall:
                // One notch softer than a step, so you can feel you've reached the end.
                _ = actuate(actuator, base == 3 ? 1 : base - 1, 0, 1, 2)
            case .swipe:
                _ = actuate(actuator, 6, 0, 1, 2)
            case .fire:
                // A double pulse: distinct from anything a slide produces.
                _ = actuate(actuator, base, 0, 1, 2)
                usleep(70_000)
                _ = actuate(actuator, base, 0, 1, 2)
            }
        }
    }

    /// Closes every actuator. Call when the device list changes.
    func reset() {
        queue.async { [self] in
            for actuator in actuators.values {
                _ = Self.close?(actuator)
                Unmanaged<AnyObject>.fromOpaque(actuator).release()
            }
            actuators = [:]
        }
    }

    private func actuator(for deviceID: UInt64) -> UnsafeMutableRawPointer? {
        if let existing = actuators[deviceID] { return existing }
        guard let create = Self.create, let actuator = create(deviceID) else { return nil }
        guard Self.open?(actuator) == 0 else {
            Unmanaged<AnyObject>.fromOpaque(actuator).release()
            return nil
        }
        actuators[deviceID] = actuator
        return actuator
    }
}

// MARK: - Device changes

/// Notices when a Magic Trackpad or Magic Mouse connects or disconnects, through IOKit.
final class MultitouchDeviceWatcher {
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    deinit { stop() }

    func start() {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        if let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            let result = IOServiceAddMatchingNotification(
                port, type, IOServiceMatching("AppleMultitouchDevice"), Self.callback, context, &iterator
            )
            guard result == KERN_SUCCESS else { continue }
            // Draining the iterator arms the notification; the devices already present are
            // picked up by MultitouchBridge.start.
            Self.drain(iterator)
            iterators.append(iterator)
        }
    }

    func stop() {
        for iterator in iterators { IOObjectRelease(iterator) }
        iterators = []
        if let port { IONotificationPortDestroy(port) }
        port = nil
    }

    private static let callback: IOServiceMatchingCallback = { context, iterator in
        MultitouchDeviceWatcher.drain(iterator)
        guard let context else { return }
        Unmanaged<MultitouchDeviceWatcher>.fromOpaque(context).takeUnretainedValue().onChange()
    }

    private static func drain(_ iterator: io_iterator_t) {
        while case let object = IOIteratorNext(iterator), object != 0 {
            IOObjectRelease(object)
        }
    }
}
