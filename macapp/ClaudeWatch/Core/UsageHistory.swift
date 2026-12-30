import AppKit

/// What stays in the data folder after an uninstall: the usage history, and
/// the status line reports it is partly made from. Removing the hooks keeps
/// both. They are deleted only when the user says so.
struct UsageHistory {
    static let fileName = "usage.db"
    static let notice = "Your usage history was kept"

    var support: URL

    /// The database, the files SQLite and a repair put beside it, and the reports.
    private var items: [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: support, includingPropertiesForKeys: nil)) ?? []
        return all.filter {
            let name = $0.lastPathComponent
            return name == Self.fileName || name.hasPrefix(Self.fileName + "-")
                || name.hasPrefix(Self.fileName + ".damaged") || name == SupportFolder.statusLine
        }
    }

    var exists: Bool { !items.isEmpty }

    /// Nothing may have the database open: an app that does would go on
    /// writing to the deleted file. Also lets the import be offered again.
    func delete(defaults: UserDefaults = .standard) throws {
        for item in items { try FileManager.default.removeItem(at: item) }
        defaults.removeObject(forKey: "hasImportedUsage")
    }

    /// The last step of `--uninstall-hooks`. `confirm` is nil when nobody can
    /// be asked. Returns what to tell the user, nil when there is no history.
    func afterUninstall(deleteRequested: Bool, appIsRunning: Bool, defaults: UserDefaults = .standard,
                        confirm: (() -> Bool)?) throws -> String? {
        guard exists else { return nil }
        let kept = "\(Self.notice) in \(support.path)."
        if appIsRunning { return "\(kept) To delete it, quit Claude Watch and run this again." }
        guard deleteRequested || confirm?() == true else {
            return confirm == nil ? "\(kept) To delete it too, add --delete-history." : kept
        }
        try delete(defaults: defaults)
        return "Deleted your usage history."
    }

    /// Whether another process of this same copy of the app is running.
    static var appIsRunning: Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains { $0.processIdentifier != getpid() }
    }

    /// Only a clear yes counts.
    static func askInTerminal() -> Bool {
        print("Claude Watch keeps your usage history. Delete it too? This can't be undone. [y/N] ", terminator: "")
        fflush(stdout)
        return ["y", "yes"].contains((readLine() ?? "").trimmingCharacters(in: .whitespaces).lowercased())
    }
}
