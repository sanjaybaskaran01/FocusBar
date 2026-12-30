import XCTest
@testable import TimerCore

final class MenuBarDisplayTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 10_000)

    func testRunningCountdownChangesWithoutOpeningPanel() {
        var session = Session()
        session.configure(work: 60, rest: 5)
        session.start(at: start)
        XCTAssertEqual(MenuBarDisplay(session: session, now: start).title, "1:00:00")
        XCTAssertEqual(MenuBarDisplay(session: session, now: start.addingTimeInterval(1)).title, "59:59")
        XCTAssertEqual(MenuBarDisplay(session: session, now: start.addingTimeInterval(62)).title, "58:58")
    }

    func testPauseKeepsVisibleStableTime() {
        var session = Session()
        session.start(at: start)
        session.pause(at: start.addingTimeInterval(17))
        let display = MenuBarDisplay(session: session, now: start.addingTimeInterval(600))
        XCTAssertEqual(display.title, "24:43")
        XCTAssertEqual(display.symbol, "pause.circle")
        XCTAssertTrue(display.accessibilityLabel.contains("paused"))
    }

    func testRestAndCompletionRemainIdentifiable() {
        var session = Session()
        session.prepare(.rest)
        session.start(at: start)
        let rest = MenuBarDisplay(session: session, now: start.addingTimeInterval(1))
        XCTAssertEqual(rest.title, "04:59")
        XCTAssertTrue(rest.accessibilityLabel.contains("Rest"))
        session.reconcile(at: start.addingTimeInterval(300))
        XCTAssertEqual(MenuBarDisplay(session: session, now: start.addingTimeInterval(300)).title, "Done")
    }

    func testIdleUsesCompactIconWithoutReservingCountdownSpace() {
        let display = MenuBarDisplay(session: Session(), now: start)
        XCTAssertTrue(display.title.isEmpty)
        XCTAssertTrue(display.accessibilityLabel.contains("ready"))
    }
}
