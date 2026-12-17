<p align="center"><img src="docs/images/banner.png" alt="Worklight: Know when your AI agents are working, even in the background." width="100%"></p>

<h1 align="center">Worklight</h1>

<p align="center">Know when your AI agents are working, even in the background.</p>

A macOS menu bar light that shows when your AI coding agents are working, need you, or are done.

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-lightgrey" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Swift-5.8%2B-orange" alt="Swift">
</p>

Made by [Creek and Stream](https://creekandstream.com/worklight/).

Worklight is a free, open-source macOS menu bar light for local AI coding agents, including Codex, Claude Code, Grok Build, and Gemini CLI. Click the light to see your sessions, then select a row to open its tool or saved session.

<p align="center">
  <img src="docs/images/menu-agents-2x.png" alt="Worklight menu with Codex and Grok Build sessions working and done" width="485">
</p>

<p align="center">
  <img src="docs/images/menubar-states-2x.png" alt="Worklight menu bar states: Working (red), Needs you (orange), Done (blue), Available (lit bulb)" width="320">
</p>

## Features

- **Menu bar status.** The light shows your highest-priority session at a glance. Needs you takes priority over Working, Done, and Available.
- **Session rows.** Each row shows the project, the agent's icon, and its state, with an optional elapsed timer.
- **Codex usage.** See the most recent remaining allowance and reset time for the 5-hour and weekly windows. Current windows show those values regardless of age, and the header shows how long ago the reading was taken. Expired windows show “Reset since last check.”
- **Gemini usage.** See the token count of the last recorded Gemini model response after a turn completes. Worklight reads the count from the local session recording.
- **Options.** Adjust sounds, notifications, quiet hours, timers, state colors, and how long completed sessions stay visible. Under **Keep Mac awake**, choose **Off** (default), **While agents are working**, or **Always**. The screen can still sleep. In working mode, the Mac stays awake for 60 seconds after the last working session ends.

<p align="center">
  <img src="docs/images/menu-options-2x.png" alt="Worklight Options menu: timers, Codex usage, sounds, quiet hours, colors, start at login, and Check for Updates" width="480">
</p>

## Supported agents

- **Codex:** Task states are verified for the CLI. Click-through to the Codex desktop app has not been verified live.
- **Grok Build:** Task states are verified from local session events. Approval timing has not been checked live yet.
- **Claude Code:** Task states come from documented hooks and have not been verified live.
- **Gemini CLI:** Task states come from optional hooks for v0.74.0, verified with fixture payloads. Selecting a row opens Terminal.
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

Open Worklight from the menu bar, choose **Options → Connect agents**, and click **Connect** on the row for Codex, Claude Code, Grok Build, or Gemini CLI. **Not found** means Worklight couldn’t find the CLI or its configuration directory. **Connected** rows offer **Disconnect**.

If a row says **Connected (legacy)**, click **Switch** to move its hooks from the repository checkout to the helper in `~/Library/Application Support/Worklight/`. The hooks keep working if you move or update the app.

Restart affected clients after connecting, switching, or disconnecting. In Codex, review hook trust with `/hooks`.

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

Worklight detects activity on your Mac and sends no telemetry. Choosing **Options → Check for Updates** makes one request to GitHub’s releases API.

## FAQ

**What do the macOS menu bar colors mean?**

Red means Working, orange means Needs you, and blue means Done. When nothing needs you, the menu bar shows the lit bulb icon (monochrome in high-contrast mode). Inside the menu, Available provider and session rows have a green dot by default.

**Does Worklight support Codex, Claude Code, Grok, and Gemini CLI?**

Worklight reads Codex CLI and Grok Build task events directly and uses documented hooks for Claude Code and Gemini CLI. Claude Code and Gemini CLI detection have been tested with fixtures. Grok Bot shows as Available while it is open.

**Where does Codex usage come from?**

Worklight reads the latest usable rate-limit record from your local Codex rollouts. Current windows show the last observed allowance and reset time regardless of the reading’s age. The header shows how long ago the reading was taken. Expired windows show “Reset since last check.” A window missing from the snapshot shows “Not started,” and a read problem shows “—” with the reason in the tooltip.

## License

[MIT License](LICENSE), copyright 2026 Creek and Stream LLC.

## Trademarks

Codex, ChatGPT, and OpenAI are trademarks of OpenAI. Claude and Anthropic are trademarks of Anthropic. Grok and xAI are trademarks of xAI. Gemini is a trademark of Google. Icons come from LobeHub Icons (MIT) and are used only to identify each tool. Worklight is not affiliated with or endorsed by any of these companies.
