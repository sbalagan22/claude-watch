import SwiftUI

/// "Generate client stopped", for the only session there is.
struct SessionFailedCard: View {
    let context: AppContext
    let session: Session

    var body: some View {
        StateCard(icon: .failed, title: "\(session.displayName) stopped", message: Self.message(session),
                  button: "Jump to terminal") { context.jump(to: session) }
    }

    static func message(_ session: Session) -> String {
        Format.failure(session.errorType)
            + (session.lastTurnDuration.map { " after \(Format.duration($0))." } ?? ".")
    }
}
