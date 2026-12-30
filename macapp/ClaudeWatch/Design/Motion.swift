import SwiftUI

/// Menu bar timing, from the README in `design/claude-watch-assets`.
enum Motion {
    /// Working must hold for at least this long before it may be left, so a
    /// burst of short tool calls does not flicker the icon.
    static let workingDebounce: TimeInterval = 0.8

    /// After a session finishes, done outranks working for this long.
    /// Otherwise a finish is invisible whenever another session is busy.
    static let doneHold: TimeInterval = 4.0

    // MARK: - Panel

    /// State changes, meters, numbers.
    static let quick = Animation.easeOut(duration: 0.2)
    /// Rows moving between groups.
    static let move = Animation.smooth(duration: 0.28)
    /// The panel appearing.
    static let open: TimeInterval = 0.16
}

extension View {
    /// Animates changes of `value`, unless Reduce Motion is on.
    func motion(_ animation: Animation = Motion.quick, value: some Equatable) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }

    /// Rolls the digits when the number changes.
    func counts(_ value: Double) -> some View {
        contentTransition(.numericText(value: value)).motion(value: value)
    }
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    let animation: Animation
    let value: Value
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}
