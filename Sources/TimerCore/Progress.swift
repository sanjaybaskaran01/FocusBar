import Foundation

/// XP earned by one completed work session.
public struct XPBreakdown: Codable, Equatable {
    public var completion: Int
    public var focusMinutes: Int
    public var cleanBonus: Int
    public var multiplier: Double
    public var base: Int { completion + focusMinutes + cleanBonus }
    public var total: Int { Int((Double(base) * multiplier).rounded()) }

    public static let cleanThreshold = 90

    /// Completion is worth up to 10 XP (full value at 25 minutes), plus 1 XP per on-task minute.
    /// A clean session (90%+ focus over at least 10 minutes) earns 10 more. Streaks multiply.
    public init(score: SessionScore, streak: Int) {
        completion = min(10, Int(score.workSeconds / 150))
        focusMinutes = Int(score.onTaskSeconds / 60)
        cleanBonus = Self.isClean(score) ? 10 : 0
        multiplier = Self.multiplier(streak: streak)
    }

    public static func isClean(_ score: SessionScore) -> Bool {
        score.workSeconds >= 600 && (score.focusPercent ?? 0) >= cleanThreshold
    }
    public static func multiplier(streak: Int) -> Double {
        streak >= 7 ? 1.2 : streak >= 3 ? 1.1 : 1
    }
}

public struct SessionResult: Codable, Equatable, Identifiable {
    public var id: UUID
    public var day: String
    public var completedAt: Date
    public var task: String
    public var workSeconds: TimeInterval
    public var onTaskSeconds: TimeInterval
    public var offTaskSeconds: TimeInterval
    public var focusPercent: Int?
    public var xp: XPBreakdown
}

public struct DayRecord: Codable, Equatable {
    public var xp = 0
    public var sessions = 0
    public var focusSeconds: TimeInterval = 0
    public var scoreTotal = 0
    public var scoredSessions = 0
    public init() {}
    public var averageScore: Int? { scoredSessions > 0 ? Int((Double(scoreTotal) / Double(scoredSessions)).rounded()) : nil }
}

public struct Achievement: Identifiable, Equatable {
    public var id: String
    public var title: String
    public var detail: String
    public var symbol: String

    public static let all: [Achievement] = [
        Achievement(id: "first-flame", title: "First Flame", detail: "Finish your first work session", symbol: "flame.fill"),
        Achievement(id: "streak-3", title: "Kindling", detail: "Reach a 3-day streak", symbol: "flame"),
        Achievement(id: "streak-7", title: "Week on Fire", detail: "Reach a 7-day streak", symbol: "calendar"),
        Achievement(id: "streak-30", title: "Unstoppable", detail: "Reach a 30-day streak", symbol: "crown.fill"),
        Achievement(id: "goal", title: "Goal Getter", detail: "Meet your daily goal", symbol: "target"),
        Achievement(id: "clean-5", title: "Laser Focus", detail: "Finish 5 clean sessions", symbol: "scope"),
        Achievement(id: "deep-50", title: "Deep Diver", detail: "50+ minutes at 85%+ focus", symbol: "water.waves"),
        Achievement(id: "early", title: "Early Bird", detail: "Finish a session before 9 AM", symbol: "sunrise.fill"),
        Achievement(id: "night", title: "Night Owl", detail: "Finish a session after 10 PM", symbol: "moon.stars.fill"),
        Achievement(id: "level-5", title: "Rising Star", detail: "Reach level 5", symbol: "star.fill"),
    ]
    public static func named(_ id: String) -> Achievement? { all.first { $0.id == id } }
}

/// What changed when a session was rewarded, for the recap animation.
public struct AwardOutcome: Equatable {
    public var result: SessionResult
    public var xpBefore: Int
    public var xpAfter: Int
    public var streakBefore: Int
    public var streakAfter: Int
    public var goalSessionsBefore: Int
    public var goalSessionsAfter: Int
    public var dailyGoal: Int
    public var newAchievements: [String]
    public var earnedFreeze: Bool
    public var personalBestScore: Bool
    public var levelBefore: Int { GameState.level(forXP: xpBefore) }
    public var levelAfter: Int { GameState.level(forXP: xpAfter) }
}

/// Streaks, XP, levels, and achievements. Pure value logic; the calendar is injected for tests.
public struct GameState: Codable, Equatable {
    public var totalXP = 0
    public var sessionCount = 0
    public var cleanCount = 0
    public var days: [String: DayRecord] = [:]
    /// Missed days covered by a streak freeze. They keep a streak alive without adding to it.
    public var frozenDays: [String] = []
    public var freezes = 0
    public var bestStreak = 0
    public var bestScore: Int?
    public var dailyGoal = 2
    public var achievements: [String: Date] = [:]
    /// Recent results, kept so the latest can be re-scored when you label its activity.
    public var recent: [SessionResult] = []
    public init() {}

