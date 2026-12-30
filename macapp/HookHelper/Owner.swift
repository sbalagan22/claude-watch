import Darwin

/// The Claude Code process this hook belongs to. The app watches its pid, so a
/// session that crashes disappears at once.
struct Owner {
    var pid: pid_t
    var name: String
    var path: String
    var tty: String

    private static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish", "ksh", "tcsh", "csh"]

    /// Walks up from the helper's parent. Claude Code runs hooks through a
    /// shell, so the first ancestor that is not a shell is the answer unless a
    /// recognisable Claude process is found further up.
    static func find() -> Owner {
        var fallback: Owner?
        var pid = getppid()
        for _ in 0..<8 where pid > 1 {
            guard let info = processInfo(pid) else { break }
            let path = executablePath(pid)
            let name = path.split(separator: "/").last.map(String.init) ?? info.name
            let owner = Owner(pid: pid, name: name, path: path, tty: info.tty)

            // The native build is named after its version, inside a claude folder.
            if path.contains("claude") {
                return Owner(pid: pid, name: "claude", path: path, tty: info.tty)
            }
            if name.contains("node") || name.contains("Code Helper") || name.contains("Electron")
                || info.name.contains("claude") {
                return owner
            }
            if fallback == nil, !shells.contains(name) { fallback = owner }
            pid = info.parent
        }
        return fallback ?? Owner(pid: getppid(), name: "", path: "", tty: "")
    }

    private static func processInfo(_ pid: pid_t) -> (parent: pid_t, name: String, tty: String)? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let name = withUnsafeBytes(of: info.kp_proc.p_comm) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        var tty = ""
        if info.kp_eproc.e_tdev != -1, let device = devname(info.kp_eproc.e_tdev, S_IFCHR) {
            tty = String(cString: device)
        }
        return (info.kp_eproc.e_ppid, name, tty == "??" ? "" : tty)
    }

    private static func executablePath(_ pid: pid_t) -> String {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let count = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return count > 0 ? String(decoding: buffer[0..<Int(count)], as: UTF8.self) : ""
    }
}
