import Foundation

public enum Relevance: String, Codable, CaseIterable, Identifiable {
    case onTask = "On Task", offTask = "Off Task", unclassified = "Unclassified"
    public var id: String { rawValue }
}

public struct ActivitySource: Codable, Equatable, Hashable {
    public var id: String
    public var name: String
    /// A browser tab's title. Labels and totals use `id` (the site), so titles only add detail.
    public var detail: String?
    public init(id: String, name: String, detail: String? = nil) {
        self.id = id; self.name = name; self.detail = detail
    }
    public static let noInput = ActivitySource(id: "_noInput", name: "No Recent Input")
    public static let away = ActivitySource(id: "_away", name: "Screen Unavailable")
    public static let unobserved = ActivitySource(id: "_unobserved", name: "Not Observed")
    public static let privateWindow = ActivitySource(id: "web:private", name: "Private Window")
    /// Foreground work you chose: an app or a web page. Not idle, away, or unobserved time.
    public var isApp: Bool { !id.hasPrefix("_") }
    public var isWeb: Bool { id.hasPrefix("web:") }
    public var isFocusBar: Bool { id == "com.local.focusbar" }

    /// Keeps only the site and the tab title; paths and query strings are never stored.
    public static func webPage(url: String, title: String) -> ActivitySource {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = cleanTitle.isEmpty ? nil : String(cleanTitle.prefix(120))
        let parsed = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines))
        switch parsed?.scheme?.lowercased() {
        case "http", "https":
            guard var host = parsed?.host?.lowercased(), !host.isEmpty else { break }
            if host.hasPrefix("www.") { host.removeFirst(4) }
            return ActivitySource(id: "web:" + host, name: host, detail: detail)
        case "file":
            return ActivitySource(id: "web:file", name: "Local Files", detail: detail)
        default: break
        }
        return ActivitySource(id: "web:chrome", name: "Chrome Pages", detail: detail)
    }
}

public struct ActivitySegment: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var source: ActivitySource
    public var start: Date
    public var end: Date
    public var seconds: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

public struct AppTotal: Identifiable {
    public var source: ActivitySource
    public var seconds: TimeInterval
    /// Per-title time for a website, largest first. Empty for apps.
    public var details: [DetailTotal] = []
    public var id: String { source.id }
}

public struct DetailTotal: Identifiable, Equatable {
    public var title: String
    public var seconds: TimeInterval
    public var id: String { title }
}

public struct FocusReport: Codable, Identifiable {
    public var id = UUID()
    public var task: String
    public var startedAt: Date
    public var endedAt: Date?
    public var deadline: Date?
    public var segments: [ActivitySegment] = []
    public var switches: [Date] = []
    public init(task: String, startedAt: Date, deadline: Date?) {
        self.task = task; self.startedAt = startedAt; self.deadline = deadline
    }
    public var recordedSeconds: TimeInterval { segments.reduce(0) { $0 + $1.seconds } }
    public var observedAppSeconds: TimeInterval {
        segments.filter { $0.source.isApp }.reduce(0) { $0 + $1.seconds }
    }
    public var cursor: Date { segments.last?.end ?? startedAt }
    public var totals: [AppTotal] {
        var totals: [String: AppTotal] = [:]
        var details: [String: [String: TimeInterval]] = [:]
        for segment in segments {
            var total = totals[segment.source.id]
                ?? AppTotal(source: ActivitySource(id: segment.source.id, name: segment.source.name), seconds: 0)
            total.seconds += segment.seconds
            totals[segment.source.id] = total
            if let title = segment.source.detail {
                details[segment.source.id, default: [:]][title, default: 0] += segment.seconds
            }
        }
        return totals.values.map { total in
            var total = total
            total.details = (details[total.id] ?? [:]).map { DetailTotal(title: $0.key, seconds: $0.value) }
                .sorted { $0.seconds == $1.seconds ? $0.title < $1.title : $0.seconds > $1.seconds }
            return total
        }.sorted {
            $0.seconds == $1.seconds ? $0.source.name < $1.source.name : $0.seconds > $1.seconds
        }
    }

    /// Time on one exact tab or app (matching both site and title) in this report.
    public func seconds(on source: ActivitySource) -> TimeInterval {
        segments.filter { $0.source.id == source.id && $0.source.detail == source.detail }
            .reduce(0) { $0 + $1.seconds }
    }

    /// Append non-overlapping intervals, coalescing samples from the same app.
    public mutating func append(_ source: ActivitySource, from start: Date, to end: Date) {
        let lower = max(start, cursor)
        let upper = min(end, deadline ?? end)
        guard upper > lower else { return }
        if let last = segments.last, last.source == source, last.end == lower {
            segments[segments.count - 1].end = upper
        } else {
            segments.append(ActivitySegment(source: source, start: lower, end: upper))
        }
    }
}

