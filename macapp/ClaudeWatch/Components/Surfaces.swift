import SwiftUI

/// Monospaced text on the dark code surface.
struct CodeBox: View {
    let text: String
    /// nil shows everything.
    var lineLimit: Int? = 1

    var body: some View {
        Text(verbatim: text)
            .font(Typography.code)
            .foregroundStyle(Palette.text)
            .lineLimit(lineLimit)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Metrics.space10)
            .padding(.vertical, Metrics.space8)
            .codeSurface()
    }
}

extension View {
    func codeSurface() -> some View {
        background(Palette.code, in: .rect(cornerRadius: Metrics.codeCorner))
            .overlay(RoundedRectangle(cornerRadius: Metrics.codeCorner).strokeBorder(Palette.line))
    }

    func cardSurface() -> some View {
        padding(Metrics.space12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: .rect(cornerRadius: Metrics.cardCorner))
            .overlay(RoundedRectangle(cornerRadius: Metrics.cardCorner).strokeBorder(Palette.line))
    }
}

/// A thin horizontal meter. nil draws the empty track.
struct Meter: View {
    /// 0...100
    let percent: Double?
    var fill = Palette.fill
    var height = Metrics.trackHeight

    var body: some View {
        Capsule()
            .fill(Palette.track)
            .frame(height: height)
            .overlay(alignment: .leading) {
                GeometryReader { area in
                    Capsule().fill(fill)
                        .frame(width: area.size.width * min(max(percent ?? 0, 0), 100) / 100)
                        .motion(value: percent)
                }
            }
            .clipShape(.capsule)
            .accessibilityHidden(true)
    }
}

/// How full the context window is.
struct ContextRing: View {
    /// 0...100
    let percent: Double

    var body: some View {
        Ring(percent: percent, fill: percent >= 85 ? Palette.accent : Palette.fill, size: 11.6, lineWidth: 2.2)
            .frame(width: 12, height: 12)
    }
}

/// A round meter.
struct Ring: View {
    /// 0...100
    let percent: Double
    let fill: Color
    /// Across the outside.
    let size: CGFloat
    let lineWidth: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(Palette.track, lineWidth: lineWidth)
            Circle().trim(from: 0, to: min(max(percent, 0), 100) / 100)
                .stroke(fill, lineWidth: lineWidth)
                .rotationEffect(.degrees(-90))
                .motion(value: percent)
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The bar at the top of every panel screen but the list.
struct PanelHeader<Trailing: View>: View {
    let onBack: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Metrics.space8) {
            Button(action: onBack) { IconLabel(icon: .back, text: "Sessions", size: 12) }
                .buttonStyle(.app(.ghost))
            Spacer()
            trailing
        }
        .padding(EdgeInsets(top: 10, leading: 10, bottom: 8, trailing: 12))
    }
}

/// A whole-panel message: an icon, what happened, and one thing to do.
struct StateCard: View {
    let icon: IconState
    let title: String
    let message: String
    var button: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            Icon(icon, size: 44).foregroundStyle(icon.color)
            Text(title)
                .font(Typography.title)
                .multilineTextAlignment(.center)
                .padding(.top, 14)
            Text(message)
                .font(Typography.body)
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 210)
                .padding(.top, Metrics.space4)
            if let button {
                Button(button, action: action).buttonStyle(.app).padding(.top, Metrics.space16)
            }
        }
        .padding(Metrics.space18)
        .frame(maxWidth: .infinity, minHeight: Metrics.stateHeight)
    }
}

/// Stands in for the list until the sessions have been read.
struct SkeletonList: View {
    private let rows: [(CGFloat, CGFloat)] = [(0.62, 0.40), (0.48, 0.56), (0.70, 0.34), (0.54, 0.46)]

    var body: some View {
        VStack(spacing: 22) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(alignment: .top, spacing: Metrics.space12) {
                    Circle().fill(Palette.skeleton).frame(width: 20, height: 20)
                    VStack(alignment: .leading, spacing: Metrics.space8) {
                        bar(250 * rows[index].0, Palette.skeleton)
                        bar(250 * rows[index].1, Palette.raised)
                    }
                    Spacer(minLength: 0)
                    bar(48, Palette.skeleton)
                }
            }
        }
        .padding(Metrics.space18)
        .frame(minHeight: Metrics.stateHeight, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading sessions")
    }

    private func bar(_ width: CGFloat, _ color: Color) -> some View {
        Capsule().fill(color).frame(width: width, height: 10)
    }
}

/// As tall as its content, up to a limit. Past it, a ScrollView inside gives
/// way, because it is the only part that can shrink.
struct CappedHeight: Layout {
    let maximum: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.first?.sizeThatFits(.init(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: ideal.width, height: min(ideal.height, maximum))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .init(bounds.size))
    }
}
