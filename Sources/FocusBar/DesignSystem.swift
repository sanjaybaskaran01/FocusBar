import AppKit
import SwiftUI
import TimerCore

/// Sunrise: FocusBar's design system. Every surface uses these tokens and components.
/// See DESIGN.md for the rules behind them.
enum Sunrise {
    // MARK: Color

    static func nsColor(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color { Color(nsColor: nsColor(light, dark)) }
    /// Window backgrounds (AppKit needs the NSColor form).
    static let canvasNS = nsColor(0xFFF7EE, 0x1E1915)
    static let emberNS = nsColor(0xFF7A1A, 0xFF8A33)
    static let leafNS = nsColor(0x199E70, 0x1DAA79)

    /// Primary action, the streak flame, and Ember.
    static let ember = dynamic(0xFF7A1A, 0xFF8A33)
    static let emberEdge = dynamic(0xD45A0B, 0xB84E0A)
    /// On task, success, and completed goals.
    static let leaf = dynamic(0x199E70, 0x1DAA79)
    static let leafEdge = dynamic(0x117552, 0x127352)
    /// XP and rewards.
    static let sun = dynamic(0xFFB800, 0xFFC633)
    static let sunEdge = dynamic(0xD08F00, 0xC28A12)
    /// Rest and information.
    static let sky = dynamic(0x2E9BF0, 0x4AAEFF)
    static let skyEdge = dynamic(0x1C77BE, 0x2A82CC)
    /// Off task and drifting. Never the only signal: always paired with a label or symbol.
    static let berry = dynamic(0xE34948, 0xE66767)
    static let berryEdge = dynamic(0xB0302F, 0xB04747)
    /// Levels.
    static let plum = dynamic(0x8B5CF6, 0xA684FF)
    /// Streak freezes.
    static let ice = dynamic(0x6CC4F5, 0x7FD0FA)

    static let ink = dynamic(0x2B2118, 0xFBF1E6)
    static let inkSoft = dynamic(0x6F6052, 0xC2B2A2)
    static let inkFaint = dynamic(0xA89888, 0x8A7B6D)
    static let canvas = dynamic(0xFFF7EE, 0x1E1915)
    static let surface = dynamic(0xFFFFFF, 0x2A231E)
    static let surfaceSunk = dynamic(0xF6EBDF, 0x241E1A)
    static let line = dynamic(0xEEDFCF, 0x3C332C)
    static let lineEdge = dynamic(0xDCCBB8, 0x15110E)

    /// Data colors, validated with the dataviz palette checker against `surface` in both modes.
    /// On/Off sit in the colorblind "secondary encoding required" band, so charts always pair them
    /// with a legend, labels, and tooltips. Neutrals are "other"-style slots, not categorical hues.
    enum Chart {
        static let onTask = dynamic(0x199E70, 0x199E70)
        static let offTask = dynamic(0xE34948, 0xE66767)
        static let noInput = dynamic(0x6250D6, 0x9085E9)
        static let unlabeled = dynamic(0xB3A493, 0x75675B)
        static let away = dynamic(0xE6DBCF, 0x4A403A)
        /// Sequential ember ramp for the streak calendar, low → high activity.
        static let heat = [dynamic(0xEDA06A, 0x844A24), dynamic(0xE0782F, 0xB25A1E),
                           dynamic(0xC25510, 0xE8742A), dynamic(0x86380A, 0xFFAA66)]
        static let categories = ["On Task", "Off Task", "Unclassified", "No Recent Input", "Away"]
        static let categoryColors = [onTask, offTask, unlabeled, noInput, away]
        static func category(_ raw: String) -> String {
            raw == "Screen Unavailable" || raw == "Not Observed" ? "Away" : raw
        }
    }

    // MARK: Type (SF Rounded throughout)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
    static let display = font(46, .heavy).monospacedDigit()
    static let title = font(22, .heavy)
    static let headline = font(15, .bold)
    static let body = font(13, .medium)
    static let caption = font(11, .bold)

    // MARK: Spacing and shape

    static let space: (xs: CGFloat, s: CGFloat, m: CGFloat, l: CGFloat, xl: CGFloat) = (4, 8, 12, 16, 24)
    static let radius: (chip: CGFloat, control: CGFloat, card: CGFloat) = (10, 14, 18)
    /// The raised "edge" under chunky buttons and cards.
    static let edge: CGFloat = 4

    // MARK: Motion

    static let bounce = Animation.spring(response: 0.38, dampingFraction: 0.62)
    static let settle = Animation.spring(response: 0.5, dampingFraction: 0.85)
    static let press = Animation.spring(response: 0.18, dampingFraction: 0.6)
}

// MARK: - Components

/// Tactile raised button: a colored face on a darker edge that presses down.
struct ChunkyButtonStyle: ButtonStyle {
    enum Kind { case primary(Color, Color), secondary }
    var kind: Kind = .primary(Sunrise.ember, Sunrise.emberEdge)
    var height: CGFloat = 46

