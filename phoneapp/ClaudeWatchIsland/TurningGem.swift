import SwiftUI

/// The gem, turning while Claude works. iOS runs no animations here, but it does
/// keep timers going. In the Shutter font a timer is a solid block for one second
/// and empty for the next, so it can uncover a picture. Each picture is turned a
/// little further than the last and lies on top of it. The second half of them
/// is uncovered together, and goes away together when the first begins again.
///
/// iOS stores every timer and refuses the whole activity when it gets too big:
/// 1.2 MB still worked and 2 MB didn't. With 16 pictures it is 1 MB.
struct TurningGem: View {
    var size: CGFloat
    /// What is behind it, so that a picture hides the one below.
    var ground: Color
    private static let half = 8
    /// The gem looks the same every quarter turn, so the start follows the end.
    private static let degrees = 270.0

    var body: some View {
        ZStack {
            pictures(0)
            pictures(Self.half).mask { Shutter(offset: 1, size: size) }
        }
        .frame(width: size, height: size)
    }

    private func pictures(_ first: Int) -> some View {
        ZStack {
            picture(first)
            ForEach(first + 1..<first + Self.half, id: \.self) { n in
                picture(n).mask { Shutter(offset: Double(n) / Double(Self.half), size: size) }
            }
        }
    }

    private func picture(_ n: Int) -> some View {
        GemShape().rotation(.degrees(Double(n) / Double(Self.half * 2) * Self.degrees))
            .background(Circle().fill(ground)).frame(width: size, height: size)
    }
}

/// Open for a second, from `offset` seconds into every two.
private struct Shutter: View {
    let offset: Double
    let size: CGFloat

    var body: some View {
        // An even second, so that it stays in step when it is drawn again.
        let even = (Date.now.timeIntervalSinceReferenceDate / 2).rounded(.down) * 2
        let start = Date(timeIntervalSinceReferenceDate: even - 4 + offset)
        // Only the last digit counts; the others lie outside on the left.
        Text(timerInterval: start...start.addingTimeInterval(86_400), countsDown: false)
            .font(.custom("Shutter-Regular", fixedSize: size))
            .multilineTextAlignment(.trailing).lineLimit(1)
            // Room for hours; with fixedSize() iOS puts the digits elsewhere.
            .frame(width: size * 8)
            .frame(width: size, height: size, alignment: .trailing)
            .clipped()
    }
}
