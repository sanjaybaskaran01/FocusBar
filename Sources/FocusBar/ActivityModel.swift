import AppKit
import Combine
import CoreGraphics
import SwiftUI
import TimerCore
import UserNotifications

@MainActor
final class ActivityModel: ObservableObject {
    @Published private(set) var archive = FocusArchive()
    @Published private(set) var trackingEnabled = false
    @Published private(set) var storageMessage: String?
    /// What you're on right now during a tracked work session, and whether you marked it Off Task.
    @Published private(set) var current: ActivitySource?
    @Published private(set) var drifting = false
    @Published private(set) var liveScore: SessionScore?
    /// The report closed most recently, so a completed session can be scored.
    private(set) var lastClosedReportID: UUID?
    let chrome: ChromeBridge
    private var lastChromeProbe = Date.distantPast
    private var currentID: UUID?
    private var cursor: Date?
    private var source: ActivitySource = .unobserved
    private var previousApp: String?
    private var asleep = false
    private var screenAsleep = false
    private var sessionInactive = false
    private var observers: [AnyCancellable] = []
    private var lastSave = Date.distantPast
    private var insightsWindow: NSWindow?
    private let storageURL: URL
    private let defaults: UserDefaults
    private var index: Int? { archive.reports.firstIndex { $0.id == currentID } }
    var latest: FocusReport? { archive.reports.last }
    var openReport: FocusReport? { index.map { archive.reports[$0] } }
    func report(id: UUID?) -> FocusReport? { id.flatMap { id in archive.reports.first { $0.id == id } } }

    /// Keep elapsed report durations intact when the active clock is rebased.
    func rebaseOpenReport(by offset: TimeInterval) {
        guard offset != 0, let position = archive.reports.lastIndex(where: { $0.endedAt == nil }) else { return }
        archive.reports[position].startedAt.addTimeInterval(offset)
        archive.reports[position].deadline = archive.reports[position].deadline?.addingTimeInterval(offset)
        for index in archive.reports[position].segments.indices {
            archive.reports[position].segments[index].start.addTimeInterval(offset)
            archive.reports[position].segments[index].end.addTimeInterval(offset)
        }
        archive.reports[position].switches = archive.reports[position].switches.map { $0.addingTimeInterval(offset) }
        cursor = cursor?.addingTimeInterval(offset)
        lastSave.addTimeInterval(offset)
        save()
    }

