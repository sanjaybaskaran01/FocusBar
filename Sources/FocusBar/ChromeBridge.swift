import AppKit
import Carbon
import Combine
import TimerCore

struct ChromeTab: Identifiable, Equatable {
    var windowID: Int
    var index: Int
    var active: Bool
    var source: ActivitySource
    var id: String { "\(windowID)-\(index)" }
}

/// Reads Google Chrome's tabs through Apple Events, with the user's one-time Automation consent.
/// Only the site and tab title are kept (ActivitySource.webPage); full URLs are discarded immediately.
/// Nothing is read unless tab tracking is on and access was granted; Chrome is never launched.
@MainActor
final class ChromeBridge: ObservableObject {
    nonisolated static let bundleID = "com.google.Chrome"

    enum Access: Equatable { case unknown, notInstalled, notRunning, notDetermined, denied, granted }

    @Published private(set) var access: Access = .unknown
    @Published var tabs: [ChromeTab] = []
    @Published private(set) var requesting = false
    @Published var enabled: Bool {
        didSet { defaults.set(enabled, forKey: "chromeTracking"); if !enabled { tabs = [] } }
    }
    /// Most recent active tab, and when it was read.
    private(set) var activeTab: (source: ActivitySource, at: Date)?
    private var probing = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: "chromeTracking") as? Bool ?? true
        refreshAccess()
    }

    var installed: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) != nil }
    var running: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty }
    var frontmost: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.bundleID }
    /// Reading is allowed: enabled, and macOS consent was granted. Unknown consent is
    /// rechecked silently first, so FocusBar never triggers the prompt except from Connect.
    var readable: Bool { enabled && access == .granted }

    var statusDescription: String {
        switch access {
        case .unknown: return "Checking Chrome access…"
        case .notInstalled: return "Google Chrome isn’t installed."
        case .notRunning: return "Open Chrome to see your tabs here."
        case .notDetermined: return "Connect Chrome so FocusBar can see which tab you’re on. macOS asks once."
        case .denied: return "Chrome access is off. Turn on FocusBar › Google Chrome in System Settings › Privacy & Security › Automation."
        case .granted: return "Connected. FocusBar sees each tab’s site and title during work, never full addresses."
        }
    }

    func refreshAccess() {
        guard installed else { access = .notInstalled; return }
        lastCheck = Date()
        Task.detached(priority: .utility) {
            let status = Self.permission(ask: false)
            await MainActor.run { self.apply(status) }
        }
    }

    /// Ask macOS for Automation consent. Chrome must be running for macOS to show the prompt.
    func requestAccess() {
        guard installed else { access = .notInstalled; return }
        guard running else { access = .notRunning; return }
        requesting = true
        Task.detached(priority: .userInitiated) {
            let status = Self.permission(ask: true)
            await MainActor.run {
                self.requesting = false
                self.apply(status)
                if self.access == .granted { Task { await self.refreshTabs() } }
            }
        }
    }

    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    private func apply(_ status: OSStatus) {
        switch status {
        case noErr: access = .granted
        case OSStatus(errAEEventWouldRequireUserConsent): access = .notDetermined
        case OSStatus(errAEEventNotPermitted): access = .denied
        case OSStatus(procNotFound): access = access == .granted ? .granted : .notRunning
        default: access = .notDetermined
        }
    }

    nonisolated private static func permission(ask: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return OSStatus(procNotFound) }
        return AEDeterminePermissionToAutomateTarget(desc, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
    }

    /// Fresh active-tab source while Chrome is frontmost, if readable.
    func cachedActiveTab(maxAge: TimeInterval = 10) -> ActivitySource? {
        guard readable, frontmost, let activeTab, Date().timeIntervalSince(activeTab.at) <= maxAge else { return nil }
        return activeTab.source
    }

    /// Read the front window's active tab. Returns nil if unreadable; never launches Chrome.
    func probeActiveTab() async -> ActivitySource? {
        guard enabled, running, !probing else { return nil }
        probing = true
        defer { probing = false }
        if access != .granted { await recheck() }
        guard readable else { return nil }
        guard let output = await Self.run(Self.activeTabScript) else {
            await recheck(force: true)
            return nil
        }
        let source = BrowserOutput.activeTab(output)
        if let source { activeTab = (source, Date()) }
        return source
    }

    /// List open tabs in normal (non-private) windows.
    func refreshTabs() async {
        guard enabled, running else { tabs = []; return }
        if access != .granted { await recheck() }
        guard readable else { tabs = []; return }
        guard let output = await Self.run(Self.allTabsScript) else {
            await recheck(force: true)
            return
        }
        tabs = BrowserOutput.tabs(output).map {
            ChromeTab(windowID: $0.windowID, index: $0.index, active: $0.active, source: $0.source)
        }
    }

    /// Drop cached tab state when tracking is turned off or history is cleared.
    func clearTabs() {
        tabs = []
        activeTab = nil
    }

    /// Bring a tab to the front, e.g. to return to your task.
    func focus(_ tab: ChromeTab) {
        guard readable else { return }
        Task {
            _ = await Self.run(Self.focusScript, arguments: [String(tab.windowID), String(tab.index)])
            await refreshTabs()
        }
    }

    private var lastCheck = Date.distantPast
    /// Silent consent check (never prompts), at most every 30 seconds unless forced by a failure.
    private func recheck(force: Bool = false) async {
        guard force || Date().timeIntervalSince(lastCheck) > 30 else { return }
        lastCheck = Date()
        let status = await Task.detached(priority: .utility) { Self.permission(ask: false) }.value
        apply(status)
    }

    // MARK: AppleScript

    private static let activeTabScript = """
    if application id "com.google.Chrome" is not running then return ""
    with timeout of 2 seconds
        tell application id "com.google.Chrome"
            if (count of windows) is 0 then return ""
            set w to front window
            if mode of w is "incognito" then return "incognito"
            set t to active tab of w
            return (URL of t) & (character id 31) & (title of t)
        end tell
    end timeout
    """

    private static let allTabsScript = """
    if application id "com.google.Chrome" is not running then return ""
    set US to character id 31
    set RS to character id 30
    set out to ""
    with timeout of 3 seconds
        tell application id "com.google.Chrome"
            repeat with w in windows
                if mode of w is not "incognito" then
                    set wid to id of w
                    set ai to active tab index of w
                    set urls to URL of every tab of w
                    set titles to title of every tab of w
                    repeat with i from 1 to count of urls
                        set out to out & wid & US & i & US & ((i = ai) as text) & US & (item i of urls) & US & (item i of titles) & RS
                    end repeat
                end if
            end repeat
        end tell
    end timeout
    return out
    """

    private static let focusScript = """
    on run argv
        if application id "com.google.Chrome" is not running then return ""
        set wid to (item 1 of argv) as integer
        set ti to (item 2 of argv) as integer
        with timeout of 3 seconds
            tell application id "com.google.Chrome"
                set w to (first window whose id is wid)
                set active tab index of w to ti
                set index of w to 1
                activate
            end tell
        end timeout
        return ""
    end run
    """

    /// Runs osascript off the main thread with a timeout, so a busy Chrome can't stall the timer.
    nonisolated private static func run(_ script: String, arguments: [String] = [], timeout: TimeInterval = 4) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", script] + arguments
                let output = Pipe()
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                do { try process.run() } catch {
                    continuation.resume(returning: nil)
                    return
                }
                let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                watchdog.cancel()
                guard process.terminationStatus == 0 else {
                    continuation.resume(returning: nil)
                    return
                }
                var text = String(decoding: data, as: UTF8.self)
                if text.hasSuffix("\n") { text.removeLast() }
                continuation.resume(returning: text)
            }
        }
    }
}
