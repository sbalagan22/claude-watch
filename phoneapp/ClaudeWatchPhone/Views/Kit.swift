import SwiftUI
import WatchLink

/// The same icons as on the Mac, in the current text colour.
struct Glyph: View {
    private let name: String
    private let size: CGFloat
    private let isScaled: Bool
    @ScaledMetric private var textScale: CGFloat = 1
    private var scale: CGFloat { isScaled ? textScale : 1 }

    init(_ name: String, size: CGFloat = 16, isScaled: Bool = true) { self.name = name; self.size = size; self.isScaled = isScaled }

    var body: some View {
        Image(name).renderingMode(.template).resizable().aspectRatio(contentMode: .fit)
            .frame(width: size * scale, height: size * scale)
            .accessibilityHidden(true)
    }
}

struct KitButtonStyle: ButtonStyle {
    enum Kind { case normal, primary, quiet }
    let kind: Kind
    var isWide = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: isWide ? .infinity : nil)
            .padding(.horizontal, 16).frame(minHeight: 44)
            .foregroundStyle(kind == .primary ? Palette.onAccent : kind == .quiet ? Palette.muted : Palette.text)
            .background(kind == .primary ? Palette.accent : kind == .quiet ? .clear : Palette.button, in: .rect(cornerRadius: 11))
            .opacity(isEnabled ? configuration.isPressed ? 0.7 : 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
            .contentShape(.rect)
    }
}

extension ButtonStyle where Self == KitButtonStyle {
    static func kit(_ kind: KitButtonStyle.Kind = .normal, wide: Bool = false) -> KitButtonStyle { .init(kind: kind, isWide: wide) }
}

extension View {
    func card(_ color: Color = Palette.card, padding: CGFloat = 14) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(color, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.line))
    }
    func screen() -> some View {
        background(Palette.panel.ignoresSafeArea()).foregroundStyle(Palette.text)
    }
}

/// How full something is. Unknown is an empty track and a dash.
struct Bar: View {
    let percent: Double?
    var fill = Palette.fill
    @State private var isIn = false
    var body: some View {
        Capsule().fill(Palette.track).frame(height: 5)
            .overlay {
                GeometryReader { space in
                    if let percent {
                        Capsule().fill(fill).frame(width: space.size.width * (isIn ? min(max(percent, 0), 100) / 100 : 0))
                            .animation(.spring(response: 0.7, dampingFraction: 0.9), value: percent)
                    }
                }
            }
            .onAppear { withAnimation(.spring(response: 0.8, dampingFraction: 0.9).delay(0.1)) { isIn = true } }
            .accessibilityHidden(true)
    }
}

struct ContextRing: View {
    let percent: Double
    var body: some View {
        Circle().stroke(Palette.ringTrack, lineWidth: 2.5)
            .overlay {
                Circle().trim(from: 0, to: min(max(percent, 0), 100) / 100)
                    .stroke(percent >= 90 ? Palette.warning : Palette.fill, style: .init(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)).animation(Motion.move, value: percent)
            }
            .frame(width: 12, height: 12)
    }
}

/// A state with nothing to list.
struct Message: View {
    let icon: String
    let title: String
    let text: String
    var button: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 14) {
            Glyph(icon, size: 52).foregroundStyle(Palette.muted)
            Text(title).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            Text(text).font(.subheadline).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
            if let button { Button(button, action: action).buttonStyle(.kit(.primary)).padding(.top, 6) }
        }
        .padding(32).frame(maxWidth: .infinity)
    }
}
