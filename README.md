<p align="center"><img src="docs/images/banner.png" alt="Worklight: Know when your AI agents are working, even in the background." width="100%"></p>

<h1 align="center">Worklight</h1>

<p align="center">Know when your AI agents are working, even in the background.</p>

A macOS menu bar light that shows when your AI coding agents are working, need you, or are done.

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-lightgrey" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Swift-5.8%2B-orange" alt="Swift">
  <a href="https://ko-fi.com/creekandstream"><img src="https://img.shields.io/badge/support-Ko--fi-lightgrey" alt="Support on Ko-fi"></a>
</p>

Made by [Creek and Stream](https://creekandstream.com/worklight/).

Worklight is a free, open-source macOS menu bar light for local AI coding agents, including Codex, Claude Code, Grok Build, and Antigravity. Click the light to see your sessions, then select a row to open its tool or saved session.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/menu-agents-2x.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/images/menu-agents-2x.png">
    <img src="docs/images/menu-agents-2x.png" alt="Worklight popover with Codex and Antigravity sessions working, Grok Build done, and multi-provider usage bars" width="396">
  </picture>
</p>

<p align="center">
  <img src="docs/images/menubar-states-2x.png" alt="Worklight menu bar states: Working (red), Needs you (orange), Done (blue), Available (lit bulb)" width="320">
</p>

## Features

- **Menu bar status.** The light shows your highest-priority session at a glance. Needs you takes priority over Working, Done, and Available.
- **Active jobs.** The popover shows projects, agent icons, states, and elapsed time while working. Click a job to activate its originating app when available.
- **Usage.** See the remaining allowance and reset times from Codex, Antigravity, Gemini CLI, Grok, Claude, and Muse Code when available. Enable polling per provider in Settings. Gemini CLI shows its own model quota buckets.
- **Settings.** Choose the menu-bar display, opt into job and quota notifications, and adjust sounds, quiet hours, timers, state colors, and how long completed sessions stay visible. Under **Keep Mac awake**, choose **Off** (default), **While agents are working**, or **Always**. The screen can still sleep. In working mode, the Mac stays awake for 60 seconds after the last working session ends.

<p align="center">
  <img src="docs/images/menu-options-2x.png" alt="Worklight Settings Providers tab: connected agents, usage polling, and provider options" width="380">
  &nbsp;
  <img src="docs/images/menu-settings-general-2x.png" alt="Worklight Settings General tab: launch at login, sounds, quiet hours, status colors, and updates" width="380">
</p>

## Supported agents

- **Codex:** Task states are verified for the CLI. Click-through to the Codex desktop app has not been verified live.
- **Grok Build:** Task states are verified from local session events. Approval timing has not been checked live yet.
- **Claude Code:** Task states come from documented hooks and have not been verified live.
- **Antigravity CLI:** Local hooks track model activity, explicit questions, and turn completion. Selecting a row opens Terminal.
- **Grok Bot, Claude Mac app, ChatGPT Mac app:** Each shows as Available while the app is open. The Claude Mac app's local Code hook handling follows its documentation and has not been verified live.

The evidence behind each status is in the [detection notes](NOTES.md).

## Build and run

Requirements: macOS 13 Ventura or later, and Swift 5.8 or later (included with Xcode or the Command Line Tools).

From the repository root, run `scripts/build-app.sh`, then open `out/Worklight.app`.

```sh
scripts/build-app.sh
open out/Worklight.app
```

To run the build and automated checks, run `scripts/proof.sh`. Manual checks are in the [live checklist](LIVE-CHECKLIST.md).

## Connect your agents

Open **Settings → Providers → Connect agents** to connect or disconnect hooks for Codex, Claude Code, Grok Build, or Antigravity. Each row shows its current connection status.

On launch, Worklight automatically moves hooks from the repository checkout to the helper in `~/Library/Application Support/Worklight/`. The hooks keep working if you move or update the app.

Restart affected clients after a connection change. In Codex, review hook trust with `/hooks`.

Codex rollouts and Grok Build session events also work with hooks disabled. Connected hooks report additional events, including approval prompts. Worklight backs up existing configuration before changing it and preserves unrelated settings.

### Developer hook commands

From a checkout, `scripts/hooks.sh` uses the same installer as the menu. It builds the app if the bundled helper is missing. Commands apply to all four providers by default and accept a provider name to target one.

```sh
scripts/hooks.sh install
scripts/hooks.sh status
scripts/hooks.sh remove
scripts/hooks.sh status codex
```

## How it works and privacy

Worklight reads local agent lifecycle events, project folder names (basenames only), and usage counters. It checks which apps are running to show availability. Optional hooks keep a limited history of event receipts on your Mac. Receipts never include prompts, replies, tool arguments, or credentials.

Worklight detects activity on your Mac and sends no telemetry. Choosing **Settings → General → Check for Updates** makes one request to GitHub’s releases API. Enabled usage providers query their existing usage interfaces. Gemini CLI uses its cached OAuth access token for read-only Code Assist quota requests, without refreshing credentials or opening a sign-in window.

## FAQ

**What do the macOS menu bar colors mean?**

Red means Working, orange means Needs you, and blue means Done. When nothing needs you, the menu bar shows the lit bulb icon (monochrome in high-contrast mode). Inside the menu, Available provider and session rows have a green dot by default.

**Does Worklight support Codex, Claude Code, Grok, and Antigravity?**

Worklight reads Codex CLI and Grok Build task events directly and uses documented hooks for Claude Code and Antigravity. Claude Code and Antigravity detection have been tested with fixtures. Grok Bot shows as Available while it is open.

**How do I start Worklight at login?**

Choose **Settings → General → Start at Login**. If macOS asks for approval, allow Worklight in **System Settings → General → Login Items** (called **Login Items & Extensions** on newer macOS versions). Choose **Start at login** again to remove the current registration.

Worklight registers only when you turn the option on. An ad-hoc rebuild can have a new signing identity even at the same path. For local rebuilds, turn the option off in the old build before replacing it. If an older Worklight entry remains in Login Items, remove it before turning the option on again. Signing releases consistently with Developer ID gives macOS a stable identity across updates.

**Where does Codex usage come from?**

Worklight reads the latest usable rate-limit record from your local Codex rollouts. Current windows show the last observed allowance and reset time regardless of the reading’s age. Expired windows show “Reset since last check.” A window missing from the snapshot shows “Not started.” Unavailable providers are omitted from the popover.

## Support

Worklight is free and MIT-licensed. If it saves you time, you can leave an optional $9 one-time tip on [Ko-fi](https://ko-fi.com/creekandstream) or sponsor development on [GitHub Sponsors](https://github.com/sponsors/creekandstream).

## License

[MIT License](LICENSE), copyright 2026 Creek and Stream LLC.

## Trademarks

Codex, ChatGPT, and OpenAI are trademarks of OpenAI. Claude and Anthropic are trademarks of Anthropic. Grok and xAI are trademarks of xAI. Antigravity is a trademark of Google. Icons come from LobeHub Icons (MIT) and are used only to identify each tool. Worklight is not affiliated with or endorsed by any of these companies.
