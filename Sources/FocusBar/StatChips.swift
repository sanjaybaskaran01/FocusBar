import SwiftUI
import TimerCore

enum StatKind: String, CaseIterable, Identifiable {
    case streak, xp, level
    var id: String { rawValue }
}

private struct StatAnchorKey: PreferenceKey {
    static var defaultValue: [StatKind: Anchor<CGRect>] = [:]
    static func reduce(value: inout [StatKind: Anchor<CGRect>], nextValue: () -> [StatKind: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Streak, XP, and level chips with explanatory hover cards.
///
/// Tooltip practice followed here: a short hover delay (0.35 s) so cards don't flash while the
/// pointer passes through, then instant switching between neighboring chips. Clicking or pressing
/// Space/Return pins a card (for trackpad, keyboard, and VoiceOver users), and Escape closes it.
/// Cards hold one sentence of meaning plus your current status, never controls, and appear below
/// the chip so they don't hide what you're pointing at.
struct StatChips: View {
    @ObservedObject var game: GameModel
    /// The panel's content width, used to keep cards inside the panel.
    var width: CGFloat
    var visible: Bool
    @State private var hovered: StatKind?
    @State private var pinned: StatKind?
    @State private var pending: DispatchWorkItem?

    init(game: GameModel, width: CGFloat, visible: Bool, pinned: StatKind? = nil) {
        self.game = game
        self.width = width
        self.visible = visible
        _pinned = State(initialValue: pinned)
    }

    private var active: StatKind? { hovered ?? pinned }

    var body: some View {
        HStack(spacing: Sunrise.space.s) {
            ForEach(StatKind.allCases) { kind in chip(kind) }
        }
        .overlayPreferenceValue(StatAnchorKey.self) { anchors in
            GeometryReader { proxy in
                if let kind = active, let anchor = anchors[kind] {
                    let rect = proxy[anchor]
                    let cardWidth: CGFloat = 264
                    let x = min(max(0, rect.midX - cardWidth / 2), width - cardWidth)
                    StatInfoCard(info: info(kind), arrowX: rect.midX - x)
                        .frame(width: cardWidth)
                        .offset(x: x, y: rect.maxY + 10)
                        .transition(.opacity.combined(with: .offset(y: -4)))
                        .id(kind)
                }
            }
        }
        .onExitCommand { withAnimation(.easeOut(duration: 0.15)) { pinned = nil; hovered = nil } }
        .onChange(of: visible) { _, visible in
            if !visible { pending?.cancel(); pinned = nil; hovered = nil }
        }
    }

    private func chip(_ kind: StatKind) -> some View {
        let info = info(kind)
        return Button {
            withAnimation(Sunrise.settle) { pinned = pinned == kind ? nil : kind }
        } label: {
            StatChip(symbol: info.symbol, value: info.value, color: info.color,
                     dimmed: kind == .streak && !game.litToday, active: active == kind)
        }
        .buttonStyle(.plain)
        .onHover { hover(kind, $0) }
        .anchorPreference(key: StatAnchorKey.self, value: .bounds) { [kind: $0] }
        .accessibilityLabel(info.title)
        .accessibilityValue(info.status)
        .accessibilityHint(info.meaning)
    }

    private func hover(_ kind: StatKind, _ inside: Bool) {
        pending?.cancel()
        if inside {
            // Once any card is showing, neighbors appear immediately.
            if active != nil { withAnimation(.easeOut(duration: 0.12)) { hovered = kind }; return }
            let work = DispatchWorkItem { withAnimation(Sunrise.settle) { hovered = kind } }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        } else if hovered == kind {
            // A short grace period lets the pointer travel to the next chip without a flicker.
            let work = DispatchWorkItem { withAnimation(.easeOut(duration: 0.15)) { hovered = nil } }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }

    struct Info {
        var symbol: String
        var color: Color
        var value: String
        var title: String
        var meaning: String
        var status: String
        var statusSymbol: String
        var statusColor: Color
        var progress: Double?
        var footnote: String?
    }

    private func info(_ kind: StatKind) -> Info {
        switch kind {
        case .streak:
            let streak = game.streak, freezes = game.state.freezes
            return Info(symbol: "flame.fill", color: Sunrise.ember, value: "\(streak)",
                title: streak == 0 ? "No streak yet" : "\(streak)-day streak",
                meaning: "Days in a row you’ve finished at least one work session.",
                status: game.litToday ? "Today’s flame is lit." : streak > 0
                    ? "Finish a session today to keep it going." : "Finish a work session to light your first flame.",
                statusSymbol: game.litToday ? "checkmark.circle.fill" : "flame",
                statusColor: game.litToday ? Sunrise.leaf : Sunrise.ember,
                footnote: freezes > 0
                    ? "\(freezes) streak \(freezes == 1 ? "freeze" : "freezes") will cover a missed day."
                    : "Every 7-day streak earns a freeze that covers a missed day.")
        case .xp:
            let today = game.state.days[GameState.dayKey(Date(), calendar: game.calendar)]?.xp ?? 0
            return Info(symbol: "sparkles", color: Sunrise.sun, value: "\(game.state.totalXP)",
                title: "\(game.state.totalXP) XP",
                meaning: "Experience points: 1 for every on-task minute, plus bonuses for finishing and for clean sessions (90%+ focus).",
                status: today > 0 ? "+\(today) XP today" : "No XP yet today",
                statusSymbol: "sparkles", statusColor: Sunrise.sun)
        case .level:
            let level = game.level
            return Info(symbol: "star.fill", color: Sunrise.plum, value: "\(level.level)",
                title: "Level \(level.level)",
                meaning: "Your level rises as you earn XP. Each level takes a little more than the last.",
                status: "\(level.span - level.into) XP to level \(level.level + 1)",
                statusSymbol: "arrow.up.circle.fill", statusColor: Sunrise.plum,
                progress: Double(level.into) / Double(max(1, level.span)))
        }
    }
}

private struct StatInfoCard: View {
    let info: StatChips.Info
    let arrowX: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: info.symbol).font(.system(size: 13, weight: .black)).foregroundStyle(info.color)
                Text(info.title).font(Sunrise.font(14, .heavy)).foregroundStyle(Sunrise.ink)
            }
            Text(info.meaning)
                .font(Sunrise.font(12, .medium)).foregroundStyle(Sunrise.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            if let progress = info.progress {
                MeterBar(value: progress, color: info.color, height: 8)
            }
            Label(info.status, systemImage: info.statusSymbol)
                .font(Sunrise.font(12, .bold))
                .foregroundStyle(Sunrise.ink)
                .labelStyle(TintedIconLabel(color: info.statusColor))
            if let footnote = info.footnote {
                Text(footnote).font(Sunrise.font(11, .medium)).foregroundStyle(Sunrise.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Sunrise.space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Sunrise.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Sunrise.line, lineWidth: 2))
        .overlay(alignment: .topLeading) {
            Arrow()
                .fill(Sunrise.surface)
                .overlay(Arrow().stroke(Sunrise.line, lineWidth: 2))
                .overlay(alignment: .bottom) { Rectangle().fill(Sunrise.surface).frame(height: 3).offset(y: 2) }
                .frame(width: 16, height: 8)
                .offset(x: min(max(14, arrowX - 8), 264 - 30), y: -7)
        }
        .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Upward-pointing caret; only the two slanted sides are stroked.
private struct Arrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return path
    }
}
