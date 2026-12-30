import Foundation

/// Sizes, spacing and timing shared by more than one screen. The design gives
/// no spacing scale; these are the values its frames use.
enum Metrics {
    // Spacing
    static let space2: CGFloat = 2
    static let space3: CGFloat = 3
    static let space4: CGFloat = 4
    static let space6: CGFloat = 6
    static let space8: CGFloat = 8
    static let space10: CGFloat = 10
    static let space12: CGFloat = 12
    static let space16: CGFloat = 16
    static let space18: CGFloat = 18

    // Corners
    static let buttonCorner: CGFloat = 7
    static let fieldCorner: CGFloat = 8
    static let codeCorner: CGFloat = 9
    static let cardCorner: CGFloat = 11
    static let panelCorner: CGFloat = 14

    static let hairline: CGFloat = 1

    // Panel
    static let panelWidth: CGFloat = 440
    /// The text of a request in the list. A command wider than this is never
    /// offered Allow there, so it must not be more than a row has room for:
    /// the panel less the margins of list, row and code box, and the indent.
    static let commandWidth: CGFloat = 320
    static let commandRoom = panelWidth - 2 * space10 - 2 * space12 - (rowGemSize + space12) - 2 * space10
    static let panelMaxHeight: CGFloat = 860
    /// Between the menu bar and the panel.
    static let panelGap: CGFloat = 6
    /// The least distance between the panel and the edge of the screen.
    static let screenMargin: CGFloat = 8
    /// The list's area when it shows a message instead of rows.
    static let stateHeight: CGFloat = 244

    // Controls
    static let buttonHeight: CGFloat = 28
    static let bigButtonHeight: CGFloat = 36
    static let iconButtonSize: CGFloat = 32
    static let trackHeight: CGFloat = 5

    // Icons
    static let statusIconSize: CGFloat = 18
    static let rowIconSize: CGFloat = 20
    /// The gem of a session, beside its three lines.
    static let rowGemSize: CGFloat = 36
    /// The first two lines of a session, which its time spans.
    static let rowHeadHeight: CGFloat = 36
    static let smallIconSize: CGFloat = 14
    static let iconSize: CGFloat = 16

    // Motion
    static let springResponse: Double = 0.34
    static let springDamping: Double = 0.82

    // Liveness
    /// How often watched transcripts are checked. See `TranscriptMonitor`.
    static let transcriptPollInterval: TimeInterval = 1.0
    static let transcriptTailBytes: Int = 32 * 1024
    /// Backstop for a recycled PID: no event for this long AND no live process.
    static let staleThreshold: TimeInterval = 60 * 60 * 6
    /// Coalescing window for a burst of hook writes.
    static let debounceInterval: TimeInterval = 0.120

    // Energy
    /// Below this battery fraction on battery power, animation suspends.
    static let lowBatteryThreshold: Double = 0.20
}
