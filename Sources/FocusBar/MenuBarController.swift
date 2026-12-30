import AppKit
import Combine
import SwiftUI
import TimerCore

@MainActor
final class MenuBarController: NSObject, NSMenuItemValidation, NSMenuDelegate, NSPopoverDelegate {
    let statusItem: NSStatusItem
    /// Right-click (or Control-click) keeps the native menu; a click opens the panel.
    let menu = NSMenu(title: "FocusBar")
    let popover = NSPopover()
    private let panelVisibility = PanelVisibility()
    private let model: TimerModel
    private var observation: AnyCancellable?
    private var observations: [AnyCancellable] = []
    private var preferencesWindow: NSWindow?
    private var hotKeys: GlobalHotKeys?
    private let taskItem = NSMenuItem(title: "Focus Session", action: nil, keyEquivalent: "")
    private let stateItem = NSMenuItem(title: "Ready", action: nil, keyEquivalent: "")
    private var primaryItem: NSMenuItem!
    private var skipItem: NSMenuItem!
    private var durationItems: [NSMenuItem] = []
    private var latestSession = Session()
    private var latestNow = Date()
    private var previousSymbol = ""
    var hotKeyFailures: [String] { hotKeys?.failures ?? [] }

    init(model: TimerModel) {
        self.model = model
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        // Reserve the longest supported display for idle, running, paused and ended.
        // Equal-width digits alone do not prevent changes at hour/state boundaries.
        let textWidth = (" 12:00:00" as NSString).size(withAttributes: [.font: font]).width
        statusItem = NSStatusBar.system.statusItem(withLength: ceil(textWidth) + 34)
        super.init()
        statusItem.autosaveName = "FocusBar.Countdown"
        if let button = statusItem.button {
            button.font = font
            button.imagePosition = .imageLeft
            button.imageScaling = .scaleProportionallyDown
            button.target = self
            button.action = #selector(statusClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        buildMenu()
        menu.delegate = self
        buildPopover()
        hotKeys = GlobalHotKeys(toggle: { [weak self] in self?.toggleTimer() },
            skip: { [weak self] in self?.skipRest() })
        if let hotKeys, !hotKeys.failures.isEmpty {
            let index = menu.items.firstIndex(where: { $0 === primaryItem }) ?? 2
            for failure in hotKeys.failures.reversed() {
                let item = NSMenuItem(title: failure, action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.insertItem(item, at: index)
            }
        }
        observation = Publishers.CombineLatest(model.$session, model.$now).sink { [weak self] session, now in
            self?.update(session: session, now: now)
        }
        // Drift and today's streak also change the flame.
        observations.append(model.activity.$drifting.removeDuplicates().dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.redraw() })
        observations.append(model.game.$state.dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.redraw() })
    }

    private func redraw() { update(session: model.session, now: model.now) }

