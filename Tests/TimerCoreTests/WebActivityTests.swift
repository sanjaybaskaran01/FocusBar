import XCTest
@testable import TimerCore

final class WebActivityTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 10_000)
    private func date(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    func testWebPagesKeepOnlySiteAndTitle() {
        let page = ActivitySource.webPage(url: "https://www.GitHub.com/me/repo/pull/12?token=secret#x",
            title: "  Pull request #12  ")
        XCTAssertEqual(page.id, "web:github.com")
        XCTAssertEqual(page.name, "github.com")
        XCTAssertEqual(page.detail, "Pull request #12")
        XCTAssertTrue(page.isWeb)
        XCTAssertTrue(page.isApp)
        let encoded = String(decoding: try! JSONEncoder().encode(page), as: UTF8.self)
        XCTAssertFalse(encoded.contains("token"))
        XCTAssertFalse(encoded.contains("pull"))

        XCTAssertEqual(ActivitySource.webPage(url: "chrome://newtab/", title: "New Tab").id, "web:chrome")
        XCTAssertEqual(ActivitySource.webPage(url: "file:///Users/me/notes.html", title: "notes").name, "Local Files")
        XCTAssertNil(ActivitySource.webPage(url: "https://x.com", title: " ").detail)
        XCTAssertEqual(ActivitySource.webPage(url: "https://a.com", title: String(repeating: "t", count: 500)).detail?.count, 120)
    }

    func testLegacySourcesWithoutDetailStillDecode() throws {
        let json = #"{"id":"com.apple.Safari","name":"Safari"}"#
        let source = try JSONDecoder().decode(ActivitySource.self, from: Data(json.utf8))
        XCTAssertEqual(source, ActivitySource(id: "com.apple.Safari", name: "Safari"))
        XCTAssertNil(source.detail)
    }

    func testTabsGroupBySiteWithPerTitleTotals() {
        var report = FocusReport(task: "Write", startedAt: start, deadline: date(3600))
        let pr = ActivitySource.webPage(url: "https://github.com/a/b/pull/1", title: "PR #1")
        let issues = ActivitySource.webPage(url: "https://github.com/a/b/issues", title: "Issues")
        let tube = ActivitySource.webPage(url: "https://youtube.com/watch?v=1", title: "Music")
        report.append(pr, from: start, to: date(60))
        report.append(issues, from: date(60), to: date(90))
        report.append(pr, from: date(90), to: date(150))
        report.append(tube, from: date(150), to: date(170))
        XCTAssertEqual(report.segments.count, 4)
        let totals = report.totals
        XCTAssertEqual(totals.map(\.source.name), ["github.com", "youtube.com"])
        XCTAssertEqual(totals[0].seconds, 150)
        XCTAssertNil(totals[0].source.detail)
        XCTAssertEqual(totals[0].details.map(\.title), ["PR #1", "Issues"])
        XCTAssertEqual(totals[0].details.map(\.seconds), [120, 30])
        XCTAssertEqual(report.seconds(on: pr), 120)
    }

    func testLabelsApplyToTheWholeSiteAndSuggestAcrossTasks() {
        var archive = FocusArchive()
        let tube = ActivitySource.webPage(url: "https://youtube.com/watch?v=1", title: "Music")
        let otherVideo = ActivitySource.webPage(url: "https://youtube.com/watch?v=2", title: "Talk")
        archive.setRelevance(.offTask, appID: tube.id, task: "Write")
        XCTAssertEqual(archive.relevance(for: otherVideo, task: "Write"), .offTask)
        XCTAssertEqual(archive.relevance(for: otherVideo, task: "Research"), .unclassified)
        XCTAssertEqual(archive.suggestedRelevance(for: otherVideo, task: "Research"), .offTask)
        archive.setRelevance(.onTask, appID: tube.id, task: "Research")
        XCTAssertEqual(archive.suggestedRelevance(for: otherVideo, task: "Research"), .onTask)
        XCTAssertEqual(archive.suggestedRelevance(for: otherVideo, task: "Write"), .offTask)
    }

    func testScoreExcludesOffTaskAndAwayTime() {
        var archive = FocusArchive()
        let editor = ActivitySource(id: "test.editor", name: "Editor")
        let tube = ActivitySource.webPage(url: "https://youtube.com", title: "Music")
        archive.setRelevance(.offTask, appID: tube.id, task: "Write")
        var report = FocusReport(task: "Write", startedAt: start, deadline: date(1500))
        report.append(editor, from: start, to: date(1080))
        report.append(tube, from: date(1080), to: date(1200))
        report.append(.noInput, from: date(1200), to: date(1320))
        report.append(.away, from: date(1320), to: date(1500))
        let score = archive.score(report, workSeconds: 1500)
        XCTAssertEqual(score.offTaskSeconds, 120)
        XCTAssertEqual(score.onTaskSeconds, 1200)
        XCTAssertEqual(score.focusPercent, 91)

        let empty = archive.score(FocusReport(task: "Write", startedAt: start, deadline: nil), workSeconds: 1500)
        XCTAssertNil(empty.focusPercent)
        XCTAssertEqual(empty.onTaskSeconds, 1500)
    }
}

