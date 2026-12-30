import Foundation
import Observation
@testable import ClaudeWatch

// Services that do nothing, for tests about something else.

@Observable
final class NoSessionData: SessionDataSource {
    var limits: Limits? { nil }
    var tokensToday: Int? { nil }
    var costToday: Double? { nil }
    func metrics(for sessionID: String) -> SessionMetrics? { nil }
    func detail(for sessionID: String) -> SessionDetail? { nil }
    func refresh() {}
    func start() {}
    func stop() {}
    func sessionsChanged(_ sessions: [Session]) {}
}

@Observable
final class NoUsage: UsageSource {
    func report(_ range: UsageRange) -> UsageReport? { nil }
    var importState: UsageImportState { .notStarted }
    func startImport() {}
    func cancelImport() {}
    func deleteHistory() async throws {}
    func start() {}
    func stop() {}
}

@Observable
final class NoAlerts: AlertPresenting {
    func present(_ alerts: [Alert]) {}
    func remind(at date: Date) async -> Bool { false }
    func start() {}
    func stop() {}
}

@Observable
final class NoUpdates: Updating {
    func checkForUpdates() {}
    func start() {}
    func stop() {}
}

final class NoShortcuts: ShortcutRegistering {
    func start(perform: @escaping @MainActor (ShortcutAction) -> Void) {}
    func stop() {}
}

/// Says which processes are alive.
struct FixedLiveness: LivenessChecking {
    let alive: Set<pid_t>
    func isAlive(_ pid: pid_t) -> Bool { alive.contains(pid) }
}
