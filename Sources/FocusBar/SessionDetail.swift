import SwiftUI
import TimerCore

extension FocusKind {
    var color: Color {
        switch self {
        case .onTask: return Sunrise.Chart.onTask
        case .offTask: return Sunrise.Chart.offTask
        case .unlabeled: return Sunrise.Chart.unlabeled
        case .idle: return Sunrise.Chart.noInput
        case .away: return Sunrise.Chart.away
        }
    }
}

/// One work session, told as a story: verdict and summary first, then when you drifted,
/// then everything you used, grouped by how it counted, with On/Off labels in place.
struct SessionDetail: View {
    let report: FocusReport
    @ObservedObject var activity: ActivityModel
    @ObservedObject var game: GameModel
    @Binding var expanded: Set<String>

    private var insight: SessionInsight { SessionInsight(report: report, archive: activity.archive) }

    var body: some View {
        let insight = insight
        VStack(alignment: .leading, spacing: Sunrise.space.l) {
            story(insight)
            stats(insight)
            ribbon(insight)
            breakdown(insight)
        }
        .animation(Sunrise.settle, value: activity.archive.rules.count)
    }

    // MARK: Story

    private var taskName: String {
        let name = report.task.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Untitled task" : name
    }

    private var end: Date { report.endedAt ?? report.segments.last?.end ?? report.startedAt }

    private var whenText: String {
        let calendar = Calendar.current
        let day = calendar.isDateInToday(report.startedAt) ? "Today"
            : calendar.isDateInYesterday(report.startedAt) ? "Yesterday"
            : report.startedAt.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        let range = "\(report.startedAt.formatted(date: .omitted, time: .shortened))–\(end.formatted(date: .omitted, time: .shortened))"
        return "\(day) · \(range)\(report.endedAt == nil ? " · in progress" : "")"
    }

    private func summary(_ insight: SessionInsight) -> String {
        let counted = insight.seconds[.onTask, default: 0] + insight.seconds[.unlabeled, default: 0] + insight.seconds[.idle, default: 0] + insight.focusBarSeconds
        let observed = counted + insight.seconds[.offTask, default: 0]
        var parts = ["You were on task for \(shortDuration(counted)) of \(shortDuration(observed))."]
        if insight.drifts == 0 {
            parts.append("You never drifted to anything marked Off Task.")
        } else if let top = insight.topDistraction {
            parts.append("You drifted \(insight.drifts == 1 ? "once" : "\(insight.drifts) times"), mostly to \(top.source.name) (\(shortDuration(top.seconds))).")
        }
        if insight.longestFocus >= 60 {
            parts.append("Your longest focused stretch was \(shortDuration(insight.longestFocus)).")
        }
        if insight.unlabeledCount > 0 {
            parts.append("\(insight.unlabeledCount) \(insight.unlabeledCount == 1 ? "item needs" : "items need") a label below.")
        }
        return parts.joined(separator: " ")
    }

    private var xp: Int? {
        guard let ended = report.endedAt else { return nil }
        return game.state.recent.last { abs($0.completedAt.timeIntervalSince(ended)) < 120 }?.xp.total
    }

    private func story(_ insight: SessionInsight) -> some View {
        HStack(alignment: .top, spacing: Sunrise.space.xl) {
            FocusRing(percent: insight.focusPercent, size: 104, lineWidth: 11, showsLabel: true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: Sunrise.space.s) {
                    Text(insight.verdict.uppercased())
                        .font(Sunrise.caption).tracking(1)
                        .foregroundStyle(FocusRing.color(insight.focusPercent))
                    if let xp {
                        Label("+\(xp) XP", systemImage: "sparkles")
                            .font(Sunrise.font(11, .heavy))
                            .labelStyle(TintedIconLabel(color: Sunrise.sun))
                            .foregroundStyle(Sunrise.ink)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Sunrise.sun.opacity(0.18)))
                    }
                }
                Text(taskName).font(Sunrise.font(24, .heavy)).foregroundStyle(Sunrise.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(whenText).font(Sunrise.font(12, .bold)).foregroundStyle(Sunrise.inkFaint)
                Text(summary(insight))
                    .font(Sunrise.font(14, .medium)).foregroundStyle(Sunrise.inkSoft)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .sunriseCard(padding: Sunrise.space.xl)
    }

    // MARK: Stats

    private func stats(_ insight: SessionInsight) -> some View {
        let minutes = max(1, insight.span / 60)
        return HStack(spacing: Sunrise.space.m) {
            stat("timer", Sunrise.leaf, shortDuration(insight.longestFocus), "Longest focus")
            stat("arrow.uturn.right", Sunrise.berry, "\(insight.drifts)", insight.drifts == 1 ? "Drift" : "Drifts")
            stat("arrow.left.arrow.right", Sunrise.sky, "\(insight.switches)", "Switches",
                 help: String(format: "%.1f switches per minute between apps or sites", Double(insight.switches) / minutes))
            stat("moon.zzz", Sunrise.plum, shortDuration(insight.seconds[.idle, default: 0] + insight.seconds[.away, default: 0]), "Idle or away")
        }
    }

