import AppKit
import ApplicationServices
import CoreAudio
import EdgeGestures
import IOKit.pwr_mgt

// MARK: - Media keys

/// The keyboard's special keys, by their `NX_KEYTYPE_*` codes from IOKit's ev_keymap.h.
/// Posting them is exactly what pressing the key does, so macOS draws its own volume and
/// brightness HUD, and play/pause goes to whatever app owns Now Playing.
enum MediaKey: Int32 {
    case soundUp = 0
    case soundDown = 1
    case brightnessUp = 2
    case brightnessDown = 3
    case mute = 7
    case play = 16
    /// What the keyboard's next and previous keys send (a tap skips, holding would scan).
    case fast = 19
    case rewind = 20
    case illuminationUp = 21
    case illuminationDown = 22

    /// Presses and releases the key. `quarter` adds Shift and Option, which makes volume,
    /// brightness and keyboard light move a quarter step, as on the keyboard.
    func press(quarter: Bool = false) {
        let modifiers: NSEvent.ModifierFlags = quarter ? [.shift, .option] : []
        for down in [true, false] {
            // data1 packs the key code, then 0xA for key down or 0xB for key up.
            let data1 = (Int(rawValue) << 16) | ((down ? 0xA : 0xB) << 8)
            let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: (down ? 0xA00 : 0xB00) | modifiers.rawValue),
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0,
                context: nil,
                subtype: 8, // NX_SUBTYPE_AUX_CONTROL_BUTTONS
                data1: data1,
                data2: -1
            )
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}

/// Presses an ordinary keyboard shortcut, such as ⇧⌘4.
enum SyntheticKeys {
    static func press(_ keyCode: CGKeyCode, _ flags: CGEventFlags) {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    static let digit4: CGKeyCode = 0x15
    static let digit5: CGKeyCode = 0x17
    static let q: CGKeyCode = 0x0C
}

// MARK: - Levels

/// Reads the current volume, brightness and keyboard light, so a slide can tell when it has
/// reached the end, and the menu bar can show the levels.
enum SystemLevels {
    static func volume() -> Double? {
        HAL.defaultOutputDeviceID().flatMap(HAL.volume).map { Double($0) }
    }

    static func isMuted() -> Bool {
        guard let device = HAL.defaultOutputDeviceID() else { return false }
        var addr = HAL.address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
        guard AudioObjectHasProperty(device, &addr) else { return false }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr && value != 0
    }

    /// The display the brightness keys control: the built-in one if there is one.
    static func brightnessDisplay() -> CGDirectDisplayID {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        if CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success,
           let builtIn = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }) {
            return builtIn
        }
        return CGMainDisplayID()
    }

    static func brightness() -> Double? {
        DisplayServicesBridge.brightness(brightnessDisplay())
    }

    static func setBrightness(_ value: Double) {
        DisplayServicesBridge.setBrightness(value, for: brightnessDisplay())
    }

    static func keyboardLight() -> Double? { KeyboardLight.level() }
    static func setKeyboardLight(_ value: Double) { KeyboardLight.setLevel(value) }
}

/// The keyboard backlight, through CoreBrightness's KeyboardBrightnessClient: the object the
/// Control Center slider uses. Looked up at runtime; absent on Macs without a backlight.
private enum KeyboardLight {
    private static let client: NSObject? = {
        _ = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
        guard let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
        return type.init()
    }()

    private static let keyboardID: UInt64? = {
        guard let client else { return nil }
        let selector = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard client.responds(to: selector),
              let ids = client.perform(selector)?.takeRetainedValue() as? [NSNumber] else { return nil }
        let builtIn = NSSelectorFromString("isKeyboardBuiltIn:")
        if client.responds(to: builtIn) {
            typealias IsBuiltInFn = @convention(c) (AnyObject, Selector, UInt64) -> Bool
            let isBuiltIn = unsafeBitCast(client.method(for: builtIn), to: IsBuiltInFn.self)
            if let id = ids.first(where: { isBuiltIn(client, builtIn, $0.uint64Value) }) { return id.uint64Value }
        }
        return ids.first?.uint64Value
    }()

    static func level() -> Double? {
        guard let client, let keyboardID else { return nil }
        let selector = NSSelectorFromString("brightnessForKeyboard:")
        guard client.responds(to: selector) else { return nil }
        typealias GetFn = @convention(c) (AnyObject, Selector, UInt64) -> Float
        let get = unsafeBitCast(client.method(for: selector), to: GetFn.self)
        let value = Double(get(client, selector, keyboardID))
        return value.isFinite ? min(max(value, 0), 1) : nil
    }

