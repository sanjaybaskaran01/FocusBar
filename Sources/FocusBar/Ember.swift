import SwiftUI

/// Ember, FocusBar's flame mascot. Mood mirrors the session; motion pauses when hidden
/// or when Reduce Motion is on.
struct Ember: View {
    enum Mood: Equatable { case happy, focused, worried, sleepy, relaxed, celebrating }

    var mood: Mood
    var size: CGFloat = 96
    /// False when the streak isn't lit today, or while the view isn't on screen.
    var lit = true
    var animating = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !animating || reduceMotion)) { context in
            let t = animating && !reduceMotion ? context.date.timeIntervalSinceReferenceDate : 0
            figure(t)
        }
        .frame(width: size, height: size * 1.12)
        .saturation(lit ? 1 : 0.15)
        .opacity(lit ? 1 : 0.75)
        .animation(Sunrise.bounce, value: mood)
        .accessibilityElement()
        .accessibilityLabel("Ember looks \(description)")
    }

    private var description: String {
        switch mood {
        case .happy: return "happy"
        case .focused: return "focused"
        case .worried: return "worried. You may be drifting from your task"
        case .sleepy: return "sleepy while paused"
        case .relaxed: return "relaxed on a break"
        case .celebrating: return "thrilled"
        }
    }

    private func figure(_ t: Double) -> some View {
        let w = size, h = size * 1.12
        let flicker = 1 + 0.035 * sin(t * 5.2) + 0.015 * sin(t * 11.3)
        let sway = mood == .worried ? 3.2 * sin(t * 9) : 2.2 * sin(t * 2.1)
        let lift: Double = {
            switch mood {
            case .celebrating: return -10 * abs(sin(t * 4.2))
            case .happy: return -3 * abs(sin(t * 2.4))
            case .sleepy: return 0
            default: return -1.5 * sin(t * 1.8)
            }
        }()
        let breathe = mood == .sleepy ? 1 + 0.03 * sin(t * 1.5) : flicker
        let blink = t.truncatingRemainder(dividingBy: 3.7) > 3.56

        return ZStack {
            if mood == .celebrating {
                ForEach(0..<6, id: \.self) { index in
                    let angle = Double(index) / 6 * 2 * .pi + t * 0.8
                    Image(systemName: "sparkle")
                        .font(.system(size: w * 0.1, weight: .black))
                        .foregroundStyle(index.isMultiple(of: 2) ? Sunrise.sun : Sunrise.ember)
                        .offset(x: cos(angle) * w * 0.55, y: sin(angle) * h * 0.42 - h * 0.05)
                        .opacity(0.6 + 0.4 * sin(t * 6 + Double(index)))
                }
            }
            FlameShape()
                .fill(LinearGradient(colors: [Color(red: 1, green: 0.36, blue: 0.12), Color(red: 1, green: 0.6, blue: 0.1)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(FlameShape().stroke(Color(red: 0.85, green: 0.3, blue: 0.05).opacity(0.35), lineWidth: max(1.5, w * 0.025)))
            InnerFlame()
                .fill(LinearGradient(colors: [Color(red: 1, green: 0.8, blue: 0.2), Color(red: 1, green: 0.92, blue: 0.55)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: w * 0.62, height: h * 0.6)
                .offset(y: h * 0.18)
            face(w: w, h: h, blink: blink, t: t)
                .offset(y: h * 0.17)
            if mood == .sleepy {
                Text("z")
                    .font(Sunrise.font(w * 0.16, .heavy))
                    .foregroundStyle(Sunrise.sky)
                    .offset(x: w * 0.42, y: -h * 0.28 - 6 * sin(t * 1.5))
                    .opacity(0.6 + 0.4 * sin(t * 1.5))
            }
        }
        .frame(width: w, height: h)
        .scaleEffect(x: 1, y: breathe, anchor: .bottom)
        .rotationEffect(.degrees(sway), anchor: .bottom)
        .offset(y: lift)
    }

    @ViewBuilder
    private func face(w: CGFloat, h: CGFloat, blink: Bool, t: Double) -> some View {
        let ink = Color(red: 0.17, green: 0.11, blue: 0.07)
        let eyeW = w * 0.1, eyeH = w * 0.14
        let spacing = w * 0.2
        let closed = mood == .relaxed || mood == .celebrating
        VStack(spacing: w * 0.04) {
            HStack(spacing: spacing) {
                ForEach([-1.0, 1.0], id: \.self) { side in
                    ZStack {
                        if closed {
                            // Happy "^" eyes
                            HappyEye().stroke(ink, style: StrokeStyle(lineWidth: w * 0.035, lineCap: .round))
                                .frame(width: eyeW * 1.3, height: eyeH * 0.55)
                        } else if mood == .sleepy {
                            SleepyEye().stroke(ink, style: StrokeStyle(lineWidth: w * 0.035, lineCap: .round))
                                .frame(width: eyeW * 1.3, height: eyeH * 0.4)
                        } else {
                            Capsule().fill(ink)
                                .frame(width: eyeW, height: mood == .focused ? eyeH * 0.78 : eyeH)
                                .overlay(alignment: .topTrailing) {
                                    Circle().fill(.white).frame(width: eyeW * 0.42).offset(x: -eyeW * 0.12, y: eyeH * 0.12)
                                }
                                .scaleEffect(y: blink ? 0.12 : 1)
                        }
                        if mood == .worried {
                            Capsule().fill(ink)
                                .frame(width: eyeW * 1.4, height: w * 0.03)
                                .rotationEffect(.degrees(18 * side))
                                .offset(y: -eyeH * 0.85)
                        }
                    }
                    .frame(width: eyeW * 1.4, height: eyeH)
                }
            }
            ZStack {
                switch mood {
                case .happy, .relaxed:
                    Smile().stroke(ink, style: StrokeStyle(lineWidth: w * 0.035, lineCap: .round))
                        .frame(width: w * 0.16, height: w * 0.06)
                case .focused:
                    Smile().stroke(ink, style: StrokeStyle(lineWidth: w * 0.035, lineCap: .round))
                        .frame(width: w * 0.1, height: w * 0.035)
                case .worried:
                    Ellipse().fill(ink).frame(width: w * 0.07, height: w * 0.085 + w * 0.01 * sin(t * 8))
                case .sleepy:
                    Ellipse().fill(ink).frame(width: w * 0.06, height: w * 0.04)
                case .celebrating:
                    OpenMouth().fill(ink).frame(width: w * 0.18, height: w * 0.11)
                        .overlay(alignment: .bottom) {
                            Ellipse().fill(Color(red: 1, green: 0.45, blue: 0.5)).frame(width: w * 0.09, height: w * 0.04).offset(y: -w * 0.01)
                        }
                }
            }
            .frame(height: w * 0.11)
        }
        .overlay {
            HStack(spacing: spacing + eyeW * 1.6) {
                Ellipse().fill(Color(red: 1, green: 0.45, blue: 0.5).opacity(0.45))
                Ellipse().fill(Color(red: 1, green: 0.45, blue: 0.5).opacity(0.45))
            }
            .frame(width: w * 0.62, height: w * 0.06)
            .offset(y: w * 0.035)
        }
    }
}

private struct FlameShape: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var path = Path()
        path.move(to: p(0.5, 0.02))
        path.addCurve(to: p(0.93, 0.64), control1: p(0.62, 0.2), control2: p(0.96, 0.36))
        path.addCurve(to: p(0.5, 1), control1: p(0.92, 0.87), control2: p(0.74, 1))
        path.addCurve(to: p(0.07, 0.64), control1: p(0.26, 1), control2: p(0.08, 0.87))
        path.addCurve(to: p(0.22, 0.3), control1: p(0.05, 0.48), control2: p(0.12, 0.38))
        path.addCurve(to: p(0.33, 0.44), control1: p(0.25, 0.37), control2: p(0.29, 0.43))
        path.addCurve(to: p(0.5, 0.02), control1: p(0.35, 0.26), control2: p(0.4, 0.12))
        path.closeSubpath()
        return path
    }
}

private struct InnerFlame: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var path = Path()
        path.move(to: p(0.5, 0))
        path.addCurve(to: p(0.96, 0.66), control1: p(0.64, 0.24), control2: p(0.96, 0.42))
        path.addCurve(to: p(0.5, 1), control1: p(0.96, 0.88), control2: p(0.76, 1))
        path.addCurve(to: p(0.04, 0.66), control1: p(0.24, 1), control2: p(0.04, 0.88))
        path.addCurve(to: p(0.5, 0), control1: p(0.04, 0.42), control2: p(0.36, 0.24))
        path.closeSubpath()
        return path
    }
}