public struct RelevanceRule: Codable {
    public var taskKey: String
    public var appID: String
    public var relevance: Relevance
}

public struct FocusArchive: Codable {
    public var reports: [FocusReport] = []
    public var rules: [RelevanceRule] = []
    public init() {}
    public static func taskKey(_ task: String) -> String {
        task.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    public func relevance(for source: ActivitySource, task: String) -> Relevance {
        guard source.isApp, !source.isFocusBar else { return .unclassified }
        return rules.last { $0.taskKey == Self.taskKey(task) && $0.appID == source.id }?.relevance ?? .unclassified
    }
    /// The label for this task, or else the most recent label you gave it for any task.
    public func suggestedRelevance(for source: ActivitySource, task: String) -> Relevance {
        let own = relevance(for: source, task: task)
        guard own == .unclassified, source.isApp, !source.isFocusBar else { return own }
        return rules.last { $0.appID == source.id }?.relevance ?? .unclassified
    }
    public mutating func setRelevance(_ value: Relevance, appID: String, task: String) {
        let key = Self.taskKey(task)
        rules.removeAll { $0.taskKey == key && $0.appID == appID }
        if value != .unclassified { rules.append(RelevanceRule(taskKey: key, appID: appID, relevance: value)) }
    }
    public mutating func prune(at now: Date) {
        let cutoff = now.addingTimeInterval(-30 * 86400)
        reports = Array(reports.filter { $0.endedAt == nil || ($0.endedAt ?? now) >= cutoff }.suffix(100))
        // Keep learned rules only for retained tasks and put a bound on storage.
        let tasks = Set(reports.map { Self.taskKey($0.task) })
        rules = Array(rules.filter { tasks.contains($0.taskKey) }.suffix(2000))
    }
}

/// How a work session went. Unlabeled apps and sites get the benefit of the doubt;
/// only time you marked Off Task, or time the screen was unavailable, is excluded.
public struct SessionScore: Equatable {
    public var workSeconds: TimeInterval
    public var onTaskSeconds: TimeInterval
    public var offTaskSeconds: TimeInterval
    /// Percent of observed foreground time that wasn't marked Off Task; nil when too little was observed.
    public var focusPercent: Int?
    public var switches: Int
    public init(workSeconds: TimeInterval, onTaskSeconds: TimeInterval, offTaskSeconds: TimeInterval = 0,
                focusPercent: Int? = nil, switches: Int = 0) {
        self.workSeconds = workSeconds; self.onTaskSeconds = onTaskSeconds
        self.offTaskSeconds = offTaskSeconds; self.focusPercent = focusPercent; self.switches = switches
    }
    /// Without activity history there is nothing to measure, so the full session counts.
    public static func unobserved(workSeconds: TimeInterval) -> SessionScore {
        SessionScore(workSeconds: workSeconds, onTaskSeconds: workSeconds)
    }
}

public extension FocusArchive {
    func score(_ report: FocusReport, workSeconds: TimeInterval) -> SessionScore {
        var focused: TimeInterval = 0, off: TimeInterval = 0, away: TimeInterval = 0
        for segment in report.segments {
            if segment.source == .away { away += segment.seconds }
            else if segment.source == .noInput { focused += segment.seconds }
            else if segment.source.isApp {
                if suggestedRelevance(for: segment.source, task: report.task) == .offTask { off += segment.seconds }
                else { focused += segment.seconds }
            }
        }
        let observed = focused + off
        return SessionScore(workSeconds: workSeconds,
            onTaskSeconds: max(0, workSeconds - off - away), offTaskSeconds: off,
            focusPercent: observed >= 30 ? Int((100 * focused / observed).rounded()) : nil,
            switches: report.switches.count)
    }
}

/// Parses FocusBar's AppleScript output for Chrome. Fields are separated by ASCII unit (31)
/// and records by ASCII record (30) separators, which don't appear in URLs or tab titles.
public enum BrowserOutput {
    public static let unit = "\u{1F}", record = "\u{1E}"

    public struct Tab: Equatable {
        public var windowID: Int
        public var index: Int
        public var active: Bool
        public var source: ActivitySource
    }

    /// `URL<unit>title`, or "incognito" for a private front window. Empty means nothing readable.
    public static func activeTab(_ output: String) -> ActivitySource? {
        let text = output.trimmingCharacters(in: .newlines)
        if text == "incognito" { return .privateWindow }
        let parts = text.components(separatedBy: unit)
        guard parts.count >= 2, !parts[0].isEmpty else { return nil }
        return .webPage(url: parts[0], title: parts[1...].joined(separator: " "))
    }

