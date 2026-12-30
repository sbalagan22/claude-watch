import Darwin
import Foundation

/// Puts our hooks back when another tool overwrites settings.json.
///
/// Uninstalling also deletes the installed helper, so a missing helper means
/// the hooks were removed on purpose and must stay removed.
@MainActor
final class HookRepair: BackgroundTask {
    private var watcher: DirectoryWatcher?
    private var fileSource: (any DispatchSourceFileSystemObject)?
    private var modified: Date?
    private var repairs: [Date] = []
    private let installer: @Sendable () -> HookInstaller
    private let onRepair: @MainActor () -> Void
    private let delay: Duration
    private let settings: @MainActor () -> URL

    init(delay: Duration = .seconds(1), settings: @escaping @MainActor () -> URL = { Paths.claudeSettings },
         installer: @escaping @Sendable () -> HookInstaller = { .current() }, onRepair: @escaping @MainActor () -> Void) {
        self.delay = delay
        self.settings = settings
        self.installer = installer
        self.onRepair = onRepair
    }

    func start() {
        guard watcher == nil else { return }
        let watcher = DirectoryWatcher(url: settings().deletingLastPathComponent()) { [weak self] in Task { await self?.check() } }
        self.watcher = watcher
        watcher.start()
        watchFile()
    }

    func stop() {
        watcher?.stop()
        watcher = nil
        fileSource?.cancel()
        fileSource = nil
    }

    /// The folder only reports files that are added or replaced. A tool that
    /// rewrites settings.json in place shows up on the file alone.
    private func watchFile() {
        fileSource?.cancel()
        fileSource = nil
        guard watcher != nil else { return }
        let descriptor = open(settings().resolvingSymlinksInPath().path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename],
                                                               queue: .main)
        source.setEventHandler { [weak self] in Task { await self?.check() } }
        source.setCancelHandler { close(descriptor) }
        fileSource = source
        source.resume()
    }

    /// Claude Code writes in this folder all the time, so everything but a
    /// change to settings.json itself is dismissed at the cost of one `stat`.
    func check(now: Date = Date()) async {
        guard Preferences.shared.repairHooks else { return }
        let file = settings().resolvingSymlinksInPath().path
        let date = (try? FileManager.default.attributesOfItem(atPath: file))?[.modificationDate] as? Date
        guard date != modified else { return }
        modified = date
        // The file may be a new one by now.
        watchFile()
        // Another tool that keeps undoing us wins, instead of both rewriting forever.
        repairs.removeAll { now.timeIntervalSince($0) > 600 }
        guard repairs.count < 3 else { return }

        // Uninstalling rewrites the settings first and deletes the helper after.
        try? await Task.sleep(for: delay)
        let installer = installer
        let didRepair = await Task.detached { Self.repair(installer()) }.value
        if didRepair {
            repairs.append(now)
            onRepair()
        }
    }

    nonisolated static func repair(_ installer: HookInstaller) -> Bool {
        let helper = installer.support.appending(path: HookInstaller.helperName).path
        guard FileManager.default.fileExists(atPath: helper),
              FileManager.default.fileExists(atPath: installer.settings.path) else { return false }
        // Throws on a half-written file; the write that completes it checks again.
        return (try? installer.install()) ?? false
    }
}
