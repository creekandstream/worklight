## Queue 7609 · Gemini CLI

Worklight 1.4 tracks Gemini CLI v0.74.0 in the menu and status pills. Fixture payloads cover Working, Needs you, approval resolution, Done, and session exit. The menu shows the last recorded response’s token count when the local session recording supplies it. Gemini’s account quota and reset times require a service request.

From the repository root, run `scripts/hooks.sh install` and restart Gemini CLI. Run `scripts/hooks.sh status` to confirm `gemini installed`. The installer backs up an existing `~/.gemini/settings.json` before adding the Worklight handlers. `scripts/hooks.sh remove` removes the Worklight handlers and preserves later settings edits.

Gemini’s live prompt timing and Terminal click-through remain unverified. Validation uses fixture payloads and a temporary home.


## Queue 10603 · Connect agents

Open the newly built Worklight app, then click the menu bar light and choose **Options → Connect agents**. Click **Switch** on each **Connected (legacy)** row to use the helper in `~/Library/Application Support/Worklight/`. Click **Connect** for any other detected CLI you want to set up. Restart the affected clients and use `/hooks` in Codex to review hook trust.
