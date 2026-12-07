# Worklight agent rules

Run `scripts/proof.sh` before pushing. CI runs the same command plus `swift test`.

| Rule | Enforced by |
| --- | --- |
| Every check function in `Tests/WorklightCoreTests` is listed in `allChecks` (`Registry.swift`) | `scripts/check-registry.py`, run by `proof.sh` |
| `swift test` and the Command Line Tools runner both run `allChecks` | `WorklightTests.swift`, `proof.sh` `clt_tests` |
| The only network request is the GitHub release check in `UpdateCheck.swift` | `proof.sh` `network` |
| Audio is playback only, with no microphone or capture APIs | `proof.sh` `playback_only` |
| No `contentTintColor` on the status button, and no `--export-mark` flag | `proof.sh` `no_status_button_tint`, `no_mark_export` |
| No personal machine details in tracked files, and no retired product wording | `proof.sh` `no_machine_details`, `hygiene`, `readme_tagline` |
| The git remote is the public `creekandstream/worklight` origin or none | `proof.sh` `public_remote` |
| Provider icons match `Resources/ProviderIcons/SHA256SUMS` | `proof.sh` `provider_checksums` |

Not enforced yet. Fix these with a check when you touch them, then move them into the table.

- The app version lives in `scripts/Info.plist`, `scripts/proof.sh` and the fallback in `UpdateCheck.swift`. Change all three together.
- The freshness limits (Working and Needs you 300 s, open 15 s, Done 600 s) are literals in `Model.swift` and repeated in `NOTES.md`.