    public static let maxFreezes = 2
    public static let goalChoices: [(sessions: Int, name: String)] = [(1, "Casual"), (2, "Regular"), (4, "Serious"), (6, "Intense")]

    // MARK: Levels

    /// Cumulative XP to reach a level. Each level costs 50 XP more than the last, starting at 100.
    public static func xpRequired(forLevel level: Int) -> Int {
        let n = max(1, level) - 1
        return 100 * n + 25 * n * max(0, n - 1)
    }
    public static func level(forXP xp: Int) -> Int {
        var level = 1
        while xpRequired(forLevel: level + 1) <= xp { level += 1 }
        return level
    }
    /// XP gained within the current level and the size of that level.
    public static func levelProgress(forXP xp: Int) -> (level: Int, into: Int, span: Int) {
        let level = level(forXP: xp)
        let floor = xpRequired(forLevel: level)
        return (level, xp - floor, xpRequired(forLevel: level + 1) - floor)
    }
    public var level: Int { Self.level(forXP: totalXP) }

    // MARK: Days and streaks

    public static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    static func date(fromKey key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
    static func key(_ key: String, offset: Int, calendar: Calendar) -> String {
        guard let date = date(fromKey: key, calendar: calendar),
              let moved = calendar.date(byAdding: .day, value: offset, to: date) else { return key }
        return dayKey(moved, calendar: calendar)
    }

    public func sessions(on date: Date, calendar: Calendar) -> Int {
        days[Self.dayKey(date, calendar: calendar)]?.sessions ?? 0
    }
    /// True once today has a completed work session; the flame is "lit".
    public func litToday(_ date: Date, calendar: Calendar) -> Bool { sessions(on: date, calendar: calendar) > 0 }

    /// Consecutive active days ending today (or yesterday, if today isn't done yet).
    /// Frozen days bridge the gap but don't add to the count.
    public func streak(at date: Date, calendar: Calendar) -> Int {
        let today = Self.dayKey(date, calendar: calendar)
        var count = 0
        var cursor = today
        if (days[today]?.sessions ?? 0) > 0 { count = 1 }
        let frozen = Set(frozenDays)
        for _ in 0..<3660 {
            cursor = Self.key(cursor, offset: -1, calendar: calendar)
            if (days[cursor]?.sessions ?? 0) > 0 { count += 1 }
            else if !frozen.contains(cursor) { break }
        }
        return count
    }

    /// Spend freezes on missed days before today, but only if they can save the whole gap.
    @discardableResult public mutating func applyFreezes(at date: Date, calendar: Calendar) -> Int {
        let today = Self.dayKey(date, calendar: calendar)
        guard let lastActive = days.filter({ $0.value.sessions > 0 && $0.key < today }).keys.max() else { return 0 }
        let frozen = Set(frozenDays)
        var missing: [String] = []
        var cursor = Self.key(lastActive, offset: 1, calendar: calendar)
        while cursor < today && missing.count <= Self.maxFreezes {
            if !frozen.contains(cursor) { missing.append(cursor) }
            cursor = Self.key(cursor, offset: 1, calendar: calendar)
        }
        guard !missing.isEmpty, missing.count <= freezes else { return 0 }
        freezes -= missing.count
        frozenDays.append(contentsOf: missing)
        frozenDays = Array(frozenDays.suffix(60))
        return missing.count
    }

    // MARK: Rewards

    public mutating func award(id: UUID, task: String, score: SessionScore, at date: Date, calendar: Calendar) -> AwardOutcome {
        if let existing = recent.firstIndex(where: { $0.id == id }) {
            return rescore(at: existing, score: score, calendar: calendar)
        }
        applyFreezes(at: date, calendar: calendar)
        let day = Self.dayKey(date, calendar: calendar)
        let streakBefore = streak(at: date, calendar: calendar)
        let goalBefore = days[day]?.sessions ?? 0
        let xpBefore = totalXP
        var record = days[day] ?? DayRecord()
        record.sessions += 1
        days[day] = record
        let streakAfter = streak(at: date, calendar: calendar)
        let xp = XPBreakdown(score: score, streak: streakAfter)
        let result = SessionResult(id: id, day: day, completedAt: date, task: task, workSeconds: score.workSeconds,
            onTaskSeconds: score.onTaskSeconds, offTaskSeconds: score.offTaskSeconds,
            focusPercent: score.focusPercent, xp: xp)
        apply(result, sign: 1)
        sessionCount += 1
        recent.append(result)
        recent = Array(recent.suffix(50))
        let earnedFreeze = streakAfter > streakBefore && streakAfter % 7 == 0 && freezes < Self.maxFreezes
        if earnedFreeze { freezes += 1 }
        bestStreak = max(bestStreak, streakAfter)
        let previousBest = bestScore
        let isBest = updateBestScore(result)
        let unlocked = unlockAchievements(for: result, streak: streakAfter, at: date, calendar: calendar)
        return AwardOutcome(result: result, xpBefore: xpBefore, xpAfter: totalXP,
            streakBefore: streakBefore, streakAfter: streakAfter,
            goalSessionsBefore: goalBefore, goalSessionsAfter: goalBefore + 1, dailyGoal: dailyGoal,
            newAchievements: unlocked, earnedFreeze: earnedFreeze,
            personalBestScore: isBest && previousBest != nil)
    }

    /// A settled view of a past reward (no gains to animate), e.g. to show its recap after relaunch.
    public func settledOutcome(id: UUID, calendar: Calendar) -> AwardOutcome? {
        guard let result = recent.last(where: { $0.id == id }) else { return nil }
        let streakNow = streak(at: result.completedAt, calendar: calendar)
        let sessions = days[result.day]?.sessions ?? 0
        return AwardOutcome(result: result, xpBefore: totalXP, xpAfter: totalXP,
            streakBefore: streakNow, streakAfter: streakNow,
            goalSessionsBefore: sessions, goalSessionsAfter: sessions, dailyGoal: dailyGoal,
            newAchievements: [], earnedFreeze: false, personalBestScore: false)
    }

    /// Recalculate the most recent session after its activity labels change.
    /// The streak multiplier it earned is kept; only the most recent session can change.
    public mutating func rescore(id: UUID, score: SessionScore, calendar: Calendar) -> AwardOutcome? {
        guard let index = recent.indices.last, recent[index].id == id else { return nil }
        return rescore(at: index, score: score, calendar: calendar)
    }

    private mutating func rescore(at index: Int, score: SessionScore, calendar: Calendar) -> AwardOutcome {
        let old = recent[index]
        let xpBefore = totalXP - old.xp.total
        apply(old, sign: -1)
        var updated = old
        updated.workSeconds = score.workSeconds
        updated.onTaskSeconds = score.onTaskSeconds
        updated.offTaskSeconds = score.offTaskSeconds
        updated.focusPercent = score.focusPercent
        updated.xp = XPBreakdown(score: score, streak: 0)
        updated.xp.multiplier = old.xp.multiplier
        apply(updated, sign: 1)
        recent[index] = updated
        let isBest = updateBestScore(updated)
        let date = updated.completedAt
        let streakNow = streak(at: date, calendar: calendar)
        let unlocked = unlockAchievements(for: updated, streak: streakNow, at: date, calendar: calendar)
        let sessions = days[updated.day]?.sessions ?? 0
        return AwardOutcome(result: updated, xpBefore: xpBefore, xpAfter: totalXP,
            streakBefore: streakNow, streakAfter: streakNow,
            goalSessionsBefore: max(0, sessions - 1), goalSessionsAfter: sessions, dailyGoal: dailyGoal,
            newAchievements: unlocked, earnedFreeze: false, personalBestScore: isBest)
    }

    private mutating func apply(_ result: SessionResult, sign: Int) {
        totalXP = max(0, totalXP + sign * result.xp.total)
        var record = days[result.day] ?? DayRecord()
        record.xp += sign * result.xp.total
        record.focusSeconds += Double(sign) * result.onTaskSeconds
        if let percent = result.focusPercent {
            record.scoreTotal += sign * percent
            record.scoredSessions += sign
        }
        days[result.day] = record
        if XPBreakdown.isClean(SessionScore(workSeconds: result.workSeconds, onTaskSeconds: result.onTaskSeconds,
            focusPercent: result.focusPercent)) { cleanCount = max(0, cleanCount + sign) }
    }

    private mutating func updateBestScore(_ result: SessionResult) -> Bool {
        guard result.workSeconds >= 600, let percent = result.focusPercent else { return false }
        guard percent > (bestScore ?? -1) else { return false }
        bestScore = percent
        return true
    }

    private mutating func unlockAchievements(for result: SessionResult, streak: Int, at date: Date, calendar: Calendar) -> [String] {
        let hour = calendar.component(.hour, from: date)
        let candidates: [(String, Bool)] = [
            ("first-flame", sessionCount >= 1),
            ("streak-3", streak >= 3), ("streak-7", streak >= 7), ("streak-30", streak >= 30),
            ("goal", (days[result.day]?.sessions ?? 0) >= dailyGoal),
            ("clean-5", cleanCount >= 5),
            ("deep-50", result.workSeconds >= 3000 && (result.focusPercent ?? 0) >= 85),
            ("early", hour < 9), ("night", hour >= 22),
            ("level-5", level >= 5),
        ]
        var unlocked: [String] = []
        for (id, earned) in candidates where earned && achievements[id] == nil {
            achievements[id] = date
            unlocked.append(id)
        }
        return unlocked
    }
}
