# Worklight 1.4 results

In **Options → Connect agents**, click **Codex**, **Claude Code**, **Grok Build**, or **Antigravity** to toggle its hooks. A checked row is connected. Disabled rows show **Not installed** or **Couldn’t update config** in a tooltip. Worklight moves repository-based hooks to its installed helper on launch and backs up existing configs before changing them.

Temporary-home tests cover connection toggles, hook migration, and Antigravity CLI receipts for Working, explicit questions, Done, and cancellation. Antigravity CLI prompt timing and click-through remain on the [live checklist](LIVE-CHECKLIST.md).

Login-item tests cover existing and pending registrations, explicit enabling and disabling, and relaunch after macOS loses track of a registration. The [Start at login FAQ](README.md#how-do-i-start-worklight-at-login) covers approval and cleanup of older ad-hoc entries.

## TASK-queue-10158

Branch: `agy/multi-provider-usage`. Checkout HEAD at implementation time:
`a669947a567ff1bdfda229b20f0c84cce6f2a143`. The queue runner will commit the
working tree, so a resulting commit hash is pending.

### Changes

- `Sources/Worklight/MenuApp.swift`, `PopoverViews.swift`, `Options.swift` — SwiftUI job and usage popover, General and Providers tabs, settings persistence, notification opt-in, click-to-focus and visible-popover timer.
- `Sources/Worklight/Glyphs.swift`, `Monitor.swift`, `SystemPowerAssertions.swift` — optional status gauge, process identity validation and `caffeinate -i` managed through the existing keep-awake controller.
- `Sources/Worklight/UsageProbes.swift`, `GeminiQuota.swift` — per-provider polling and separate Gemini CLI quota discovery, with cached OAuth credentials and no login, refresh, cookies or inference.
- `Sources/WorklightCore/ProviderUsage.swift`, `UsageParsers.swift`, `Model.swift`, `AlertPreferences.swift` — Gemini quota parsing, elapsed formatting and quota alert transition state.
- `Tests/WorklightCoreTests/MultiProviderUsageChecks.swift`, `Registry.swift` — registered Gemini, elapsed time, quota alert and settings regression checks.
- `scripts/proof.sh`, `AGENTS.md`, `README.md`, `RESULTS.md` — network allowlist, rules, usage instructions and acceptance results.

### Ventura acceptance results

- Host macOS 13.7.8, x86_64. The Command Line Tools compile and run the same registered checks because the Xcode platform path required by SwiftPM is unavailable.
- `scripts/build-app.sh` — built a 2,155,728-byte Intel executable in 66 seconds within the proof run.
- `codesign --verify --strict out/Worklight.app` — PASS.
- `scripts/test-hooks.py` — PASS, including temporary-home hook lifecycle, legacy migration, and Antigravity states.
- `~/.local/bin/gitleaks detect --source . --no-banner --redact` — 40 commits scanned, no leaks found. Redaction was enabled for secret-safe output.
- `--demo-idle` — attempted twice. AppKit aborted during `NSApplication.shared` in `_RegisterApplication`, before Worklight's app delegate launched, in the restricted execution environment. Interactive popover rendering, application activation, notification delivery, and live authenticated Gemini quota responses still require a logged-in desktop and suitable accounts. The Gemini parser and cached-credential behavior are fixture-tested. Gemini presents the actual model buckets returned by Code Assist, which may use different reset periods from other providers.

Final `scripts/proof.sh` output (exit 0):

```text
PASS every check function is in allChecks
PASS ad-hoc bundle, LSUIElement, host architecture and build time
PASS Gemini CLI quota payload and error handling
PASS Gemini CLI missing and expired credentials
PASS quota alerts and window deduplication
PASS alert defaults and elapsed timer
PASS same unit checks via Command Line Tools
PASS temporary HOME hook lifecycle and Antigravity states
Working row disappeared 0.002 s after sleep was killed
Idle CPU mean 0.14% over 60 s (12 samples, descendants included), peak RSS 5.8 MiB
Headless monitor read completed with no status item
PASS 60-second headless idle CPU below 2% and no status item
PASS gitleaks working tree scan
Proof: 23 PASS, 2 SKIP, 0 FAIL
```

All 31 registered unit checks passed. The two skips were the SwiftPM build and
test invocations; their Command Line Tools equivalents passed.
