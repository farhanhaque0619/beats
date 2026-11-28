import AppKit

/// Knows whether anyone can actually see Overdrive right now.
///
/// Live readings are only worth taking while one of Overdrive's windows is on screen. A
/// window that is closed, minimised, on another Space or completely covered counts as not
/// being looked at, and everything that samples the Mac stops until it is visible again.
@MainActor
enum Visibility {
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
