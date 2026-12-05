# Worklight

Worklight is a native macOS menu bar app for Creek and Stream. It shows which agent needs an approval, the project it belongs to, and a way back to the session. Private until released. MIT licensed, copyright Creek and Stream LLC, 2026.

## Build

On an Intel Mac running Ventura 13 or later with Swift 5.8, run from the repository root.

```sh
scripts/build-app.sh
```

The script uses SwiftPM when the selected developer tools expose a macOS SDK platform. The Swift 5.8.1 Command Line Tools on the target Mac lack that platform. On that installation the script compiles the same sources with the installed Swift compiler and SDK. Both paths use two build jobs and create an ad-hoc signed, menu-bar-only app. With the full developer tools selected, the package commands follow.

```sh
swift build -c release -j 2
swift test -j 2
```

## Run

The built bundle is `out/Worklight.app`.

```sh
open "out/Worklight.app"
```

Click the light for sessions, Codex usage and Options. Approval requests come first. A CLI row opens saved history in Terminal and may request permission to control Terminal. A Codex desktop thread uses its deep link when identifiable. A row labeled “Open” activates the named app. Resuming saved history can open another client. Focusing the terminal already displaying a prompt needs live verification.

Options includes the recent-Done interval, state timers, usage, colors, animation, sounds, quiet hours, mute and login at startup. Equal quiet-hour endpoints silence alerts all day. Notifications depend on macOS permission. Codex usage shows the last locally observed percentage remaining and expires each window at its reset time.

## Hooks

Rollouts and Grok Build event files work without installing hooks. For live approval receipts, run these commands.

```sh
"scripts/hooks.sh" install
scripts/hooks.sh status
scripts/hooks.sh remove
```

Install merges passive command hooks into `~/.codex/hooks.json`, `~/.claude/settings.json` (shared by local desktop Code sessions) and `~/.grok/hooks/worklight.json`. Each existing configuration gets a private timestamped sibling backup before installation. Removal restores original bytes when the remaining settings match the original, retains unrelated edits, and deletes an empty configuration created by the installer. Keep the repository at its installed path until removing the hooks. Restart clients and review hook trust in the affected client. Grok Bot and dot use process presence.

## Simulation and proof

```sh
out/Worklight.app/Contents/MacOS/Worklight --simulate Fixtures/approval.json
scripts/proof.sh
```

The scenario runs without AppKit windows, notifications, agent calls or real session data. Its JSON includes the menu title, ordered rows, timers, click targets and alerts. The proof also exercises on-disk adapters and installs hooks under a temporary home. It prints each check and exits nonzero for any failed check, including an unavailable SwiftPM platform or an unavailable idle CPU sample. The CPU check requires a logged-in GUI session and permission to sample processes with `ps`. See [the live checklist](LIVE-CHECKLIST.md) for the hands-on checks.

## Privacy

Worklight operates locally. It reads structural lifecycle fields, project basenames and local usage counters. It has no account, analytics or update service. Preferences are stored in UserDefaults. Installed hooks keep a private bounded history per session under `~/Library/Caches/Worklight/hooks`. Receipts contain event type, project basename, identifiers, timestamps and structural ownership/background flags. Old receipts are pruned on subsequent hook activity. Prompt text, replies, tool arguments and credentials are excluded. Agent configuration backups stay beside the originals. See [detection evidence and coverage](NOTES.md).
