import SwiftUI
import WatchLink

enum Motion {
    static let quick = Animation.easeOut(duration: 0.2)
    /// Rows moving between groups.
    static let move = Animation.spring(response: 0.42, dampingFraction: 0.82)
}

/// A session's gem, moving as it does on the Mac: it turns while Claude works,
/// its dot blinks when you are needed, and finishing sends out a ring.
struct StateGem: View {
    let state: SessionState
    var isPaused = false
    var isNearLimit = false
    var size: CGFloat = 38
    /// What is behind it, to hide the dot with.
    var ground = Palette.panel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if state == .working, !isPaused {
                TimelineView(.animation(paused: reduceMotion)) { time in
                    let t = time.date.timeIntervalSinceReferenceDate
                    let breath = reduceMotion ? 0.5 : (sin(t * 2.2) + 1) / 2
                    GemShape().fill(color)
                        .rotationEffect(.degrees(reduceMotion ? 0 : t.truncatingRemainder(dividingBy: 2.5) / 2.5 * 360))
                        .background { Circle().fill(color.opacity(0.10 + 0.12 * breath)).blur(radius: size * 0.22).scaleEffect(0.8 + 0.25 * breath) }
                }
                .transition(.scale(scale: 0.4).combined(with: .opacity))
            } else {
                Glyph(name, size: size, isScaled: false).foregroundStyle(color)
                    .overlay(alignment: .topTrailing) { if state == .needsYou, !isPaused, !reduceMotion { blink } }
                    .id(name)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .frame(width: size, height: size)
        .background { if state == .done, !reduceMotion { Ring(color: color, trigger: state) } }
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.6), value: name)
        .accessibilityElement()
        .accessibilityLabel(isPaused ? "Paused" : state.label)
    }

    private var blink: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { time in
            let isOff = Int(time.date.timeIntervalSinceReferenceDate * 2) % 2 == 1
            Circle().fill(ground.opacity(isOff ? 0.85 : 0)).frame(width: size * 13 / 36, height: size * 13 / 36)
                .offset(x: size * -0.5 / 36, y: size * 0.5 / 36)
        }
    }

    /// One ring, when the gem appears as done.
    private struct Ring: View {
        let color: Color
        let trigger: SessionState
        @State private var isOut = false
        var body: some View {
            Circle().strokeBorder(color, lineWidth: 2).scaleEffect(isOut ? 1.9 : 1).opacity(isOut ? 0 : 0.7)
                .onAppear { withAnimation(.easeOut(duration: 0.9)) { isOut = true } }
        }
    }

    private var name: String {
        if isPaused { return "still/limit-reached" }
        return switch state {
        case .needsYou: "still/needs-you"
        case .failed: "still/failed"
        case .working: "still/working"
        case .done: "still/done"
        case .waiting, .scheduled, .idle: "still/idle"
        }
    }
    private var color: Color {
        if isPaused { return Palette.failed }
        return state == .working && isNearLimit ? Palette.warning : Palette.text(for: state)
    }
}

/// A light passing over text, while something is going on.
struct Shimmer: ViewModifier {
    var isOn = true
    var strength = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if isOn, !reduceMotion {
            content.opacity(0.55).overlay {
                TimelineView(.animation) { time in
                    GeometryReader { space in
                        let at = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.2) / 2.2
                        let width = max(space.size.width * 0.5, 40)
                        LinearGradient(colors: [.clear, .white.opacity(strength), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: width).offset(x: -width + (space.size.width + width * 2) * at)
                    }
                }
                .mask(content)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        } else {
            content
        }
    }
}

/// A slow glow behind the top of a screen, in the colour of what matters most.
struct Aura: View {
    let color: Color
    var isAlive = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !isAlive)) { time in
            let t = reduceMotion || !isAlive ? 0 : time.date.timeIntervalSinceReferenceDate
            ZStack {
                blob(0.30, x: 0.15 + 0.08 * sin(t * 0.5), y: 0.05 * cos(t * 0.4), size: 340)
                blob(0.16, x: 0.85 + 0.08 * cos(t * 0.35), y: 0.12 + 0.04 * sin(t * 0.6), size: 280)
            }
        }
        .frame(height: 340).frame(maxHeight: .infinity, alignment: .top)
        .animation(.easeInOut(duration: 0.8), value: color)
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }

    private func blob(_ strength: Double, x: Double, y: Double, size: CGFloat) -> some View {
        GeometryReader { space in
            RadialGradient(colors: [color.opacity(strength), color.opacity(0)], center: .center, startRadius: 0, endRadius: size / 2)
                .frame(width: size, height: size)
                .position(x: space.size.width * x, y: space.size.height * y)
        }
    }
}

/// Slides in from below, one after the other, the first time a screen shows.
struct Entrance: ViewModifier {
    let index: Int
    @State private var isIn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.opacity(isIn || reduceMotion ? 1 : 0).offset(y: isIn || reduceMotion ? 0 : 16)
            .onAppear {
                guard !isIn else { return }
                withAnimation(.spring(response: 0.5, dampingFraction: 0.85).delay(Double(min(index, 10)) * 0.04)) { isIn = true }
            }
    }
}

/// Gives way a little under the finger.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.975 : 1).opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension View {
    func shimmer(_ isOn: Bool = true) -> some View { modifier(Shimmer(isOn: isOn)) }
    func entrance(_ index: Int) -> some View { modifier(Entrance(index: index)) }
    /// Rolls the digits when the number changes.
    func counts(_ value: Double) -> some View { contentTransition(.numericText(value: value)).animation(Motion.quick, value: value) }
}