    private func buildPopover() {
        let actions = PanelActions(
            toggle: { [weak self] in self?.toggleTimer() },
            reset: { [weak self] in self?.resetTimer() },
            skipRest: { [weak self] in self?.skipRest() },
            insights: { [weak self] in self?.showInsights() },
            settings: { [weak self] in self?.showPreferences() },
            quit: { NSApplication.shared.terminate(nil) })
        let host = NSHostingController(rootView: FocusPanelView(model: model, visibility: panelVisibility, actions: actions))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        let event = NSApplication.shared.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            popover.performClose(nil)
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
        } else {
            togglePanel()
        }
    }

    func togglePanel() {
        if popover.isShown { popover.performClose(nil); return }
        guard let button = statusItem.button else { return }
        NSApplication.shared.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidShow(_ notification: Notification) {
        panelVisibility.visible = true
        statusItem.button?.highlight(true)
    }
    func popoverDidClose(_ notification: Notification) {
        panelVisibility.visible = false
        statusItem.button?.highlight(false)
    }
    func menuDidClose(_ menu: NSMenu) { statusItem.menu = nil }

    private func buildMenu() {
        menu.addItem(taskItem)
        menu.addItem(stateItem)
        menu.addItem(.separator())
        primaryItem = action("Start Work", #selector(toggleTimer), key: "\r")
        primaryItem.keyEquivalentModifierMask = [.control, .option, .command]
        action("Finish Task Now", #selector(finishNow))
        skipItem = action("Skip Rest", #selector(skipRest), key: String(UnicodeScalar(NSRightArrowFunctionKey)!))
        skipItem.keyEquivalentModifierMask = [.control, .option, .command]
        action("Reset Current Timer…", #selector(resetTimer))
        let duration = NSMenuItem(title: "Durations", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Durations")
        for (title, minutes, phase) in [("Work: 15 Minutes", 15, 0), ("Work: 25 Minutes", 25, 0),
            ("Work: 50 Minutes", 50, 0), ("Rest: 5 Minutes", 5, 1), ("Rest: 10 Minutes", 10, 1)] {
            let item = NSMenuItem(title: title, action: #selector(setDuration(_:)), keyEquivalent: "")
            item.target = self
            item.tag = minutes + phase * 1000
            submenu.addItem(item)
            durationItems.append(item)
        }
        let custom = NSMenuItem(title: "Custom Durations…", action: #selector(showPreferences), keyEquivalent: "")
        custom.target = self
        submenu.addItem(.separator())
        submenu.addItem(custom)
        duration.submenu = submenu
        menu.addItem(duration)
        menu.addItem(.separator())
        action("Open FocusBar", #selector(openPanel))
        action("Focus Insights…", #selector(showInsights))
        action("Settings…", #selector(showPreferences), key: ",")
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit FocusBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    @discardableResult private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }

    func update(session: Session, now: Date) {
        latestSession = session
        latestNow = now
        let display = MenuBarDisplay(session: session, now: now,
            drifting: model.activity.drifting, litToday: model.game.litToday)
        guard let button = statusItem.button else { return }
        let title = display.title.isEmpty ? "Ready" : display.title
        button.title = " " + title
        let key = "\(display.symbol)-\(display.tint)"
        if previousSymbol != key {
            var image = NSImage(systemSymbolName: display.symbol, accessibilityDescription: nil)
            let color: NSColor? = display.tint == .ember ? Sunrise.emberNS : display.tint == .leaf ? Sunrise.leafNS : nil
            if let color {
                // A colored flame says "focused" at a glance; the symbol shape still differs without color.
                image = image?.withSymbolConfiguration(.init(paletteColors: [color]))
                image?.isTemplate = false
            } else {
                image?.isTemplate = true
            }
            image?.size = NSSize(width: 16, height: 16)
            button.image = image
            previousSymbol = key
        }
        button.toolTip = display.accessibilityLabel
        button.setAccessibilityLabel(display.accessibilityLabel)
        refreshMenu()
    }

    private func refreshMenu() {
        let session = latestSession
        let name = session.task.trimmingCharacters(in: .whitespacesAndNewlines)
        let task = name.isEmpty ? "Focus Session" : name
        taskItem.title = task.count > 65 ? String(task.prefix(64)) + "…" : task
        taskItem.toolTip = task
        taskItem.attributedTitle = NSAttributedString(string: taskItem.title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor])
        let clock = Session.clock(session.secondsRemaining(at: latestNow))
        let state = session.completed ? "\(session.phase.title) Complete" : session.paused ? "\(session.phase.title) Paused" : session.running ? session.phase.title : "Ready to \(session.phase.title)"
        stateItem.title = "\(state) · \(clock)"
        primaryItem.title = model.primaryTitle
        for item in durationItems {
            let minutes = item.tag % 1000
            let selected = item.tag >= 1000 ? minutes == session.restMinutes : minutes == session.workMinutes
            item.state = selected ? .on : .off
        }
    }

    func menuWillOpen(_ menu: NSMenu) { refreshMenu() }

    func showPanel() {
        if !popover.isShown { togglePanel() }
    }

    @objc func openPanel() { menu.cancelTracking(); DispatchQueue.main.async { self.showPanel() } }

    @objc func showPreferences() {
        menu.cancelTracking()
        popover.performClose(nil)
        if preferencesWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 700),
                styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "FocusBar Settings"
            window.backgroundColor = Sunrise.canvasNS
            window.contentView = NSHostingView(rootView: TimerPreferences(model: model))
            window.isReleasedWhenClosed = false
            window.center()
            preferencesWindow = window
        }
        if let preferencesWindow { DockPresence.show(preferencesWindow) }
    }

    @objc func showInsights() { menu.cancelTracking(); popover.performClose(nil); model.activity.showInsights() }
    @objc func toggleTimer() { model.toggle() }
    @objc func resetTimer() {
        let session = model.session
        let elapsed = session.duration - session.secondsRemaining(at: model.now)
        if (session.running || session.paused) && elapsed > 0 {
            menu.cancelTracking()
            popover.performClose(nil)
            let alert = NSAlert()
            alert.messageText = "Reset This Timer?"
            alert.informativeText = "This stops the current timer and discards its elapsed time. Your task name stays saved."
            alert.alertStyle = .informational
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Reset Timer")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        model.reset()
    }
    @objc func finishNow() { model.finishNow() }
    @objc func skipRest() { guard model.canSkipRest else { return }; model.skipRest() }
    @objc private func setDuration(_ sender: NSMenuItem) {
        guard model.canConfigure else { return }
        if sender.tag >= 1000 { model.restMinutes = sender.tag % 1000 }
        else { model.workMinutes = sender.tag }
        model.saveDurations()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleTimer) {
            menuItem.title = model.primaryTitle
            return model.durationsValid
        }
        if menuItem.action == #selector(finishNow) {
            return model.session.phase == .work && (model.session.running || model.session.paused)
        }
        if menuItem.action == #selector(skipRest) { return model.canSkipRest && model.durationsValid }
        if menuItem.action == #selector(setDuration(_:)) { return model.canConfigure }
        return true
    }
}
