import Charts
import SwiftUI
import TimerCore

/// Progress over time (streak, XP, daily focus) and per-session detail (where the time went).
struct InsightsView: View {
    enum Page: String, CaseIterable, Identifiable { case progress = "Progress", sessions = "Sessions"; var id: String { rawValue } }

    @ObservedObject var activity: ActivityModel
    @ObservedObject var game: GameModel
    @State private var page: Page = .progress
    @State private var selectedID: UUID?
    @State private var confirmClear = false
    @State private var selectedDay: String?
    @State private var expanded: Set<String> = []

    init(activity: ActivityModel, game: GameModel, page: Page = .progress, session: UUID? = nil) {
        self.activity = activity
        self.game = game
        _page = State(initialValue: page)
        _selectedID = State(initialValue: session)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                header
                Spacer()
                Picker("View", selection: $page) {
                    ForEach(Page.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
            }
            .padding(.horizontal, 28).padding(.top, 14).padding(.bottom, Sunrise.space.l)
            Divider().overlay(Sunrise.line)
            switch page {
            case .progress:
                ScrollView { progressPage.padding(28) }
            case .sessions:
                sessionsPage
            }
        }
        .frame(minWidth: 620, minHeight: 500)
        .background(Sunrise.canvas)
        .tint(Sunrise.ember)
        .fontDesign(.rounded)
        .alert("Clear Activity History?", isPresented: $confirmClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear History", role: .destructive) {
                activity.clearHistory()
                selectedID = nil
            }
        } message: {
            Text("This removes saved sessions, apps, sites, and your On/Off labels, and turns off tracking. Your XP, streak, and countdown stay. This can’t be undone.")
        }
    }

    private var header: some View {
        HStack(spacing: Sunrise.space.l) {
            Ember(mood: game.litToday ? .happy : .sleepy, size: 46, lit: game.litToday)
            VStack(alignment: .leading, spacing: 2) {
                Text("Focus Insights").font(Sunrise.font(26, .heavy)).foregroundStyle(Sunrise.ink)
                Text(game.litToday ? "Today’s flame is lit. Keep it going." : game.streak > 0
                     ? "Finish a session today to keep your \(game.streak)-day streak."
                     : "Finish a work session to light your first flame.")
                    .font(Sunrise.body).foregroundStyle(Sunrise.inkSoft)
            }
        }
    }

    // MARK: - Progress

    private var progressPage: some View {
        VStack(alignment: .leading, spacing: Sunrise.space.xl) {
            tiles
            dailyChart
            scoreChart
            calendar
            achievements
        }
    }

    private var weekScores: (current: Int?, previous: Int?) {
        func average(_ range: ClosedRange<Int>) -> Int? {
            let records = range.compactMap { game.state.days[dayKey(offset: -$0)] }
            let total = records.reduce(0) { $0 + $1.scoreTotal }, count = records.reduce(0) { $0 + $1.scoredSessions }
            return count > 0 ? Int((Double(total) / Double(count)).rounded()) : nil
        }
        return (average(0...6), average(7...13))
    }

    private var tiles: some View {
        let level = game.level
        let scores = weekScores
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Sunrise.space.m), count: 4), spacing: Sunrise.space.m) {
            tile(symbol: "flame.fill", color: Sunrise.ember, value: "\(game.streak)", label: "Day streak",
                 note: "Best \(game.state.bestStreak)")
            tile(symbol: "star.fill", color: Sunrise.plum, value: "\(level.level)", label: "Level",
                 note: "\(level.span - level.into) XP to level \(level.level + 1)") {
                MeterBar(value: Double(level.into) / Double(max(1, level.span)), color: Sunrise.plum, height: 8)
            }
            tile(symbol: "sparkles", color: Sunrise.sun, value: game.state.totalXP.formatted(), label: "Total XP",
                 note: "\(game.state.sessionCount) sessions")
            tile(symbol: "scope", color: Sunrise.leaf, value: scores.current.map { "\($0)%" } ?? "—",
                 label: "Focus, last 7 days", note: trend(scores))
        }
    }

    private func trend(_ scores: (current: Int?, previous: Int?)) -> String {
        guard let current = scores.current, let previous = scores.previous else {
            return game.state.bestScore.map { "Best \($0)%" } ?? "Track activity to score"
        }
        let delta = current - previous
        return delta == 0 ? "Same as the week before" : "\(delta > 0 ? "▲" : "▼") \(abs(delta)) pts vs the week before"
    }

    private func tile(symbol: String, color: Color, value: String, label: String, note: String,
                      @ViewBuilder extra: () -> some View = { EmptyView() }) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 16, weight: .black)).foregroundStyle(color)
            Text(value).font(Sunrise.font(30, .heavy).monospacedDigit()).foregroundStyle(Sunrise.ink)
                .contentTransition(.numericText())
            Text(label).font(Sunrise.font(12, .bold)).foregroundStyle(Sunrise.inkSoft)
            extra()
            Spacer(minLength: 0)
            Text(note).font(Sunrise.font(11, .medium)).foregroundStyle(Sunrise.inkFaint).lineLimit(1)
        }
        .frame(height: 128, alignment: .topLeading)
        .sunriseCard(padding: Sunrise.space.m)
        .accessibilityElement(children: .combine)
    }

    private struct DayPoint: Identifiable {
        var key: String
        var date: Date
        var minutes: Double
        var sessions: Int
        var score: Int?
        var id: String { key }
    }

    private func days(_ count: Int) -> [DayPoint] {
        (0..<count).reversed().map { offset in
            let date = Calendar.current.date(byAdding: .day, value: -offset, to: Date())!
            let key = GameState.dayKey(date, calendar: game.calendar)
            let record = game.state.days[key]
            return DayPoint(key: key, date: Calendar.current.startOfDay(for: date),
                minutes: (record?.focusSeconds ?? 0) / 60, sessions: record?.sessions ?? 0, score: record?.averageScore)
        }
    }

    private func dayKey(offset: Int) -> String {
        GameState.dayKey(Calendar.current.date(byAdding: .day, value: offset, to: Date())!, calendar: game.calendar)
    }

    private var dailyChart: some View {
        let points = days(14)
        let selected = points.first { $0.key == selectedDay }
        return VStack(alignment: .leading, spacing: Sunrise.space.s) {
            Text("Focused minutes per day").font(Sunrise.headline).foregroundStyle(Sunrise.ink)
            Text("Last 14 days. Minutes on task in finished work sessions.")
                .font(Sunrise.font(12, .medium)).foregroundStyle(Sunrise.inkSoft)
            Chart {
                ForEach(points) { point in
                    BarMark(x: .value("Day", point.date, unit: .day), y: .value("Minutes", point.minutes), width: .fixed(18))
                        .foregroundStyle(Sunrise.ember.opacity(selected == nil || selected?.key == point.key ? 1 : 0.35))
                        .cornerRadius(4)
                        .accessibilityLabel(point.date.formatted(.dateTime.weekday(.wide).month().day()))
                        .accessibilityValue("\(Int(point.minutes)) minutes, \(point.sessions) sessions")
                }
                if let selected {
                    RuleMark(x: .value("Day", selected.date, unit: .day))
                        .foregroundStyle(Sunrise.line)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            tooltip(title: selected.date.formatted(.dateTime.weekday(.abbreviated).month().day()),
                                    lines: ["\(Int(selected.minutes)) min focused",
                                            "\(selected.sessions) \(selected.sessions == 1 ? "session" : "sessions")"])
                        }
                }
            }
            .chartXSelection(value: Binding(
                get: { selected?.date },
                set: { date in selectedDay = date.map { GameState.dayKey($0, calendar: game.calendar) } }))
            .chartXAxis { AxisMarks(values: .stride(by: .day, count: 2)) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated).day(), centered: true)
                    .font(Sunrise.font(10, .medium)).foregroundStyle(Sunrise.inkSoft)
            } }
            .chartYAxis { AxisMarks { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Sunrise.line)
                AxisValueLabel().font(Sunrise.font(10, .medium)).foregroundStyle(Sunrise.inkSoft)
            } }
            .frame(height: 190)
        }
        .sunriseCard()
    }

    private var scoreChart: some View {
        let points = days(30).filter { $0.score != nil }
        return VStack(alignment: .leading, spacing: Sunrise.space.s) {
            Text("Focus score").font(Sunrise.headline).foregroundStyle(Sunrise.ink)
            Text("Daily average over the last 30 days: the share of observed time not marked Off Task. Higher means you stayed with your task.")
                .font(Sunrise.font(12, .medium)).foregroundStyle(Sunrise.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            if points.count < 2 {
                Text(points.isEmpty ? "Finish tracked work sessions to see your trend." : "One more day of tracked sessions draws your trend line.")
                    .font(Sunrise.body).foregroundStyle(Sunrise.inkFaint)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                Chart(points) { point in
                    LineMark(x: .value("Day", point.date, unit: .day), y: .value("Focus", point.score ?? 0))
                        .foregroundStyle(Sunrise.leaf)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("Day", point.date, unit: .day), y: .value("Focus", point.score ?? 0))
                        .symbol {
                            Circle().fill(Sunrise.leaf).frame(width: 9, height: 9)
                                .overlay(Circle().stroke(Sunrise.surface, lineWidth: 2))
                        }
                        .accessibilityLabel(point.date.formatted(.dateTime.month().day()))
                        .accessibilityValue("\(point.score ?? 0) percent")
                }
                .chartYScale(domain: 0...100)
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                        .font(Sunrise.font(10, .medium)).foregroundStyle(Sunrise.inkSoft)
                } }
                .chartYAxis { AxisMarks(values: [0, 50, 90, 100]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Sunrise.line)
                    AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") }
                        .font(Sunrise.font(10, .medium)).foregroundStyle(Sunrise.inkSoft)
                } }
                .frame(height: 160)
                Text("90% and up earns the clean-session bonus.")
                    .font(Sunrise.font(11, .medium)).foregroundStyle(Sunrise.inkFaint)
            }
        }
        .sunriseCard()
    }

    // MARK: Calendar

    private var calendar: some View {
        let weeks = 12
        let today = Calendar.current.startOfDay(for: Date())
        let weekday = Calendar.current.component(.weekday, from: today) - Calendar.current.firstWeekday
        let lastColumnStart = Calendar.current.date(byAdding: .day, value: -((weekday + 7) % 7), to: today)!
        let start = Calendar.current.date(byAdding: .day, value: -7 * (weeks - 1), to: lastColumnStart)!
        let frozen = Set(game.state.frozenDays)
        return VStack(alignment: .leading, spacing: Sunrise.space.s) {
            Text("Streak calendar").font(Sunrise.headline).foregroundStyle(Sunrise.ink)
            Text("Each square is a day; stronger color means more of your daily goal.")
                .font(Sunrise.font(12, .medium)).foregroundStyle(Sunrise.inkSoft)
            HStack(alignment: .top, spacing: 4) {
                ForEach(0..<weeks, id: \.self) { week in
                    VStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { day in
                            let date = Calendar.current.date(byAdding: .day, value: week * 7 + day, to: start)!
                            cell(date, today: today, frozen: frozen)
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            HStack(spacing: 6) {
                Text("Less").font(Sunrise.font(10, .medium)).foregroundStyle(Sunrise.inkFaint)
                RoundedRectangle(cornerRadius: 4).fill(Sunrise.surfaceSunk).frame(width: 14, height: 14)
                ForEach(0..<4, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 4).fill(Sunrise.Chart.heat[index]).frame(width: 14, height: 14)
                }
                Text("More").font(Sunrise.font(10, .medium)).foregroundStyle(Sunrise.inkFaint)
                Spacer().frame(width: 12)
                RoundedRectangle(cornerRadius: 4).fill(Sunrise.ice).frame(width: 14, height: 14)
                    .overlay(Image(systemName: "snowflake").font(.system(size: 8, weight: .bold)).foregroundStyle(.white))
                Text("Streak freeze").font(Sunrise.font(10, .medium)).foregroundStyle(Sunrise.inkFaint)
            }
            .accessibilityHidden(true)
        }
        .sunriseCard()
    }

    @ViewBuilder private func cell(_ date: Date, today: Date, frozen: Set<String>) -> some View {
        let key = GameState.dayKey(date, calendar: game.calendar)
        let record = game.state.days[key]
        let sessions = record?.sessions ?? 0
        let future = date > today
        let goal = max(1, game.dailyGoal)
        let level = sessions == 0 ? -1 : min(3, Int((Double(sessions) / Double(goal) * 4).rounded(.up)) - 1)
        let fill: Color = future ? .clear : frozen.contains(key) ? Sunrise.ice : level < 0 ? Sunrise.surfaceSunk : Sunrise.Chart.heat[max(0, level)]
        let label = "\(date.formatted(.dateTime.weekday(.wide).month().day())): " + (frozen.contains(key) ? "streak freeze"
            : "\(sessions) \(sessions == 1 ? "session" : "sessions"), \(Int((record?.focusSeconds ?? 0) / 60)) minutes focused")
        RoundedRectangle(cornerRadius: 4)
            .fill(fill)
            .overlay {
                if Calendar.current.isDate(date, inSameDayAs: today) {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(Sunrise.ink.opacity(0.6), lineWidth: 1.5)
                }
                if frozen.contains(key) {
                    Image(systemName: "snowflake").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                }
            }
            .frame(width: 18, height: 18)
            .help(future ? "" : label)
            .accessibilityElement()
            .accessibilityLabel(future ? "" : label)
            .accessibilityHidden(future)
    }

    private var achievements: some View {
        VStack(alignment: .leading, spacing: Sunrise.space.s) {
            Text("Achievements").font(Sunrise.headline).foregroundStyle(Sunrise.ink)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Sunrise.space.s)], spacing: Sunrise.space.s) {
                ForEach(Achievement.all) { item in
                    let earned = game.state.achievements[item.id]
                    HStack(spacing: 10) {
                        Image(systemName: earned == nil ? "lock.fill" : item.symbol)
                            .font(.system(size: 15, weight: .black))
                            .foregroundStyle(earned == nil ? Sunrise.inkFaint : .white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(earned == nil ? Sunrise.surfaceSunk : Sunrise.ember))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(Sunrise.font(12, .heavy))
                                .foregroundStyle(earned == nil ? Sunrise.inkSoft : Sunrise.ink)
                            Text(item.detail).font(Sunrise.font(10, .medium)).foregroundStyle(Sunrise.inkFaint)
                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: Sunrise.radius.chip).fill(Sunrise.surface))
                    .overlay(RoundedRectangle(cornerRadius: Sunrise.radius.chip).strokeBorder(Sunrise.line, lineWidth: 2))
                    .opacity(earned == nil ? 0.75 : 1)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(item.title), \(earned == nil ? "locked" : "earned"). \(item.detail)")
                }
            }
        }
    }

    // MARK: - Sessions

    private var report: FocusReport? {
        activity.archive.reports.first { $0.id == selectedID } ?? activity.archive.reports.max { $0.startedAt < $1.startedAt }
    }

    @ViewBuilder private var sessionsPage: some View {
        if let report {
            HStack(spacing: 0) {
                sessionList(selected: report.id)
                    .frame(width: 260)
                    .background(Sunrise.surfaceSunk.opacity(0.5))
                Divider().overlay(Sunrise.line)
                ScrollView {
                    SessionDetail(report: report, activity: activity, game: game, expanded: $expanded)
                        .padding(24)
                    privacy.padding([.horizontal, .bottom], 24)
                }
                .id(report.id)
            }
        } else {
            ScrollView {
                VStack(spacing: Sunrise.space.m) {
                    Ember(mood: .sleepy, size: 70, lit: false)
                    Text("No sessions yet").font(Sunrise.title).foregroundStyle(Sunrise.ink)
                    Text(activity.trackingEnabled ? "Start a work timer. Your first session appears here as you work."
                         : "Turn on Track Apps & Tabs in Settings, then start a work timer.")
                        .font(Sunrise.body).foregroundStyle(Sunrise.inkSoft)
                }
                .frame(maxWidth: .infinity, minHeight: 300)
                privacy.padding(28)
            }
        }
    }

    private struct DayGroup: Identifiable {
        var title: String
        var reports: [FocusReport]
        var id: String { title }
    }

    private var dayGroups: [DayGroup] {
        let calendar = Calendar.current
        var groups: [DayGroup] = []
        for report in activity.archive.reports.sorted(by: { $0.startedAt > $1.startedAt }) {
            let title = calendar.isDateInToday(report.startedAt) ? "Today"
                : calendar.isDateInYesterday(report.startedAt) ? "Yesterday"
                : report.startedAt.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
            if groups.last?.title == title { groups[groups.count - 1].reports.append(report) }
            else { groups.append(DayGroup(title: title, reports: [report])) }
        }
        return groups
    }

    private func sessionList(selected: UUID) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2, pinnedViews: [.sectionHeaders]) {
                ForEach(dayGroups) { group in
                    Section {
                        ForEach(group.reports) { item in sessionRow(item, selected: item.id == selected) }
                    } header: {
                        SectionLabel(text: group.title)
                            .padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Sunrise.canvas.opacity(0.96))
                    }
                }
            }
            .padding(.horizontal, 10).padding(.bottom, 16)
        }
    }

    private func sessionRow(_ item: FocusReport, selected: Bool) -> some View {
        let percent = activity.archive.score(item, workSeconds: item.recordedSeconds).focusPercent
        return Button {
            withAnimation(Sunrise.settle) { selectedID = item.id }
        } label: {
            HStack(spacing: 10) {
                FocusRing(percent: percent, size: 36, lineWidth: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(item)).font(Sunrise.font(13, .bold)).foregroundStyle(Sunrise.ink).lineLimit(1)
                    HStack(spacing: 4) {
                        Text(item.startedAt.formatted(date: .omitted, time: .shortened))
                        Text("·")
                        Text(shortDuration(item.recordedSeconds))
                        if item.endedAt == nil {
                            Text("LIVE").font(Sunrise.font(9, .heavy)).foregroundStyle(.white)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Sunrise.ember))
                        }
                    }
                    .font(Sunrise.font(11, .medium)).foregroundStyle(Sunrise.inkFaint)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 12).fill(selected ? Sunrise.surface : .clear))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Sunrise.ember : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title(item)), \(item.startedAt.formatted(date: .omitted, time: .shortened)), \(shortDuration(item.recordedSeconds)), \(percent.map { "\($0)% focus" } ?? "no focus score")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: Sunrise.space.s) {
            Text("Private to this Mac").font(Sunrise.headline).foregroundStyle(Sunrise.ink)
            Text("Saved: task names, app names, website domains and Chrome tab titles, times, switches, and your labels. Never full web addresses, what you type, screenshots, or browsing history. Activity is kept up to 30 days (100 sessions). XP and streaks are kept separately and survive clearing.")
                .font(Sunrise.font(12, .medium)).foregroundStyle(Sunrise.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            if let message = activity.storageMessage {
                Label(message, systemImage: "exclamationmark.triangle").font(Sunrise.font(12, .medium))
            }
            Button("Clear Activity History…", role: .destructive) { confirmClear = true }
                .disabled(activity.archive.reports.isEmpty && activity.storageMessage == nil)
        }
        .sunriseCard()
    }

    private func tooltip(title: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Sunrise.font(11, .heavy)).foregroundStyle(Sunrise.ink)
            ForEach(lines, id: \.self) { Text($0).font(Sunrise.font(11, .medium)).foregroundStyle(Sunrise.inkSoft) }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Sunrise.surface).shadow(color: .black.opacity(0.12), radius: 6, y: 2))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Sunrise.line, lineWidth: 1))
    }

    private func title(_ report: FocusReport) -> String {
        report.task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled task" : report.task
    }
}
