import Foundation

public struct PartitionedAgentRows {
    public let active: [Row]
    public let available: [Row]

    public init(active: [Row], available: [Row]) {
        self.active = active
        self.available = available
    }
}

/// Splits active/recent sessions (`Needs you`, `Working`, `Done`) from idle open apps (`Available`).
public func partitionAgentRows(_ rows: [Row]) -> PartitionedAgentRows {
    var active: [Row] = []
    var available: [Row] = []
    for row in rows {
        if row.state == .open {
            available.append(row)
        } else {
            active.append(row)
        }
    }
    return PartitionedAgentRows(active: active, available: available)
}

/// Primary title for an agent row.
public func agentRowTitle(for row: Row) -> String {
    row.project.isEmpty ? row.agent.rawValue : row.project
}

/// Returns the `· Provider` suffix for an agent row subtitle, or `nil` when it duplicates the row title.
public func agentRowProviderSuffix(for row: Row) -> String? {
    let title = agentRowTitle(for: row).trimmingCharacters(in: .whitespacesAndNewlines)
    if title.caseInsensitiveCompare(row.agent.rawValue) == .orderedSame
        || title.caseInsensitiveCompare(row.agent.app) == .orderedSame {
        return nil
    }
    if row.agent == .antigravity, let pool = row.pool, !pool.isEmpty {
        return "· \(row.agent.rawValue) (\(pool))"
    }
    return "· \(row.agent.rawValue)"
}

/// Maps an Antigravity model id to its quota pool: `Claude`, `GPT`, or `Gemini`. Nil/empty means the default (`Gemini`).
public func antigravityPool(model: String?) -> String? {
    let m = (model ?? "").lowercased()
    if m.isEmpty || m.contains("gemini") { return "Gemini" }
    if m.contains("claude") { return "Claude" }
    if m.contains("gpt") || m.contains("openai") { return "GPT" }
    return nil
}

/// Reads `--model <id>`, `--model=<id>`, `-m <id>` from an `agy` argument vector. No `--model` means the default pool.
public func antigravityPool(arguments: [String]) -> String? {
    var model: String?
    var i = 0
    while i < arguments.count {
        let a = arguments[i]
        if a == "--model" || a == "-m" {
            model = i + 1 < arguments.count ? arguments[i + 1] : nil
            i += 1
        } else if a.hasPrefix("--model=") {
            model = String(a.dropFirst(8))
        }
        i += 1
    }
    return antigravityPool(model: model)
}

/// Concise label for an idle Available app chip (e.g. `Grok Bot`, `Claude`, `ChatGPT`).
public func availableAppChipTitle(for row: Row) -> String {
    let project = row.project.trimmingCharacters(in: .whitespacesAndNewlines)
    if project.isEmpty
        || project.caseInsensitiveCompare(row.agent.rawValue) == .orderedSame
        || project.caseInsensitiveCompare(row.agent.app) == .orderedSame {
        return row.agent.app
    }
    return project
}

public struct UsageHeaderBadge: Equatable {
    public let text: String
    public let tooltip: String

    public init(text: String, tooltip: String) {
        self.text = text
        self.tooltip = tooltip
    }
}

/// Compact header badge for reset credits (`1 reset available`) with full expiry detail in the tooltip.
public func resetCreditsHeaderBadge(for reading: ProviderUsageReading, now: Double) -> UsageHeaderBadge? {
    guard let credits = reading.resetCredits else { return nil }
    let text = credits.available == 1 ? "1 reset available" : "\(credits.available) resets available"
    return UsageHeaderBadge(text: text, tooltip: credits.summary(now: now))
}

/// Secondary header metadata (such as Grok's `$10.00 prepaid`) moved out of the bottom detail row.
public func providerHeaderDetail(for reading: ProviderUsageReading) -> String? {
    guard case .snapshot(let usage) = reading,
          let label = usage.detailLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
          let value = usage.detailValue?.trimmingCharacters(in: .whitespacesAndNewlines),
          !label.isEmpty, !value.isEmpty else {
        return nil
    }
    if label.caseInsensitiveCompare("Prepaid") == .orderedSame {
        return "\(value) prepaid"
    }
    return "\(label): \(value)"
}

/// True when a provider usage reading represents an expired session needing re-authentication.
public func isExpiredUsageReading(_ reading: ProviderUsageReading) -> Bool {
    guard case .snapshot(let usage) = reading, !usage.windows.isEmpty else { return false }
    return usage.windows.allSatisfy { $0.remainingPercent == nil }
        && usage.windows.contains { $0.label.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("Expired") == .orderedSame }
}

/// Hover tooltip for an expired provider card.
public func expiredUsageTooltip(for reading: ProviderUsageReading) -> String {
    guard case .snapshot(let usage) = reading else { return "" }
    if let tip = usage.windows.compactMap(\.tooltip).first(where: { !$0.isEmpty }) {
        return tip
    }
    if let tip = usage.tooltip, !tip.isEmpty {
        return tip
    }
    return "\(usage.provider.rawValue) session expired. Click Refresh to sign in again."
}

/// CLI command to launch in Terminal when refreshing an expired provider.
public func expiredProviderRefreshCommand(for provider: UsageProvider) -> String {
    switch provider {
    case .gemini: return "gemini"
    case .claude: return "claude"
    case .codex: return "codex"
    case .grok: return "grok"
    case .antigravity: return "agy"
    case .muse: return "muse"
    }
}

public enum QuotaTone: Equatable {
    case healthy
    case low
    case depleted
}

/// Semantic progress bar tone: healthy (`>= 25%`), low (`1..<25%`), depleted/expired (`<= 0%`, nil, or expired).
public func quotaTone(remaining: Int?, isExpired: Bool = false) -> QuotaTone {
    if isExpired { return .depleted }
    guard let remaining = remaining else { return .depleted }
    if remaining <= 0 { return .depleted }
    if remaining < 25 { return .low }
    return .healthy
}

/// Muted footer timestamp label (`Updated just now`, `Updated 2m ago`, etc.).
public func formatPopoverUpdatedLabel(lastUpdatedAt: Double?, now: Double) -> String {
    guard let lastUpdatedAt = lastUpdatedAt else { return "Updated just now" }
    let seconds = Int(max(0, now - lastUpdatedAt))
    if seconds < 60 { return "Updated just now" }
    if seconds < 3600 { return "Updated \(seconds / 60)m ago" }
    if seconds < 86400 { return "Updated \(seconds / 3600)h ago" }
    return "Updated \(seconds / 86400)d ago"
}
