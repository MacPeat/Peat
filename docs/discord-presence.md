# Discord game activity on macOS

Discord sharing is off by default. Enable **Share game activity with Discord** in
Settings → General to share tracked Windows game sessions while Discord for Mac is
open. With sharing off, Peat performs no Discord process discovery, starts no
bridge helper, and makes no catalog request. Turning it off clears activity and
stops the helpers without stopping the games. Discord's Activity Privacy settings
also control whether friends see the activity.

* **Basic presence:** Peat uses its existing game sessions, their Steam IDs,
  titles, and executable markers. It resolves the game's Discord application ID from Discord's public
  detection catalog and publishes the game's name and elapsed time through local
  IPC. Steam IDs take precedence over titles; executable names are accepted only
  when unambiguous. No Peat application ID or Discord account token is required.
* **Rich Presence pass-through:** a small Windows helper creates
  `\\.\pipe\discord-ipc-0` through `discord-ipc-9` in each environment with a tracked game session. It
  connects to a native loopback listener authenticated with a per-run random token.
  Peat relays framed messages and replies to Discord's Unix socket, replacing
  Windows PIDs with Peat's macOS PID. Application IDs, assets, details, party
  data, join secrets, subscriptions, and events retain the original game's values.
  This forwards RPC; it does not implement an overlay or launch/join protocol handlers.

A game's own Rich Presence takes priority over basic presence. Basic presence
resumes after the richer connection ends. With multiple games running, Peat
keeps its selected basic activity until that game closes, then picks the newest
recognised game. Games absent from Discord's catalog cannot receive basic presence;
Rich Presence pass-through remains available for those games.

The catalog endpoint (`https://discord.com/api/v10/applications/detectable`) is
public but undocumented and can change. The last valid catalog is cached as
`discord-games.json` in Peat's data directory, refreshed weekly when a game and
Discord are running. Failed requests are retried at most hourly. Game titles,
process arguments, and account tokens are not sent in this request. An unavailable
catalog or Discord client never prevents a game launch.

The bridge starts on a background session worker after a game is running; game
launches and installers never wait for it. It reuses the existing session watcher's
process snapshot to read the game's Wine environment, without an additional process
scan. Discord availability is checked through macOS's running applications. Closing
Discord stops the bridges, and reopening it resumes sharing for active sessions.

Presence follows sessions started through Peat. Games started directly in a
launcher, or left running across a Peat restart, are not discovered separately.
Quitting Peat closes the IPC connections and ends its Windows helpers,
including when Windows programs are left running. The helpers run in `drive_c/windows`, so they count as plumbing for
Peat's idle-prefix and renderer restart rules. No service, LaunchAgent, engine
patch, or replacement Discord DLL is installed.

## Local build and validation

Open `Peat.xcodeproj` and run the **Peat** scheme. Xcode includes the [versioned helper](../Vendor/README.md) at `Contents/Resources/highball-discord-bridge.exe`. Only a rebuild of the Windows tool or the optional probe needs MinGW-w64.

```sh
xcodebuild -project Peat.xcodeproj -scheme Peat -destination 'platform=macOS,arch=arm64' \
  -disableAutomaticPackageResolution -only-testing:PeatTests/DiscordPresenceTests test
```

For the optional Wine test, put [peat-runtimes](https://github.com/MacPeat/peat-runtimes) beside Peat and point the test at an installed engine directory containing `manifest.json`.

```sh
x86_64-w64-mingw32-gcc -O2 -Wall -Wextra -Werror -static -s \
  -o Vendor/Windows/probe.exe ../peat-runtimes/components/windows/discord-bridge/probe.c
TEST_RUNNER_PEAT_DISCORD_SMOKE_ENGINE="/path/to/installed/engine" \
  xcodebuild -project Peat.xcodeproj -scheme Peat -destination 'platform=macOS,arch=arm64' \
  -disableAutomaticPackageResolution \
  -only-testing:PeatTests/DiscordPresenceTests/testWineNamedPipeSmokeWhenRequested test
```

Tests use a fake Discord Unix socket and publish nothing to the user's Discord.
The optional Wine smoke boots a throwaway prefix with an installed engine, exercises
fragmented SDK frames on slots 0 and 9, checks native PID translation and bidirectional
replies, shuts down the bridge, verifies the helper exits, and repeats after restarting it.

To check activity locally, enable sharing in Peat's Settings → General and in
Discord, then start Geometry Dash through Peat. Check that Discord shows
**Playing Geometry Dash** and clears it after quitting the game. Repeat with a game
that has its own Rich Presence and restart Discord while playing. Turn Peat's
sharing switch off during play: activity should clear while the game keeps running.

See the [Discord RPC protocol](https://github.com/discord/discord-rpc/blob/master/documentation/hard-mode.md).
