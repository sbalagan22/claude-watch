import Foundation

/// Which copy of the app this is.
///
/// `make run SUFFIX=x` builds a development copy with its own bundle ID, name,
/// data folder and socket. It never touches the real `~/.claude`: see
/// `Paths.claudeConfigDirectory` and `HookInstaller.install`.
enum BuildInfo {
    /// "" for the app people install, "-x" for a development copy.
    static let suffix = info("CWSuffix")
    static var isDevelopment: Bool { !suffix.isEmpty }
    static let name = info("CFBundleName")
    static let version = info("CFBundleShortVersionString")

    private static func info(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
    }
}
