import XCTest
@testable import TimerCore

final class ClockRecoveryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 10_000)
    private func running() -> Session {
        var session = Session()
        session.configure(work: 10, rest: 5)
        session.start(at: start)
        session.reconcileClock(at: start, continuous: 100, bootID: "boot-a")
        return session
    }

    func testForwardClockJumpPreservesElapsedDuration() {
        var session = running()
        let now = start.addingTimeInterval(3660)
        XCTAssertTrue(session.reconcileClock(at: now, continuous: 160, bootID: "boot-a"))
        XCTAssertEqual(session.secondsRemaining(at: now), 540, accuracy: 0.001)
        XCTAssertFalse(session.reconcile(at: now))
    }

    func testBackwardClockJumpPreservesElapsedDuration() {
        var session = running()
        let now = start.addingTimeInterval(-3540)
        XCTAssertTrue(session.reconcileClock(at: now, continuous: 160, bootID: "boot-a"))
        XCTAssertEqual(session.secondsRemaining(at: now), 540, accuracy: 0.001)
    }

    func testSleepCountsElapsedTimeAndCompletesOnce() {
        var session = running()
        let now = start.addingTimeInterval(7200)
        XCTAssertFalse(session.reconcileClock(at: now, continuous: 7300, bootID: "boot-a"))
        XCTAssertTrue(session.reconcile(at: now))
        XCTAssertFalse(session.reconcile(at: now))
        XCTAssertTrue(session.completionPending == true)
    }

    func testSameBootRelaunchRecoversAnchorAndPendingCompletionAtomically() throws {
        var session = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(running()))
        let now = start.addingTimeInterval(4200)
        session.reconcileClock(at: now, continuous: 700, bootID: "boot-a")
        XCTAssertTrue(session.reconcile(at: now))
        var restored = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(session))
        XCTAssertTrue(restored.completed)
        XCTAssertTrue(restored.completionPending == true)
        restored.acknowledgeCompletion()
        XCTAssertFalse(restored.completionPending == true)
    }

    func testRebootUsesWallDeadlineWithoutTrustingOldContinuousAnchor() {
        var session = running()
        let now = start.addingTimeInterval(120)
        XCTAssertFalse(session.reconcileClock(at: now, continuous: 10, bootID: "boot-b"))
        XCTAssertEqual(session.secondsRemaining(at: now), 480)
        XCTAssertEqual(session.clockAnchor?.bootID, "boot-b")
    }

    func testTimezoneRepresentationDoesNotAffectAbsoluteDeadline() {
        let formatter = ISO8601DateFormatter()
        let eastern = formatter.date(from: "2026-10-29T10:00:00-04:00")!
        let utc = formatter.date(from: "2026-10-29T14:00:00Z")!
        var session = Session()
        session.start(at: eastern)
        session.reconcileClock(at: eastern, continuous: 100, bootID: "boot-a")
        XCTAssertFalse(session.reconcileClock(at: utc.addingTimeInterval(60), continuous: 160, bootID: "boot-a"))
        XCTAssertEqual(session.secondsRemaining(at: utc.addingTimeInterval(60)), 1440)
    }

    func testPausedSessionIgnoresWallClockChanges() {
        var session = running()
        session.pause(at: start.addingTimeInterval(30))
        session.reconcileClock(at: start.addingTimeInterval(9000), continuous: 1000, bootID: "boot-a")
        XCTAssertEqual(session.secondsRemaining(at: start.addingTimeInterval(9000)), 570)
    }

    func testOlderSessionJSONDecodesWithoutNewMetadata() throws {
        let data = try JSONEncoder().encode(Session())
        var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        json.removeValue(forKey: "clockAnchor")
        json.removeValue(forKey: "completionPending")
        let restored = try JSONDecoder().decode(Session.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(restored.clockAnchor)
        XCTAssertNil(restored.completionPending)
        XCTAssertEqual(restored.remaining, 1500)
    }
}
