struct RegisteredCheck {
    let name: String
    let run: () throws -> Void
}

/// Every check that `swift test` and `scripts/proof.sh` run. `scripts/check-registry.py` fails when a check function is missing here.
let allChecks: [RegisteredCheck] = [
    RegisteredCheck(name: "state palette and saved-color migration", run: checkStateColors),
    RegisteredCheck(name: "sound selection plays immediately and passive settings are silent", run: checkSoundSelection),
    RegisteredCheck(name: "registered Funk default preserves a saved Done sound", run: checkDoneSoundDefault),
    RegisteredCheck(name: "latest-release fixtures and numeric version comparison", run: checkLatestRelease),
    RegisteredCheck(name: "login item migration and reconciliation", run: Checks.loginItem),
    RegisteredCheck(name: "state transitions, priority, timing, TTL and alert policy", run: Checks.model),
    RegisteredCheck(name: "exited, reused, live, unknown and missing owners, and preserved Done rows", run: Checks.processOwners),
    RegisteredCheck(name: "Done acknowledgement, split pill counts and provider mark order", run: Checks.statusPills),
    RegisteredCheck(name: "evidence and fallback for six adapters", run: Checks.adapters),
    RegisteredCheck(name: "current Codex usage row", run: checkCurrentUsageRow),
    RegisteredCheck(name: "reset Codex usage row", run: checkResetUsageRow),
    RegisteredCheck(name: "not started Codex usage row", run: checkNotStartedUsageRow),
    RegisteredCheck(name: "unknown Codex usage rows and read reasons", run: checkUnknownUsageRows),
    RegisteredCheck(name: "dimmed Codex usage rows", run: checkDimmedUsageRows),
    RegisteredCheck(name: "append, rotation, expired usage retention and hook cache", run: Checks.disk),
]
