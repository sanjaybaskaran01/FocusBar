import SwiftUI
import TimerCore

/// Whether the panel is on screen; animations and Chrome reads run only while it is.
@MainActor
final class PanelVisibility: ObservableObject {
    @Published var visible = false
}

struct PanelActions {
    var toggle: () -> Void
    var reset: () -> Void
    var skipRest: () -> Void
    var insights: () -> Void
    var settings: () -> Void
    var quit: () -> Void
}

/// The menu bar panel: today's flame, the timer, your task, and what you're on right now.
struct FocusPanelView: View {
    @ObservedObject var model: TimerModel
    @ObservedObject var activity: ActivityModel
    @ObservedObject var game: GameModel
    @ObservedObject var chrome: ChromeBridge
    @ObservedObject var visibility: PanelVisibility
    let actions: PanelActions
    @State private var showAllTabs = false
    @State private var tabsExpanded = true
    @State private var switching = false
    @State private var newTask = ""
    @FocusState private var newTaskFocused: Bool
    @FocusState private var taskFocused: Bool
    private let pinnedStat: StatKind?

    init(model: TimerModel, visibility: PanelVisibility, actions: PanelActions, pinnedStat: StatKind? = nil,
         showSwitch: Bool = false) {
        _switching = State(initialValue: showSwitch)
        self.model = model
        self.activity = model.activity
        self.game = model.game
        self.chrome = model.activity.chrome
        self.visibility = visibility
        self.actions = actions
        self.pinnedStat = pinnedStat
    }

    private var session: Session { model.session }

