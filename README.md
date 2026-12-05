<p align="center"><img src="docs/images/banner.png" alt="Worklight" width="100%"></p>

<h1 align="center">Worklight</h1>

<p align="center">Know when your AI coding agents need you</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-lightgrey" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Swift-5.8%2B-orange" alt="Swift">
</p>

Made by [Creek and Stream](https://creekandstream.com/worklight/).

Worklight is a macOS menu bar light for local AI coding agents. Click the light to see sessions, then select a row to open the associated tool or saved session.

<p align="center">
  <img src="docs/images/menu-dark-2x.png" alt="Worklight menu in dark mode" width="320">
  <img src="docs/images/menu-light-2x.png" alt="Worklight menu in light mode" width="320">
</p>

<p align="center">
  <img src="docs/images/menubar-states-2x.png" alt="Working red, Needs you orange, Done blue, Available green" width="320">
</p>

## Features

- **Menu bar status.** See the highest-priority session at a glance. Needs you takes priority over Working, Done, and Available.
- **Session rows.** Each row shows the project, agent icon, and state, with an optional elapsed timer.
- **Codex usage.** See the last observed remaining allowance and reset time for the 5-hour and weekly windows while each reading is current.
- **Options.** Adjust sounds, notifications, quiet hours, timers, state colors, and how long completed sessions stay visible.

## Supported agents

| Agent | Detection |
| --- | --- |
| Codex | Task states verified for the CLI. Desktop click-through is unverified live. |
| Grok Build | Task states verified from local session events. Live approval timing still needs a check. |
| Claude Code | Task states use documented hooks and are unverified live. |
| Grok Bot, Claude Mac app, ChatGPT Mac app | App-open presence shows as Available. Claude Mac app local Code hook handling is documented and unverified live. |

See the [detection notes](NOTES.md) for the evidence behind each status.

## Build and run

Requires macOS 13 Ventura or later and Swift 5.8 or later, available through Xcode or the Command Line Tools. From the repository root, run

```sh
scripts/build-app.sh
open out/Worklight.app
```

Run `scripts/proof.sh` for the build and automated checks. See the [live checklist](LIVE-CHECKLIST.md) for manual checks.

## Optional hooks

Codex rollouts and Grok Build session events work without hooks. Install hooks to let supported clients write local event receipts, including approval prompts.

```sh
scripts/hooks.sh install
scripts/hooks.sh status
scripts/hooks.sh remove
```

The installer backs up existing configuration files before adding Worklight handlers to `~/.codex/hooks.json`, `~/.claude/settings.json`, and `~/.grok/hooks/worklight.json`. Removal removes those handlers and preserves unrelated settings. Restart the affected clients after installation or removal, and review hook trust after installation. Keep the repository at the installed path until you remove the hooks.

## How it works and privacy

Worklight reads local agent lifecycle events, project basenames, and usage counters. It checks for running apps to show availability. Optional hooks store a bounded history of event receipts locally. Receipts exclude prompts, replies, tool arguments, and credentials. Worklight runs locally with no network calls or telemetry.

## FAQ

**What do the macOS menu bar colors mean?** Red means Working, orange means Needs you, blue means Done, and green means Available. The idle lamp uses the uncolored system appearance when no agent app is open and no session state is visible.

**Does Worklight support Codex, Claude Code, and Grok?** Yes. Worklight reads Codex CLI and Grok Build task events and uses documented hooks for Claude Code. Claude Code detection still needs live verification. Grok Bot appears as Available when open.

**Where does Codex usage come from?** Worklight reads the latest usable rate-limit record from local Codex rollouts. Each window expires at its reset time until a fresh record appears.

## License

[MIT License](LICENSE), copyright 2026 Creek and Stream LLC.

## Trademarks

Codex and OpenAI are trademarks of OpenAI; Claude and Anthropic are trademarks of Anthropic; Grok and xAI are trademarks of xAI. Icons come from LobeHub Icons (MIT) and are used only to identify each tool. Worklight isn't affiliated with or endorsed by any of them.
