import Foundation
import WorklightCore

func checkPopoverControlCenterPresentation() throws {
    let now = 1_797_576_443.0

    // 1. Duplicate subtitle suppression (`· Grok Bot`, `Claude`, `ChatGPT`, etc.)
    var model = Model()
    _ = model.apply(Signal(.bot, "bot-1", "Grok Bot", .presence, now - 2), now: now, notify: false)
    _ = model.apply(Signal(.desktop, "desk-1", "Claude", .presence, now - 3), now: now, notify: false)
    _ = model.apply(Signal(.dot, "dot-1", "ChatGPT", .presence, now - 4), now: now, notify: false)
    _ = model.apply(Signal(.codex, "c-1", "worklight", .start, now - 30), now: now, notify: false)
    _ = model.apply(Signal(.claude, "cl-1", "printrelay", .approval, now - 20, waitReason: "Needs approval · shell"), now: now, notify: false)
    _ = model.apply(Signal(.antigravity, "ag-1", "teslanews-app", .completed, now - 120), now: now, notify: false)
    _ = model.apply(Signal(.codex, "c-2", "Codex", .completed, now - 60), now: now, notify: false)

    let rows = model.display(at: now).rows

    // 2. Separating active/recent agent rows from idle available-app chips
    let partitioned = partitionAgentRows(rows)
    try check(partitioned.active.map(\.state) == [.waiting, .working, .done, .done],
              "active rows include Needs you, Working, and Done in priority order")
    try check(partitioned.available.allSatisfy { $0.state == .open } && partitioned.available.count == 3,
              "available chips isolate all idle open apps")

    guard let grokBotRow = partitioned.available.first(where: { $0.agent == .bot }),
          let claudeAppRow = partitioned.available.first(where: { $0.agent == .desktop }),
          let chatGPTRow = partitioned.available.first(where: { $0.agent == .dot }),
          let projectRow = partitioned.active.first(where: { $0.id == "c-1" }),
          let sameNameDoneRow = partitioned.active.first(where: { $0.id == "c-2" }) else {
        throw CheckError.failed("expected fixture rows missing", #line)
    }

    try check(agentRowProviderSuffix(for: grokBotRow) == nil,
              "Grok Bot suppresses redundant · Grok Bot suffix")
    try check(agentRowProviderSuffix(for: claudeAppRow) == nil,
              "Claude suppresses redundant suffix matching app name")
    try check(agentRowProviderSuffix(for: chatGPTRow) == nil,
              "ChatGPT suppresses redundant suffix matching app name")
    try check(agentRowProviderSuffix(for: sameNameDoneRow) == nil,
              "Done row whose title matches provider name suppresses redundant suffix")
    try check(agentRowProviderSuffix(for: projectRow) == "· Codex",
              "Project row retains · Codex provider suffix")
    func agyRow(_ id: String, _ args: [String]) -> Row {
        var m = Model()
        _ = m.apply(Signal(.antigravity, id, "site", .completed, now - 60, pool: antigravityPool(arguments: args)), now: now, notify: false)
        // A later hook without pool info must keep the persisted pool.
        _ = m.apply(Signal(.antigravity, id, "site", .completed, now - 50), now: now, notify: false)
        return m.display(at: now).rows.first { $0.id == id }!
    }
    try check(agentRowProviderSuffix(for: agyRow("a1", ["agy", "--model", "claude-sonnet-5-5-medium"])) == "· Antigravity (Claude)", "agy claude model -> Claude")
    try check(agentRowProviderSuffix(for: agyRow("a2", ["agy", "-m", "gpt-5"])) == "· Antigravity (GPT)", "agy gpt model -> GPT")
    try check(agentRowProviderSuffix(for: agyRow("a3", ["agy", "--model=gemini-3-pro"])) == "· Antigravity (Gemini)", "agy gemini model -> Gemini")
    try check(agentRowProviderSuffix(for: agyRow("a4", ["agy"])) == "· Antigravity (Gemini)", "agy without model -> Gemini")
    try check(agentRowProviderSuffix(for: partitioned.active.first(where: { $0.id == "ag-1" })!) == "· Antigravity", "unknown pool falls back to Antigravity")
    try check(availableAppChipTitle(for: grokBotRow) == "Grok Bot"
              && availableAppChipTitle(for: claudeAppRow) == "Claude"
              && availableAppChipTitle(for: chatGPTRow) == "ChatGPT",
              "available app chips use concise app names")

    // 3. Header metadata placement (Codex reset badge + hover tooltip, Grok prepaid balance in header)
    let codexUsage = ProviderUsage(
        provider: .codex,
        at: now - 10,
        windows: [
            QuotaWindow(label: "5-hour", remainingPercent: 100, resetsAt: now + 3600),
            QuotaWindow(label: "Weekly", remainingPercent: 89, resetsAt: now + 5 * 86400),
        ],
        resetCredits: LimitResetCredits(available: 1, expiresAt: now + 4 * 86400 + 21 * 3600 + 30)
    )
    let codexReading = ProviderUsageReading.snapshot(codexUsage)
    guard let badge = resetCreditsHeaderBadge(for: codexReading, now: now) else {
        throw CheckError.failed("expected Codex reset credits badge", #line)
    }
    try check(badge.text == "1 reset available", "Codex header badge shows concise count")
    try check(badge.tooltip == "1 reset available · expires in 4d 21h",
              "Codex header badge tooltip carries expiry detail: \(badge.tooltip)")

    let grokUsage = ProviderUsage(
        provider: .grok,
        at: now - 10,
        windows: [QuotaWindow(label: "Weekly", remainingPercent: 60, resetsAt: now + 3 * 86400)],
        detailLabel: "Prepaid",
        detailValue: "$10.00"
    )
    let grokReading = ProviderUsageReading.snapshot(grokUsage)
    try check(providerHeaderDetail(for: grokReading) == "$10.00 prepaid",
              "Grok prepaid balance formatted for card header")
    let grokPopoverSections = grokReading.sections(now: now, includeDetailRow: false)
    try check(grokPopoverSections.count == 1 && grokPopoverSections[0].rows.count == 1,
              "Grok bottom detail row omitted when displayed in header")

    // Expired provider detection & refresh command
    let expiredGemini = ProviderUsageReading.snapshot(geminiLoginHint(now: now))
    try check(isExpiredUsageReading(expiredGemini), "Gemini login hint detected as expired")
    try check(!isExpiredUsageReading(codexReading), "healthy Codex reading is not expired")
    try check(expiredProviderRefreshCommand(for: .gemini) == "gemini", "Gemini expired refresh command is gemini")
    try check(expiredUsageTooltip(for: expiredGemini).contains("Run gemini in Terminal"),
              "expired Gemini tooltip preserves full guidance")

    // 4. 3-state Keep Mac awake segment mapping (`Off | Working | Always`)
    try check(KeepAwakeMode.segmentModes == [.off, .working, .always],
              "Keep Mac awake segments cover all three states in order")
    try check(KeepAwakeMode.segmentModes.map(\.segmentTitle) == ["Off", "Working", "Always"],
              "Keep Mac awake segment labels match Off | Working | Always")

    // 5. Progress bar tone thresholds (healthy vs <25% amber vs depleted/expired red)
    try check(quotaTone(remaining: 100) == .healthy, "100% is healthy")
    try check(quotaTone(remaining: 25) == .healthy, "25% boundary is healthy")
    try check(quotaTone(remaining: 24) == .low, "24% is low (amber)")
    try check(quotaTone(remaining: 1) == .low, "1% is low (amber)")
    try check(quotaTone(remaining: 0) == .depleted, "0% is depleted (red)")
    try check(quotaTone(remaining: nil) == .depleted, "nil remaining is depleted (red)")
    try check(quotaTone(remaining: 80, isExpired: true) == .depleted, "expired overrides remaining to depleted (red)")

    // Footer updated label formatting
    try check(formatPopoverUpdatedLabel(lastUpdatedAt: nil, now: now) == "Updated just now", "nil timestamp formats as Updated just now")
    try check(formatPopoverUpdatedLabel(lastUpdatedAt: now - 30, now: now) == "Updated just now", "<60s formats as Updated just now")
    try check(formatPopoverUpdatedLabel(lastUpdatedAt: now - 180, now: now) == "Updated 3m ago", "3m formats as Updated 3m ago")
    try check(formatPopoverUpdatedLabel(lastUpdatedAt: now - 7200, now: now) == "Updated 2h ago", "2h formats as Updated 2h ago")
}
