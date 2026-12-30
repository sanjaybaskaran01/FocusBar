import Foundation

public struct MenuBarDisplay: Equatable {
    /// Color is a supplement: every tinted state also has its own symbol and spoken label.
    public enum Tint: Equatable { case none, ember, leaf }

    public var title: String
    public var symbol: String
    public var tint: Tint
    public var accessibilityLabel: String

    /// - Parameters:
    ///   - drifting: The foreground app or site is one you marked Off Task for this task.
    ///   - litToday: A work session was completed today, so the streak flame is lit.
    public init(session: Session, now: Date, drifting: Bool = false, litToday: Bool = false) {
        let stopwatch = session.isStopwatch && session.phase == .work
        let clock = Session.clock(stopwatch ? session.elapsed(at: now) : session.secondsRemaining(at: now))
        if session.completed {
            title = "Done"
            symbol = "checkmark.circle.fill"
            tint = .leaf
        } else if session.paused {
            title = clock
            symbol = "pause.circle"
            tint = .none
        } else if session.running {
            title = clock
            if session.phase == .rest {
                symbol = "cup.and.saucer.fill"; tint = .none
            } else if drifting {
                symbol = "flame"; tint = .none
            } else {
                symbol = "flame.fill"; tint = .ember
            }
        } else {
            title = ""
            symbol = litToday ? "flame.fill" : "flame"
            tint = litToday ? .ember : .none
        }
        let status = session.completed ? "complete" : session.paused ? "paused" : session.running ? "running" : "ready"
        let drift = session.running && session.phase == .work && drifting ? ", drifting from your task" : ""
        accessibilityLabel = "FocusBar, \(session.phase.title) \(status)\(drift), \(clock) \(stopwatch ? "elapsed" : "remaining")"
    }
}