final class BrowserOutputTests: XCTestCase {
    func testActiveTabOutput() {
        let us = BrowserOutput.unit
        XCTAssertEqual(BrowserOutput.activeTab("https://github.com/a?x=1\(us)PR #1\n"),
                       ActivitySource(id: "web:github.com", name: "github.com", detail: "PR #1"))
        XCTAssertEqual(BrowserOutput.activeTab("incognito\n"), .privateWindow)
        XCTAssertNil(BrowserOutput.activeTab(""))
        XCTAssertNil(BrowserOutput.activeTab("garbage"))
    }

    func testTabListOutput() {
        let us = BrowserOutput.unit, rs = BrowserOutput.record
        let output = ["1\(us)1\(us)true\(us)https://docs.google.com/d/1\(us)Brief",
                      "1\(us)2\(us)false\(us)https://www.youtube.com/watch?v=2\(us)Music",
                      "bad line",
                      "7\(us)1\(us)true\(us)chrome://newtab/\(us)New Tab"].joined(separator: rs) + rs + "\n"
        let tabs = BrowserOutput.tabs(output)
        XCTAssertEqual(tabs.count, 3)
        XCTAssertEqual(tabs[0], BrowserOutput.Tab(windowID: 1, index: 1, active: true,
            source: ActivitySource(id: "web:docs.google.com", name: "docs.google.com", detail: "Brief")))
        XCTAssertFalse(tabs[1].active)
        XCTAssertEqual(tabs[1].source.id, "web:youtube.com")
        XCTAssertEqual(tabs[2].windowID, 7)
        XCTAssertEqual(tabs[2].source.name, "Chrome Pages")
    }
}

final class SessionInsightTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 50_000)
    private func date(_ s: Double) -> Date { start.addingTimeInterval(s) }

    func testDigestGroupsDriftsAndLongestStretch() {
        let docs = ActivitySource.webPage(url: "https://docs.google.com/d", title: "Brief")
        let mail = ActivitySource.webPage(url: "https://mail.google.com", title: "Inbox")
        let tube = ActivitySource.webPage(url: "https://youtube.com", title: "Music")
        let bar = ActivitySource(id: "com.local.focusbar", name: "FocusBar")
        let notes = ActivitySource(id: "com.apple.Notes", name: "Notes")
        var archive = FocusArchive()
        archive.setRelevance(.onTask, appID: docs.id, task: "Write")
        archive.setRelevance(.offTask, appID: mail.id, task: "Write")
        archive.setRelevance(.offTask, appID: tube.id, task: "Write")
        var report = FocusReport(task: "Write", startedAt: start, deadline: date(1500))
        report.append(docs, from: start, to: date(300))
        report.append(bar, from: date(300), to: date(310))
        report.append(docs, from: date(310), to: date(600))       // stretch 0–600 (FocusBar doesn't break it)
        report.append(mail, from: date(600), to: date(630))       // drift 1
        report.append(tube, from: date(630), to: date(660))       // same drift, contiguous
        report.append(notes, from: date(660), to: date(700))
        report.append(.noInput, from: date(700), to: date(820))
        report.append(docs, from: date(900), to: date(1000))      // pause gap before this resets the stretch
        report.append(mail, from: date(1000), to: date(1010))     // drift 2
        let insight = SessionInsight(report: report, archive: archive)
        XCTAssertEqual(insight.drifts, 2)
        XCTAssertEqual(insight.longestFocus, 600)
        XCTAssertEqual(insight.focusBarSeconds, 10)
        XCTAssertEqual(insight.seconds[.offTask], 70)
        XCTAssertEqual(insight.seconds[.idle], 120)
        XCTAssertEqual(insight.seconds[.unlabeled], 40)
        XCTAssertEqual(insight.groups.map(\.kind), [.onTask, .offTask, .unlabeled])
        XCTAssertEqual(insight.topDistraction?.source.name, "mail.google.com")
        XCTAssertEqual(insight.unlabeledCount, 1)
        XCTAssertFalse(insight.groups.flatMap(\.items).contains { $0.source.isFocusBar })
        XCTAssertEqual(insight.ribbon.first?.start, 0)
        XCTAssertEqual(insight.ribbon.last?.start, 1000)
        XCTAssertEqual(insight.focusPercent, 92)
        XCTAssertEqual(insight.verdict, "Deep focus")
    }
}