    static func setLevel(_ value: Double) {
        guard let client, let keyboardID else { return }
        let selector = NSSelectorFromString("setBrightness:forKeyboard:")
        guard client.responds(to: selector) else { return }
        typealias SetFn = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
        let set = unsafeBitCast(client.method(for: selector), to: SetFn.self)
        _ = set(client, selector, Float(min(max(value, 0), 1)), keyboardID)
    }
}

// MARK: - Stepping a control

/// Moves volume, brightness or the keyboard light one step at a time.
///
/// Every step is a real key press, so macOS shows its own HUD and keeps its own step grid. At
/// the end of the range the key isn't pressed again, so the HUD doesn't flash and the haptic
/// doesn't keep ticking.
///
/// Brightness and keyboard light keys aren't honoured on every Mac (some Apple silicon laptops
/// have no keyboard light keys at all). The first time one is used, the level is checked half a
/// second later; if the key did nothing, later steps set the level directly instead.
final class ControlStepper {
    enum Result {
        case moved, atLimit
    }

    private enum Path {
        case unknown, keys, direct
    }

    private var paths: [ContinuousControl: Path] = [.volume: .keys, .brightness: .unknown, .keyboardBacklight: .unknown]
    private var checking: Set<ContinuousControl> = []
    private let queue: DispatchQueue

    /// `queue` is the queue `step` is called on; the half-second check runs there too.
    init(queue: DispatchQueue) {
        self.queue = queue
    }

    func step(_ control: ContinuousControl, direction: Int, quarter: Bool) -> Result {
        let level = Self.level(of: control)
        if let level, isAtLimit(control, level: level, direction: direction) { return .atLimit }

        switch paths[control] ?? .keys {
        case .direct:
            guard let level else { return .atLimit }
            let size = quarter ? 1.0 / 64 : 1.0 / 16
            // Snap to the same grid the keys use.
            let target = ((level / size).rounded() + Double(direction)) * size
            Self.setLevel(of: control, min(max(target, 0), 1))
        case .keys, .unknown:
            key(for: control, up: direction > 0).press(quarter: quarter)
            if paths[control] == .unknown, let level { verify(control, startingAt: level, direction: direction) }
        }
        return .moved
    }

    private func isAtLimit(_ control: ContinuousControl, level: Double, direction: Int) -> Bool {
        if direction > 0 {
            // Volume up on a muted device unmutes it, so that isn't the end yet.
            if control == .volume && SystemLevels.isMuted() { return false }
            return level >= 0.999
        }
        return level <= 0.001
    }

    private func verify(_ control: ContinuousControl, startingAt start: Double, direction: Int) {
        guard checking.insert(control).inserted else { return }
        queue.asyncAfter(deadline: .now() + 0.5) { [self] in
            checking.remove(control)
            guard paths[control] == .unknown, let now = Self.level(of: control) else { return }
            if abs(now - start) > 0.004 {
                paths[control] = .keys
            } else if !isAtLimit(control, level: start, direction: direction) {
                paths[control] = .direct
            }
        }
    }

    private func key(for control: ContinuousControl, up: Bool) -> MediaKey {
        switch control {
        case .volume: up ? .soundUp : .soundDown
        case .brightness: up ? .brightnessUp : .brightnessDown
        case .keyboardBacklight: up ? .illuminationUp : .illuminationDown
        }
    }

    static func level(of control: ContinuousControl) -> Double? {
        switch control {
        case .volume: SystemLevels.volume()
        case .brightness: SystemLevels.brightness()
        case .keyboardBacklight: SystemLevels.keyboardLight()
        }
    }

    private static func setLevel(of control: ContinuousControl, _ value: Double) {
        switch control {
        case .volume: if let device = HAL.defaultOutputDeviceID() { HAL.setVolume(device, Float(value)) }
        case .brightness: SystemLevels.setBrightness(value)
        case .keyboardBacklight: SystemLevels.setKeyboardLight(value)
        }
    }
}

// MARK: - Corner actions

extension Notification.Name {
    /// Asks ToolsManager, which owns the microphone state, to mute or unmute it.
    static let overdriveToggleMicrophone = Notification.Name("OverdriveToggleMicrophone")
}