    init(defaults: UserDefaults = .standard, storageURL: URL? = nil, chrome: ChromeBridge? = nil) {
        self.defaults = defaults
        self.chrome = chrome ?? ChromeBridge(defaults: defaults)
        self.storageURL = storageURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FocusBar", isDirectory: true).appendingPathComponent("activity.json")
        if FileManager.default.fileExists(atPath: self.storageURL.path) {
            do {
                archive = try JSONDecoder().decode(FocusArchive.self, from: Data(contentsOf: self.storageURL))
            } catch {
                archive = FocusArchive()
                storageMessage = "Saved activity could not be read. Tracking is disabled to preserve the file."
            }
        } else { archive = FocusArchive() }
        trackingEnabled = defaults.bool(forKey: "activityTracking") && storageMessage == nil
        // No OS activity is sampled until tracking is enabled for a running work session.
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: RunLoop.main).sink { [weak self] notification in
                guard let self, self.cursor != nil else { return }
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                var next = self.identity(app)
                if next.id == ChromeBridge.bundleID {
                    // Use the last tab seen in Chrome until a fresh read confirms it.
                    next = self.chrome.cachedActiveTab(maxAge: 600) ?? next
                    self.pollChrome()
                }
                self.sample(at: Date(), next: next)
            })
        observers.append(center.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .receive(on: RunLoop.main).sink { [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == ChromeBridge.bundleID { self?.chrome.refreshAccess() }
            })
        observe(NSWorkspace.willSleepNotification) { $0.asleep = true }
        observe(NSWorkspace.didWakeNotification) { $0.asleep = false }
        observe(NSWorkspace.screensDidSleepNotification) { $0.screenAsleep = true }
        observe(NSWorkspace.screensDidWakeNotification) { $0.screenAsleep = false }
        observe(NSWorkspace.sessionDidResignActiveNotification) { $0.sessionInactive = true }
        observe(NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionInactive = false }
        observers.append(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in
                self?.sample(at: Date())
                self?.save()
            })
    }

    private func observe(_ name: Notification.Name, change: @escaping (ActivityModel) -> Void) {
        observers.append(NSWorkspace.shared.notificationCenter.publisher(for: name)
            .receive(on: RunLoop.main).sink { [weak self] _ in
                guard let self else { return }
                self.sample(at: Date())
                change(self)
                if self.trackingEnabled && self.cursor != nil { self.source = self.measureSource() }
                self.previousApp = nil
                self.save()
            })
    }

    func recover(session: Session, at now: Date) {
        archive.prune(at: now)
        if let position = archive.reports.lastIndex(where: { $0.endedAt == nil }) {
            currentID = archive.reports[position].id
            if let deadline = archive.reports[position].deadline {
                archive.reports[position].append(.unobserved, from: archive.reports[position].cursor, to: min(now, deadline))
            }
            if !trackingEnabled || session.phase != .work || session.completed || (!session.running && !session.paused) {
                archive.reports[position].endedAt = min(now, archive.reports[position].deadline ?? now)
                archive.reports[position].deadline = nil
                lastClosedReportID = currentID
                currentID = nil
            }
        }
        if trackingEnabled && session.phase == .work && session.running {
            begin(task: session.task, deadline: session.deadline!, at: now, resuming: currentID != nil)
        } else if trackingEnabled { save() }
    }

    func setTracking(_ enabled: Bool, session: Session) {
        if !enabled {
            finish(at: Date())
            chrome.clearTabs()
        }
        trackingEnabled = enabled
        defaults.set(enabled, forKey: "activityTracking")
        if enabled && session.phase == .work, let deadline = session.deadline {
            begin(task: session.task, deadline: deadline, at: Date(), resuming: false)
        }
        save()
    }

    func begin(task: String, deadline: Date, at now: Date, resuming: Bool) {
        guard trackingEnabled else { return }
        if !resuming || index == nil {
            finish(at: now)
            let report = FocusReport(task: task, startedAt: now, deadline: deadline)
            archive.reports.append(report)
            currentID = report.id
        } else if let index {
            archive.reports[index].deadline = deadline
        }
        cursor = now
        source = measureSource()
        previousApp = source.isApp && !source.isFocusBar ? source.id : nil
        save()
    }

    func pause(at now: Date) {
        sample(at: now)
        if let index { archive.reports[index].deadline = nil }
        cursor = nil
        previousApp = nil
        updateLive()
        save()
    }

    func finish(at now: Date) {
        sample(at: now)
        if let index {
            archive.reports[index].endedAt = min(now, archive.reports[index].deadline ?? now)
            archive.reports[index].deadline = nil
            lastClosedReportID = currentID
        }
        cursor = nil
        currentID = nil
        previousApp = nil
        updateLive()
        save()
    }

    func tick(at now: Date) {
        guard let cursor else { return }
        // Tab changes inside Chrome don't post app-activation events, so read the active tab while it's in front.
        if chrome.enabled && chrome.frontmost && now.timeIntervalSince(lastChromeProbe) >= 3 { pollChrome() }
        guard now.timeIntervalSince(cursor) >= 5 else { return }
        sample(at: now)
    }

    private func pollChrome() {
        lastChromeProbe = Date()
        Task { [weak self] in
            guard let self, let tab = await self.chrome.probeActiveTab() else { return }
            guard self.cursor != nil, self.chrome.frontmost, tab != self.source else { return }
            self.sample(at: Date(), next: tab)
        }
    }

    private func updateLive() {
        guard let index, cursor != nil else {
            if current != nil { current = nil }
            if drifting { drifting = false }
            if liveScore != nil, currentID == nil { liveScore = nil }
            return
        }
        let report = archive.reports[index]
        let now = source.isApp && !source.isFocusBar ? source : nil
        if current != now { current = now }
        let off = now.map { archive.suggestedRelevance(for: $0, task: report.task) == .offTask } ?? false
        if drifting != off { drifting = off }
        liveScore = archive.score(report, workSeconds: report.recordedSeconds)
    }

    /// Re-evaluate the live state after labels change.
    func refreshLive() { updateLive() }

    func sample(at now: Date, next: ActivitySource? = nil) {
        guard trackingEnabled, let start = cursor, let index, now >= start else { return }
        let end = min(now, archive.reports[index].deadline ?? now)
        let sensed = measureSource()
        let measured = sensed.isApp ? (next ?? sensed) : sensed
        let gap = now.timeIntervalSince(start)
        // Sleep notifications give us a known unavailable interval. Any unexplained
        // sampling gap is unknown, never retroactively attributed to an application.
        if gap > 15 && source != .away {
            archive.reports[index].append(.unobserved, from: start, to: end)
            previousApp = nil
        } else if source.isApp && measured == .noInput {
            let threshold = now.addingTimeInterval(120 - idleSeconds())
            let split = min(end, max(start, threshold))
            archive.reports[index].append(source, from: start, to: split)
            archive.reports[index].append(.noInput, from: split, to: end)
            previousApp = nil
        } else {
            archive.reports[index].append(source, from: start, to: end)
        }
        let inSession = archive.reports[index].deadline.map { now < $0 } ?? false
        if inSession && measured.isApp && !measured.isFocusBar {
            if let previousApp, previousApp != measured.id {
                archive.reports[index].switches.append(now)
            }
            previousApp = measured.id
        } else if !measured.isApp { previousApp = nil }
        source = measured
        cursor = now
        updateLive()
        if now.timeIntervalSince(lastSave) >= 15 { save() }
    }

    func classify(_ relevance: Relevance, source: ActivitySource, task: String) {
        archive.setRelevance(relevance, appID: source.id, task: task)
        updateLive()
        save()
    }

    func clearHistory() {
        // Keep the countdown, but turn off collection and remove records, rules, and stored task names.
        trackingEnabled = false
        defaults.set(false, forKey: "activityTracking")
        chrome.clearTabs()
        currentID = nil; cursor = nil; previousApp = nil; lastClosedReportID = nil
        archive = FocusArchive()
        game?.clearTaskNames()
        updateLive()
        storageMessage = nil
        save()
    }

    /// Set by TimerModel; Insights shows progress alongside activity.
    weak var game: GameModel?

    func showInsights() {
        sample(at: Date())
        guard let game else { return }
        if insightsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 800),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "Focus Insights"
            window.contentView = NSHostingView(rootView: InsightsView(activity: self, game: game))
            window.minSize = NSSize(width: 640, height: 520)
            window.titlebarAppearsTransparent = true
            window.backgroundColor = Sunrise.canvasNS
            window.isReleasedWhenClosed = false
            window.center()
            insightsWindow = window
        }
        if let insightsWindow { DockPresence.show(insightsWindow) }
    }

    private func identity(_ app: NSRunningApplication?) -> ActivitySource {
        guard let app, let bundleID = app.bundleIdentifier else { return .unobserved }
        return ActivitySource(id: bundleID, name: app.localizedName ?? bundleID)
    }

    private func idleSeconds() -> TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState,
            eventType: CGEventType(rawValue: UInt32.max)!)
    }

    private func measureSource() -> ActivitySource {
        if asleep || screenAsleep || sessionInactive { return .away }
        let idle = idleSeconds()
        if idle.isFinite && idle >= 120 { return .noInput }
        let app = identity(NSWorkspace.shared.frontmostApplication)
        if app.id == ChromeBridge.bundleID, let tab = chrome.cachedActiveTab() { return tab }
        return app
    }

    private func save() {
        guard storageMessage == nil else { return }
        archive.prune(at: Date())
        // Don't create a history file until the user enables tracking or has records.
        guard trackingEnabled || !archive.reports.isEmpty || FileManager.default.fileExists(atPath: storageURL.path) else { return }
        do {
            try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(archive).write(to: storageURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
            lastSave = Date()
        } catch { storageMessage = "Activity could not be saved. This session is visible in memory, but may be lost when FocusBar quits." }
    }
}
