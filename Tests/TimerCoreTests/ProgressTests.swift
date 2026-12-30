import XCTest
@testable import TimerCore

final class ProgressTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    /// Noon (or a given hour) on a day in October 2026, New York time.
    private func day(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour))!
    }
    private func score(minutes: Double = 25, off: Double = 0, percent: Int? = nil) -> SessionScore {
        SessionScore(workSeconds: minutes * 60, onTaskSeconds: (minutes - off) * 60,
            offTaskSeconds: off * 60, focusPercent: percent)
    }
    @discardableResult
    private func complete(_ state: inout GameState, on date: Date, _ score: SessionScore? = nil) -> AwardOutcome {
        state.award(id: UUID(), task: "Write", score: score ?? self.score(), at: date, calendar: calendar)
    }

    func testXPRewardsCompletionFocusAndCleanSessions() {
        let full = XPBreakdown(score: score(minutes: 25, percent: 95), streak: 1)
        XCTAssertEqual(full.completion, 10)
        XCTAssertEqual(full.focusMinutes, 25)
        XCTAssertEqual(full.cleanBonus, 10)
        XCTAssertEqual(full.total, 45)

        let drifted = XPBreakdown(score: score(minutes: 25, off: 5, percent: 80), streak: 1)
        XCTAssertEqual(drifted.focusMinutes, 20)
        XCTAssertEqual(drifted.cleanBonus, 0)

        // Very short sessions can't farm the completion reward.
        XCTAssertEqual(XPBreakdown(score: score(minutes: 1, percent: 100), streak: 1).completion, 0)
        XCTAssertEqual(XPBreakdown(score: score(minutes: 5, percent: 100), streak: 1).cleanBonus, 0)
        // Unobserved sessions earn their minutes but not the clean bonus.
        XCTAssertEqual(XPBreakdown(score: .unobserved(workSeconds: 1500), streak: 1).total, 35)
    }

    func testStreakMultiplier() {
        XCTAssertEqual(XPBreakdown.multiplier(streak: 2), 1)
        XCTAssertEqual(XPBreakdown.multiplier(streak: 3), 1.1)
        XCTAssertEqual(XPBreakdown.multiplier(streak: 7), 1.2)
        XCTAssertEqual(XPBreakdown(score: score(minutes: 25, percent: 95), streak: 7).total, 54)
    }

    func testLevelsGrowAndReportProgress() {
        XCTAssertEqual(GameState.xpRequired(forLevel: 1), 0)
        XCTAssertEqual(GameState.xpRequired(forLevel: 2), 100)
        XCTAssertEqual(GameState.xpRequired(forLevel: 3), 250)
        XCTAssertEqual(GameState.xpRequired(forLevel: 4), 450)
        XCTAssertEqual(GameState.level(forXP: 0), 1)
        XCTAssertEqual(GameState.level(forXP: 99), 1)
        XCTAssertEqual(GameState.level(forXP: 100), 2)
        let progress = GameState.levelProgress(forXP: 300)
        XCTAssertEqual(progress.level, 3)
        XCTAssertEqual(progress.into, 50)
        XCTAssertEqual(progress.span, 200)
    }

    func testStreakCountsConsecutiveDaysAndSurvivesUntilTodayEnds() {
        var state = GameState()
        complete(&state, on: day(10))
        complete(&state, on: day(11))
        complete(&state, on: day(11, hour: 15))
        XCTAssertEqual(state.streak(at: day(11), calendar: calendar), 2)
        // The next morning, before working, the streak is still alive but unlit.
        XCTAssertEqual(state.streak(at: day(12, hour: 8), calendar: calendar), 2)
        XCTAssertFalse(state.litToday(day(12), calendar: calendar))
        let outcome = complete(&state, on: day(12))
        XCTAssertEqual(outcome.streakBefore, 2)
        XCTAssertEqual(outcome.streakAfter, 3)
        // Missing a whole day without a freeze resets it.
        XCTAssertEqual(state.streak(at: day(14), calendar: calendar), 0)
        XCTAssertEqual(state.bestStreak, 3)
    }

    func testDayBoundaryUsesLocalCalendar() {
        var state = GameState()
        complete(&state, on: day(10, hour: 23))
        complete(&state, on: day(11, hour: 0))
        XCTAssertEqual(state.days.count, 2)
        XCTAssertEqual(state.streak(at: day(11), calendar: calendar), 2)
    }

    func testFreezeIsEarnedAtSevenDaysAndCoversAMissedDay() {
        var state = GameState()
        var earned = false
        for date in 1...7 { earned = complete(&state, on: day(date)).earnedFreeze }
        XCTAssertTrue(earned)
        XCTAssertEqual(state.freezes, 1)
        // Skip the 8th; on the 9th, the freeze bridges the gap.
        let outcome = complete(&state, on: day(9))
        XCTAssertEqual(state.freezes, 0)
        XCTAssertEqual(state.frozenDays, ["2026-10-08"])
        XCTAssertEqual(outcome.streakAfter, 8)
    }

    func testFreezesAreNotWastedOnAGapTheyCannotCover() {
        var state = GameState()
        complete(&state, on: day(1))
        state.freezes = 2
        XCTAssertEqual(state.applyFreezes(at: day(5), calendar: calendar), 0)
        XCTAssertEqual(state.freezes, 2)
        XCTAssertEqual(state.applyFreezes(at: day(4), calendar: calendar), 2)
        XCTAssertEqual(state.streak(at: day(4), calendar: calendar), 1)
        // Applying again is a no-op.
        XCTAssertEqual(state.applyFreezes(at: day(4), calendar: calendar), 0)
    }

    func testAwardIsIdempotentAndLatestSessionCanBeRescored() {
        var state = GameState()
        let id = UUID()
        let first = state.award(id: id, task: "Write", score: score(minutes: 25, off: 10, percent: 60), at: day(3), calendar: calendar)
        XCTAssertEqual(first.result.xp.total, 25)
        XCTAssertEqual(state.sessionCount, 1)
        // Relabeling the drift as on task raises the reward without counting a second session.
        let relabeled = state.rescore(id: id, score: score(minutes: 25, percent: 96), calendar: calendar)
        XCTAssertEqual(relabeled?.result.xp.total, 45)
        XCTAssertEqual(state.totalXP, 45)
        XCTAssertEqual(state.days["2026-10-03"]?.sessions, 1)
        XCTAssertEqual(state.days["2026-10-03"]?.xp, 45)
        XCTAssertEqual(state.cleanCount, 1)
        let again = state.award(id: id, task: "Write", score: score(minutes: 25, percent: 96), at: day(3), calendar: calendar)
        XCTAssertEqual(again.result.xp.total, 45)
        XCTAssertEqual(state.sessionCount, 1)
        XCTAssertEqual(state.totalXP, 45)
        // Older sessions are locked once a newer one exists.
        complete(&state, on: day(4))
        XCTAssertNil(state.rescore(id: id, score: score(minutes: 25, off: 25, percent: 0), calendar: calendar))
    }

    func testDailyGoalAndAchievements() {
        var state = GameState()
        state.dailyGoal = 2
        let first = complete(&state, on: day(20, hour: 8), score(minutes: 50, percent: 92))
        XCTAssertEqual(Set(first.newAchievements), ["first-flame", "early", "deep-50"])
        XCTAssertEqual(first.goalSessionsAfter, 1)
        let second = complete(&state, on: day(20, hour: 23))
        XCTAssertEqual(Set(second.newAchievements), ["goal", "night"])
        XCTAssertEqual(second.goalSessionsAfter, 2)
        XCTAssertTrue(complete(&state, on: day(20, hour: 23)).newAchievements.isEmpty)
    }

    func testPersonalBestOnlyCelebratedWhenBeatingAPreviousBest() {
        var state = GameState()
        XCTAssertFalse(complete(&state, on: day(5), score(percent: 80)).personalBestScore)
        XCTAssertTrue(complete(&state, on: day(5), score(percent: 90)).personalBestScore)
        XCTAssertFalse(complete(&state, on: day(5), score(percent: 85)).personalBestScore)
        XCTAssertEqual(state.bestScore, 90)
    }

    func testStateRoundTrips() throws {
        var state = GameState()
        complete(&state, on: day(2), score(percent: 91))
        let restored = try JSONDecoder().decode(GameState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(restored, state)
    }
}
