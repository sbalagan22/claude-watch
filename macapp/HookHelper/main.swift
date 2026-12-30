// claude-watch-hook: tells the app what a Claude Code session is doing.
//
// Claude Code runs this on hook events with the event name as the argument and
// the payload on stdin. Each event goes to its own handler in `Handlers`.
//
// It must exit 0 whatever happens. A Stop hook that exits 2 stops Claude from
// stopping, and a failing UserPromptSubmit hook can discard the user's prompt.
// So even a crash or a hang here ends in exit status 0, with nothing printed.

import Darwin

let argument = CommandLine.arguments.dropFirst().first ?? ""

// The status line has other rules: it prints, and it passes on the exit status
// of the command it wraps.
if argument == StatusLine.argument { StatusLine.run() }

for signalNumber in [SIGTERM, SIGHUP, SIGINT, SIGALRM, SIGTRAP, SIGILL, SIGABRT, SIGSEGV, SIGBUS, SIGFPE] {
    signal(signalNumber) { _ in _exit(0) }
}
signal(SIGPIPE, SIG_IGN)
alarm(2)

func handle(_ event: HookEvent) {
    guard isatty(STDIN_FILENO) == 0,
          let payload = JSON.parse(Files.read(descriptor: STDIN_FILENO)),
          let id = payload["session_id"]?.string, Files.isSafeName(id),
          let support = Support.directory() else { return }
    let call = HookCall(event: event, payload: payload, sessionID: id, support: support)

    // First, so the app already shows the state when a handler goes on longer.
    SessionState.handle(call)

    switch event {
    case .permissionRequest: PermissionRequest.handle(call)
    case .sessionStart, .userPromptSubmit, .preToolUse, .postToolUse, .notification, .stop, .stopFailure,
         .sessionEnd, .interrupt: break
    }
}

if let event = HookEvent(rawValue: argument) { handle(event) }
exit(0)
