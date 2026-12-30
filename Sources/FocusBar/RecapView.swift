import SwiftUI
import TimerCore

/// End-of-session recap: what you earned, where your time went, and quick On/Off labels
/// that teach FocusBar what this task needs. Labels re-score this session immediately.
struct RecapView: View {
    @ObservedObject var model: TimerModel
    @ObservedObject var activity: ActivityModel
    let dismiss: () -> Void
    let next: () -> Void
    let skip: () -> Void
    @State private var revealed = 0
    @State private var showAll = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: TimerModel, dismiss: @escaping () -> Void, next: @escaping () -> Void, skip: @escaping () -> Void) {
        self.model = model
        self.activity = model.activity
        self.dismiss = dismiss; self.next = next; self.skip = skip
    }

    private var outcome: AwardOutcome? { model.lastOutcome }
    private var report: FocusReport? { model.lastOutcomeReport }

    var body: some View {
        ZStack(alignment: .top) {
            VStack(alignment: .leading, spacing: Sunrise.space.l) {
                header
                HStack(alignment: .top, spacing: Sunrise.space.l) {
                    rewards.frame(width: 252)
                    review
                }
                actions
            }
            .padding(Sunrise.space.xl)
            .padding(.top, Sunrise.space.s)
            Confetti()
        }
        .frame(width: 720)
        .background(Sunrise.canvas)
        .onAppear(perform: reveal)
    }

    // MARK: Header

    private var headline: String {
        guard let outcome else { return "Work complete!" }
        if outcome.levelAfter > outcome.levelBefore { return "Level up!" }
        if XPBreakdown.isClean(score(outcome.result)) { return "Clean session!" }
        if let percent = outcome.result.focusPercent, percent < 60 { return "You finished. That counts." }
        return "Work complete!"
    }

    private var header: some View {
        HStack(spacing: Sunrise.space.l) {
            Ember(mood: .celebrating, size: 74)
            VStack(alignment: .leading, spacing: 4) {
                Text(headline).font(Sunrise.title).foregroundStyle(Sunrise.ink)
                Text(taskName).font(Sunrise.body).foregroundStyle(Sunrise.inkSoft).lineLimit(1)
                if let outcome {
                    HStack(spacing: Sunrise.space.s) {
                        stat("On task", shortDuration(outcome.result.onTaskSeconds), Sunrise.leaf)
                        if let percent = outcome.result.focusPercent {
                            stat("Focus", "\(percent)%", percent >= XPBreakdown.cleanThreshold ? Sunrise.leaf : Sunrise.ember)
                        }
                        stat("Drifted", shortDuration(outcome.result.offTaskSeconds),
                             outcome.result.offTaskSeconds > 0 ? Sunrise.berry : Sunrise.inkFaint)
                        if let report { stat("Switches", "\(report.switches.count)", Sunrise.sky) }
                    }
                    .padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var taskName: String {
        let name = (report?.task ?? model.session.task).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Untitled task" : name
    }

    private func stat(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(Sunrise.font(16, .heavy).monospacedDigit()).foregroundStyle(color)
                .contentTransition(.numericText())
            Text(label).font(Sunrise.caption).foregroundStyle(Sunrise.inkFaint)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Sunrise.radius.chip).fill(Sunrise.surface))
        .overlay(RoundedRectangle(cornerRadius: Sunrise.radius.chip).strokeBorder(Sunrise.line, lineWidth: 2))
        .accessibilityElement(children: .combine)
    }

    // MARK: Rewards

    private var rewards: some View {
        VStack(alignment: .leading, spacing: Sunrise.space.m) {
            if let outcome {
                let xp = outcome.result.xp
                VStack(alignment: .leading, spacing: 6) {
                    SectionLabel(text: "XP earned")
                    xpRow(1, "Completed session", "+\(xp.completion)")
                    xpRow(2, "On-task minutes", "+\(xp.focusMinutes)")
                    xpRow(3, "Clean-session bonus", xp.cleanBonus > 0 ? "+\(xp.cleanBonus)" : "—")
                    if xp.multiplier > 1 { xpRow(4, "Streak bonus", String(format: "×%.1f", xp.multiplier)) }
                    Divider().overlay(Sunrise.line)
                    HStack {
                        Image(systemName: "sparkles").foregroundStyle(Sunrise.sun)
                        Text("Total").font(Sunrise.headline).foregroundStyle(Sunrise.ink)
                        Spacer()
                        Text("+\(revealed >= 5 ? xp.total : 0) XP")
                            .font(Sunrise.font(20, .heavy).monospacedDigit())
                            .foregroundStyle(Sunrise.sun)
                            .contentTransition(.numericText(value: Double(xp.total)))
                    }
                    .accessibilityElement(children: .combine)
                }
                .sunriseCard(padding: Sunrise.space.m)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Daily goal").font(Sunrise.headline).foregroundStyle(Sunrise.ink)
                        Spacer()
                        GoalPips(done: revealed >= 6 ? outcome.goalSessionsAfter : outcome.goalSessionsBefore, goal: outcome.dailyGoal)
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "flame.fill").foregroundStyle(Sunrise.ember)
                            .symbolEffect(.bounce, value: revealed >= 6)
                        Text("\(revealed >= 6 ? outcome.streakAfter : outcome.streakBefore)-day streak")
                            .font(Sunrise.headline).foregroundStyle(Sunrise.ink)
                            .contentTransition(.numericText())
                        if outcome.streakAfter > outcome.streakBefore && revealed >= 6 {
                            Text("+1").font(Sunrise.font(12, .heavy)).foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Sunrise.ember))
                                .transition(.scale.combined(with: .opacity))
                        }
                        Spacer()
                    }
                    let progress = GameState.levelProgress(forXP: revealed >= 6 ? outcome.xpAfter : outcome.xpBefore)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Level \(progress.level)").font(Sunrise.headline).foregroundStyle(Sunrise.plum)
                                .contentTransition(.numericText())
                            Spacer()
                            Text("\(progress.into) / \(progress.span) XP").font(Sunrise.caption.monospacedDigit())
                                .foregroundStyle(Sunrise.inkFaint)
                        }
                        MeterBar(value: Double(progress.into) / Double(max(1, progress.span)), color: Sunrise.plum, height: 12)
                    }
                    badges(outcome)
                }
                .sunriseCard(padding: Sunrise.space.m)
            }
        }
    }

    private func xpRow(_ step: Int, _ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(Sunrise.body).foregroundStyle(Sunrise.inkSoft)
            Spacer()
            Text(value).font(Sunrise.font(13, .heavy).monospacedDigit()).foregroundStyle(Sunrise.ink)
        }
        .opacity(revealed >= step ? 1 : 0)
        .offset(x: revealed >= step ? 0 : -12)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func badges(_ outcome: AwardOutcome) -> some View {
        let items: [(String, String, Color)] =
            (outcome.earnedFreeze ? [("snowflake", "Streak freeze earned", Sunrise.ice)] : [])
            + (outcome.personalBestScore ? [("trophy.fill", "Personal best focus", Sunrise.sun)] : [])
            + outcome.newAchievements.compactMap { Achievement.named($0) }.map { ($0.symbol, $0.title, Sunrise.ember) }
        // Space is reserved up front so the window, sized once, never clips the reveal.
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items, id: \.1) { item in
                    Label(item.1, systemImage: item.0)
                        .font(Sunrise.font(12, .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(item.2))
                        .scaleEffect(revealed >= 6 ? 1 : 0.6)
                        .opacity(revealed >= 6 ? 1 : 0)
                }
            }
        }
    }

    // MARK: Review

    private var review: some View {
        VStack(alignment: .leading, spacing: Sunrise.space.s) {
            SectionLabel(text: "Where your time went")
            if let report {
                let rows = report.totals.filter { $0.source.isApp && !$0.source.isFocusBar && $0.seconds >= 5 }
                if rows.isEmpty {
                    Text("No apps or tabs were recorded this session.")
                        .font(Sunrise.body).foregroundStyle(Sunrise.inkSoft)
                } else {
                    Text("Mark each as On or Off for “\(taskName)”. FocusBar remembers for next time, and your XP updates now.")
                        .font(Sunrise.font(12, .medium)).foregroundStyle(Sunrise.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(showAll ? rows : Array(rows.prefix(6))) { total in row(total, task: report.task) }
                        }
                    }
                    .frame(maxHeight: 290)
                    if rows.count > 6 {
                        Button(showAll ? "Show fewer" : "Show all \(rows.count)") {
                            withAnimation(Sunrise.settle) { showAll.toggle() }
                        }
                        .buttonStyle(QuietButtonStyle())
                    }
                }
            } else {
                Text(activity.trackingEnabled
                     ? "Activity for this session wasn’t recorded."
                     : "Turn on activity tracking in Settings to see which apps and Chrome tabs you used, and earn the clean-session bonus.")
                    .font(Sunrise.body).foregroundStyle(Sunrise.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sunriseCard(padding: Sunrise.space.m)
    }

    private func row(_ total: AppTotal, task: String) -> some View {
        let relevance = activity.archive.suggestedRelevance(for: total.source, task: task)
        return HStack(spacing: 10) {
            SourceIcon(source: total.source, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(total.source.name).font(Sunrise.font(13, .bold)).foregroundStyle(Sunrise.ink).lineLimit(1)
                if let top = total.details.first {
                    Text(total.details.count > 1 ? "\(top.title) +\(total.details.count - 1) more" : top.title)
                        .font(Sunrise.font(11, .medium)).foregroundStyle(Sunrise.inkFaint).lineLimit(1)
                        .help(total.details.map { "\($0.title) · \(shortDuration($0.seconds))" }.joined(separator: "\n"))
                }
            }
            Spacer(minLength: 4)
            Text(shortDuration(total.seconds)).font(Sunrise.font(12, .bold).monospacedDigit())
                .foregroundStyle(Sunrise.inkSoft)
            RelevancePicker(value: relevance, set: { model.relabel($0, source: total.source) }, name: total.source.name)
        }
        .padding(.vertical, 6).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: Sunrise.radius.chip).fill(relevance == .offTask ? Sunrise.berry.opacity(0.08) : .clear))
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: Sunrise.space.m) {
            Button("Done", action: dismiss).buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
            Spacer()
            Button("Skip rest", action: skip).buttonStyle(ChunkyButtonStyle.secondary).frame(width: 150)
            Button(action: next) { Label("Start rest", systemImage: "cup.and.saucer.fill") }
                .buttonStyle(ChunkyButtonStyle.sky).frame(width: 190)
                .keyboardShortcut(.defaultAction)
        }
    }

    private func reveal() {
        guard !reduceMotion else { revealed = 6; return }
        for step in 1...6 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35 + Double(step) * 0.28) {
                withAnimation(Sunrise.bounce) { revealed = step }
            }
        }
    }

    private func score(_ result: SessionResult) -> SessionScore {
        SessionScore(workSeconds: result.workSeconds, onTaskSeconds: result.onTaskSeconds, focusPercent: result.focusPercent)
    }
}

