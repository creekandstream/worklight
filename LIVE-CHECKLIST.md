# Worklight live checks for Matthew

- [ ] Open the signed app in a logged-in session, allow notifications, and confirm the menu bar light appears.
- [ ] Icon visible by eye on both displays, idle, app-open and working; then with High-contrast icon on.
- [ ] Run `scripts/hooks.sh install` and record each printed backup name and verify `scripts/hooks.sh status` reports codex, claude and grok installed.
- [ ] Codex CLI (installed) — review hook trust in the client, then start two disposable sessions in the same scratch repo and leave one approval open while the other works.
- [ ] Confirm “1 needs you”, the correct project and session first, and a single sound and notification through repeated refreshes.
- [ ] Click the waiting row, record which session opens and whether its original terminal gains focus, then resolve the prompt and start a second wait.
- [ ] Run a long quiet command in a scratch session and record whether the five-minute freshness limit clears it before completion.
- [ ] Interrupt a disposable command, then force-kill a separate disposable CLI session with `kill -9 <its-pid>` and check for silent clearing on owner loss or expiry.
- [ ] Sleep with a disposable pending approval, wake after its TTL, and verify stale signals clear silently while fresh signals reappear on rescan.
- [ ] Codex desktop (unverified live) — repeat the two-thread check on a supported installation and verify the desktop link opens the selected thread.
- [ ] Claude Code (unverified live) — on a supported installation, restart the client, confirm its loaded hooks from `~/.claude/settings.json`, then test allow, deny, continued Stop, final Stop, background work, cancellation and session resume.
- [ ] Claude Mac app (unverified live) — repeat the Claude checks in local Desktop Code, verify desktop attribution and Open Claude, then compare ordinary Chat and cloud Code.
- [ ] Grok Build (installed) — confirm the dedicated hook from `~/.grok/hooks/worklight.json` is loaded, compare a visible approval with an automatic decision, and verify resolve, completion, cancellation and exact resume with two sessions.
- [ ] Grok Bot (installed) — open and quit the app, verifying “app open” at lowest priority and Open Grok Bot.
- [ ] ChatGPT Mac app / dot (unverified live) — on a supported Mac, open and quit ChatGPT and check “app open” and Open ChatGPT.
- [ ] Turn on mute, then quiet hours. Trigger a new wait during each and verify the row updates silently.
- [ ] Run `scripts/hooks.sh remove` and verify Codex hooks.json, Claude settings.json and Grok hooks/worklight.json against their timestamped sibling backups, preserving later edits and removing newly created files.
- [ ] Restart the affected clients, verify Worklight handlers disappear from their hook lists, and run `scripts/hooks.sh status` to confirm all three are absent.
