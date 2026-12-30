import SwiftUI

/// The design's button. Normal, primary (orange) and ghost (no fill).
struct AppButtonStyle: ButtonStyle {
    enum Kind { case normal, primary, ghost }
    var kind = Kind.normal
    /// The tall version at the bottom of a screen.
    var isBig = false

    func makeBody(configuration: Configuration) -> some View {
        Face(style: self, configuration: configuration)
    }

    private struct Face: View {
        let style: AppButtonStyle
        let configuration: Configuration
        @State private var isHovered = false
        @SwiftUI.Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: style.isBig ? Metrics.codeCorner : Metrics.buttonCorner)
            configuration.label
                .font(style.kind == .primary ? Typography.buttonStrong : Typography.button)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(ink)
                .padding(.horizontal, style.kind == .ghost ? Metrics.space8 : Metrics.space12)
                .frame(maxWidth: style.isBig ? .infinity : nil)
                .frame(height: style.isBig ? Metrics.bigButtonHeight : Metrics.buttonHeight)
                .background(fill, in: shape)
                .overlay {
                    if style.kind == .primary {
                        shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.25), .clear],
                                                          startPoint: .top, endPoint: .center))
                    }
                }
                .contentShape(shape)
                .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
                .onHover { isHovered = $0 }
        }

        private var ink: Color {
            switch style.kind {
            case .normal:  Palette.text
            case .primary: Palette.onAccent
            case .ghost:   isHovered ? Palette.text : Palette.muted
            }
        }

        private var fill: Color {
            switch style.kind {
            case .normal:  isHovered ? Palette.buttonHover : Palette.button
            case .primary: isHovered ? Palette.accentHover : Palette.accent
            case .ghost:   isHovered ? Palette.button : .clear
            }
        }
    }
}

extension ButtonStyle where Self == AppButtonStyle {
    static var app: AppButtonStyle { .init() }
    static func app(_ kind: AppButtonStyle.Kind, big: Bool = false) -> AppButtonStyle { .init(kind: kind, isBig: big) }
}

/// A square button holding one icon.
struct IconButton: View {
    let icon: UIIcon
    let label: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Icon(icon)
                .foregroundStyle(isHovered ? Palette.text : Palette.muted)
                .frame(width: Metrics.iconButtonSize, height: Metrics.iconButtonSize)
                .background(isHovered ? Palette.button : .clear, in: .rect(cornerRadius: Metrics.fieldCorner))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// "Jump to terminal" and the like: a small icon before the words.
struct IconLabel: View {
    let icon: UIIcon
    let text: String
    var size = Metrics.smallIconSize

    var body: some View {
        HStack(spacing: Metrics.space6) {
            Icon(icon, size: size)
            Text(text)
        }
    }
}

/// Day / Week / Month and similar.
struct SegmentedPicker<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: Metrics.space2) {
            ForEach(options, id: \.value) { option in
                let isOn = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title)
                        .font(Typography.secondary)
                        .foregroundStyle(isOn ? Palette.text : Palette.muted)
                        .padding(.horizontal, Metrics.space10)
                        .frame(height: 24)
                        .background(isOn ? Palette.track : .clear, in: .rect(cornerRadius: 6))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(Metrics.space2)
        .background(Palette.field, in: .rect(cornerRadius: Metrics.fieldCorner))
    }
}

