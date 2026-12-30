import XCTest
@testable import TimerCore

final class SessionTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 10_000)

    func testPauseAndResumePreserveActualElapsedTime() {
        var session = Session()
        session.start(at: start)
        session.pause(at: start.addingTimeInterval(90.5))
        XCTAssertEqual(session.remaining, 1409.5, accuracy: 0.001)
        XCTAssertTrue(session.paused)
        session.start(at: start.addingTimeInterval(500))
        XCTAssertEqual(session.secondsRemaining(at: start.addingTimeInterval(510)), 1399.5, accuracy: 0.001)
    }

    func testSleepCompletesOnlyCurrentPhaseOnce() {
        var session = Session()
        session.start(at: start)
        XCTAssertTrue(session.reconcile(at: start.addingTimeInterval(7200)))
        XCTAssertFalse(session.reconcile(at: start.addingTimeInterval(7201)))
        XCTAssertEqual(session.phase, .work)
        XCTAssertTrue(session.completed)
        XCTAssertFalse(session.running)
        XCTAssertEqual(session.remaining, 0)
        session.start(at: start.addingTimeInterval(7202))
        XCTAssertEqual(session.phase, .rest)
        XCTAssertEqual(session.remaining, 300)
    }

    func testSkipRestFromWorkCompletionAndActiveRest() {
        var session = Session()
        session.start(at: start)
        session.reconcile(at: start.addingTimeInterval(1500))
        session.skipRest(at: start.addingTimeInterval(1501))
        XCTAssertEqual(session.phase, .work)
        XCTAssertTrue(session.running)
        XCTAssertEqual(session.remaining, 1500)
        session.prepare(.rest)
        session.start(at: start)
        session.skipRest(at: start.addingTimeInterval(60))
        XCTAssertEqual(session.phase, .work)
        XCTAssertEqual(session.deadline, start.addingTimeInterval(1560))
    }

    func testRestCompletionStartsWorkOnExplicitAction() {
        var session = Session()
        session.prepare(.rest)
        session.start(at: start)
        session.reconcile(at: start.addingTimeInterval(300))
        XCTAssertFalse(session.running)
        session.start(at: start.addingTimeInterval(400))
        XCTAssertEqual(session.phase, .work)
        XCTAssertEqual(session.deadline, start.addingTimeInterval(1900))
    }

    func testRecoveryRetainsDeadlineAndPause() throws {
        var session = Session()
        session.task = "Write proposal"
        session.configure(work: 60, rest: 10)
        session.start(at: start)
        let encoded = try JSONEncoder().encode(session)
        var restored = try JSONDecoder().decode(Session.self, from: encoded)
        XCTAssertEqual(restored.secondsRemaining(at: start.addingTimeInterval(600)), 3000)
        XCTAssertEqual(restored.task, "Write proposal")
        restored.pause(at: start.addingTimeInterval(600))
        let paused = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(restored))
        XCTAssertEqual(paused.secondsRemaining(at: start.addingTimeInterval(9000)), 3000)
    }

    func testDurationBoundsAndRunningConfigurationGuard() {
        var session = Session()
        session.configure(work: 0, rest: 99999)
        XCTAssertEqual(session.workMinutes, 1)
        XCTAssertEqual(session.restMinutes, 720)
        session.start(at: start)
        session.configure(work: 60, rest: 5)
        XCTAssertEqual(session.workMinutes, 1)
    }

    func testPauseAtDeadlineCompletesInsteadOfCreatingZeroLengthSession() {
        var session = Session()
        session.start(at: start)
        session.pause(at: start.addingTimeInterval(1500))
        XCTAssertTrue(session.completed)
        XCTAssertFalse(session.paused)
    }

    func testFormattingSupportsHoursAndRoundsUp() {
        XCTAssertEqual(Session.clock(3600), "1:00:00")
        XCTAssertEqual(Session.clock(600), "10:00")
        XCTAssertEqual(Session.clock(0.1), "00:01")
        XCTAssertEqual(Session.clock(-1), "00:00")
    }
}

final class FlexibleSessionTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 10_000)
    private func at(_ s: Double) -> Date { start.addingTimeInterval(s) }

    func testFinishEarlyKeepsTimeSpentAndCompletesOnce() {
        var session = Session()
        session.start(at: start)
        session.pause(at: at(300))
        session.start(at: at(900))                 // 10-minute pause isn't counted
        XCTAssertEqual(session.finish(at: at(1500)) ?? 0, 900, accuracy: 0.001)
        XCTAssertTrue(session.completed)
        XCTAssertEqual(session.duration, 900, accuracy: 0.001)
        XCTAssertNil(session.finish(at: at(1600)))
        XCTAssertFalse(session.reconcile(at: at(9999)))
        session.start(at: at(1600))
        XCTAssertEqual(session.phase, .rest)
    }

    func testStopwatchCountsUpAndShowsElapsed() {
        var session = Session()
        session.chooseWork(minutes: nil)
        XCTAssertTrue(session.isStopwatch)
        XCTAssertEqual(session.duration, Session.stopwatchCap)
        session.start(at: start)
        XCTAssertEqual(MenuBarDisplay(session: session, now: at(754)).title, "12:34")
        XCTAssertTrue(MenuBarDisplay(session: session, now: at(754)).accessibilityLabel.contains("elapsed"))
        XCTAssertEqual(session.finish(at: at(2400)) ?? 0, 2400, accuracy: 0.001)
        // Rest after a stopwatch is the normal countdown.
        session.start(at: at(2401))
        XCTAssertEqual(session.phase, .rest)
        XCTAssertEqual(MenuBarDisplay(session: session, now: at(2402)).title, "04:59")
    }

    func testNextWorkLengthCanChangeDuringAndAfterRest() {
        var session = Session()
        session.prepare(.rest)
        session.start(at: start)
        session.chooseWork(minutes: 50)            // while resting
        XCTAssertTrue(session.running)
        XCTAssertEqual(session.secondsRemaining(at: at(60)), 240)
        session.reconcile(at: at(300))
        session.chooseWork(minutes: 15)            // after rest ends
        session.start(at: at(400))
        XCTAssertEqual(session.phase, .work)
        XCTAssertEqual(session.duration, 900)
        session.chooseWork(minutes: 50)            // ignored mid-work
        XCTAssertEqual(session.duration, 900)
    }

    func testOlderSavedSessionsDecodeWithoutStopwatchField() throws {
        var session = Session()
        session.start(at: start)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as! [String: Any]
        json.removeValue(forKey: "countUp")
        let restored = try JSONDecoder().decode(Session.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(restored.isStopwatch)
    }
}
