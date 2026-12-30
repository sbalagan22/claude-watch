import Darwin
import Foundation

/// Calls back when a watched process exits. The kernel does the waiting, so
/// there is no timer and a crashed session leaves the list at once.
@MainActor
final class ProcessExitWatcher {
    private var sources: [pid_t: any DispatchSourceProcess] = [:]
    private let onExit: @MainActor () -> Void

    init(onExit: @escaping @MainActor () -> Void) {
        self.onExit = onExit
    }

    /// Watch exactly these processes.
    func watch(_ pids: Set<pid_t>) {
        for pid in sources.keys where !pids.contains(pid) {
            sources.removeValue(forKey: pid)?.cancel()
        }
        for pid in pids where pid > 0 && sources[pid] == nil {
            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.exited(pid) }
            }
            sources[pid] = source
            source.resume()
            // It may have gone before the source was listening.
            if !ProcessLiveness().isAlive(pid) {
                Task { [weak self] in self?.exited(pid) }
            }
        }
    }

    private func exited(_ pid: pid_t) {
        guard let source = sources.removeValue(forKey: pid) else { return }
        source.cancel()
        onExit()
    }
}