    var body: some View {
        VStack(alignment: .leading, spacing: Sunrise.space.m) {
            topBar.zIndex(1)   // keeps stat cards above the content below
            if model.onboarded {
                hero
                taskField
                if switching { switchList.transition(.opacity.combined(with: .move(edge: .top))) }
                taskTime
                if session.phase == .work && (session.running || session.paused) { liveLine }
                if let notice = model.notice { noticeBanner(notice) }
                controls
                if showsWorkLength {
                    VStack(alignment: .leading, spacing: 6) {
                        if session.phase == .rest || session.completed { SectionLabel(text: "Next focus") }
                        WorkLengthChips(model: model, custom: actions.settings)
                    }
                }
                goalRow
                if chrome.enabled && chrome.access != .notInstalled && activity.trackingEnabled { tabsSection }
            } else {
                OnboardingCard(model: model, animating: visibility.visible)
            }
        }
        .padding(Sunrise.space.l)
        .frame(width: 356)
        .background(Sunrise.canvas)
        .animation(Sunrise.settle, value: session.running)
        .animation(Sunrise.settle, value: session.completed)
        .animation(Sunrise.settle, value: switching)
        .animation(Sunrise.settle, value: model.notice)
        .onChange(of: visibility.visible) { _, visible in if !visible { switching = false } }
        .onChange(of: visibility.visible) { _, visible in if visible { refresh() } }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        game.refreshDay()
        chrome.refreshAccess()
        if activity.trackingEnabled {
            Task { await chrome.refreshTabs() }
        } else {
            chrome.clearTabs()
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: Sunrise.space.s) {
            StatChips(game: game, width: 356 - 2 * Sunrise.space.l, visible: visibility.visible, pinned: pinnedStat)
            Spacer(minLength: 0)
            iconButton("chart.bar.xaxis", "Focus Insights", actions.insights)
            Menu {
                Button("Focus Insights…", action: actions.insights)
                Button("Settings…", action: actions.settings)
                Divider()
                Button("Quit FocusBar", action: actions.quit)
            } label: {
                Image(systemName: "ellipsis.circle.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Sunrise.inkFaint)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More")
        }
    }

    private func iconButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .bold)).foregroundStyle(Sunrise.inkFaint)
                .frame(width: 26, height: 26)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: Hero

    private var mood: Ember.Mood {
        if session.completed { return .celebrating }
        if session.paused { return .sleepy }
        if session.running { return session.phase == .rest ? .relaxed : activity.drifting ? .worried : .focused }
        return .happy
    }

    private var ringColor: Color {
        if session.completed { return Sunrise.leaf }
        if session.phase == .rest { return Sunrise.sky }
        return activity.drifting && working ? Sunrise.berry : Sunrise.ember
    }

    private var phaseLabel: String {
        if session.completed { return "\(session.phase.title) complete" }
        if session.paused { return "Paused" }
        if session.running {
            if session.phase == .rest { return "Resting" }
            return activity.drifting ? "Drifting" : model.countsUp ? "Stopwatch" : "Focusing"
        }
        if session.phase == .work && session.isStopwatch { return "Stopwatch ready" }
        return session.phase == .rest ? "Ready to rest" : game.litToday ? "Ready for more" : "Light today’s flame"
    }

    private var hero: some View {
        let progress = session.running || session.paused || session.completed ? model.progress : 0
        return ZStack {
            Circle().stroke(Sunrise.surfaceSunk, lineWidth: 14)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(ringColor, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: progress)
                .animation(Sunrise.settle, value: ringColor)
            VStack(spacing: 2) {
                Ember(mood: mood, size: 62, lit: game.litToday || session.running || session.completed,
                      animating: visibility.visible)
                Text(model.clock)
                    .font(Sunrise.display)
                    .foregroundStyle(Sunrise.ink)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy, value: model.clock)
                    .accessibilityLabel("\(model.clock) remaining")
                Text(phaseLabel.uppercased())
                    .font(Sunrise.caption).tracking(1)
                    .foregroundStyle(ringColor)
                    .contentTransition(.opacity)
            }
            .offset(y: 2)
        }
        .frame(width: 200, height: 200)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Sunrise.space.xs)
        .accessibilityElement(children: .combine)
    }

    // MARK: Task

    private var taskField: some View {
        HStack(spacing: Sunrise.space.s) {
            Image(systemName: "pencil").font(.system(size: 13, weight: .heavy)).foregroundStyle(Sunrise.inkFaint)
            TextField("What are you working on?", text: Binding(get: { model.session.task }, set: model.setTask))
                .textFieldStyle(.plain)
                .font(Sunrise.font(14, .bold))
                .foregroundStyle(Sunrise.ink)
                .focused($taskFocused)
                .onSubmit {
                    taskFocused = false
                    if !session.running && !session.paused && !session.completed { actions.toggle() }
                }
                .accessibilityLabel("Task name")
            Button {
                withAnimation(Sunrise.settle) { switching.toggle() }
                if switching { newTask = ""; newTaskFocused = model.recentTasks.isEmpty }
            } label: {
                Label(session.phase == .work && (session.running || session.paused) ? "Switch" : "Recent",
                      systemImage: "arrow.left.arrow.right")
                    .font(Sunrise.font(11, .heavy))
                    .foregroundStyle(switching ? .white : Sunrise.sky)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(switching ? Sunrise.sky : Sunrise.sky.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .help("Switch to another task")
            .accessibilityLabel("Switch task")
        }
        .padding(.horizontal, Sunrise.space.m).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: Sunrise.radius.control).fill(Sunrise.surface))
        .overlay(RoundedRectangle(cornerRadius: Sunrise.radius.control)
            .strokeBorder(taskFocused ? Sunrise.sky : Sunrise.line, lineWidth: 2))
        .animation(Sunrise.press, value: taskFocused)
    }

    // MARK: Switching and time on task

    private var working: Bool { session.phase == .work && (session.running || session.paused) }

    /// Recent tasks plus a new-task field. Picking one saves the current work and starts the new task.
    private var switchList: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(text: working ? "Switch to" : "Start on")
            ForEach(model.recentTasks, id: \.self) { task in
                Button { pick(task) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Sunrise.inkFaint)
                        Text(task).font(Sunrise.font(13, .bold)).foregroundStyle(Sunrise.ink).lineLimit(1)
                        Spacer()
                        let today = model.todaySeconds(onTask: task)
                        if today >= 60 {
                            Text("\(shortDuration(today)) today").font(Sunrise.font(11, .bold).monospacedDigit())
                                .foregroundStyle(Sunrise.inkFaint)
                        }
                        Image(systemName: "play.fill").font(.system(size: 10, weight: .black)).foregroundStyle(Sunrise.ember)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: Sunrise.radius.chip).fill(Sunrise.surface))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(working ? "Switch to" : "Start") \(task)")
            }
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 11, weight: .heavy)).foregroundStyle(Sunrise.inkFaint)
                TextField("New task", text: $newTask)
                    .textFieldStyle(.plain)
                    .font(Sunrise.font(13, .bold))
                    .focused($newTaskFocused)
                    .onSubmit { pick(newTask) }
                if !newTask.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button("Start") { pick(newTask) }.buttonStyle(QuietButtonStyle())
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: Sunrise.radius.chip).strokeBorder(Sunrise.line, lineWidth: 2))
            if working {
                Text("Your current session is saved first. 5+ minutes earns XP and counts toward today’s goal.")
                    .font(Sunrise.font(11, .medium)).foregroundStyle(Sunrise.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Sunrise.space.s)
        .background(RoundedRectangle(cornerRadius: Sunrise.radius.control).fill(Sunrise.surfaceSunk))
    }

    private func pick(_ task: String) {
        guard !task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        withAnimation(Sunrise.settle) { switching = false }
        model.switchTask(to: task)
    }

    /// "12m this session · 47m today on this task": a running total, for timing your work.
    @ViewBuilder private var taskTime: some View {
        let today = model.todaySeconds(onTask: session.task)
        let thisSession = working ? session.elapsed(at: model.now) : 0
        if thisSession >= 1 || today >= 60 {
            HStack(spacing: 6) {
                Image(systemName: "stopwatch").font(.system(size: 11, weight: .heavy)).foregroundStyle(Sunrise.sky)
                if working {
                    Text(Session.clock(thisSession)).font(Sunrise.font(12, .heavy).monospacedDigit())
                        .foregroundStyle(Sunrise.ink)
                    Text("this session").font(Sunrise.font(12, .medium)).foregroundStyle(Sunrise.inkSoft)
                }
                if today >= 60 {
                    if working { Text("·").foregroundStyle(Sunrise.inkFaint) }
                    Text(shortDuration(max(today, thisSession))).font(Sunrise.font(12, .heavy).monospacedDigit())
                        .foregroundStyle(Sunrise.ink)
                    Text("today on this task").font(Sunrise.font(12, .medium)).foregroundStyle(Sunrise.inkSoft)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
        }
    }

    private func noticeBanner(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(Sunrise.font(12, .bold))
            .foregroundStyle(Sunrise.ink)
            .labelStyle(TintedIconLabel(color: Sunrise.leaf))
            .padding(.horizontal, Sunrise.space.m).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Sunrise.radius.chip).fill(Sunrise.leaf.opacity(0.12)))
            .transition(.move(edge: .top).combined(with: .opacity))
    }

    private var showsWorkLength: Bool {
        session.phase == .rest || (!session.running && !session.paused)
    }

    // MARK: Live

    @ViewBuilder private var liveLine: some View {
        if activity.trackingEnabled {
            HStack(spacing: Sunrise.space.s) {
                let dot = session.paused ? Sunrise.inkFaint : activity.drifting ? Sunrise.berry : Sunrise.leaf
                Circle().fill(dot).frame(width: 9, height: 9)
                    .overlay(Circle().stroke(dot.opacity(0.3), lineWidth: 4))
                Group {
                    if let current = activity.current, session.running {
                        Text(activity.drifting ? "Drifting on " : "On ") + Text(current.name).bold()
                    } else {
                        Text(session.paused ? "Paused" : "Watching for your first app…")
                    }
                }
                .font(Sunrise.font(12, .medium))
                .foregroundStyle(Sunrise.inkSoft)
                .lineLimit(1)
                Spacer(minLength: 4)
                if let percent = activity.liveScore?.focusPercent {
                    Text("\(percent)% focus")
                        .font(Sunrise.font(12, .heavy).monospacedDigit())
                        .foregroundStyle(percent >= XPBreakdown.cleanThreshold ? Sunrise.leaf : Sunrise.ember)
                        .contentTransition(.numericText())
                }
            }
            .padding(.horizontal, Sunrise.space.m).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: Sunrise.radius.chip)
                .fill((activity.drifting ? Sunrise.berry : Sunrise.leaf).opacity(0.1)))
            .animation(Sunrise.settle, value: activity.drifting)
            .accessibilityElement(children: .combine)
        } else {
            HStack {
                Text("See whether you stay on task").font(Sunrise.font(12, .medium)).foregroundStyle(Sunrise.inkSoft)
                Spacer()
                Button("Track apps & tabs") { activity.setTracking(true, session: model.session) }
                    .buttonStyle(QuietButtonStyle())
            }
        }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: Sunrise.space.s) {
            if working {
                HStack(spacing: Sunrise.space.s) {
                    primaryButton
                    Button(action: { model.finishNow() }) { Label("Done", systemImage: "checkmark") }
                        .buttonStyle(ChunkyButtonStyle.leaf)
                        .help("Finish this task now and keep the time you spent")
                }
            } else {
                primaryButton
            }
            HStack {
                if model.canSkipRest && (session.phase == .rest || session.completed) {
                    Button("Skip rest", action: actions.skipRest).buttonStyle(QuietButtonStyle())
                }
                Spacer()
                if session.running || session.paused {
                    Button("Reset…", action: actions.reset).buttonStyle(QuietButtonStyle())
                }
            }
            .frame(height: session.running || session.paused || model.canSkipRest ? nil : 0)
            .clipped()
        }
    }

    @ViewBuilder private var primaryButton: some View {
        let title = model.primaryTitle
        let style: ChunkyButtonStyle = {
            if session.running { return .secondary }
            if title.contains("Rest") { return .sky }
            return .ember
        }()
        let symbol = session.running ? "pause.fill" : title.contains("Rest") ? "cup.and.saucer.fill"
            : session.paused ? "play.fill" : "flame.fill"
        // No default-action shortcut: Return in the task field starts the timer via onSubmit.
        Button(action: actions.toggle) { Label(title, systemImage: symbol) }
            .buttonStyle(style)
            .disabled(!model.durationsValid)
    }

    // MARK: Goal

    private var goalRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Today").font(Sunrise.headline).foregroundStyle(Sunrise.ink)
                Spacer()
                GoalPips(done: game.todaySessions, goal: game.dailyGoal)
                Text(game.todaySessions >= game.dailyGoal ? "Goal met" : "\(game.todaySessions) of \(game.dailyGoal)")
                    .font(Sunrise.font(12, .heavy).monospacedDigit())
                    .foregroundStyle(game.todaySessions >= game.dailyGoal ? Sunrise.leaf : Sunrise.inkSoft)
            }
            if game.streakAtRisk && !session.running {
                Label("Finish a session today to keep your \(game.streak)-day streak.", systemImage: "flame")
                    .font(Sunrise.font(12, .bold))
                    .foregroundStyle(Sunrise.ember)
            }
            if game.state.freezes > 0 {
                Label("\(game.state.freezes) streak \(game.state.freezes == 1 ? "freeze" : "freezes") ready: \(game.state.freezes == 1 ? "covers" : "each covers") a missed day",
                      systemImage: "snowflake")
                    .font(Sunrise.font(11, .bold))
                    .foregroundStyle(Sunrise.inkSoft)
                    .labelStyle(TintedIconLabel(color: Sunrise.ice))
            }
        }
        .sunriseCard(padding: Sunrise.space.m)
    }

    // MARK: Chrome tabs

    private var tabsSection: some View {
        VStack(alignment: .leading, spacing: Sunrise.space.s) {
            Button {
                withAnimation(Sunrise.settle) { tabsExpanded.toggle() }
            } label: {
                HStack {
                    SectionLabel(text: chrome.access == .granted && !chrome.tabs.isEmpty
                        ? "Chrome tabs · \(chrome.tabs.count) open" : "Chrome tabs")
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(Sunrise.inkFaint)
                        .rotationEffect(.degrees(tabsExpanded ? 0 : -90))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tabsExpanded ? "Hide Chrome tabs" : "Show Chrome tabs")
            if tabsExpanded { tabsContent.transition(.opacity.combined(with: .move(edge: .top))) }
        }
    }

    @ViewBuilder private var tabsContent: some View {
        switch chrome.access {
        case .granted:
            if chrome.tabs.isEmpty {
                Text(chrome.running ? "No open tabs." : "Chrome isn’t open.")
                    .font(Sunrise.body).foregroundStyle(Sunrise.inkFaint)
            } else {
                let report = activity.openReport ?? (session.completed ? model.lastOutcomeReport : nil)
                let tabs = sortedTabs(report)
                if showAllTabs {
                    ScrollView {
                        VStack(spacing: 2) { ForEach(tabs) { tab in tabRow(tab, report: report) } }
                    }
                    .frame(maxHeight: 230)
                } else {
                    VStack(spacing: 2) { ForEach(tabs.prefix(4)) { tab in tabRow(tab, report: report) } }
                }
                if tabs.count > 4 {
                    Button(showAllTabs ? "Show fewer" : "Show all \(tabs.count)") {
                        withAnimation(Sunrise.settle) { showAllTabs.toggle() }
                    }
                    .buttonStyle(QuietButtonStyle())
                }
            }
        case .denied:
            HStack {
                Text("Chrome access is off.").font(Sunrise.body).foregroundStyle(Sunrise.inkSoft)
                Spacer()
                Button("Open Settings", action: chrome.openAutomationSettings).buttonStyle(QuietButtonStyle())
            }
        case .notRunning, .unknown:
            Text("Open Chrome to see your tabs here.").font(Sunrise.body).foregroundStyle(Sunrise.inkFaint)
        case .notDetermined:
            VStack(alignment: .leading, spacing: Sunrise.space.s) {
                Text("See your open tabs, and how long you spend on each during work. FocusBar keeps only the site and title, on this Mac.")
                    .font(Sunrise.font(12, .medium)).foregroundStyle(Sunrise.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: chrome.requestAccess) { Label("Connect Chrome", systemImage: "link") }
                    .buttonStyle(ChunkyButtonStyle(kind: .primary(Sunrise.sky, Sunrise.skyEdge), height: 34))
                    .disabled(chrome.requesting)
            }
        case .notInstalled:
            EmptyView()
        }
    }

    private func sortedTabs(_ report: FocusReport?) -> [ChromeTab] {
        guard let report else { return chrome.tabs }
        return chrome.tabs.enumerated().sorted { a, b in
            let ta = report.seconds(on: a.element.source), tb = report.seconds(on: b.element.source)
            return ta == tb ? a.offset < b.offset : ta > tb
        }.map(\.element)
    }

    private func tabRow(_ tab: ChromeTab, report: FocusReport?) -> some View {
        let seconds = report?.seconds(on: tab.source) ?? 0
        let relevance = activity.archive.suggestedRelevance(for: tab.source, task: report?.task ?? session.task)
        return Button { chrome.focus(tab) } label: {
            HStack(spacing: 10) {
                SourceIcon(source: tab.source, size: 22)
                    .overlay(alignment: .bottomTrailing) {
                        if relevance != .unclassified {
                            Circle().fill(relevance.color).frame(width: 8, height: 8)
                                .overlay(Circle().stroke(Sunrise.canvas, lineWidth: 2))
                                .offset(x: 2, y: 2)
                        }
                    }
                VStack(alignment: .leading, spacing: 0) {
                    Text(tab.source.detail ?? tab.source.name)
                        .font(Sunrise.font(12, .bold)).foregroundStyle(Sunrise.ink).lineLimit(1)
                    Text(tab.source.name).font(Sunrise.font(11, .medium)).foregroundStyle(Sunrise.inkFaint).lineLimit(1)
                }
                Spacer(minLength: 4)
                if seconds >= 1 {
                    Text(shortDuration(seconds)).font(Sunrise.font(11, .heavy).monospacedDigit())
                        .foregroundStyle(relevance == .offTask ? Sunrise.berry : Sunrise.inkSoft)
                }
                if tab.active {
                    Image(systemName: "eye.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(Sunrise.sky)
                        .help("Active tab in its window")
                }
            }
            .padding(.vertical, 5).padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(TabRowStyle())
        .help("Switch to this tab")
        .accessibilityLabel("\(tab.source.detail ?? tab.source.name), \(tab.source.name)\(seconds >= 1 ? ", \(shortDuration(seconds)) this session" : "")\(relevance == .unclassified ? "" : ", marked \(relevance.rawValue)")")
    }
}

private struct TabRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: Sunrise.radius.chip)
                .fill(configuration.isPressed ? Sunrise.surfaceSunk : .clear))
    }
}

