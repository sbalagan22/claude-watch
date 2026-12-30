import SwiftUI

/// The gem, as in the menu bar.
struct GemShape: Shape {
    func path(in box: CGRect) -> Path {
        let k = min(box.width, box.height) / 36
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: box.midX + (x - 18) * k, y: box.midY + (y - 18) * k) }
        var path = Path()
        path.move(to: p(18, 3))
        path.addCurve(to: p(33, 18), control1: p(19.6, 11), control2: p(25, 16.4))
        path.addCurve(to: p(18, 33), control1: p(25, 19.6), control2: p(19.6, 25))
        path.addCurve(to: p(3, 18), control1: p(16.4, 25), control2: p(11, 19.6))
        path.addCurve(to: p(18, 3), control1: p(11, 16.4), control2: p(16.4, 11))
        return path
    }
}