/// Short card for rest completion and the alert test.
struct PhaseDoneView: View {
    let phase: Phase
    let test: Bool
    let soundEnabled: Bool
    let dismiss: () -> Void
    let next: () -> Void
    /// When given after a rest, offers the next work length before starting.
    var model: TimerModel?

    var body: some View {
        VStack(spacing: Sunrise.space.l) {
            Ember(mood: test ? .happy : .relaxed, size: 80)
            VStack(spacing: 6) {
                Text(test ? "This is your completion alert" : phase == .rest ? "Break’s over!" : "Work complete!")
                    .font(Sunrise.title).foregroundStyle(Sunrise.ink)
                Text(test ? "Your timer hasn’t changed. \(soundEnabled ? "You should hear one chime unless your Mac is muted." : "Completion Sound is off.")"
                     : "Ready for another round? Your flame is waiting.")
                    .font(Sunrise.body).foregroundStyle(Sunrise.inkSoft)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !test && phase == .rest, let model {
                VStack(alignment: .leading, spacing: 6) {
                    SectionLabel(text: "Next focus")
                    WorkLengthChips(model: model)
                }
            }
            VStack(spacing: Sunrise.space.s) {
                if !test {
                    Button(action: next) { Label("Start work", systemImage: "flame.fill") }
                        .buttonStyle(ChunkyButtonStyle.ember)
                        .keyboardShortcut(.defaultAction)
                }
                Button(test ? "Got it" : "Not now", action: dismiss)
                    .buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
            }
        }
        .padding(Sunrise.space.xl)
        .frame(width: 360)
        .background(Sunrise.canvas)
    }
}
