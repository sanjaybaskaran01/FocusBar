import AppKit
import Combine
import SwiftUI
import TimerCore

/// The timer's alarm is independent of notification authorization and Focus modes.
@MainActor
final class CompletionAlerts: NSObject, ObservableObject, NSWindowDelegate {
    @Published var soundEnabled: Bool {
        didSet {
            defaults.set(soundEnabled, forKey: "completionSound")
            if !soundEnabled { stopSound() }
        }
    }
    @Published private(set) var soundMessage: String?
    private let defaults: UserDefaults
    private var panel: NSPanel?
    private var sound: NSSound?
    private var acknowledged: (() -> Void)?
    private(set) var soundStarted = false
    /// Supplies the recap's reward and activity data.
    weak var model: TimerModel?
    private(set) var presentationCount = 0
    var visible: Bool { panel?.isVisible ?? false }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        soundEnabled = defaults.object(forKey: "completionSound") as? Bool ?? true
        super.init()
    }

    func show(phase: Phase, test: Bool = false, playAudio: Bool = true,
              onDismiss: @escaping () -> Void = {}, onNext: @escaping () -> Void = {},
              onSkip: @escaping () -> Void = {}) {
        dismiss()
        soundStarted = false
        presentationCount += 1
        acknowledged = onDismiss
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 300),
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = test ? "Test Completion Alert" : "\(phase.title) Complete"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = Sunrise.canvasNS
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        let dismissAction: () -> Void = { [weak self] in self?.dismiss() }
        let nextAction: () -> Void = { [weak self] in self?.dismiss(); onNext() }
        let skipAction: () -> Void = { [weak self] in self?.dismiss(); onSkip() }
        let content: AnyView
        if !test && phase == .work, let model {
            content = AnyView(RecapView(model: model, dismiss: dismissAction, next: nextAction, skip: skipAction))
        } else {
            content = AnyView(PhaseDoneView(phase: phase, test: test, soundEnabled: soundEnabled,
                dismiss: dismissAction, next: nextAction, model: model))
        }
        let host = NSHostingView(rootView: content)
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        panel.center()
        self.panel = panel
        panel.orderFrontRegardless()
        if !test {
            NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                userInfo: [.announcement: "\(phase.title) Complete", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        if playAudio && soundEnabled { playSound() }
    }

    func dismiss() {
        stopSound()
        panel?.orderOut(nil)
        panel = nil
        let callback = acknowledged
        acknowledged = nil
        callback?()
    }

    func windowWillClose(_ notification: Notification) { dismiss() }

    private func playSound() {
        soundMessage = nil
        soundStarted = false
        guard let chime = NSSound(named: NSSound.Name("Glass")) else {
            soundMessage = "The completion sound could not be loaded. The completion message will still appear."
            return
        }
        sound = chime
        chime.volume = 1
        soundStarted = chime.play()
        if !soundStarted {
            soundMessage = "The completion sound could not start. Check your Mac’s sound output and try Test Completion Alert."
            return
        }
    }

    private func stopSound() {
        sound?.stop()
        sound = nil
    }
}
