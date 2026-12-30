# Claude Watch for iPhone

Reads, answers and talks to the Claude Code sessions open on your Mac. The two
apps talk directly, on the same Wi-Fi or over Tailscale. There is no server.

## Put it on your iPhone

1. On the Mac, build and open this version of Claude Watch, and let it update
   its hooks. A session can get messages after its next step, or once restarted.
2. Connect the iPhone by cable and trust the Mac. On the iPhone, turn on
   Settings › Privacy & Security › Developer Mode.
3. In Xcode › Settings › Accounts, sign in with your Apple Account; a free one
   will do. Then make `phoneapp/Local.xcconfig` (not in git) with your team ID and
   an app ID of your own, because Apple gives each one to a single team:

   ```
   DEVELOPMENT_TEAM = ABCDE12345
   PHONE_BUNDLE_ID = com.yourname.claudewatch.phone
   ```
4. Run `make generate`, open `ClaudeWatch.xcodeproj`, choose the scheme
   `ClaudeWatchPhone` and your iPhone, and press Run.
5. The first time, trust yourself on the iPhone under Settings › General ›
   VPN & Device Management.
6. On the Mac: Settings › iPhone, turn on iPhone access. On the iPhone, tap your
   Mac and compare the codes. Without Bluetooth, click Pair on the Mac and scan.

With a free Apple account the app stops opening after 7 days. Press Run again;
the pairing stays.

## Alerts

After you leave the app, the Mac wakes it over Bluetooth, so alerts come while
the two are near each other. They don't after the app is swiped away or the
iPhone restarts, until it is opened again.

The Dynamic Island and the lock screen show the session that matters most, and
the same wake-ups keep them current. iOS lets this begin only while the app is
open and ends it after 8 hours; opening the app begins it again.

Real push would take:

- a paid Apple Developer account, for the push entitlement and an APNs key
- a small relay that holds that key and forwards alerts from the Mac, because
  the key can't ship inside the Mac app
- a device token sent to the Mac after pairing, and an alert encrypted with the
  phone's own key that a notification extension opens, so the relay reads nothing

Its place is `AlertDelivery` in `ClaudeWatchPhone/Core/Alerts.swift`.

## Where things are

- `shared/WatchLink` has the messages, the pairing and the connection, for both apps
- `macapp/ClaudeWatch/Phone` is the Mac's side
- `ClaudeWatchPhone/Core` is storage, connection, alerts and speech; `Views` the screens
- `ClaudeWatchIsland` is the Dynamic Island and the lock screen; `Shared` is what it has in common with the app
