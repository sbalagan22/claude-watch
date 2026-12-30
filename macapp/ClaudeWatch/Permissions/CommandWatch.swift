import Darwin
import Foundation

/// Notices that Claude Code has started an approved command.
///
/// After Yes in the terminal nothing is reported until the command ends, which
/// can take minutes. But Claude Code runs a command as its own child process,
/// as a shell with `eval '<the command>'` in its arguments, and that can be seen
/// at once. If a later version starts commands another way, this finds nothing
/// and the transcript still clears the request in the end.
enum CommandWatch {
    /// `since` leaves out an earlier run of the same command.
    static func isRunning(_ command: String, under pid: pid_t, since: Date) -> Bool {
        guard pid > 1, !command.isEmpty else { return false }
        return children(of: pid).contains { child in
            guard let started = startTime(child), started >= since else { return false }
            return arguments(child).map { runs(command, $0) } ?? false
        }
    }

    /// Whether a shell's arguments run exactly this command, not one that only
    /// contains it.
    static func runs(_ command: String, _ arguments: String) -> Bool {
        let quoted = "'" + command.replacingOccurrences(of: "'", with: #"'"'"'"#) + "'"
        guard let found = arguments.range(of: "eval " + quoted) else { return false }
        return found.upperBound == arguments.endIndex || arguments[found.upperBound].isWhitespace
    }

    private static func children(of pid: pid_t) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 256)
        let count = proc_listchildpids(pid, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return count > 0 ? pids.prefix(Int(count)).filter { $0 > 0 } : []
    }

    private static func startTime(_ pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6)
    }

    /// The arguments, joined by spaces. Only readable for this user's processes.
    private static func arguments(_ pid: pid_t) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return nil }
        // The count, the executable's path, padding, then the arguments and
        // after them the environment, which is not looked at.
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        var rest = bytes[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
        var found: [String] = []
        while found.count < count, let end = rest.firstIndex(of: 0) {
            found.append(String(decoding: rest[rest.startIndex..<end], as: UTF8.self))
            rest = rest[(end + 1)...]
        }
        return found.joined(separator: " ")
    }
}