    private func stat(_ symbol: String, _ color: Color, _ value: String, _ label: String, help: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .black))
                    .foregroundStyle(color)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(color.opacity(0.15)))
                Text(value).font(Sunrise.font(18, .heavy).monospacedDigit()).foregroundStyle(Sunrise.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Text(label).font(Sunrise.font(11, .bold)).foregroundStyle(Sunrise.inkFaint)
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .sunriseCard(padding: Sunrise.space.m)
        .help(help ?? label)
        .accessibilityElement(children: .combine)
    }

    // MARK: Ribbon

    private struct Run: Identifiable {
        var start: TimeInterval, duration: TimeInterval, kind: FocusKind, names: [String]
        var id: TimeInterval { start }
    }

    /// Adjacent spans of the same kind merge into one run, so the ribbon reads as phases, not noise.
    private func runs(_ insight: SessionInsight) -> [Run] {
        var runs: [Run] = []
        for span in insight.ribbon {
            if var last = runs.last, last.kind == span.kind, abs(last.start + last.duration - span.start) <= 5 {
                last.duration = span.start + span.duration - last.start
                if !last.names.contains(span.source.name) { last.names.append(span.source.name) }
                runs[runs.count - 1] = last
            } else {
                runs.append(Run(start: span.start, duration: span.duration, kind: span.kind, names: [span.source.name]))
            }
        }
        return runs
    }

    private func ribbon(_ insight: SessionInsight) -> some View {
        let runs = runs(insight)
        let total = max(1, insight.span)
        let kinds = FocusKind.allCases.filter { insight.seconds[$0, default: 0] >= 1 }
        return VStack(alignment: .leading, spacing: Sunrise.space.m) {
            HStack {
                Text("When you drifted").font(Sunrise.headline).foregroundStyle(Sunrise.ink)
                Spacer()
                Text("Hover a stretch for details").font(Sunrise.font(11, .medium)).foregroundStyle(Sunrise.inkFaint)
            }
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 8).fill(Sunrise.surfaceSunk)
                    ForEach(runs) { run in
                        let x = width * run.start / total
                        let w = max(2, width * run.duration / total - 2)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(run.kind.color)
                            .frame(width: w, height: run.kind == .offTask ? 34 : 26)
                            .offset(x: x)
                            .help("\(clock(run.start))–\(clock(run.start + run.duration)) · \(run.kind.rawValue) · \(run.names.prefix(3).joined(separator: ", "))")
                            .accessibilityLabel("\(clock(run.start)) to \(clock(run.start + run.duration)), \(run.kind.rawValue), \(run.names.joined(separator: ", "))")
                    }
                }
                .frame(height: 34)
            }
            .frame(height: 34)
            HStack {
                Text(clock(0)); Spacer(); Text(clock(total / 2)); Spacer(); Text(clock(total))
            }
            .font(Sunrise.font(10, .bold).monospacedDigit()).foregroundStyle(Sunrise.inkFaint)
            HStack(spacing: Sunrise.space.l) {
                ForEach(kinds, id: \.self) { kind in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3).fill(kind.color).frame(width: 12, height: 12)
                        Text(kind.rawValue).font(Sunrise.font(12, .bold)).foregroundStyle(Sunrise.inkSoft)
                        Text(shortDuration(insight.seconds[kind, default: 0])).font(Sunrise.font(12, .medium).monospacedDigit())
                            .foregroundStyle(Sunrise.inkFaint)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
        .sunriseCard(padding: Sunrise.space.l)
    }

    private func clock(_ offset: TimeInterval) -> String {
        report.startedAt.addingTimeInterval(offset).formatted(date: .omitted, time: .shortened)
    }

    // MARK: Breakdown

    private func breakdown(_ insight: SessionInsight) -> some View {
        let largest = insight.groups.flatMap(\.items).map(\.seconds).max() ?? 1
        return VStack(alignment: .leading, spacing: Sunrise.space.l) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Where your time went").font(Sunrise.headline).foregroundStyle(Sunrise.ink)
                Text("Labels apply to every session named “\(taskName)”. Unlabeled time counts as on task.")
                    .font(Sunrise.font(12, .medium)).foregroundStyle(Sunrise.inkFaint)
            }
            if insight.groups.isEmpty {
                Text("No apps or sites were recorded.").font(Sunrise.body).foregroundStyle(Sunrise.inkFaint)
            }
            ForEach(insight.groups) { group in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Circle().fill(group.kind.color).frame(width: 10, height: 10)
                        Text(group.kind == .unlabeled ? "Needs a label" : group.kind.rawValue)
                            .font(Sunrise.font(13, .heavy)).foregroundStyle(Sunrise.ink)
                        Text(shortDuration(group.seconds)).font(Sunrise.font(12, .bold).monospacedDigit())
                            .foregroundStyle(Sunrise.inkFaint)
                        Spacer()
                        if group.kind == .unlabeled {
                            Text("Mark these so FocusBar knows next time")
                                .font(Sunrise.font(11, .medium)).foregroundStyle(Sunrise.inkFaint)
                        }
                    }
                    .padding(.bottom, 2)
                    ForEach(group.items) { item in row(item, kind: group.kind, largest: largest) }
                }
            }
            let notCounted = [("Idle", insight.seconds[.idle, default: 0]), ("Away", insight.seconds[.away, default: 0]),
                              ("FocusBar", insight.focusBarSeconds)].filter { $0.1 >= 1 }
            if !notCounted.isEmpty {
                Text("Also in this session: " + notCounted.map { "\($0.0) \(shortDuration($0.1))" }.joined(separator: " · ")
                     + ". Idle means 2 minutes without input (maybe reading), and counts toward focus.")
                    .font(Sunrise.font(11, .medium)).foregroundStyle(Sunrise.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sunriseCard(padding: Sunrise.space.l)
    }

    private func row(_ item: AppTotal, kind: FocusKind, largest: TimeInterval) -> some View {
        let open = expanded.contains(item.id)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                SourceIcon(source: item.source, size: 26)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(item.source.name).font(Sunrise.font(13, .bold)).foregroundStyle(Sunrise.ink).lineLimit(1)
                        if item.details.count > 1 {
                            Button {
                                withAnimation(Sunrise.settle) {
                                    if open { expanded.remove(item.id) } else { expanded.insert(item.id) }
                                }
                            } label: {
                                Label("\(item.details.count) tabs", systemImage: open ? "chevron.up" : "chevron.down")
                                    .font(Sunrise.font(10, .heavy))
                                    .foregroundStyle(Sunrise.sky)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !open, let top = item.details.first {
                        Text(top.title).font(Sunrise.font(11, .medium)).foregroundStyle(Sunrise.inkFaint).lineLimit(1)
                    }
                    Capsule().fill(kind.color.opacity(0.85))
                        .frame(width: max(4, 220 * item.seconds / max(1, largest)), height: 4)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 8)
                Text(shortDuration(item.seconds)).font(Sunrise.font(13, .heavy).monospacedDigit()).foregroundStyle(Sunrise.ink)
                    .frame(minWidth: 44, alignment: .trailing)
                RelevancePicker(value: activity.archive.suggestedRelevance(for: item.source, task: report.task),
                                set: { activity.classify($0, source: item.source, task: report.task) },
                                name: item.source.name)
            }
            if open {
                ForEach(item.details) { detail in
                    HStack {
                        Text(detail.title).font(Sunrise.font(12, .medium)).foregroundStyle(Sunrise.inkSoft).lineLimit(1)
                        Spacer()
                        Text(shortDuration(detail.seconds)).font(Sunrise.font(11, .bold).monospacedDigit())
                            .foregroundStyle(Sunrise.inkFaint)
                    }
                    .padding(.leading, 38).padding(.trailing, 140)
                }
            }
        }
        .padding(.vertical, 8).padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: Sunrise.radius.chip).fill(kind == .offTask ? Sunrise.berry.opacity(0.07) : Sunrise.surfaceSunk.opacity(0.45)))
    }
}

/// Focus percentage as a ring, colored by how the session went. Used in the session list and story.
struct FocusRing: View {
    let percent: Int?
    var size: CGFloat = 36
    var lineWidth: CGFloat = 4
    var showsLabel = false

    static func color(_ percent: Int?) -> Color {
        guard let percent else { return Sunrise.inkFaint }
        return percent >= 90 ? Sunrise.leaf : percent >= 75 ? Sunrise.ember : percent >= 50 ? Sunrise.sun : Sunrise.berry
    }

    var body: some View {
        let value = Double(percent ?? 0) / 100
        ZStack {
            Circle().stroke(Sunrise.surfaceSunk, lineWidth: lineWidth)
            Circle().trim(from: 0, to: value)
                .stroke(Self.color(percent), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(percent.map { "\($0)" } ?? "–")
                    .font(Sunrise.font(size * (showsLabel ? 0.3 : 0.32), .heavy).monospacedDigit())
                    .foregroundStyle(Sunrise.ink)
                if showsLabel {
                    Text("% FOCUS").font(Sunrise.font(9, .heavy)).tracking(0.6).foregroundStyle(Sunrise.inkFaint)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(percent.map { "\($0) percent focus" } ?? "No focus score")
    }
}
