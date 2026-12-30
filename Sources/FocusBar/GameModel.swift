import Combine
import Foundation
import TimerCore

/// Persists streaks, XP, and achievements. Progress is kept separately from activity history,
/// so clearing or pruning history never takes away earned XP.
@MainActor
final class GameModel: ObservableObject {
    @Published private(set) var state = GameState()
    @Published private(set) var storageMessage: String?
    private let storageURL: URL
    var calendar = Calendar.current

    init(storageURL: URL? = nil) {
        self.storageURL = storageURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FocusBar", isDirectory: true).appendingPathComponent("progress.json")
        if let data = try? Data(contentsOf: self.storageURL) {
            if let decoded = try? JSONDecoder().decode(GameState.self, from: data) { state = decoded }
            else { storageMessage = "Saved progress couldn’t be read, so it was left untouched. New XP won’t be saved." }
        }
        refreshDay()
    }

    // MARK: Derived values (always relative to now)

    var streak: Int { state.streak(at: Date(), calendar: calendar) }
    var litToday: Bool { state.litToday(Date(), calendar: calendar) }
    var todaySessions: Int { state.sessions(on: Date(), calendar: calendar) }
    var level: (level: Int, into: Int, span: Int) { GameState.levelProgress(forXP: state.totalXP) }
    var dailyGoal: Int {
        get { state.dailyGoal }
        set { state.dailyGoal = min(12, max(1, newValue)); save() }
    }
    /// Streak is alive but today's session hasn't happened yet.
    var streakAtRisk: Bool { streak > 0 && !litToday }

    /// Spend streak freezes on days missed since the last session. Call on launch and when the panel opens.
    func refreshDay() {
        if state.applyFreezes(at: Date(), calendar: calendar) > 0 { save() }
    }

    func award(id: UUID, task: String, score: SessionScore, at date: Date) -> AwardOutcome {
        let outcome = state.award(id: id, task: task, score: score, at: date, calendar: calendar)
        save()
        return outcome
    }

    func rescore(id: UUID, score: SessionScore) -> AwardOutcome? {
        guard let outcome = state.rescore(id: id, score: score, calendar: calendar) else { return nil }
        save()
        return outcome
    }

    /// Blank stored task names when activity history is cleared, while preserving XP and streaks.
    func clearTaskNames() {
        guard state.recent.contains(where: { !$0.task.isEmpty }) else { return }
        for index in state.recent.indices { state.recent[index].task = "" }
        save()
    }

    private func save() {
        guard storageMessage == nil else { return }
        do {
            try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(state).write(to: storageURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
        } catch {
            storageMessage = "Progress couldn’t be saved. XP from this session may be lost when FocusBar quits."
        }
    }
}
