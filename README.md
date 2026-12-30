<div align="center">

<img src=".github/assets/icon.png" width="120" alt="Claude Watch" />

# Claude Watch

**Is Claude done yet? Now you always know.**

Claude Watch puts every Claude Code session in your macOS menu bar — working, waiting on you, done, or failed — so you never have to alt-tab to check again.

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple&logoColor=white)](#requirements)
[![Universal](https://img.shields.io/badge/Universal-Apple%20Silicon%20%26%20Intel-blue)](#requirements)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Free & Open Source](https://img.shields.io/badge/Free-Open%20Source-D97757)](#)
[![GitHub Stars](https://img.shields.io/github/stars/sbalagan22/claude-watch?style=social)](https://github.com/sbalagan22/claude-watch/stargazers)

**[⬇ Download the latest .dmg](https://github.com/sbalagan22/claude-watch/releases/latest)** · [Website](https://claude-watch-site.vercel.app) · [Changelog](https://claude-watch-site.vercel.app/changelog)

</div>

---

### ⭐ If Claude Watch saves you an alt-tab, consider starring the repo

It's free and always will be — a star is the only "thank you" this project asks for, and it's the main way other Claude Code users find it.

---

## Why

Claude Code runs in your terminal or your IDE. It can take seconds or minutes to finish a turn, and it sometimes stops to ask you something. Without Claude Watch, the only way to know is to keep switching back to check — or wait for a sound that might be muted, in a window that might be buried under six others.

Claude Watch answers one question, always visible, at a glance: **is Claude done yet?**

## What it looks like

<div align="center">
<img src=".github/assets/panel.png" width="400" alt="Claude Watch panel listing active Claude Code sessions" />
</div>

Click the menu bar icon for the full picture: every Claude Code session, by chat name and project folder, with its live state. Click a row and it jumps straight to that exact terminal tab or IDE window — however many you have open.

## Six states, one glyph

| State | What it means |
|---|---|
| **Idle** | Nothing running. The mark sits still, in the bar's own colour. |
| **Working** | A turn is in progress. The mark turns, a quarter every couple of seconds. |
| **Needs you** | A permission prompt or a question is waiting. Orange, breathing, until you answer. |
| **Done** | A turn finished while you were elsewhere. It pulses orange, hard, until you look. |
| **Failed** | A turn ended on an error. Red, one spike broken, and it does not move. |
| **Limit reached** | Your 5 hour or weekly limit is used up. Shows when Claude is back. |

You learn the whole interface in about a minute.

## Features

- 🟠 **Live menu bar status** for every running Claude Code session, animated with almost no CPU cost.
- 📋 **One panel, every session** — chat name, project folder, elapsed time, and whether it's in a terminal or an IDE.
- ✅ **Allow or deny from the menu bar.** See the full command or diff first; risky ones need a second click. The prompt in your terminal keeps working too.
- ☕️ **Keeps your screen on** while Claude works, and for 1 to 60 minutes after. Closing the lid still sleeps it.
- 📈 **Cost, context and limits** per session, with history by day, week and month. Cost is always an estimate.
- 🖱️ **Click to jump** straight to the exact tab, pane, or window: Terminal, iTerm2, Ghostty, kitty, WezTerm, tmux, and IDE windows by title.
- 🔔 **Optional sounds and notifications**, global shortcuts, and optional status text beside the glyph.
- ⚡ **Driven by events, not timers.** Claude Code's own hooks tell the app what changed. Nothing runs on a timer unless something is animating or a turn is in progress.
- 📱 **On your iPhone too** (preview): see your sessions, chat, and answer requests. Off until you turn it on.
- 🔒 **No account, no telemetry, no server.** The app itself never goes online; with iPhone access on, it talks to your own iPhone directly and encrypted. To keep your limits current it has Claude Code look them up with its own login; a switch in Settings turns that off. Everything stays in `~/Library/Application Support/claude_watch/`. Session state is deleted when a session ends; usage history is kept until you delete it.
- 🧩 **Self-installing hooks.** On first launch it merges its handlers into your existing Claude Code settings — nothing is overwritten, and it's fully reversible.
- ♿ **Reduce Motion aware.** Every animated state has a designed static frame.
- 💻 **Universal binary.** Apple silicon and Intel, macOS 14 (Sonoma) or later.

## On your iPhone (preview)

<div align="center">
<img src=".github/assets/iphone.png" width="260" alt="Claude Watch on an iPhone, listing sessions that need an answer" />
</div>

- Every session, live, with its chat. Type or dictate the next message.
- Answer permission requests. Risky ones ask for Face ID.
- The session that matters most in the Dynamic Island and on the lock screen.
- Alerts with their own sounds, over Bluetooth while the iPhone is near your Mac.

It is not on the App Store: you build it with Xcode and a free Apple Account, for iOS 26 or later. It needs Claude Watch 2.0 or later on the Mac.

### Let Claude Code install it

You need a Mac with Xcode 26 or later from the App Store, opened once, and a cable for the iPhone. In a terminal:

```sh
git clone https://github.com/sbalagan22/claude-watch.git
cd claude-watch
claude
```

Then paste this:

```text
Install Claude Watch from this repo: the Mac app on this Mac and the iPhone app on
my iPhone. Read README.md and phoneapp/README.md first. Do everything you can
yourself. When something needs me, tell me exactly where to click, one step at a
time, and wait until I say it is done. Never ask me for a password.

1. Check that Xcode 26 or later is installed and selected, and that XcodeGen is
   there. If XcodeGen is missing, ask me before you install it with Homebrew.
2. Run `make build`. Quit Claude Watch if it is running, and copy
   build/Build/Products/Release/ClaudeWatch.app to "/Applications/Claude Watch.app".
   If there is an older one, move it to a backup folder first. Then open the new one
   and have me finish its setup.
3. Have me sign in with my Apple Account in Xcode > Settings > Accounts (a free one
   is fine) and create an Apple Development certificate under Manage Certificates.
4. Have me connect my iPhone by cable, unlock it, trust this Mac, and turn on
   Settings > Privacy & Security > Developer Mode, which restarts the iPhone.
5. Create phoneapp/Local.xcconfig with DEVELOPMENT_TEAM set to my team ID and
   PHONE_BUNDLE_ID set to an ID only I would use, such as
   com.<my name>.claudewatch.phone. The team ID is the OU in my Apple Development
   certificate, not the code in brackets in its name. Don't commit this file.
6. Run `make generate`. Build the scheme ClaudeWatchPhone for my iPhone with
   xcodebuild and -allowProvisioningUpdates, then install it with
   `xcrun devicectl device install app`.
7. Have me trust the developer on the iPhone under Settings > General >
   VPN & Device Management, then open the app and allow what it asks for.
8. Have me click the Claude Watch icon in the Mac's menu bar, open Settings > iPhone
   and turn on iPhone access. On the iPhone I then tap my Mac and check that both
   show the same code.

At the end, remind me that with a free Apple Account the iPhone app stops opening
after 7 days, and that repeating step 6 brings it back with the pairing intact.
```

To do it by hand instead, follow [`phoneapp/README.md`](phoneapp/README.md).

## Install

**[Download the latest release →](https://github.com/sbalagan22/claude-watch/releases/latest)**

1. Open the `.dmg` and drag **Claude Watch** to Applications.
2. Launch it. Apple has not checked this app, so macOS stops it the first time: open System Settings › Privacy & Security, scroll down and click **Open Anyway**.
3. On first run it installs its Claude Code hooks for you, merging into your existing settings — nothing is overwritten.
4. Run Claude Code as usual. The menu bar icon comes alive on the next session event.

To update from an older version, quit it and replace it in Applications.

### Build from source

Requires [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
git clone https://github.com/sbalagan22/claude-watch.git
cd claude-watch
make build          # release build, universal
make run SUFFIX=dev # build and launch a separate copy for development
make install-hooks  # add the hooks to Claude Code's settings.json
```

Other useful targets:

```sh
make test            # all tests of the Mac app
swift test --package-path shared/WatchLink   # the link to the iPhone
make uninstall-hooks # remove only Claude Watch's own hooks; asks before deleting usage history
make idle-cpu        # measure idle CPU of a running instance
make previews        # draw the screens to build/previews
```

If you use `CLAUDE_CONFIG_DIR`, run `make install-hooks` from a shell where it is set. An app opened from Finder cannot see your shell's variables, so this is how it learns the folder.

A copy built with `SUFFIX` has its own data and its own Claude Code settings, so it never touches the app you use. Use up to 12 lowercase letters or digits. To watch a real session with it:

```sh
make install-hooks SUFFIX=dev
CLAUDE_CONFIG_DIR="$HOME/Library/Application Support/claude_watch-dev/claude-config" claude
make remove SUFFIX=dev   # quit the copy and delete everything it made
```

Tests use a throwaway home folder and preferences of their own.

The `.xcodeproj` is generated from `project.yml` and is not checked in.

## Requirements

- macOS 14 Sonoma or later
- Apple silicon or Intel
- [Claude Code](https://claude.com/claude-code) installed

## How it works

Claude Code runs hooks when something happens in a session. Claude Watch adds a few to Claude Code's `settings.json` (in `~/.claude`, or `CLAUDE_CONFIG_DIR` if set) and copies a small helper, `claude-watch-hook`, into `~/Library/Application Support/claude_watch/`.

Each hook runs the helper with the event name. It reads the event from stdin and writes one file per session into `.../claude_watch/sessions/<session_id>.json`. The app watches that folder and shows what it finds. A call takes 4 to 7 ms.

For a permission request the helper also asks the app over a private socket and waits. If the app is closed, slow or gone, it says nothing and Claude Code's own prompt decides. Tools, subagents and usage are read from Claude Code's transcripts, and limits through its status line; a status line you already have keeps showing.

| Event | State |
|---|---|
| `SessionStart` | idle (unchanged after a compaction) |
| `UserPromptSubmit` | working |
| `PermissionRequest`, or a question from Claude | needs you |
| `Notification` | needs you for a prompt; an idle reminder never disturbs a finished session |
| `Stop` | done, or still working while background agents run |
| `StopFailure` | failed, with the reason kept |
| `Interrupt` | idle (Claude Code 2.1.335 or later) |
| `SessionEnd` | entry removed |

Entries are created lazily on **any** event, not only on `SessionStart`, so a session that was already running when you installed the hooks appears on its next event.

### Safety

The helper runs inside Claude Code's hooks, so:

1. **It exits 0 on every path**, even if it crashes, hangs or has been deleted. Some hooks can block Claude or discard your prompt when they fail.
2. **Hooks are `async`** wherever Claude Code allows it, so Claude does not wait for them.
3. **The installer only touches its own hooks.** Yours keep their place and order, settings are backed up before a change, and a settings file that does not parse is left alone. Uninstalling puts the file back as it was.

### Sessions that end without saying so

The helper records the process id of Claude Code, and macOS tells the app when that process exits, so a crashed session disappears at once.

Before 2.1.335, Claude Code had no hook for pressing Esc. For those versions, and while a session is waiting for you, the app checks that session's transcript once a second. At other times it does not.

### Energy

With one session working, the app uses about 0.3% CPU; idle, about 0.1% or less. A second display costs more, because macOS copies the whole icon to its menu bar for each frame there. Animation stops under Reduce Motion, when the display sleeps, when the menu bar is hidden, and on low battery.

## Layout

```
macapp/ClaudeWatch/
  App/        start-up and sounds
  Services/   what the screens need, and who provides it
  Windows/    opens and frees windows
  Components/ buttons, meters and other shared parts
  Core/       sessions, hooks installer, file watching, jump to terminal
  MenuBar/    status item, icon, energy rules
  Panel/      the panel
  Permissions/ requests: the socket, risk rules and review screen
  Usage/      cost, tokens, limits and history
  Detail/     one session
  Settings/, Onboarding/, Update/, Notifications/, Shortcuts/, States/
  Design/     colours, type, sizes and timing
  Models/     sessions, limits, usage and alerts
macapp/HookHelper/  the helper Claude Code runs
macapp/Shared/      code used by both
phoneapp/     the iPhone app, its Dynamic Island and lock screen card
shared/WatchLink/   how the Mac and the iPhone find, pair with and talk to each other
tests/        tests, with hook payloads from the Claude Code docs
```

The rest of the repo: `design/` (icons, sounds and frames), `docs/` and `scripts/`. The website is in [claude-watch-site](https://github.com/sbalagan22/claude-watch-site).

`docs/DECISIONS.md` records the choices made along the way and why.

## Contributing

Issues and pull requests are welcome. If you're proposing a larger change, open an issue first so we can talk through the approach — `docs/DECISIONS.md` has the reasoning behind most of the existing design choices and is worth a skim.

```sh
make test   # run before opening a PR
```

## License

[MIT](LICENSE) — do what you want with it.

---

<div align="center">

Not affiliated with Anthropic. Claude and Claude Code are trademarks of Anthropic, PBC.

If Claude Watch is useful, **[⭐ star it on GitHub](https://github.com/sbalagan22/claude-watch)** — it genuinely helps.

</div>