private struct HappyEye: Shape {
    func path(in r: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.maxY))
        path.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY), control: CGPoint(x: r.midX, y: r.minY - r.height))
        return path
    }
}

private struct SleepyEye: Shape {
    func path(in r: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        path.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.midX, y: r.maxY + r.height))
        return path
    }
}

private struct Smile: Shape {
    func path(in r: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        path.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.midX, y: r.maxY + r.height))
        return path
    }
}

private struct OpenMouth: Shape {
    func path(in r: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        path.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY), control: CGPoint(x: r.midX, y: r.maxY + r.height * 0.9))
        path.closeSubpath()
        return path
    }
}

/// Celebration burst. Runs once for a few seconds; skipped with Reduce Motion.
struct Confetti: View {
    var duration: Double = 2.8
    @State private var start = Date()
    @State private var finished = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Piece {
        var x: Double, vx: Double, vy: Double, spin: Double, size: Double, color: Color, round: Bool
    }
    private let pieces: [Piece] = {
        var generator = SystemRandomNumberGenerator()
        let colors = [Sunrise.ember, Sunrise.sun, Sunrise.leaf, Sunrise.sky, Sunrise.berry, Sunrise.plum]
        return (0..<70).map { index in
            Piece(x: Double.random(in: 0.1...0.9, using: &generator),
                  vx: Double.random(in: -90...90, using: &generator),
                  vy: Double.random(in: -420 ... -180, using: &generator),
                  spin: Double.random(in: -8...8, using: &generator),
                  size: Double.random(in: 5...9, using: &generator),
                  color: colors[index % colors.count],
                  round: index.isMultiple(of: 3))
        }
    }()

    var body: some View {
        if !reduceMotion && !finished {
            TimelineView(.animation(minimumInterval: 1 / 60)) { context in
                Canvas { canvas, size in
                    let t = context.date.timeIntervalSince(start)
                    let fade = max(0, min(1, (duration - t) / 0.6))
                    for piece in pieces {
                        let x = piece.x * size.width + piece.vx * t
                        let y = size.height * 0.35 + piece.vy * t + 0.5 * 520 * t * t
                        guard y < size.height + 20 else { continue }
                        var context = canvas
                        context.opacity = fade
                        context.translateBy(x: x, y: y)
                        context.rotate(by: .radians(piece.spin * t))
                        let rect = CGRect(x: -piece.size / 2, y: -piece.size / 3, width: piece.size, height: piece.size * (piece.round ? 1 : 0.6))
                        context.fill(piece.round ? Path(ellipseIn: rect) : Path(roundedRect: rect, cornerRadius: 1.5), with: .color(piece.color))
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                start = Date()
                DispatchQueue.main.asyncAfter(deadline: .now() + duration) { finished = true }
            }
        }
    }
}