/// First run: meet Ember, pick a daily goal, choose whether to track activity.
struct OnboardingCard: View {
    @ObservedObject var model: TimerModel
    @ObservedObject var game: GameModel
    @ObservedObject var activity: ActivityModel
    let animating: Bool

    init(model: TimerModel, animating: Bool) {
        self.model = model
        self.game = model.game
        self.activity = model.activity
        self.animating = animating
    }

    var body: some View {
        VStack(spacing: Sunrise.space.l) {
            Ember(mood: .happy, size: 84, animating: animating)
            VStack(spacing: 6) {
                Text("Hi, I’m Ember!").font(Sunrise.title).foregroundStyle(Sunrise.ink)
                Text("Name a task, start the timer, and stay with it. Finished sessions earn XP and keep your streak alive.")
                    .font(Sunrise.body).foregroundStyle(Sunrise.inkSoft)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: Sunrise.space.s) {
                SectionLabel(text: "Daily goal")
                HStack(spacing: 6) {
                    ForEach(GameState.goalChoices, id: \.sessions) { choice in
                        let selected = game.dailyGoal == choice.sessions
                        Button {
                            withAnimation(Sunrise.bounce) { game.dailyGoal = choice.sessions }
                        } label: {
                            VStack(spacing: 2) {
                                Text("\(choice.sessions)").font(Sunrise.font(18, .heavy))
                                Text(choice.name).font(Sunrise.font(10, .bold))
                            }
                            .foregroundStyle(selected ? Sunrise.ember : Sunrise.inkSoft)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(RoundedRectangle(cornerRadius: Sunrise.radius.chip).fill(Sunrise.surface))
                            .overlay(RoundedRectangle(cornerRadius: Sunrise.radius.chip)
                                .strokeBorder(selected ? Sunrise.ember : Sunrise.line, lineWidth: selected ? 2.5 : 2))
                            .scaleEffect(selected ? 1.04 : 1)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(choice.name), \(choice.sessions) \(choice.sessions == 1 ? "session" : "sessions") a day")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                Text("Work sessions per day").font(Sunrise.font(11, .medium)).foregroundStyle(Sunrise.inkFaint)
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: Binding(get: { activity.trackingEnabled },
                                     set: { activity.setTracking($0, session: model.session) })) {
                    Text("Track apps & Chrome tabs during work").font(Sunrise.font(13, .bold)).foregroundStyle(Sunrise.ink)
                }
                .toggleStyle(.switch)
                .tint(Sunrise.leaf)
                Text("Shows whether you stayed on task. App names, sites, and tab titles only, never full web addresses or what you type. Stays on this Mac.")
                    .font(Sunrise.font(11, .medium)).foregroundStyle(Sunrise.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .sunriseCard(padding: Sunrise.space.m)
            Button("Let’s go") { withAnimation(Sunrise.settle) { model.onboarded = true } }
                .buttonStyle(ChunkyButtonStyle.leaf)
        }
    }
}

/// Next work length: 15 / 25 / 50 minutes or a stopwatch that counts up until you press Done.
/// Usable before work, during a rest, and after it, so you can pick the next focus at any break.
struct WorkLengthChips: View {
    @ObservedObject var model: TimerModel
    var custom: (() -> Void)?

    var body: some View {
        let stopwatch = model.session.isStopwatch
        HStack(spacing: 6) {
            ForEach([15, 25, 50], id: \.self) { minutes in
                chip("\(minutes) min", selected: !stopwatch && model.workMinutes == minutes,
                     label: "\(minutes) minute work sessions") { model.chooseWork(minutes: minutes) }
            }
            chip(nil, symbol: "stopwatch", selected: stopwatch,
                 label: "Stopwatch: count up until you press Done") { model.chooseWork(minutes: nil) }
                .help("Stopwatch: counts up until you press Done")
            if let custom {
                Button(action: custom) {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(Sunrise.inkSoft)
                        .frame(width: 34, height: 28)
                        .background(Capsule().fill(Sunrise.surface))
                        .overlay(Capsule().strokeBorder(Sunrise.line, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .help("Custom durations")
                .accessibilityLabel("Custom durations")
            }
        }
    }

    private func chip(_ title: String?, symbol: String? = nil, selected: Bool, label: String,
                      action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Sunrise.bounce) { action() }
        } label: {
            Group {
                if let title { Text(title) } else if let symbol { Image(systemName: symbol) }
            }
            .font(Sunrise.font(12, .heavy))
            .foregroundStyle(selected ? .white : Sunrise.inkSoft)
            .frame(maxWidth: title == nil ? 44 : .infinity, minHeight: 28)
            .background(Capsule().fill(selected ? Sunrise.ember : Sunrise.surface))
            .overlay(Capsule().strokeBorder(selected ? .clear : Sunrise.line, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
