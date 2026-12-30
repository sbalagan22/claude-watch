import SwiftUI

enum UpdatePhase: Equatable, Sendable {
    /// No updater is built in yet. Never claims to be up to date.
    case notConnected
    case checking
    case available(version: String, size: String, notes: [String])
    case downloading(done: String, total: String, fraction: Double)
    case ready
    case upToDate
    case failed(String)
}

/// Holds what the update window shows. Sparkle will drive `phase` later.
@MainActor
@Observable
final class AppUpdater: Updating {
    var phase: UpdatePhase = .notConnected
    @ObservationIgnored var onPrimary: (UpdatePhase) -> Void = { _ in }

    func checkForUpdates() {}
    func start() {}
    func stop() {}
}

struct UpdateView: View {
    let context: AppContext

    var body: some View {
        let updater = context.services.updates as? AppUpdater
        UpdateContent(phase: updater?.phase ?? .notConnected, version: BuildInfo.version,
                      primary: { phase in
                          if phase == .notConnected {
                              NSWorkspace.shared.open(URL(string: "https://github.com/sbalagan22/claude-watch/releases/latest")!)
                              context.windows.close(.update)
                          } else {
                              updater?.onPrimary(phase)
                          }
                      },
                      later: { context.windows.close(.update) })
    }
}

struct UpdateContent: View {
    let phase: UpdatePhase
    let version: String
    let primary: (UpdatePhase) -> Void
    let later: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 18) {
                BrandMark(size: 72).frame(height: 62)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 20, weight: .bold)).kerning(-0.4).foregroundStyle(Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    Text(detail).kitSub().fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            .padding(.top, 44)

            if case .available(_, _, let notes) = phase, !notes.isEmpty {
                VStack(alignment: .leading, spacing: 10) { ForEach(notes, id: \.self) { CheckLine(text: $0) } }
                    .padding(.vertical, 14).padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .kitSurface(Palette.card)
                    .padding(.top, 20)
            }
            Meter(percent: (fraction ?? 0) * 100, fill: Palette.accent)
                .opacity(fraction == nil ? 0 : 1)
                .padding(.top, 18)
            HStack(spacing: 8) {
                Spacer()
                Button(action: later) { WindowButtonLabel(phase == .upToDate ? "Close" : "Later") }
                    .windowButton(.ghost).keyboardShortcut(.cancelAction)
                if let button {
                    Button { primary(phase) } label: { WindowButtonLabel(button) }
                        .windowButton(.primary).keyboardShortcut(.defaultAction)
                }
            }
            .padding(.top, 18)
        }
        .padding(.horizontal, 24).padding(.bottom, 22)
        .frame(width: 440)
        .closesWithKeyboard(escape: false)
        .ignoresSafeArea()
    }

    private var title: String {
        switch phase {
        case .notConnected:               "Get new versions on GitHub"
        case .checking:                   "Checking for updates"
        case .available(let version, _, _): "Version \(version) is ready"
        case .downloading:                "Downloading"
        case .ready:                      "Ready to install"
        case .upToDate:                   "You’re up to date"
        case .failed:                     "Couldn’t check for updates"
        }
    }
    private var detail: String {
        switch phase {
        case .notConnected:                   "You have \(version). Claude Watch can’t check by itself yet."
        case .checking:                       "You have \(version)"
        case .available(_, let size, _):      "You have \(version) · \(size)"
        case .downloading(let done, let total, _): "\(done) of \(total)"
        case .ready:                          "Your Claude sessions keep running"
        case .upToDate:                       "Version \(version)"
        case .failed(let reason):             reason
        }
    }
    private var button: String? {
        switch phase {
        case .notConnected:        "Open GitHub"
        case .checking, .downloading, .upToDate: nil
        case .available:           "Download"
        case .ready:               "Restart now"
        case .failed:              "Try again"
        }
    }
    private var fraction: Double? {
        switch phase {
        case .downloading(_, _, let fraction): fraction
        case .ready: 1
        default: nil
        }
    }
}
