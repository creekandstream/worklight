![Worklight app icon](Resources/Brand/worklight-logo-256.png)

# Worklight

Worklight is a macOS menu bar light for local AI coding agents. It shows when a session is working, needs you, or is done. Click the light to see sessions and open the associated tool or saved session.

| Agent | Detection |
| --- | --- |
| Codex | Task states verified for the CLI. Desktop click-through is unverified live. |
| Grok Build | Task states verified from local session events. Live approval timing still needs a check. |
| Claude Code | Task states use documented hooks and are unverified live. |
| Grok Bot, Claude Mac app, ChatGPT Mac app (dot) | App-open presence. Claude desktop local Code hook handling is documented and unverified live. |

See [detection notes](NOTES.md) for the evidence behind each status.

## Build and run

Requires macOS 13 Ventura or later and Swift 5.8 or later, available through Xcode or the Command Line Tools. From the repository root, run:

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

## Privacy

Worklight runs locally with no network calls or telemetry. It reads agent lifecycle events, project basenames, and local usage counters. The hooks store a bounded history of event receipts locally. Receipts exclude prompts, replies, tool arguments, and credentials.

## License

[MIT License](LICENSE), copyright 2026 Creek and Stream LLC.

## Trademarks

Codex and OpenAI are trademarks of OpenAI; Claude and Anthropic are trademarks of Anthropic; Grok and xAI are trademarks of xAI. Icons come from LobeHub Icons (MIT) and are used only to identify each tool. Worklight isn't affiliated with or endorsed by any of them.
