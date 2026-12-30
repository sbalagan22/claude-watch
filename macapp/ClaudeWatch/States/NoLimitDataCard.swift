import SwiftUI

/// Before Claude Code has reported any limits.
struct NoLimitDataCard: View {
    let context: AppContext
    @State private var isChecking = false

    var body: some View {
        StateCard(icon: .idle, title: "No limit data yet",
                  message: "Claude Code reports limits after a reply in a terminal, or when you open /usage. Only some plans have them.",
                  button: isChecking ? "Checking…" : "Check again") {
            context.services.data.refresh()
            isChecking = true
            Task { try? await Task.sleep(for: .seconds(2)); isChecking = false }
        }
    }
}
