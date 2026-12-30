import Foundation

public enum Phase: String, Codable, CaseIterable, Identifiable {
    case work, rest
    public var id: String { rawValue }
    public var title: String { self == .work ? "Work" : "Rest" }
    public var symbol: String { self == .work ? "timer" : "cup.and.saucer" }
}

/// The deadline is the source of truth; display ticks never subtract elapsed time.
public struct Session: Codable, Equatable {
    public var task = ""
    public private(set) var workMinutes = 25
    public private(set) var restMinutes = 5
    public private(set) var phase: Phase = .work
    public private(set) var remaining: TimeInterval = 25 * 60
    public private(set) var duration: TimeInterval = 25 * 60
    public private(set) var deadline: Date?
    public private(set) var completed = false
    public private(set) var notificationID: String?

    public struct ClockAnchor: Codable, Equatable {
        public var wall: Date
        public var continuous: TimeInterval
        public var bootID: String
    }
    public private(set) var clockAnchor: ClockAnchor?
    public private(set) var completionPending: Bool?
    /// Identifies one run of a phase across pause/resume, so a completion is rewarded once.
    public private(set) var runID: UUID?
    /// Stopwatch work: counts up until you finish (capped at 12 hours by the usual deadline).
    /// Optional so sessions saved by older versions still decode.
    public private(set) var countUp: Bool?

    public static let stopwatchCap: TimeInterval = 12 * 3600

    public init() {}
    public var isStopwatch: Bool { countUp == true }
    /// Time spent in this phase so far (pauses excluded).
    public func elapsed(at now: Date) -> TimeInterval { max(0, duration - secondsRemaining(at: now)) }
    public var running: Bool { deadline != nil }
    public var paused: Bool { !running && !completed && remaining < duration }

    public func secondsRemaining(at now: Date) -> TimeInterval {
        max(0, deadline.map { $0.timeIntervalSince(now) } ?? remaining)
    }

    public mutating func configure(work: Int, rest: Int) {
        guard !running && !paused else { return }
        workMinutes = min(720, max(1, work))
        restMinutes = min(720, max(1, rest))
        if !completed { prepare(phase) }
    }

    public mutating func prepare(_ phase: Phase) {
        self.phase = phase
        duration = phase == .work && isStopwatch ? Self.stopwatchCap
            : TimeInterval((phase == .work ? workMinutes : restMinutes) * 60)
        remaining = duration
        deadline = nil
        notificationID = nil
        completed = false
        completionPending = false
        clockAnchor = nil
        runID = nil
    }

    public mutating func start(at now: Date) {
        guard !running else { return }
        if completed { prepare(phase == .work ? .rest : .work) }
        if runID == nil { runID = UUID() }
        deadline = now.addingTimeInterval(remaining)
        notificationID = UUID().uuidString
    }

    /// Choose the next work length (nil = stopwatch). Allowed whenever no work timer is under way,
    /// including during or after a rest, so you can change it before the next focus.
    public mutating func chooseWork(minutes: Int?) {
        guard phase == .rest || (!running && !paused) else { return }
        countUp = minutes == nil ? true : nil
        if let minutes { workMinutes = min(720, max(1, minutes)) }
        if phase == .work && !completed { prepare(.work) }
    }

    /// End the running or paused phase now, keeping the time actually spent as its length.
    /// Returns the time spent, or nil if there was nothing to finish.
    @discardableResult public mutating func finish(at now: Date) -> TimeInterval? {
        guard running || paused else { return nil }
        if reconcile(at: now) { return duration }
        let spent = elapsed(at: now)
        duration = spent
        remaining = 0
        deadline = nil
        notificationID = nil
        completed = true
        completionPending = true
        clockAnchor = nil
        return spent
    }

    public mutating func pause(at now: Date) {
        guard running else { return }
        if reconcile(at: now) { return }
        remaining = secondsRemaining(at: now)
        deadline = nil
        notificationID = nil
        clockAnchor = nil
    }

    /// Only one completion is produced, even after sleep or repeated ticks.
    @discardableResult public mutating func reconcile(at now: Date) -> Bool {
        guard let deadline, now >= deadline else { return false }
        remaining = 0
        self.deadline = nil
        notificationID = nil
        completed = true
        completionPending = true
        clockAnchor = nil
        return true
    }

    public mutating func skipRest(at now: Date) {
        guard phase == .rest || (phase == .work && completed) else { return }
        prepare(.work)
        start(at: now)
    }

    public mutating func acknowledgeCompletion() { completionPending = false }
    public mutating func markCompletionPending() { if completed { completionPending = true } }

    /// Keep a wall-clock deadline, rebasing it only when the wall clock jumps.
    /// Continuous time includes sleep. Across reboot, only the persisted wall
    /// deadline is available; elapsed time across a changed clock is unknowable.
    @discardableResult public mutating func reconcileClock(at now: Date, continuous: TimeInterval, bootID: String) -> Bool {
        guard running, continuous.isFinite, !bootID.isEmpty else { return false }
        defer { if clockAnchor == nil { clockAnchor = ClockAnchor(wall: now, continuous: continuous, bootID: bootID) } }
        guard let anchor = clockAnchor, anchor.bootID == bootID, continuous >= anchor.continuous else {
            clockAnchor = nil
            return false
        }
        let expected = anchor.wall.addingTimeInterval(continuous - anchor.continuous)
        let jump = now.timeIntervalSince(expected)
        guard abs(jump) >= 0.5 else { return false }
        deadline = deadline?.addingTimeInterval(jump)
        clockAnchor = ClockAnchor(wall: now, continuous: continuous, bootID: bootID)
        return true
    }

    public static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(ceil(seconds)))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
