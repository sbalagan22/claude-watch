import Darwin
import Foundation

/// Calls back when one of these files grows. The kernel does the waiting, so a
/// list of finished sessions costs nothing.
@MainActor
final class FileWatcher {
    private var sources: [String: any DispatchSourceFileSystemObject] = [:]
    private let onChange: @MainActor () -> Void

    init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
    }

    /// Watch exactly these files.
    func watch(_ paths: Set<String>) {
        for path in sources.keys where !paths.contains(path) {
            sources.removeValue(forKey: path)?.cancel()
        }
        for path in paths where sources[path] == nil {
            let descriptor = open(path, O_EVTONLY | O_CLOEXEC)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.extend, .write], queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.onChange() } }
            source.setCancelHandler { close(descriptor) }
            sources[path] = source
            source.resume()
        }
    }
}
