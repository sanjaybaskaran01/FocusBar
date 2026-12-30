import AppKit
import SwiftUI
import TimerCore

/// Infrequent configuration only. The core timer loop lives in the native menu.
struct TimerPreferences: View {
    @ObservedObject var model: TimerModel
    @ObservedObject var game: GameModel
    @ObservedObject var activity: ActivityModel
    @ObservedObject var chrome: ChromeBridge
    @StateObject private var loginItem = LoginItemModel()

    init(model: TimerModel) {
        self.model = model
        self.game = model.game
        self.activity = model.activity
        self.chrome = model.activity.chrome
    }

    private var currentSession: Bool { model.session.running || model.session.paused }

    var body: some View {
        Form {
            Section("Session") {
                LabeledContent(currentSession ? "Current Task" : "Next Task") {
                    TextField("Optional task name", text: Binding(
                        get: { model.session.task }, set: model.setTask))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel(currentSession ? "Current task name, optional" : "Next task name, optional")
                        .frame(minWidth: 160)
                }
                durationRow("Work", value: $model.workMinutes)
                durationRow("Rest", value: $model.restMinutes)
                if !model.durationsValid {
                    Label("Enter 1–720 minutes.", systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                } else if currentSession {
                    Text("Durations can be changed after this session ends or is reset.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Section("Goal & Streak") {
                Picker("Daily Goal", selection: Binding(get: { game.dailyGoal }, set: { game.dailyGoal = $0 })) {
                    ForEach(GameState.goalChoices, id: \.sessions) { choice in
                        Text("\(choice.name) · \(choice.sessions) \(choice.sessions == 1 ? "session" : "sessions")").tag(choice.sessions)
                    }
                    if !GameState.goalChoices.contains(where: { $0.sessions == game.dailyGoal }) {
                        Text("Custom · \(game.dailyGoal) sessions").tag(game.dailyGoal)
                    }
                }
                Text("Work sessions to finish each day. Any finished session keeps your streak; every 7-day streak earns a freeze that covers a missed day (up to \(GameState.maxFreezes)). You have \(game.state.freezes).")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let message = game.storageMessage {
                    Label(message, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
                }
            }
            Section("Activity") {
                Toggle("Track Apps & Tabs During Work", isOn: Binding(
                    get: { activity.trackingEnabled },
                    set: { activity.setTracking($0, session: model.session) }))
                Toggle("Include Chrome Tabs", isOn: $chrome.enabled)
                    .disabled(!activity.trackingEnabled || chrome.access == .notInstalled)
                Text(chrome.enabled ? chrome.statusDescription : "Chrome counts as one app, without tabs.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if chrome.enabled && chrome.access == .notDetermined {
                    Button("Connect Chrome…", systemImage: "link", action: chrome.requestAccess)
                        .disabled(chrome.requesting || !chrome.running)
                } else if chrome.enabled && chrome.access == .denied {
                    Button("Open Automation Settings…", action: chrome.openAutomationSettings)
                }
                Text("Records app names, sites, and tab titles while a work timer runs. Never full web addresses, what you type, or your screen. Stays on this Mac for 30 days. FocusBar never interrupts you about it; the menu bar flame goes out while you’re on something you marked Off Task.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Focus Insights…", systemImage: "chart.bar.xaxis", action: activity.showInsights)
                if let message = activity.storageMessage {
                    Label(message, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
                }
            }
            Section("Completion") {
                CompletionOptions(alerts: model.completionAlerts, test: model.testCompletionAlert)
                Toggle("System Notifications", isOn: Binding(get: { model.notificationsEnabled },
                    set: { $0 ? model.enableNotifications() : model.disableNotifications() }))
                Text(model.notificationStatus).foregroundStyle(.secondary)
                if let message = model.notificationMessage { Text(message).foregroundStyle(.secondary) }
            }
            Section("System") {
                Toggle("Launch at Login", isOn: Binding(get: { loginItem.enabled }, set: loginItem.setEnabled))
                    .disabled(loginItem.unavailable)
                Text(loginItem.statusDescription).foregroundStyle(.secondary)
                if loginItem.needsApproval {
                    Button("Open Login Items Settings…", action: loginItem.openSettings)
                    Button("Cancel Login Request") { loginItem.setEnabled(false) }
                }
                if let error = loginItem.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Sunrise.canvas)
        .tint(Sunrise.ember)
        .fontDesign(.rounded)
        .frame(minWidth: 420, idealWidth: 460, minHeight: 460, idealHeight: 700)
        .onChange(of: model.workMinutes) { _, _ in model.saveDurations() }
        .onChange(of: model.restMinutes) { _, _ in model.saveDurations() }
        .task {
            await model.refreshNotificationStatus()
            loginItem.refresh()
            chrome.refreshAccess()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
            chrome.refreshAccess()
        }
    }

    private func durationRow(_ title: String, value: Binding<Int>) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                TextField("", value: value, format: .number.grouping(.never))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 64)
                    .accessibilityLabel("\(title) duration in minutes")
                Text("min").foregroundStyle(.secondary).fixedSize()
                Stepper(title, value: value, in: 1...720).labelsHidden()
                    .fixedSize()
                    .accessibilityLabel("Adjust \(title) duration")
            }
            .fixedSize(horizontal: true, vertical: false)
        } label: {
            Text(title).fixedSize()
        }
        .disabled(!model.canConfigure)
    }
}

struct CompletionOptions: View {
    @ObservedObject var alerts: CompletionAlerts
    let test: () -> Void

    var body: some View {
        Toggle("Completion Sound", isOn: $alerts.soundEnabled)
        Button("Test Completion Alert", systemImage: "bell", action: test)
        Text("Sound uses your Mac’s volume and output device. Keep FocusBar running for its completion message and sound.")
            .foregroundStyle(.secondary)
        if let message = alerts.soundMessage {
            Label(message, systemImage: "exclamationmark.triangle")
        }
    }
}