    static let ember = ChunkyButtonStyle(kind: .primary(Sunrise.ember, Sunrise.emberEdge))
    static let leaf = ChunkyButtonStyle(kind: .primary(Sunrise.leaf, Sunrise.leafEdge))
    static let sky = ChunkyButtonStyle(kind: .primary(Sunrise.sky, Sunrise.skyEdge))
    static let secondary = ChunkyButtonStyle(kind: .secondary)

    func makeBody(configuration: Configuration) -> some View {
        ChunkyBody(configuration: configuration, kind: kind, height: height)
    }

    private struct ChunkyBody: View {
        let configuration: Configuration
        let kind: Kind
        let height: CGFloat
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let pressed = configuration.isPressed && enabled
            let (face, edge, text): (Color, Color, Color) = {
                guard enabled else { return (Sunrise.line, Sunrise.lineEdge.opacity(0.5), Sunrise.inkFaint) }
                switch kind {
                case let .primary(face, edge): return (face, edge, .white)
                case .secondary: return (Sunrise.surface, Sunrise.lineEdge, Sunrise.ink)
                }
            }()
            let shape = RoundedRectangle(cornerRadius: Sunrise.radius.control, style: .continuous)
            configuration.label
                .font(Sunrise.font(height < 40 ? 12 : 14, .heavy))
                .textCase(.uppercase)
                .tracking(0.6)
                .lineLimit(1)
                .foregroundStyle(text)
                .frame(maxWidth: .infinity, minHeight: height)
                .padding(.horizontal, Sunrise.space.m)
                .background(shape.fill(face))
                .overlay {
                    if case .secondary = kind { shape.strokeBorder(Sunrise.line, lineWidth: 2) }
                }
                .offset(y: pressed ? Sunrise.edge : 0)
                .background(shape.fill(edge).offset(y: Sunrise.edge))
                .padding(.bottom, Sunrise.edge)
                .contentShape(Rectangle())
                .animation(Sunrise.press, value: pressed)
        }
    }
}

/// A flat, quiet button for tertiary actions (Reset, Not Now).
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Sunrise.font(12, .bold))
            .foregroundStyle(Sunrise.inkSoft)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(configuration.isPressed ? Sunrise.surfaceSunk : .clear))
            .contentShape(Capsule())
    }
}

/// White card on a soft edge, the base container on every screen.
struct SunriseCard: ViewModifier {
    var padding: CGFloat = Sunrise.space.l
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Sunrise.radius.card, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Sunrise.surface))
            .overlay(shape.strokeBorder(Sunrise.line, lineWidth: 2))
            .background(shape.fill(Sunrise.line).offset(y: 3))
            .padding(.bottom, 3)
    }
}

extension View {
    func sunriseCard(padding: CGFloat = Sunrise.space.l) -> some View { modifier(SunriseCard(padding: padding)) }
}

/// Small status chip: icon + value, used for streak, XP, and level. Explained by `StatChips` hover cards.
struct StatChip: View {
    let symbol: String
    let value: String
    let color: Color
    var dimmed = false
    var active = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .black))
                .foregroundStyle(dimmed ? Sunrise.inkFaint : color)
                .symbolEffect(.bounce, value: value)
            Text(value)
                .font(Sunrise.font(14, .heavy).monospacedDigit())
                .foregroundStyle(dimmed ? Sunrise.inkFaint : color)
                .contentTransition(.numericText())
                .lineLimit(1)
        }
        .fixedSize()
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(Sunrise.surface))
        .overlay(Capsule().strokeBorder(active ? color.opacity(0.7) : Sunrise.line, lineWidth: 2))
        .scaleEffect(active ? 1.05 : 1)
        .animation(Sunrise.bounce, value: active)
        .contentShape(Capsule())
    }
}

