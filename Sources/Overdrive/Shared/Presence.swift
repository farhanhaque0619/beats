import AppKit
import SwiftUI

/// Knows whether anyone can actually see Overdrive right now.
///
/// Live readings are only worth taking while one of Overdrive's windows is on screen. A
/// window that is closed, minimised, on another Space or completely covered counts as not
/// being looked at, and everything that samples the Mac stops until it is visible again.
@MainActor
enum Presence {
    private static var handlers: [() -> Void] = []
    private static var isObserving = false
    private static var isPending = false

    /// True while the main window, Settings or the menu bar panel is on screen and uncovered.
    static var isLooking: Bool {
        NSApplication.shared.windows.contains { window in
            window.isVisible
                && window.occlusionState.contains(.visible)
                && !window.ignoresMouseEvents // the Extra Brightness pixel
                && window.frame.width >= 200 && window.frame.height >= 120 // not the menu bar item
        }
    }

    /// Calls `handler` shortly after a window appears, disappears, or gets covered or uncovered.
    static func onChange(_ handler: @escaping () -> Void) {
        handlers.append(handler)
        guard !isObserving else { return }
        isObserving = true
        let names: [Notification.Name] = [
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.willCloseNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.didBecomeKeyNotification,
            NSApplication.didChangeOcclusionStateNotification,
            NSApplication.didHideNotification,
            NSApplication.didUnhideNotification,
        ]
        for name in names {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { scheduleUpdate() }
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { scheduleUpdate() }
            }
        }
    }

    /// Several notifications arrive together, and a closing window is still visible when its
    /// notification is posted, so handlers run once, a moment later.
    private static func scheduleUpdate() {
        guard !isPending else { return }
        isPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            MainActor.assumeIsolated {
                isPending = false
                for handler in handlers { handler() }
            }
        }
    }
}

/// Reports whether the window a view sits in can be seen.
///
/// The menu bar panel's window is kept and reused, so SwiftUI's own appear and disappear
/// calls can't be relied on to say when it closed. This asks the window itself.
struct WindowWatcher: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> WatchingView {
        WatchingView(onChange: onChange)
    }

    func updateNSView(_ view: WatchingView, context: Context) {
        view.onChange = onChange
    }

    final class WatchingView: NSView {
        var onChange: (Bool) -> Void
        private var observers: [NSObjectProtocol] = []
        private var lastReported: Bool?

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) {
            return nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            observers = []
            guard let window else {
                report(false)
                return
            }
            let names: [Notification.Name] = [
                NSWindow.didChangeOcclusionStateNotification,
                NSWindow.didBecomeKeyNotification,
                NSWindow.didResignKeyNotification,
                NSWindow.willCloseNotification,
            ]
            for name in names {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.checkSoon() }
                })
            }
            checkSoon()
        }

        /// A closing window is still visible when it says it's closing, so look a moment later.
        private func checkSoon() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                MainActor.assumeIsolated { self?.check() }
            }
        }

        private func check() {
            let isVisible = window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false
            report(isVisible)
        }

        private func report(_ isVisible: Bool) {
            guard isVisible != lastReported else { return }
            lastReported = isVisible
            onChange(isVisible)
        }
    }
}
