import XCTest
@testable import TimerCore

final class ActivityTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 10_000)
    private let editor = ActivitySource(id: "test.editor", name: "Editor")
    private let browser = ActivitySource(id: "test.browser", name: "Browser")

    private func date(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
    private func report() -> FocusReport { FocusReport(task: "Write", startedAt: start, deadline: date(3600)) }

    func testIntervalsCoalesceAndNeverOverlapOrExceedDeadline() {
        var report = report()
        report.append(editor, from: start, to: date(30))
        report.append(editor, from: date(20), to: date(60))
        report.append(browser, from: date(50), to: date(4000))
        report.append(browser, from: date(3600), to: date(5000))
        XCTAssertEqual(report.segments.count, 2)
        XCTAssertEqual(report.totals.first?.seconds, 3540)
        XCTAssertEqual(report.recordedSeconds, 3600)
        XCTAssertEqual(report.segments[1].start, date(60))
        XCTAssertEqual(report.segments.last?.end, date(3600))
    }

    func testPausedGapsAreNotCounted() {
        var report = report()
        report.append(editor, from: start, to: date(60))
        report.append(editor, from: date(120), to: date(180))
        XCTAssertEqual(report.segments.count, 2)
        XCTAssertEqual(report.recordedSeconds, 120)
    }

    func testUnavailableAndUnobservedTimeAreNotAppTime() {
        var report = report()
        report.append(editor, from: start, to: date(30))
        report.append(.noInput, from: date(30), to: date(60))
        report.append(.away, from: date(60), to: date(120))
        report.append(.unobserved, from: date(120), to: date(300))
        XCTAssertEqual(report.recordedSeconds, 300)
        XCTAssertEqual(report.observedAppSeconds, 30)
        XCTAssertEqual(report.totals.count, 4)
    }

    func testLabelsAreExplicitAndScopedToNormalizedTaskName() {
        var archive = FocusArchive()
        XCTAssertEqual(archive.relevance(for: editor, task: "Write"), .unclassified)
        archive.setRelevance(.onTask, appID: editor.id, task: " Write ")
        XCTAssertEqual(archive.relevance(for: editor, task: "write"), .onTask)
        XCTAssertEqual(archive.relevance(for: editor, task: "Research"), .unclassified)
        archive.setRelevance(.offTask, appID: editor.id, task: "write")
        XCTAssertEqual(archive.rules.count, 1)
        archive.setRelevance(.unclassified, appID: editor.id, task: "write")
        XCTAssertTrue(archive.rules.isEmpty)
    }

    func testArchiveRoundTripAndRetention() throws {
        var archive = FocusArchive()
        for days in 0..<110 {
            var report = FocusReport(task: "Write", startedAt: date(-Double(days) * 86400), deadline: nil)
            report.endedAt = report.startedAt
            report.append(editor, from: report.startedAt, to: report.startedAt.addingTimeInterval(30))
            archive.reports.insert(report, at: 0)
        }
        archive.setRelevance(.onTask, appID: editor.id, task: "Write")
        archive.prune(at: start)
        XCTAssertEqual(archive.reports.count, 31)
        let restored = try JSONDecoder().decode(FocusArchive.self, from: JSONEncoder().encode(archive))
        XCTAssertEqual(restored.reports.count, 31)
        XCTAssertEqual(restored.relevance(for: editor, task: "Write"), .onTask)
    }
}