/// One-shot system actions. Each uses the most direct mechanism available; see
/// docs/trackpad.md for the full list and the permission each one needs.
enum SystemActions {
    /// The dispatch table for corner actions.
    static func perform(_ binding: CornerBinding, allowShellCommands: Bool) {
        switch binding.action {
        case .off: break
        case .muteSound: MediaKey.mute.press()
        case .muteMicrophone: NotificationCenter.default.post(name: .overdriveToggleMicrophone, object: nil)
        case .playPause: MediaKey.play.press()
        case .nextTrack: MediaKey.fast.press()
        case .previousTrack: MediaKey.rewind.press()
        case .missionControl: dock("com.apple.expose.awake", fallbackArgument: nil)
        case .showDesktop: dock("com.apple.showdesktop.awake", fallbackArgument: "1")
        case .launchpad: launchpad()
        case .notificationCenter: notificationCenter()
        case .screenshotArea: SyntheticKeys.press(SyntheticKeys.digit4, [.maskCommand, .maskShift])
        case .screenshotToolbar: screenshotToolbar()
        case .lockScreen: lockScreen()
        case .sleepDisplay: sleepDisplays()
        case .sleepMac: sleepMac()
        case .openApp: openApp(at: binding.argument)
        case .runShortcut: run("/usr/bin/shortcuts", ["run", binding.argument])
        case .shellCommand: if allowShellCommands { run("/bin/zsh", ["-c", binding.argument]) }
        }
    }

    /// Locks the Mac the way Control Center's Lock Screen does.
    static func lockScreen() {
        typealias LockFn = @convention(c) () -> Int32
        if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
           let symbol = dlsym(handle, "SACLockScreenImmediate") {
            _ = unsafeBitCast(symbol, to: LockFn.self)()
        } else {
            SyntheticKeys.press(SyntheticKeys.q, [.maskCommand, .maskControl])
        }
    }

    /// There is no public call that sleeps only the displays; pmset is Apple's supported tool.
    static func sleepDisplays() {
        run("/usr/bin/pmset", ["displaysleepnow"])
    }

    /// IOPMSleepSystem is allowed for the user at the console; pmset is the fallback.
    static func sleepMac() {
        let port = IOPMFindPowerManagement(kIOMainPortDefault)
        if port != 0 {
            let result = IOPMSleepSystem(port)
            IOServiceClose(port)
            if result == kIOReturnSuccess { return }
        }
        run("/usr/bin/pmset", ["sleepnow"])
    }

    static func screenshotToolbar() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app")
        if FileManager.default.fileExists(atPath: url.path) {
            DispatchQueue.main.async { NSWorkspace.shared.open(url) }
        } else {
            SyntheticKeys.press(SyntheticKeys.digit5, [.maskCommand, .maskShift])
        }
    }

    static func openApp(at path: String) {
        guard !path.isEmpty else { return }
        let url = URL(fileURLWithPath: path)
        DispatchQueue.main.async {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    // MARK: Dock

    private typealias CoreDockFn = @convention(c) (CFString, UnsafeMutableRawPointer?) -> Void
    private static let coreDock: CoreDockFn? = {
        let path = "/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices"
        guard let handle = dlopen(path, RTLD_LAZY), let symbol = dlsym(handle, "CoreDockSendNotification") else { return nil }
        return unsafeBitCast(symbol, to: CoreDockFn.self)
    }()

    /// Mission Control, Show Desktop and Launchpad belong to the Dock. CoreDockSendNotification
    /// is how the system's own hot corners trigger them; the Mission Control app is the
    /// fallback (it takes "1" to show the desktop).
    private static func dock(_ notification: String, fallbackArgument: String?) {
        if let coreDock {
            coreDock(notification as CFString, nil)
        } else {
            run("/System/Applications/Mission Control.app/Contents/MacOS/Mission Control", fallbackArgument.map { [$0] } ?? [])
        }
    }

    private static func launchpad() {
        if coreDock != nil {
            dock("com.apple.launchpad.toggle", fallbackArgument: nil)
            return
        }
        for path in ["/System/Applications/Launchpad.app", "/System/Applications/Apps.app"]
        where FileManager.default.fileExists(atPath: path) {
            DispatchQueue.main.async { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            return
        }
    }

    /// Notification Center opens from the clock in the menu bar, which belongs to Control
    /// Center. Pressing it through Accessibility is the only way in that macOS offers.
    private static func notificationCenter() {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").first else { return }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXExtrasMenuBarAttribute as CFString, &bar) == .success,
              let bar, CFGetTypeID(bar) == AXUIElementGetTypeID() else { return }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &children) == .success,
              let items = children as? [AXUIElement] else { return }
        for item in items {
            var identifier: CFTypeRef?
            AXUIElementCopyAttributeValue(item, kAXIdentifierAttribute as CFString, &identifier)
            if (identifier as? String) == "com.apple.menuextra.clock" {
                AXUIElementPerformAction(item, kAXPressAction as CFString)
                return
            }
        }
    }

    // MARK: Processes

    /// Runs a program without a shell (except for the opt-in shell command action) and without
    /// waiting for it.
    static func run(_ path: String, _ arguments: [String]) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
        }
    }

    /// The names of the user's shortcuts, for the corner menu.
    static func shortcutNames() async -> [String] {
        await Task.detached(priority: .userInitiated) { () -> [String] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["list"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return [] }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
                .split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }.value
    }
}
