struct RegisteredCheck {
    let name: String
    let run: () throws -> Void
}

/// Every check that `swift test` and `scripts/proof.sh` run. `scripts/check-registry.py` fails when a check function is missing here.
let allChecks: [RegisteredCheck] = [
    RegisteredCheck(name: "state palette and saved-color migration", run: checkStateColors),
    RegisteredCheck(name: "sound selection plays immediately and passive settings are silent", run: checkSoundSelection),
    RegisteredCheck(name: "registered Funk default preserves a saved Done sound", run: checkDoneSoundDefault),
    RegisteredCheck(name: "Connect agents menu states, idempotent toggles, and safe launch migration", run: checkAgentConnectionsMenu),
    RegisteredCheck(name: "keep-awake preference and menu choices", run: checkKeepAwakePersistence),
    RegisteredCheck(name: "keep-awake Off", run: checkKeepAwakeOff),
    RegisteredCheck(name: "keep-awake Always", run: checkKeepAwakeAlways),
    RegisteredCheck(name: "keep-awake working grace and resumed work", run: checkKeepAwakeWorkingGrace),
    RegisteredCheck(name: "keep-awake mode changes and single assertion", run: checkKeepAwakeModeChanges),
    RegisteredCheck(name: "keep-awake quit", run: checkKeepAwakeQuit),
    RegisteredCheck(name: "latest-release fixtures and numeric version comparison", run: checkLatestRelease),
    RegisteredCheck(name: "login item migration and reconciliation", run: Checks.loginItem),
    RegisteredCheck(name: "state transitions, priority, timing, TTL and alert policy", run: Checks.model),
    RegisteredCheck(name: "exited, reused, live, unknown and missing owners, and preserved Done rows", run: Checks.processOwners),
    RegisteredCheck(name: "Done acknowledgement, split pill counts and provider mark order", run: Checks.statusPills),
    RegisteredCheck(name: "evidence and fallback for seven adapters", run: Checks.adapters),
    RegisteredCheck(name: "current Codex usage row", run: checkCurrentUsageRow),
    RegisteredCheck(name: "reset Codex usage row", run: checkResetUsageRow),
    RegisteredCheck(name: "not started Codex usage row", run: checkNotStartedUsageRow),
    RegisteredCheck(name: "unknown Codex usage rows and read reasons", run: checkUnknownUsageRows),
    RegisteredCheck(name: "Codex live RPC usage and local JSONL fallback", run: checkCodexLiveRPCUsage),
    RegisteredCheck(name: "Antigravity agy usage JSON parsing", run: checkAntigravityUsageParsing),
    RegisteredCheck(name: "Grok ACP billing RPC and CLI JSON usage parsing", run: checkGrokUsageParsing),
    RegisteredCheck(name: "Claude PTY usage parsing and missing-auth handling", run: checkClaudePTYUsageParsing),
    RegisteredCheck(name: "Muse Code usage JSON parsing and empty-window handling", run: checkMuseUsageParsing),
    RegisteredCheck(name: "Gemini CLI quota payload and error handling", run: checkGeminiQuota),
    RegisteredCheck(name: "Gemini CLI missing and expired credentials", run: checkGeminiCredentials),
    RegisteredCheck(name: "quota alerts and window deduplication", run: checkQuotaAlerts),
    RegisteredCheck(name: "alert defaults and elapsed timer", run: checkStandoutDefaultsAndElapsed),
    RegisteredCheck(name: "provider binary discovery and poll backoff policy", run: checkBinaryLocatorAndPollBackoff),
    RegisteredCheck(name: "provider statuspage and Google Cloud incident parsing", run: checkProviderStatusParsing),
    RegisteredCheck(name: "limit reset credits parsing and relative reset countdowns", run: checkResetCreditsAndRelativeCountdowns),
    RegisteredCheck(name: "append, rotation, expired usage retention and hook cache", run: Checks.disk),
]
