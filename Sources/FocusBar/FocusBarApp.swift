import AppKit
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let model = TimerModel()
    private(set) var menuBar: MenuBarController?
    private var terminationRequested = false
    private var terminationReplied = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminationRequested else { return .terminateLater }
        terminationRequested = true
        Task { [weak self] in
            guard let self else { return }
            _ = await model.prepareForTermination()
            finishTermination(sender)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.finishTermination(sender) }
        return .terminateLater
    }

    private func finishTermination(_ app: NSApplication) {
        guard !terminationReplied else { return }
        terminationReplied = true
        app.reply(toApplicationShouldTerminate: true)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        menuBar = MenuBarController(model: model)
        installMenus()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Dock click with Insights or Settings open (even minimized) brings it back; otherwise open the panel.
        if !DockPresence.reopen() { menuBar?.showPanel() }
        return false
    }

    private func installMenus() {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        menu.addItem(appItem)
        let appMenu = NSMenu(title: "FocusBar")
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "About FocusBar", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let preferences = appMenu.addItem(withTitle: "Settings…", action: #selector(MenuBarController.showPreferences), keyEquivalent: ",")
        preferences.target = menuBar
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide FocusBar", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit FocusBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editItem = NSMenuItem()
        menu.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        editItem.submenu = edit
        for (title, selector, key) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"),
            ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(selector), keyEquivalent: key)
        }
        let timerItem = NSMenuItem()
        menu.addItem(timerItem)
        let timer = NSMenu(title: "Timer")
        timerItem.submenu = timer
        for (title, action, key) in [("Start Work", #selector(MenuBarController.toggleTimer), "\r"),
            ("Reset Current Timer…", #selector(MenuBarController.resetTimer), ""),
            ("Skip Rest", #selector(MenuBarController.skipRest), ""),
            ("Focus Insights…", #selector(MenuBarController.showInsights), "")] {
            let item = timer.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = menuBar
        }
        let windowItem = NSMenuItem()
        menu.addItem(windowItem)
        let windows = NSMenu(title: "Window")
        windowItem.submenu = windows
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApplication.shared.windowsMenu = windows
        NSApplication.shared.mainMenu = menu
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

@main
enum FocusBarApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
