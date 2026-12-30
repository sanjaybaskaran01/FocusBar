import AppKit
import Combine
import TimerCore
import UserNotifications

@MainActor
final class TimerModel: ObservableObject {
    @Published private(set) var session: Session
    @Published private(set) var now = Date()
    @Published private(set) var notificationsEnabled = false
    @Published private(set) var notificationMessage: String?
    @Published var workMinutes: Int
    @Published var restMinutes: Int
    let activity: ActivityModel
    let game: GameModel
    let completionAlerts: CompletionAlerts
    /// The latest work session's reward, shown in the recap and updated as you label its activity.
    @Published private(set) var lastOutcome: AwardOutcome?
    private(set) var lastOutcomeReportID: UUID?
    @Published var onboarded: Bool { didSet { defaults.set(onboarded, forKey: "onboarded.v2") } }
    @Published private(set) var notificationStatus = "Checking macOS notification settings…"

    private let defaults: UserDefaults
    private let center = UNUserNotificationCenter.current()
    private var ticker: AnyCancellable?
    private var wakeObserver: AnyCancellable?
    private var clockObservers: [AnyCancellable] = []
    private var deadlineTimer: DispatchSourceTimer?
    private var processActivity: NSObjectProtocol?
    private var notificationTask: Task<Void, Never>?
    private var scheduledNotificationID: String?
    private var terminationPrepared = false
    private let storageKey = "session.v1"