    /// Records of `windowID<unit>index<unit>isActive<unit>URL<unit>title`.
    public static func tabs(_ output: String) -> [Tab] {
        output.trimmingCharacters(in: .newlines).components(separatedBy: record).compactMap { line in
            let fields = line.components(separatedBy: unit)
            guard fields.count >= 5, let window = Int(fields[0]), let index = Int(fields[1]) else { return nil }
            return Tab(windowID: window, index: index, active: fields[2] == "true",
                       source: .webPage(url: fields[3], title: fields[4...].joined(separator: " ")))
        }
    }
}

/// How one stretch of a session counts, for the session story and ribbon.
public enum FocusKind: String, CaseIterable {
    case onTask = "On task", offTask = "Off task", unlabeled = "Unlabeled", idle = "Idle", away = "Away"
}

/// A plain-language digest of one work session: totals by kind, a time-ordered ribbon,
/// the longest focused stretch, and how often and where you drifted.
public struct SessionInsight {
    public struct Span: Identifiable, Equatable {
        public var start: TimeInterval
        public var duration: TimeInterval
        public var kind: FocusKind
        public var source: ActivitySource
        public var id: TimeInterval { start }
    }
    public struct Group: Identifiable {
        public var kind: FocusKind
        public var seconds: TimeInterval
        public var items: [AppTotal]
        public var id: FocusKind.RawValue { kind.rawValue }
    }

    public var seconds: [FocusKind: TimeInterval]
    /// Time spent in FocusBar itself; neutral, never labeled.
    public var focusBarSeconds: TimeInterval
    public var focusPercent: Int?
    public var longestFocus: TimeInterval
    public var drifts: Int
    public var switches: Int
    public var span: TimeInterval
    public var ribbon: [Span]
    /// Labelable apps and sites, grouped On / Off / Unlabeled, largest first.
    public var groups: [Group]

    public var topDistraction: AppTotal? { groups.first { $0.kind == .offTask }?.items.first }
    public var unlabeledCount: Int { groups.first { $0.kind == .unlabeled }?.items.count ?? 0 }

    public init(report: FocusReport, archive: FocusArchive) {
        func kind(_ source: ActivitySource) -> FocusKind {
            if source == .away || source == .unobserved { return .away }
            if source == .noInput { return .idle }
            if source.isFocusBar { return .unlabeled }
            switch archive.suggestedRelevance(for: source, task: report.task) {
            case .onTask: return .onTask
            case .offTask: return .offTask
            case .unclassified: return .unlabeled
            }
        }
        var seconds: [FocusKind: TimeInterval] = [:]
        var focusBar: TimeInterval = 0
        var ribbon: [Span] = []
        var longest: TimeInterval = 0, run: TimeInterval = 0
        var drifts = 0
        var previousEnd: Date?
        var previousKind: FocusKind?
        for segment in report.segments {
            let k = kind(segment.source)
            if segment.source.isFocusBar { focusBar += segment.seconds } else { seconds[k, default: 0] += segment.seconds }
            let contiguous = previousEnd.map { segment.start.timeIntervalSince($0) <= 5 } ?? false
            // A focused stretch survives anything except Off Task, being away, or a pause.
            if k == .offTask || k == .away || !contiguous { run = 0 }
            if k != .offTask && k != .away { run += segment.seconds; longest = max(longest, run) }
            if k == .offTask && !(contiguous && previousKind == .offTask) { drifts += 1 }
            ribbon.append(Span(start: segment.start.timeIntervalSince(report.startedAt), duration: segment.seconds,
                               kind: k, source: segment.source))
            previousEnd = segment.end
            previousKind = k
        }
        self.seconds = seconds
        focusBarSeconds = focusBar
        focusPercent = archive.score(report, workSeconds: report.recordedSeconds).focusPercent
        longestFocus = longest
        self.drifts = drifts
        switches = report.switches.count
        span = max(report.recordedSeconds, (report.segments.last?.end ?? report.startedAt).timeIntervalSince(report.startedAt))
        self.ribbon = ribbon
        let labelable = report.totals.filter { $0.source.isApp && !$0.source.isFocusBar }
        groups = [FocusKind.onTask, .offTask, .unlabeled].compactMap { k in
            let items = labelable.filter { kind($0.source) == k }
            return items.isEmpty ? nil : Group(kind: k, seconds: items.reduce(0) { $0 + $1.seconds }, items: items)
        }
    }

    /// One-word read of the focus percentage.
    public var verdict: String {
        guard let focusPercent else { return "Not enough activity" }
        switch focusPercent {
        case 90...: return "Deep focus"
        case 75..<90: return "Mostly focused"
        case 50..<75: return "Some drifting"
        default: return "Scattered"
        }
    }
}
