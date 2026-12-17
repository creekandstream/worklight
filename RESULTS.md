## Queue 7609 · Gemini CLI

Worklight 1.4 tracks Gemini CLI v0.74.0 in the menu and status pills. Fixture payloads cover Working, Needs you, approval resolution, Done, and session exit. The menu shows the last recorded response’s token count when the local session recording supplies it. Gemini’s account quota and reset times require a service request.

From the repository root, run `scripts/hooks.sh install` and restart Gemini CLI. Run `scripts/hooks.sh status` to confirm `gemini installed`. The installer backs up an existing `~/.gemini/settings.json` before adding the Worklight handlers. `scripts/hooks.sh remove` removes the Worklight handlers and preserves later settings edits.

Gemini’s live prompt timing and Terminal click-through remain unverified. Validation uses fixture payloads and a temporary home.


## Queue 10603 · Connect agents

Open the newly built Worklight app, then click the menu bar light and choose **Options → Connect agents**. Click **Switch** on each **Connected (legacy)** row to use the helper in `~/Library/Application Support/Worklight/`. Click **Connect** for any other detected CLI you want to set up. Restart the affected clients and use `/hooks` in Codex to review hook trust.


## Queue 13979 · Antigravity CLI

Worklight uses the documented Antigravity hooks from a named Worklight group in `~/.gemini/config/hooks.json`. `PreInvocation` marks Working. An `ask_question` tool call marks Needs you, and `PostToolUse` marks Working again. A fully idle `Stop` marks Done, while cancellation and errors clear the row. The receiver uses `agy` process ancestry to identify CLI sessions. Ordinary permission prompts have no documented callback and remain outside this detection. [Antigravity hooks](https://antigravity.google/docs/hooks/)

Open the Worklight menu and choose **Options → Connect agents → Antigravity · Not connected · Connect**. Reopen the menu to see **Antigravity · Connected · Disconnect**. Restart `agy` and use `/hooks` to verify the Worklight group. To remove the integration, click **Disconnect** and restart `agy` again. Worklight backs up existing hook files before editing them and preserves unrelated hooks.

Code changes cover connection setup, receipt parsing, session states, menu presentation, and provider artwork. Tests exercise the menu and installed commands with a fake `agy` and a temporary home. Live turn and prompt timing on an authenticated `agy` session remains unverified.

## Queue 15423 · Connect agents

**Options → Connect agents** shows **Codex**, **Claude Code**, **Grok Build**, and **Antigravity**. Click an agent name to toggle its connection. A checked row is connected. Disabled, unchecked rows show **Not installed** or **Couldn’t update config** in a tooltip.

Worklight migrates repository-based hooks silently at launch. It backs up the original config before replacing the hooks and preserves unrelated settings. Temporary-home checks cover toggle idempotency, successful migration, relaunch, failed helper installation, and malformed config.