    init(defaults: UserDefaults = .standard, activity: ActivityModel? = nil, game: GameModel? = nil) {
        self.defaults = defaults
        self.activity = activity ?? ActivityModel()
        self.game = game ?? GameModel()
        self.completionAlerts = CompletionAlerts(defaults: defaults)
        onboarded = defaults.bool(forKey: "onboarded.v2")
        let data = defaults.data(forKey: "session.v1")
        var restored = data.flatMap { try? JSONDecoder().decode(Session.self, from: $0) } ?? Session()
        let oldDeadline = restored.deadline
        restored.reconcileClock(at: Date(), continuous: SystemClock.continuous, bootID: SystemClock.bootID)
        let rebasedDeadline = restored.deadline
        let finishedDuringLaunch = restored.reconcile(at: Date())
        if defaults.bool(forKey: "completionUnacknowledged") { restored.markCompletionPending() }
        defaults.removeObject(forKey: "completionUnacknowledged")
        session = restored
        workMinutes = restored.workMinutes
        restMinutes = restored.restMinutes
        scheduledNotificationID = defaults.string(forKey: "pendingCompletionNotification")
        if let oldDeadline, let rebasedDeadline {
            self.activity.rebaseOpenReport(by: rebasedDeadline.timeIntervalSince(oldDeadline))
        }
        self.activity.recover(session: restored, at: Date())
        self.activity.game = self.game
        wakeObserver = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.reconcileSystemEvent() }
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            clockObservers.append(NotificationCenter.default.publisher(for: name).receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.reconcileSystemEvent() })
        }
        clockObservers.append(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidWakeNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.reconcileSystemEvent() })
        persist()
        refreshSchedulers()
        completionAlerts.model = self
        if finishedDuringLaunch, let rebasedDeadline { rewardCompletion(at: rebasedDeadline) }
        else if restored.completed && restored.phase == .work, let id = restored.runID,
                let outcome = self.game.state.settledOutcome(id: id, calendar: self.game.calendar) {
            // Completed before this launch: show the recap without replaying the gains.
            lastOutcome = outcome
            lastOutcomeReportID = self.activity.archive.reports.last {
                abs(($0.endedAt ?? .distantPast).timeIntervalSince(outcome.result.completedAt)) < 120
            }?.id
        }
        Task { await refreshNotificationStatus() }
        if restored.completed && (finishedDuringLaunch || restored.completionPending == true) {
            DispatchQueue.main.async { [weak self] in self?.announceCompletion(playAudio: finishedDuringLaunch) }
        }
    }

    deinit {
        ticker?.cancel()
        deadlineTimer?.cancel()
        if let processActivity { ProcessInfo.processInfo.endActivity(processActivity) }
    }

    private func reconcileSystemEvent() {
        tick(Date())
        if session.running { refreshSchedulers(); scheduleNotification() }
    }

    var remaining: TimeInterval { session.secondsRemaining(at: now) }
    /// Work in stopwatch mode counts up; everything else counts down.
    var countsUp: Bool { session.isStopwatch && session.phase == .work }
    var clock: String { Session.clock(countsUp ? session.elapsed(at: now) : remaining) }
    var status: String {
        if session.completed { return "\(session.phase.title) Complete" }
        if session.paused { return "\(session.phase.title) Paused" }
        return session.running ? session.phase.title : "Ready to \(session.phase.title)"
    }
    var primaryTitle: String {
        if session.running { return "Pause" }
        if session.completed { return session.phase == .work ? "Start Rest" : "Start Work" }
        return session.paused ? "Resume" : "Start \(session.phase.title)"
    }
    var canSkipRest: Bool { session.phase == .rest || (session.phase == .work && session.completed) }
    var canConfigure: Bool { !session.running && !session.paused }
    var durationsValid: Bool { (1...720).contains(workMinutes) && (1...720).contains(restMinutes) }
    var progress: Double {
        // A stopwatch has no end, so its ring fills once per hour.
        if countsUp { return session.elapsed(at: now).truncatingRemainder(dividingBy: 3600) / 3600 }
        return min(1, max(0, 1 - remaining / session.duration))
    }
    /// Work shorter than this isn't counted when you finish early or switch tasks.
    static let minimumCreditedWork: TimeInterval = 300

    /// A short message shown in the panel after an action, e.g. "+32 XP for Write the project brief".
    @Published private(set) var notice: String?
    private var noticeClear: DispatchWorkItem?

    private func flash(_ text: String) {
        noticeClear?.cancel()
        notice = text
        let clear = DispatchWorkItem { [weak self] in self?.notice = nil }
        noticeClear = clear
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: clear)
    }

    /// Set the next work length (nil = stopwatch), even during or right after a rest.
    func chooseWork(minutes: Int?) {
        session.chooseWork(minutes: minutes)
        if let minutes { workMinutes = minutes }
        persist()
    }

    /// End the current phase now. Work of 5+ minutes is scored and rewarded like a full session.
    func finishNow(showRecap: Bool = true) {
        now = Date()
        reconcileSessionClock(at: now)
        if session.reconcile(at: now) {
            activity.finish(at: now); rewardCompletion(at: now); persist(); refreshSchedulers(); announceCompletion(); return
        }
        guard session.running || session.paused else { return }
        let phase = session.phase
        let task = session.task
        activity.finish(at: now)
        cancelNotification()
        guard let spent = session.finish(at: now) else { return }
        if phase == .work && spent >= Self.minimumCreditedWork {
            rewardCompletion(at: now)
            persist(); refreshSchedulers()
            if showRecap {
                announceCompletion(playAudio: false)
            } else {
                session.acknowledgeCompletion()
                persist()
                let name = task.trimmingCharacters(in: .whitespacesAndNewlines)
                flash("+\(lastOutcome?.result.xp.total ?? 0) XP · \(shortDuration(spent)) on “\(name.isEmpty ? "Untitled" : name)” saved")
            }
        } else {
            if phase == .work {
                session.prepare(.work)
                flash("Under 5 minutes, so that session wasn’t counted.")
            } else {
                session.acknowledgeCompletion()
            }
            persist(); refreshSchedulers()
        }
    }

    /// Save the current work (if any) and start working on another task right away.
    func switchTask(to name: String) {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        guard !trimmed.isEmpty else { return }
        if session.running || session.paused { finishNow(showRecap: false) }
        dismissCompletion()
        cancelNotification()
        activity.finish(at: Date())
        session.task = trimmed
        session.prepare(.work)
        toggle()
    }

    /// Tasks you've worked on recently, newest first, excluding the current one.
    var recentTasks: [String] {
        let current = FocusArchive.taskKey(session.task)
        var seen: Set<String> = [current]
        let names = activity.archive.reports.sorted { $0.startedAt > $1.startedAt }.map(\.task)
            + game.state.recent.reversed().map(\.task)
        return names.compactMap { name in
            let key = FocusArchive.taskKey(name)
            guard !key.isEmpty, seen.insert(key).inserted else { return nil }
            return name.trimmingCharacters(in: .whitespacesAndNewlines)
        }.prefix(6).map { $0 }
    }

    /// Time spent today on tasks with this name (recorded activity, or finished sessions if tracking is off).
    func todaySeconds(onTask task: String) -> TimeInterval {
        let key = FocusArchive.taskKey(task)
        let calendar = Calendar.current
        if activity.trackingEnabled {
            return activity.archive.reports.filter {
                calendar.isDateInToday($0.startedAt) && FocusArchive.taskKey($0.task) == key
            }.reduce(0) { $0 + $1.recordedSeconds }
        }
        let finished = game.state.recent.filter {
            calendar.isDateInToday($0.completedAt) && FocusArchive.taskKey($0.task) == key
        }.reduce(0) { $0 + $1.workSeconds }
        let current = session.phase == .work && (session.running || session.paused) ? session.elapsed(at: now) : 0
        return finished + current
    }

    func setTask(_ text: String) {
        session.task = String(text.prefix(160))
        persist()
    }

    func saveDurations() {
        guard durationsValid else { return }
        session.configure(work: workMinutes, rest: restMinutes)
        persist()
    }

    func select(_ phase: Phase) {
        guard !session.running && !session.paused else { return }
        activity.finish(at: Date())
        dismissCompletion()
        cancelNotification()
        saveDurations()
        session.prepare(phase)
        persist()
        refreshSchedulers()
    }

    func toggle() {
        now = Date()
        reconcileSessionClock(at: now)
        // Reconcile before interpreting a click made at the exact deadline.
        if session.reconcile(at: now) {
            activity.finish(at: now); rewardCompletion(at: now); persist(); refreshSchedulers(); announceCompletion(); return
        }
        if session.running {
            activity.pause(at: now)
            cancelNotification()
            session.pause(at: now)
        } else {
            guard durationsValid else { return }
            dismissCompletion()
            let resuming = session.paused
            saveDurations()
            session.start(at: now)
            reconcileSessionClock(at: now)
            if session.phase == .work, let deadline = session.deadline {
                activity.begin(task: session.task, deadline: deadline, at: now, resuming: resuming)
            }
            scheduleNotification()
        }
        persist()
        refreshSchedulers()
    }

    func reset() {
        dismissCompletion()
        activity.finish(at: Date())
        cancelNotification()
        session.prepare(session.phase)
        now = Date()
        persist()
        refreshSchedulers()
    }

    func skipRest() {
        guard canSkipRest && durationsValid else { return }
        dismissCompletion()
        cancelNotification()
        activity.finish(at: Date())
        saveDurations()
        now = Date()
        session.skipRest(at: now)
        reconcileSessionClock(at: now)
        if let deadline = session.deadline {
            activity.begin(task: session.task, deadline: deadline, at: now, resuming: false)
        }
        scheduleNotification()
        persist()
        refreshSchedulers()
    }

    func tick(_ date: Date) {
        let clockChanged = reconcileSessionClock(at: date)
        now = date
        activity.tick(at: date)
        if session.reconcile(at: date) {
            activity.finish(at: date); rewardCompletion(at: date); persist(); refreshSchedulers(); announceCompletion()
        } else if clockChanged {
            persist(); refreshSchedulers(); scheduleNotification()
        }
    }

    /// Score and reward a finished work session. Awards are keyed by the run, so repeats are harmless.
    private func rewardCompletion(at date: Date) {
        guard session.phase == .work, session.completed, session.duration >= Self.minimumCreditedWork else { return }
        // Use activity only from the report that ended with this session.
        let report = activity.report(id: activity.lastClosedReportID).flatMap { report in
            abs((report.endedAt ?? .distantPast).timeIntervalSince(date)) < 120 ? report : nil
        }
        let score = report.map { activity.archive.score($0, workSeconds: session.duration) }
            ?? .unobserved(workSeconds: session.duration)
        lastOutcome = game.award(id: session.runID ?? UUID(), task: session.task, score: score, at: date)
        lastOutcomeReportID = report?.id
    }

    var lastOutcomeReport: FocusReport? { activity.report(id: lastOutcomeReportID) }

    /// Label an app or site from the recap; the latest session's XP updates to match.
    func relabel(_ relevance: Relevance, source: ActivitySource) {
        guard let report = lastOutcomeReport, let outcome = lastOutcome else { return }
        activity.classify(relevance, source: source, task: report.task)
        let score = activity.archive.score(report, workSeconds: outcome.result.workSeconds)
        if let updated = game.rescore(id: outcome.result.id, score: score) { lastOutcome = updated }
    }

    @discardableResult private func reconcileSessionClock(at date: Date) -> Bool {
        let oldDeadline = session.deadline
        let changed = session.reconcileClock(at: date, continuous: SystemClock.continuous, bootID: SystemClock.bootID)
        if changed, let oldDeadline, let deadline = session.deadline {
            activity.rebaseOpenReport(by: deadline.timeIntervalSince(oldDeadline))
        }
        return changed
    }

    private func refreshSchedulers() {
        deadlineTimer?.cancel()
        deadlineTimer = nil
        guard session.running else {
            ticker?.cancel(); ticker = nil
            if let processActivity { ProcessInfo.processInfo.endActivity(processActivity) }
            processActivity = nil
            return
        }
        if processActivity == nil {
            processActivity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Deliver the active timer’s completion promptly")
        }
        if ticker == nil {
            ticker = Timer.publish(every: 1, tolerance: 0.15, on: .main, in: .common)
                .autoconnect().sink { [weak self] date in self?.tick(date) }
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + max(0.001, session.secondsRemaining(at: Date())), leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.tick(Date())
            if self.session.running { self.refreshSchedulers() }
        }
        deadlineTimer = timer
        timer.resume()
    }

    func refreshNotificationStatus() async {
        let settings = await center.notificationSettings()
        notificationsEnabled = settings.authorizationStatus == .authorized
            && defaults.bool(forKey: "completionNotifications")
        if !notificationsEnabled {
            notificationStatus = settings.authorizationStatus == .denied
                ? "macOS notifications are blocked. The app’s completion sound and message still work while FocusBar is running."
                : "System notifications are off. The app’s completion sound and message still work while FocusBar is running."
        } else {
            let banners = settings.alertSetting == .enabled ? "on" : "off"
            let sounds = settings.soundSetting == .enabled ? "on" : "off"
            notificationStatus = "macOS banners: \(banners) · notification sound: \(sounds). Focus can silence system notifications."
            if session.running { scheduleNotification() }
        }
    }

    func enableNotifications() {
        Task {
            do {
                let granted = try await center.requestAuthorization(options: [.alert, .sound])
                defaults.set(granted, forKey: "completionNotifications")
                notificationsEnabled = granted
                notificationMessage = granted ? nil : "Allow FocusBar notifications in System Settings to receive completion alerts."
                if granted { scheduleNotification() }
                await refreshNotificationStatus()
            } catch {
                notificationMessage = "Notifications could not be enabled. Try again or check System Settings."
            }
        }
    }

    func disableNotifications() {
        cancelNotification()
        defaults.set(false, forKey: "completionNotifications")
        notificationsEnabled = false
        notificationMessage = nil
        Task { await refreshNotificationStatus() }
    }

    func testCompletionAlert() {
        completionAlerts.show(phase: .work, test: true)
        Task {
            await refreshNotificationStatus()
            guard notificationsEnabled else { return }
            let content = UNMutableNotificationContent()
            content.title = "FocusBar Alert Test"
            content.body = "System banner delivery is enabled. Your current timer hasn’t changed."
            do {
                try await center.add(UNNotificationRequest(identifier: "completion-test", content: content, trigger: nil))
            } catch { notificationMessage = "The test notification could not be delivered. The app’s completion message is separate." }
        }
    }

    private func announceCompletion(playAudio: Bool = true) {
        session.markCompletionPending()
        persist()
        completionAlerts.show(phase: session.phase, playAudio: playAudio,
            onDismiss: { [weak self] in
                self?.session.acknowledgeCompletion()
                self?.persist()
            },
            onNext: { [weak self] in self?.toggle() },
            onSkip: { [weak self] in self?.skipRest() })
    }

    private func dismissCompletion() {
        completionAlerts.dismiss()
        session.acknowledgeCompletion()
        persist()
    }

    private func scheduleNotification() {
        guard !terminationPrepared, notificationsEnabled, let deadline = session.deadline, let id = session.notificationID else { return }
        let phase = session.phase
        notificationTask?.cancel()
        if let scheduledNotificationID {
            center.removePendingNotificationRequests(withIdentifiers: [scheduledNotificationID])
        }
        // Unique per scheduling attempt: a cancelled asynchronous add must never
        // remove a newer request for the same timer session.
        let requestID = id + "." + UUID().uuidString
        scheduledNotificationID = requestID
        defaults.set(requestID, forKey: "pendingCompletionNotification")
        notificationTask = Task {
            let content = UNMutableNotificationContent()
            content.title = phase == .work ? "Work Complete" : "Rest Complete"
            content.body = phase == .work ? "Take a rest, or skip it when you’re ready to keep working." : "Ready for your next task? Start a new work session."
            content.sound = nil
            let interval = deadline.timeIntervalSinceNow
            guard interval > 0, !Task.isCancelled else { return }
            let request = UNNotificationRequest(identifier: requestID, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, interval), repeats: false))
            do {
                try await center.add(request)
                if Task.isCancelled { center.removePendingNotificationRequests(withIdentifiers: [requestID]) }
            } catch {
                notificationMessage = "The completion alert could not be scheduled. The timer is still running."
            }
        }
    }

    /// The app owns the one completion chime while running. A normal Quit
    /// hands sound delivery to macOS; denied permission/Focus/mute still apply.
    @discardableResult func prepareForTermination() async -> Bool {
        guard !terminationPrepared else { return true }
        terminationPrepared = true
        persist()
        guard defaults.bool(forKey: "completionNotifications"),
              let deadline = session.deadline, let id = session.notificationID else { return true }
        let interval = deadline.timeIntervalSinceNow
        guard interval > 0 else { return true }
        cancelNotification()
        let requestID = id + ".quit." + UUID().uuidString
        scheduledNotificationID = requestID
        defaults.set(requestID, forKey: "pendingCompletionNotification")
        let content = UNMutableNotificationContent()
        content.title = "\(session.phase.title) Complete"
        content.body = session.phase == .work ? "Your work timer has finished." : "Your rest timer has finished."
        content.sound = .default
        do {
            try await center.add(UNNotificationRequest(identifier: requestID, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, interval), repeats: false)))
            return true
        } catch { return false }
    }

    private func cancelNotification() {
        notificationTask?.cancel()
        if let scheduledNotificationID {
            center.removePendingNotificationRequests(withIdentifiers: [scheduledNotificationID])
        }
        scheduledNotificationID = nil
        defaults.removeObject(forKey: "pendingCompletionNotification")
        if let id = session.notificationID {
            center.removePendingNotificationRequests(withIdentifiers: [id])
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(session) { defaults.set(data, forKey: storageKey) }
    }
}
