import Darwin

/// One hook event, as every handler receives it.
struct HookCall {
    let event: HookEvent
    let payload: JSON
    /// Checked to be safe as a file name.
    let sessionID: String
    /// The app's data folder. Everything a handler writes goes in here.
    let support: String

    func field(_ key: String) -> String { payload[key]?.string ?? "" }
}

func environment(_ name: String) -> String {
    getenv(name).map { String(cString: $0) } ?? ""
}

enum Support {
    /// The folder this copy was installed in, so a development copy writes to
    /// its own. Run from anywhere else, such as the app bundle, it is the
    /// normal folder in the user's home.
    static func directory() -> String? {
        if let own = ownFolder(), let name = own.split(separator: "/").last, SupportFolder.isOurs(name) { return own }
        var home = environment("HOME")
        if home.isEmpty, let entry = getpwuid(getuid()) { home = String(cString: entry.pointee.pw_dir) }
        return home.isEmpty ? nil : "\(home)/Library/Application Support/\(SupportFolder.name)"
    }

    private static func ownFolder() -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(getpid(), &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let path = String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
        return path.lastIndex(of: "/").map { String(path[..<$0]) }
    }
}
