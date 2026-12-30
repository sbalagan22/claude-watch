import Darwin

/// Offers a permission request to the app and waits for an answer.
///
/// Claude Code shows its own prompt at the same time, so waiting blocks nothing.
/// Every failure returns without printing, which leaves that prompt in charge.
enum PermissionRequest {
    static func handle(_ call: HookCall) {
        alarm(UInt32(HookEvent.permissionTimeout))
        ask(payload: call.payload, socketPath: "\(call.support)/\(PermissionWire.socketName)")
    }

    /// Asks the user something other than "may I". The app offers its choices on
    /// the phone, if there is one, and passes on the chosen ones.
    private static let question = "AskUserQuestion"
    /// The app stays out of this one.
    private static let plan = "ExitPlanMode"

    private static func ask(payload: JSON, socketPath: String) {
        guard let tool = payload["tool_name"]?.string, tool != plan else { return }
        let id = randomID()
        let request = JSON.object([.init(key: "v", value: .number("1")),
                                   .init(key: "id", value: .string(id)),
                                   .init(key: "payload", value: payload)]).text()
        guard request.utf8.count < PermissionWire.maxMessageBytes else { return }

        let fd = PermissionWire.makeSocket()
        guard fd >= 0 else { return }
        defer { close(fd) }
        guard PermissionWire.withAddress(socketPath, { connect(fd, $0, $1) }) == 0,
              PermissionWire.isOwnUser(fd),
              PermissionWire.writeLine(request, to: fd) else { return }

        var buffer: [UInt8] = []
        var deadline = now() + PermissionWire.receiveSeconds
        while let line = readLine(fd, &buffer, until: deadline) {
            // A reply for any other request is ignored.
            guard let reply = JSON.parse(line), reply["id"]?.string == id else { continue }
            if reply["status"]?.string == "received" {
                deadline = now() + PermissionWire.helperWaitSeconds
                continue
            }
            // A question takes answers and nothing else; a permission never does.
            if tool == question {
                if let answers = reply["answers"], answers.members?.isEmpty == false { emit(answers, to: payload["tool_input"]) }
                return
            }
            switch reply["decision"]?.string {
            case "allow": emit(#"{"behavior":"allow"}"#)
            case "deny":  emit(#"{"behavior":"deny","message":"Denied in Claude Watch."}"#)
            default:      break
            }
            return
        }
    }

    /// Claude's question as it was, with the answers added.
    private static func emit(_ answers: JSON, to input: JSON?) {
        guard var input, input.members != nil else { return }
        input["answers"] = answers
        emit(#"{"behavior":"allow","updatedInput":"# + input.text() + "}")
    }

    private static func emit(_ decision: String) {
        let out = #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":"# + decision + "}}"
        _ = PermissionWire.writeLine(out, to: STDOUT_FILENO)
    }

    /// nil at the deadline, on end of file and on error.
    private static func readLine(_ fd: Int32, _ buffer: inout [UInt8], until deadline: Double) -> [UInt8]? {
        while true {
            if let end = buffer.firstIndex(of: 0x0A) {
                let line = Array(buffer[..<end])
                buffer.removeFirst(end + 1)
                return line
            }
            let left = deadline - now()
            guard left > 0, buffer.count < 64 * 1024 else { return nil }
            // Nobody left to read our output means that Claude Code is gone.
            var waiting = [pollfd(fd: fd, events: Int16(POLLIN), revents: 0),
                           pollfd(fd: STDOUT_FILENO, events: Int16(POLLHUP), revents: 0)]
            let ready = poll(&waiting, 2, Int32(left * 1000) + 1)
            if ready < 0, errno == EINTR { continue }
            guard ready > 0, waiting[1].revents & Int16(POLLHUP) == 0 else { return nil }
            var chunk = [UInt8](repeating: 0, count: 1024)
            let count = read(fd, &chunk, chunk.count)
            guard count > 0 else { return nil }
            buffer += chunk[0..<count]
        }
    }

    private static func now() -> Double {
        var time = timespec()
        clock_gettime(CLOCK_MONOTONIC, &time)
        return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
    }

    private static func randomID() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        arc4random_buf(&bytes, bytes.count)
        return bytes.map { String(Int($0) | 0x100, radix: 16).dropFirst() }.joined()
    }
}
