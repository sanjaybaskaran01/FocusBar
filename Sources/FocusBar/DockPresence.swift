import AppKit

/// FocusBar lives in the menu bar, but while Insights or Settings is open it joins the Dock and ⌘-Tab,
/// so you can switch back to it like any other app. It leaves again when the last of them closes.
@MainActor
enum DockPresence {
    private static var open: [ObjectIdentifier: NSObjectProtocol] = [:]

    static func show(_ window: NSWindow) {
        let key = ObjectIdentifier(window)
        if open[key] == nil {
            open[key] = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                object: window, queue: .main) { _ in
                MainActor.assumeIsolated { closed(key) }
            }
        }
        let joining = NSApplication.shared.activationPolicy() != .regular
        if joining { NSApplication.shared.setActivationPolicy(.regular) }
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        // A policy change while already active can leave the menu bar stale; reactivate once settled.
        if joining { DispatchQueue.main.async { NSApplication.shared.activate(ignoringOtherApps: true) } }
    }

    /// Bring back an open (possibly minimized) window when the Dock icon is clicked.
    static func reopen() -> Bool {
        let windows = NSApplication.shared.windows.filter { open[ObjectIdentifier($0)] != nil }
        guard let window = windows.first else { return false }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        return true
    }

    private static func closed(_ key: ObjectIdentifier) {
        if let token = open.removeValue(forKey: key) { NotificationCenter.default.removeObserver(token) }
        if open.isEmpty { NSApplication.shared.setActivationPolicy(.accessory) }
    }
}