/// Rounded, thick progress bar with a highlight stripe, like a game meter.
struct MeterBar: View {
    var value: Double
    var color: Color
    var height: CGFloat = 14

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width * min(1, max(0, value))
            ZStack(alignment: .leading) {
                Capsule().fill(Sunrise.surfaceSunk)
                Capsule().fill(color)
                    .frame(width: value > 0 ? max(height, width) : 0)
                    .overlay(alignment: .top) {
                        Capsule().fill(.white.opacity(0.3))
                            .frame(height: height * 0.28)
                            .padding(.horizontal, height * 0.4)
                            .padding(.top, height * 0.18)
                    }
            }
        }
        .frame(height: height)
        .animation(Sunrise.settle, value: value)
        .accessibilityElement()
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
    }
}

/// Daily goal pips: filled for completed sessions.
struct GoalPips: View {
    let done: Int
    let goal: Int

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<max(goal, 1), id: \.self) { index in
                Circle()
                    .fill(index < done ? Sunrise.leaf : Sunrise.surfaceSunk)
                    .overlay(Circle().strokeBorder(index < done ? Sunrise.leafEdge : Sunrise.line, lineWidth: 2))
                    .frame(width: 13, height: 13)
                    .scaleEffect(index < done ? 1 : 0.86)
                    .animation(Sunrise.bounce.delay(Double(index) * 0.06), value: done)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Daily goal, \(min(done, goal)) of \(goal) sessions")
    }
}

/// Label whose icon carries a token color while the text keeps its own style.
struct TintedIconLabel: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.foregroundStyle(color)
            configuration.title
        }
    }
}

/// Section label in the small uppercase style.
struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text).font(Sunrise.caption).tracking(0.8).textCase(.uppercase)
            .foregroundStyle(Sunrise.inkFaint)
            .accessibilityAddTraits(.isHeader)
    }
}

/// On / Off pill toggle used to label apps and sites.
struct RelevancePicker: View {
    let value: Relevance
    let set: (Relevance) -> Void
    var name: String

    var body: some View {
        HStack(spacing: 4) {
            pill("On", .onTask, Sunrise.leaf, "checkmark")
            pill("Off", .offTask, Sunrise.berry, "xmark")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(name): \(value.rawValue)")
    }

    private func pill(_ title: String, _ option: Relevance, _ color: Color, _ symbol: String) -> some View {
        let selected = value == option
        return Button {
            guard !selected else { return }
            withAnimation(Sunrise.bounce) { set(option) }
        } label: {
            Label(title, systemImage: symbol)
                .font(Sunrise.font(11, .heavy))
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(selected ? .white : Sunrise.inkSoft)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Capsule().fill(selected ? color : Sunrise.surfaceSunk))
                .scaleEffect(selected ? 1.04 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) task")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension Relevance {
    var color: Color {
        switch self {
        case .onTask: return Sunrise.leaf
        case .offTask: return Sunrise.berry
        case .unclassified: return Sunrise.inkFaint
        }
    }
}

/// App icon for bundle IDs, a globe for websites, and a symbol for states.
struct SourceIcon: View {
    let source: ActivitySource
    var size: CGFloat = 22

    var body: some View {
        Group {
            if source.isWeb {
                Image(systemName: source == .privateWindow ? "eye.slash" : "globe")
                    .font(.system(size: size * 0.6, weight: .bold))
                    .foregroundStyle(Sunrise.sky)
                    .frame(width: size, height: size)
                    .background(Circle().fill(Sunrise.sky.opacity(0.14)))
            } else if source.isApp, let image = Self.appIcon(source.id) {
                Image(nsImage: image).resizable().frame(width: size, height: size)
            } else {
                Image(systemName: source == .away ? "moon.zzz" : source == .noInput ? "hand.raised.slash" : "questionmark")
                    .font(.system(size: size * 0.55, weight: .bold))
                    .foregroundStyle(Sunrise.inkFaint)
                    .frame(width: size, height: size)
                    .background(Circle().fill(Sunrise.surfaceSunk))
            }
        }
        .accessibilityHidden(true)
    }

    @MainActor private static var cache: [String: NSImage] = [:]
    @MainActor static func appIcon(_ bundleID: String) -> NSImage? {
        if let cached = cache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = image
        return image
    }
}

/// Compact human duration: "23m", "1h 05m", "45s".
func shortDuration(_ seconds: TimeInterval) -> String {
    let total = Int(seconds.rounded())
    if total < 60 { return "\(total)s" }
    if total < 3600 { return "\(total / 60)m" }
    return String(format: "%dh %02dm", total / 3600, total / 60 % 60)
}
