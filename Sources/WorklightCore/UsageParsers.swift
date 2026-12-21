import Foundation

public enum BinaryLocator {
    public static func candidatePaths(for provider: UsageProvider, home: URL, pathEnv: String? = nil) -> [String] {
        let envPath = pathEnv ?? ProcessInfo.processInfo.environment["PATH"] ?? ""
        let binaryName: String
        var fixed: [String]
        switch provider {
        case .codex:
            binaryName = "codex"
            fixed = [
                home.appendingPathComponent(".local/bin/codex").path,
                "/opt/homebrew/bin/codex",
                "/usr/local/bin/codex"
            ]
        case .antigravity:
            binaryName = "agy"
            fixed = [
                home.appendingPathComponent(".local/bin/agy").path,
                "/opt/homebrew/bin/agy",
                "/usr/local/bin/agy"
            ]
        case .gemini:
            binaryName = "gemini"
            fixed = [
                home.appendingPathComponent(".local/bin/gemini").path,
                home.appendingPathComponent(".local/node/bin/gemini").path,
                "/opt/homebrew/bin/gemini",
                "/usr/local/bin/gemini"
            ]
        case .grok:
            binaryName = "grok"
            fixed = [
                home.appendingPathComponent(".grok/bin/grok").path,
                home.appendingPathComponent(".local/bin/grok").path,
                "/opt/homebrew/bin/grok",
                "/usr/local/bin/grok"
            ]
        case .claude:
            binaryName = "claude"
            fixed = [
                home.appendingPathComponent(".local/bin/claude").path,
                home.appendingPathComponent(".claude/local/claude").path,
                "/opt/homebrew/bin/claude",
                "/usr/local/bin/claude"
            ]
        case .muse:
            binaryName = "muse"
            fixed = [
                home.appendingPathComponent(".local/bin/muse").path,
                home.appendingPathComponent(".muse/bin/muse").path,
                "/opt/homebrew/bin/muse",
                "/usr/local/bin/muse"
            ]
        }
        for segment in envPath.split(separator: ":") where !segment.isEmpty {
            let dir = String(segment)
            let joined = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent(binaryName).path
            fixed.append(joined)
        }
        var seen = Set<String>()
        return fixed.filter { seen.insert($0).inserted }
    }

    public static func locate(_ provider: UsageProvider, home: URL, pathEnv: String? = nil,
                              fileManager: FileManager = .default) -> String? {
        for path in candidatePaths(for: provider, home: home, pathEnv: pathEnv) {
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: path, isDirectory: &isDir),
               !isDir.boolValue,
               fileManager.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }
}

public func isRateLimitText(_ text: String) -> Bool {
    let lower = text.lowercased()
    return lower.contains("429")
        || lower.contains("rate limit")
        || lower.contains("rate_limit")
        || lower.contains("too many requests")
        || lower.contains("resource_exhausted")
}

private func parseISO8601(_ value: String?) -> Double? {
    guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractional.date(from: raw) { return date.timeIntervalSince1970 }
    let standard = ISO8601DateFormatter()
    standard.formatOptions = [.withInternetDateTime]
    if let date = standard.date(from: raw) { return date.timeIntervalSince1970 }
    return nil
}

private func normalizeEpoch(_ raw: Double?) -> Double? {
    guard let value = raw, value.isFinite, value > 0 else { return nil }
    return value > 10_000_000_000 ? value / 1000.0 : value
}

private func remainingFromUsed(_ used: Double) -> Int? {
    guard used.isFinite, (0...100).contains(used) else { return nil }
    return max(0, min(100, Int((100.0 - used).rounded())))
}

private func remainingFromFraction(_ fraction: Double) -> Int? {
    guard fraction.isFinite, (0...1.0001).contains(fraction) else { return nil }
    return max(0, min(100, Int((fraction * 100.0).rounded())))
}

private struct ResetCreditItem: Decodable {
    let status: String?
    let expiresAt: Double?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try? container.decode(String.self, forKey: .status)
        expiresAt = decodeExpiry(from: container)
    }

    var isAvailable: Bool {
        guard let status = status?.lowercased() else { return true }
        return status == "available"
    }

    private enum CodingKeys: String, CodingKey {
        case status
        case expiresAt, expires_at, expiresAtMs, expires_at_ms, expiry, expiration
    }
}

private func decodeExpiry<K: CodingKey>(from container: KeyedDecodingContainer<K>) -> Double? {
    let names = ["expiresAt", "expires_at", "expiresAtMs", "expires_at_ms", "expiry", "expiration"]
    for name in names {
        guard let key = K(stringValue: name) else { continue }
        if let num = try? container.decode(Double.self, forKey: key), let normalized = normalizeEpoch(num) {
            return normalized
        }
        if let str = try? container.decode(String.self, forKey: key) {
            if let num = Double(str), let normalized = normalizeEpoch(num) {
                return normalized
            }
            if let iso = parseISO8601(str) {
                return iso
            }
        }
    }
    return nil
}

private struct ResetCreditsPayload: Decodable {
    let available: Int?
    let expiresAt: Double?

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let intVal = try? single.decode(Int.self) {
            available = intVal
            expiresAt = nil
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let items = try? container.decode([ResetCreditItem].self, forKey: .credits)

        var parsedAvailable: Int?
        let countKeys: [CodingKeys] = [
            .availableCount, .available_count,
            .available, .remaining, .count, .resetsAvailable, .resets_available
        ]
        for key in countKeys {
            if let val = try? container.decode(Int.self, forKey: key) {
                parsedAvailable = val
                break
            }
        }
        if parsedAvailable == nil, let items {
            parsedAvailable = items.filter(\.isAvailable).count
        }
        available = parsedAvailable

        var parsedExpiresAt = decodeExpiry(from: container)
        if parsedExpiresAt == nil, let items {
            let availableExpiries = items.filter(\.isAvailable).compactMap(\.expiresAt)
            parsedExpiresAt = availableExpiries.min() ?? items.compactMap(\.expiresAt).min()
        }
        expiresAt = parsedExpiresAt
    }

    func toLimitResetCredits() -> LimitResetCredits? {
        guard let count = available else { return nil }
        return LimitResetCredits(available: count, expiresAt: expiresAt)
    }

    private enum CodingKeys: String, CodingKey {
        case availableCount, available_count
        case available, remaining, count, resetsAvailable, resets_available
        case expiresAt, expires_at, expiresAtMs, expires_at_ms, expiry, expiration
        case credits
    }
}

private func firstResetCredits(_ candidates: [ResetCreditsPayload?]) -> LimitResetCredits? {
    for candidate in candidates {
        if let credits = candidate?.toLimitResetCredits() {
            return credits
        }
    }
    return nil
}

// MARK: - Codex (codex app-server JSON-RPC)

private struct CodexRPCEnvelope: Decodable {
    let result: CodexRateLimitsResult?
    let rateLimits: CodexRateLimitSet?
    let rateLimitsByLimitId: [String: CodexRateLimitSet]?
    let rateLimitResetCredits: ResetCreditsPayload?
    let rate_limit_reset_credits: ResetCreditsPayload?
    let resetCredits: ResetCreditsPayload?
    let reset_credits: ResetCreditsPayload?
    let limitResetCredits: ResetCreditsPayload?
    let limit_reset_credits: ResetCreditsPayload?
    let availableResets: ResetCreditsPayload?
    let available_resets: ResetCreditsPayload?
}

private struct CodexRateLimitsResult: Decodable {
    let rateLimits: CodexRateLimitSet?
    let rateLimitsByLimitId: [String: CodexRateLimitSet]?
    let rateLimitResetCredits: ResetCreditsPayload?
    let rate_limit_reset_credits: ResetCreditsPayload?
    let resetCredits: ResetCreditsPayload?
    let reset_credits: ResetCreditsPayload?
    let limitResetCredits: ResetCreditsPayload?
    let limit_reset_credits: ResetCreditsPayload?
    let availableResets: ResetCreditsPayload?
    let available_resets: ResetCreditsPayload?
}

private struct CodexRateLimitSet: Decodable {
    let limitId: String?
    let limit_id: String?
    let primary: CodexRPCWindow?
    let secondary: CodexRPCWindow?
    let planType: String?
    let rateLimitResetCredits: ResetCreditsPayload?
    let rate_limit_reset_credits: ResetCreditsPayload?
    let resetCredits: ResetCreditsPayload?
    let reset_credits: ResetCreditsPayload?
    let limitResetCredits: ResetCreditsPayload?
    let limit_reset_credits: ResetCreditsPayload?
    let availableResets: ResetCreditsPayload?
    let available_resets: ResetCreditsPayload?
}

private struct CodexRPCWindow: Decodable {
    let usedPercent: Double?
    let used_percent: Double?
    let windowDurationMins: Int?
    let window_minutes: Int?
    let resetsAt: Double?
    let resets_at: Double?

    var used: Double? { usedPercent ?? used_percent }
    var minutes: Int? { windowDurationMins ?? window_minutes }
    var resetEpoch: Double? { normalizeEpoch(resetsAt ?? resets_at) }
}

public func parseCodexRateLimitsRPC(_ data: Data, now: Double) -> ProviderUsage? {
    guard let envelope = try? JSONDecoder().decode(CodexRPCEnvelope.self, from: data) else { return nil }
    let direct = envelope.result?.rateLimits ?? envelope.rateLimits
    let byId = envelope.result?.rateLimitsByLimitId ?? envelope.rateLimitsByLimitId
    let chosen: CodexRateLimitSet?
    if let d = direct, (d.limitId ?? d.limit_id) == nil || (d.limitId ?? d.limit_id) == "codex" {
        chosen = d
    } else if let c = byId?["codex"] {
        chosen = c
    } else {
        chosen = direct
    }
    guard let set = chosen else { return nil }

    let candidates = [set.primary, set.secondary].compactMap { $0 }
    var fiveHour: QuotaWindow?
    var weekly: QuotaWindow?
    for candidate in candidates {
        guard let used = candidate.used, let remaining = remainingFromUsed(used),
              let minutes = candidate.minutes else { continue }
        if minutes == UsagePeriod.fiveHour.rawValue {
            fiveHour = QuotaWindow(label: UsagePeriod.fiveHour.title, remainingPercent: remaining, resetsAt: candidate.resetEpoch)
        } else if minutes == UsagePeriod.weekly.rawValue {
            weekly = QuotaWindow(label: UsagePeriod.weekly.title, remainingPercent: remaining, resetsAt: candidate.resetEpoch)
        }
    }
    guard fiveHour != nil || weekly != nil else { return nil }
    let windows = [
        fiveHour ?? QuotaWindow(label: UsagePeriod.fiveHour.title, remainingPercent: nil),
        weekly ?? QuotaWindow(label: UsagePeriod.weekly.title, remainingPercent: nil)
    ]
    let tip = set.planType.map { "Codex \($0.capitalized) (live)" }
    let resetCredits = firstResetCredits([
        set.rateLimitResetCredits, set.rate_limit_reset_credits,
        set.resetCredits, set.reset_credits, set.limitResetCredits, set.limit_reset_credits,
        set.availableResets, set.available_resets,
        envelope.result?.rateLimitResetCredits, envelope.result?.rate_limit_reset_credits,
        envelope.result?.resetCredits, envelope.result?.reset_credits,
        envelope.result?.limitResetCredits, envelope.result?.limit_reset_credits,
        envelope.result?.availableResets, envelope.result?.available_resets,
        envelope.rateLimitResetCredits, envelope.rate_limit_reset_credits,
        envelope.resetCredits, envelope.reset_credits,
        envelope.limitResetCredits, envelope.limit_reset_credits,
        envelope.availableResets, envelope.available_resets
    ])
    return ProviderUsage(provider: .codex, at: now, windows: windows, tooltip: tip, source: "live",
                         resetCredits: resetCredits)
}

// MARK: - Antigravity (agy usage --json)

private struct AgyUsageEnvelope: Decodable {
    let status: String?
    let response: String?
    let command: AgyCommand?
}

private struct AgyCommand: Decodable {
    let name: String?
    let data: AgyUsageData?
}

private struct AgyUsageData: Decodable {
    let groups: [AgyGroup]?
    let resetCredits: ResetCreditsPayload?
    let reset_credits: ResetCreditsPayload?
    let limitResetCredits: ResetCreditsPayload?
    let limit_reset_credits: ResetCreditsPayload?
}

private struct AgyGroup: Decodable {
    let name: String?
    let buckets: [AgyBucket]?
}

private struct AgyBucket: Decodable {
    let id: String?
    let name: String?
    let window: String?
    let remaining_fraction: Double?
    let reset_time: String?
}

private struct AgyCandidate {
    let group: String
    let remaining: Int
    let fraction: Double
    let resetsAt: Double?
}

private func agyBucketPeriod(_ bucket: AgyBucket) -> UsagePeriod? {
    let w = (bucket.window ?? "").lowercased()
    let id = (bucket.id ?? "").lowercased()
    let name = (bucket.name ?? "").lowercased()
    if w == "5h" || w == "5_hour" || w == "five_hour" || id.contains("5h") || name.contains("five hour") || name.contains("5-hour") {
        return .fiveHour
    }
    if w == "weekly" || w == "7d" || id.contains("weekly") || name.contains("weekly") {
        return .weekly
    }
    return nil
}

private func selectMostConstrained(_ candidates: [AgyCandidate]) -> AgyCandidate? {
    candidates.min { a, b in
        if a.fraction != b.fraction { return a.fraction < b.fraction }
        if (a.resetsAt != nil) != (b.resetsAt != nil) { return a.resetsAt != nil }
        return false
    }
}

private func normalizeAntigravityGroupName(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = trimmed.lowercased()
    if lower.contains("gemini") {
        return "Gemini"
    }
    if lower.contains("claude") || lower.contains("gpt") || lower.contains("3p") {
        return "Claude / GPT"
    }
    return trimmed.isEmpty ? "Models" : trimmed
}

private struct AgyGroupBuckets {
    let rawName: String
    let displayName: String
    var fiveHour: [AgyCandidate] = []
    var weekly: [AgyCandidate] = []
}

public func parseAntigravityUsageJSON(_ data: Data, now: Double) -> ProviderUsage? {
    guard let envelope = try? JSONDecoder().decode(AgyUsageEnvelope.self, from: data) else { return nil }
    if let status = envelope.status, status.uppercased() != "SUCCESS" { return nil }

    var groupOrder: [String] = []
    var groupsByDisplay: [String: AgyGroupBuckets] = [:]

    func recordCandidate(rawGroupName: String, period: UsagePeriod, remaining: Int, fraction: Double, resetsAt: Double?) {
        let displayName = normalizeAntigravityGroupName(rawGroupName)
        if groupsByDisplay[displayName] == nil {
            groupOrder.append(displayName)
            groupsByDisplay[displayName] = AgyGroupBuckets(rawName: rawGroupName, displayName: displayName)
        }
        let candidate = AgyCandidate(group: rawGroupName, remaining: remaining, fraction: fraction, resetsAt: resetsAt)
        if period == .fiveHour {
            groupsByDisplay[displayName]?.fiveHour.append(candidate)
        } else {
            groupsByDisplay[displayName]?.weekly.append(candidate)
        }
    }

    if let groups = envelope.command?.data?.groups, !groups.isEmpty {
        for group in groups {
            let rawName = group.name ?? "Models"
            for bucket in group.buckets ?? [] {
                guard let period = agyBucketPeriod(bucket),
                      let fraction = bucket.remaining_fraction,
                      let remaining = remainingFromFraction(fraction) else { continue }
                let resetsAt = parseISO8601(bucket.reset_time)
                recordCandidate(rawGroupName: rawName, period: period, remaining: remaining,
                                fraction: fraction, resetsAt: resetsAt)
            }
        }
    } else if let response = envelope.response, !response.isEmpty {
        for line in response.components(separatedBy: .newlines) {
            let columns = line.components(separatedBy: "\t")
            guard columns.count >= 3 else { continue }
            let rawName = columns[0].trimmingCharacters(in: .whitespaces)
            let bucketName = columns[1].lowercased()
            let pctString = columns[2].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")
            guard let pct = Double(pctString), (0...100).contains(pct) else { continue }
            let remaining = max(0, min(100, Int(pct.rounded())))
            let resetsAt = columns.count >= 4 ? parseISO8601(columns[3]) : nil
            if bucketName.contains("five hour") || bucketName.contains("5-hour") || bucketName.contains("5h") {
                recordCandidate(rawGroupName: rawName, period: .fiveHour, remaining: remaining,
                                fraction: pct / 100.0, resetsAt: resetsAt)
            } else if bucketName.contains("weekly") {
                recordCandidate(rawGroupName: rawName, period: .weekly, remaining: remaining,
                                fraction: pct / 100.0, resetsAt: resetsAt)
            }
        }
    }

    let populatedGroups = groupOrder.compactMap { displayName -> AgyGroupBuckets? in
        guard let bucketGroup = groupsByDisplay[displayName],
              !bucketGroup.fiveHour.isEmpty || !bucketGroup.weekly.isEmpty else { return nil }
        return bucketGroup
    }
    guard !populatedGroups.isEmpty else { return nil }

    let includeGroupLabels = populatedGroups.count > 1
    var windows: [QuotaWindow] = []
    var groupSummaries: [String] = []

    for group in populatedGroups {
        let groupLabel = includeGroupLabels ? group.displayName : nil
        var groupParts: [String] = []
        if let five = selectMostConstrained(group.fiveHour) {
            windows.append(QuotaWindow(label: UsagePeriod.fiveHour.title, remainingPercent: five.remaining,
                                       resetsAt: five.resetsAt, group: groupLabel))
            groupParts.append("\(five.remaining)% (5h)")
        }
        if let week = selectMostConstrained(group.weekly) {
            windows.append(QuotaWindow(label: UsagePeriod.weekly.title, remainingPercent: week.remaining,
                                       resetsAt: week.resetsAt, group: groupLabel))
            groupParts.append("\(week.remaining)% (weekly)")
        }
        if !groupParts.isEmpty {
            groupSummaries.append("\(group.rawName): \(groupParts.joined(separator: ", "))")
        }
    }

    guard !windows.isEmpty else { return nil }
    let tooltip = groupSummaries.count > 1 ? groupSummaries.joined(separator: "\n") : groupSummaries.first
    let agyData = envelope.command?.data
    let resetCredits = firstResetCredits([
        agyData?.resetCredits, agyData?.reset_credits,
        agyData?.limitResetCredits, agyData?.limit_reset_credits
    ])
    return ProviderUsage(provider: .antigravity, at: now, windows: windows, tooltip: tooltip, source: "cli",
                         resetCredits: resetCredits)
}

// MARK: - Grok (grok agent stdio _x.ai/billing + grok usage --json fallback)

private struct GrokBillingEnvelope: Decodable {
    let result: GrokBillingResult?
    let config: GrokBillingConfig?
    let subscription_tier: String?
    let subscriptionTier: String?
}

private struct GrokBillingResult: Decodable {
    let config: GrokBillingConfig?
    let subscription_tier: String?
    let subscriptionTier: String?
}

private struct GrokBillingConfig: Decodable {
    let creditUsagePercent: Double?
    let credit_usage_percent: Double?
    let currentPeriod: GrokBillingPeriod?
    let current_period: GrokBillingPeriod?
    let prepaidBalance: GrokPrepaidBalance?
    let prepaid_balance: GrokPrepaidBalance?
    let billingPeriodEnd: String?
    let billing_period_end: String?
    let resetCredits: ResetCreditsPayload?
    let reset_credits: ResetCreditsPayload?
    let limitResetCredits: ResetCreditsPayload?
    let limit_reset_credits: ResetCreditsPayload?
}

private struct GrokBillingPeriod: Decodable {
    let type: String?
    let start: String?
    let end: String?
}

private struct GrokPrepaidBalance: Decodable {
    let val: Int64?
    let cents: Int64?
    let amount: Double?

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let intVal = try? single.decode(Int64.self) {
            val = intVal; cents = nil; amount = nil
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let intVal = try? container.decode(Int64.self, forKey: .val) {
            val = intVal
        } else if let strVal = try? container.decode(String.self, forKey: .val), let parsed = Int64(strVal) {
            val = parsed
        } else {
            val = nil
        }
        cents = try? container.decode(Int64.self, forKey: .cents)
        amount = try? container.decode(Double.self, forKey: .amount)
    }

    private enum CodingKeys: String, CodingKey { case val, cents, amount }
}

private func grokPeriodLabel(_ type: String?) -> String {
    switch (type ?? "").uppercased() {
    case "USAGE_PERIOD_TYPE_MONTHLY", "MONTHLY": return "Monthly"
    case "USAGE_PERIOD_TYPE_DAILY", "DAILY": return "Daily"
    case "USAGE_PERIOD_TYPE_FIVE_HOUR", "FIVE_HOUR", "5H": return "5-hour"
    default: return "Weekly"
    }
}

private func formatCentsUSD(_ cents: Int64) -> String? {
    let magnitude = abs(cents)
    guard magnitude > 0 else { return nil }
    return String(format: "$%.2f", Double(magnitude) / 100.0)
}

public func parseGrokBillingRPC(_ data: Data, now: Double) -> ProviderUsage? {
    guard let envelope = try? JSONDecoder().decode(GrokBillingEnvelope.self, from: data) else { return nil }
    let config = envelope.result?.config ?? envelope.config
    guard let config = config else { return nil }
    guard let used = config.creditUsagePercent ?? config.credit_usage_percent,
          let remaining = remainingFromUsed(used) else { return nil }

    let period = config.currentPeriod ?? config.current_period
    let label = grokPeriodLabel(period?.type)
    let resetsAt = parseISO8601(period?.end ?? config.billingPeriodEnd ?? config.billing_period_end)
    let window = QuotaWindow(label: label, remainingPercent: remaining, resetsAt: resetsAt)

    let prepaid = config.prepaidBalance ?? config.prepaid_balance
    var detailLabel: String?
    var detailValue: String?
    if let cents = prepaid?.val ?? prepaid?.cents, let formatted = formatCentsUSD(cents) {
        detailLabel = "Prepaid"
        detailValue = formatted
    } else if let dollars = prepaid?.amount, dollars > 0 {
        detailLabel = "Prepaid"
        detailValue = String(format: "$%.2f", dollars)
    }

    let tier = envelope.result?.subscription_tier ?? envelope.result?.subscriptionTier
        ?? envelope.subscription_tier ?? envelope.subscriptionTier
    let tooltip = tier.flatMap { $0.isEmpty ? nil : "Grok \($0)" }
    let resetCredits = firstResetCredits([
        config.resetCredits, config.reset_credits,
        config.limitResetCredits, config.limit_reset_credits
    ])
    return ProviderUsage(provider: .grok, at: now, windows: [window],
                         detailLabel: detailLabel, detailValue: detailValue,
                         tooltip: tooltip, source: "rpc", resetCredits: resetCredits)
}

private struct GrokUsageFallbackJSON: Decodable {
    struct WindowPayload: Decodable {
        let usedPercent: Double?
        let used_percent: Double?
        let remainingPercent: Double?
        let remaining_percent: Double?
        let resetsAt: Double?
        let resets_at: Double?
        let resetsAtMs: Double?
        let resetTime: String?
        let reset_time: String?
    }
    let weekly: WindowPayload?
    let fiveHour: WindowPayload?
    let window: WindowPayload?
    let usedPercent: Double?
    let remainingPercent: Double?
    let creditUsagePercent: Double?
    let resetsAt: Double?
    let resetsAtMs: Double?
    let billingPeriodEnd: String?
    let prepaidCents: Int64?
    let prepaidBalance: GrokPrepaidBalance?
    let tier: String?
    let subscription_tier: String?
    let resetCredits: ResetCreditsPayload?
    let reset_credits: ResetCreditsPayload?
    let limitResetCredits: ResetCreditsPayload?
    let limit_reset_credits: ResetCreditsPayload?
}

public func parseGrokUsageJSON(_ data: Data, now: Double) -> ProviderUsage? {
    if let rpc = parseGrokBillingRPC(data, now: now) {
        return ProviderUsage(provider: .grok, at: rpc.at, windows: rpc.windows,
                             detailLabel: rpc.detailLabel, detailValue: rpc.detailValue,
                             tooltip: rpc.tooltip, source: "cli", resetCredits: rpc.resetCredits)
    }
    guard let payload = try? JSONDecoder().decode(GrokUsageFallbackJSON.self, from: data) else { return nil }

    func convert(_ w: GrokUsageFallbackJSON.WindowPayload, label: String) -> QuotaWindow? {
        let rem: Int?
        if let r = w.remainingPercent ?? w.remaining_percent, r.isFinite, (0...100).contains(r) {
            rem = max(0, min(100, Int(r.rounded())))
        } else if let u = w.usedPercent ?? w.used_percent {
            rem = remainingFromUsed(u)
        } else {
            rem = nil
        }
        guard let remaining = rem else { return nil }
        let reset = normalizeEpoch(w.resetsAtMs ?? w.resetsAt ?? w.resets_at) ?? parseISO8601(w.resetTime ?? w.reset_time)
        return QuotaWindow(label: label, remainingPercent: remaining, resetsAt: reset)
    }

    var windows: [QuotaWindow] = []
    if let five = payload.fiveHour ?? payload.window, let w = convert(five, label: "5-hour") {
        windows.append(w)
    }
    if let week = payload.weekly, let w = convert(week, label: "Weekly") {
        windows.append(w)
    }
    if windows.isEmpty {
        let rem: Int?
        if let r = payload.remainingPercent, r.isFinite, (0...100).contains(r) {
            rem = max(0, min(100, Int(r.rounded())))
        } else if let u = payload.creditUsagePercent ?? payload.usedPercent {
            rem = remainingFromUsed(u)
        } else {
            rem = nil
        }
        if let remaining = rem {
            let reset = normalizeEpoch(payload.resetsAtMs ?? payload.resetsAt) ?? parseISO8601(payload.billingPeriodEnd)
            windows.append(QuotaWindow(label: "Weekly", remainingPercent: remaining, resetsAt: reset))
        }
    }
    guard !windows.isEmpty else { return nil }

    var detailLabel: String?
    var detailValue: String?
    if let cents = payload.prepaidCents ?? payload.prepaidBalance?.val ?? payload.prepaidBalance?.cents,
       let formatted = formatCentsUSD(cents) {
        detailLabel = "Prepaid"
        detailValue = formatted
    }
    let tier = payload.subscription_tier ?? payload.tier
    let resetCredits = firstResetCredits([
        payload.resetCredits, payload.reset_credits,
        payload.limitResetCredits, payload.limit_reset_credits
    ])
    return ProviderUsage(provider: .grok, at: now, windows: windows,
                         detailLabel: detailLabel, detailValue: detailValue,
                         tooltip: tier.flatMap { $0.isEmpty ? nil : "Grok \($0)" }, source: "cli",
                         resetCredits: resetCredits)
}

// MARK: - Muse Code (muse usage --json)

private struct MuseUsageEnvelope: Decodable {
    let schemaVersion: Int?
    let allowance: MuseAllowance?
    let reason: String?
    let hint: String?
}

private struct MuseAllowance: Decodable {
    let tier: String?
    let window: MuseWindow?
    let weekly: MuseWindow?
    let asOfMs: Double?
    let asOf: Double?
    let source: String?
    let resetCredits: ResetCreditsPayload?
    let reset_credits: ResetCreditsPayload?
    let limitResetCredits: ResetCreditsPayload?
    let limit_reset_credits: ResetCreditsPayload?
}

private struct MuseWindow: Decodable {
    let usedPercent: Double?
    let used_percent: Double?
    let remainingPercent: Double?
    let remaining_percent: Double?
    let resetsAtMs: Double?
    let resetsAt: Double?
    let resets_at: Double?
    let resetTime: String?
}

public func parseMuseUsageJSON(_ data: Data, now: Double) -> ProviderUsage? {
    guard let envelope = try? JSONDecoder().decode(MuseUsageEnvelope.self, from: data),
          let allowance = envelope.allowance else { return nil }

    func convert(_ w: MuseWindow?, label: String) -> QuotaWindow? {
        guard let w = w else { return nil }
        let remaining: Int?
        if let u = w.usedPercent ?? w.used_percent {
            remaining = remainingFromUsed(u)
        } else if let r = w.remainingPercent ?? w.remaining_percent, r.isFinite, (0...100).contains(r) {
            remaining = max(0, min(100, Int(r.rounded())))
        } else {
            remaining = nil
        }
        guard let rem = remaining else { return nil }
        let reset = normalizeEpoch(w.resetsAtMs ?? w.resetsAt ?? w.resets_at) ?? parseISO8601(w.resetTime)
        return QuotaWindow(label: label, remainingPercent: rem, resetsAt: reset)
    }

    let fiveHour = convert(allowance.window, label: UsagePeriod.fiveHour.title)
    let weekly = convert(allowance.weekly, label: UsagePeriod.weekly.title)
    guard fiveHour != nil || weekly != nil else { return nil }

    var windows: [QuotaWindow] = []
    if let fiveHour = fiveHour { windows.append(fiveHour) }
    if let weekly = weekly { windows.append(weekly) }

    let observedAt = normalizeEpoch(allowance.asOfMs ?? allowance.asOf) ?? now
    let tooltip = allowance.tier.flatMap { $0.isEmpty ? nil : $0 }
    let resetCredits = firstResetCredits([
        allowance.resetCredits, allowance.reset_credits,
        allowance.limitResetCredits, allowance.limit_reset_credits
    ])
    return ProviderUsage(provider: .muse, at: observedAt, windows: windows, tooltip: tooltip,
                         source: allowance.source ?? "cli", resetCredits: resetCredits)
}

// MARK: - Claude (claude CLI /usage PTY output)

public func stripANSI(_ input: String) -> String {
    var result = input.replacingOccurrences(of: "\r\n", with: "\n")
    result = result.replacingOccurrences(of: "\r", with: "\n")
    let patterns = [
        "\u{1b}\\][^\u{07}\u{1b}]*(?:\u{07}|\u{1b}\\\\)",
        "\u{1b}\\[[0-9;?]*[ -/]*[@-~]",
        "\u{1b}[()][AB012]"
    ]
    for pattern in patterns {
        if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
        }
    }
    return result
}

private func firstMatch(_ pattern: String, in text: String, options: NSRegularExpression.Options = [.caseInsensitive]) -> [String]? {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    guard let match = regex.firstMatch(in: text, options: [], range: range) else { return nil }
    return (0..<match.numberOfRanges).map { idx in
        let r = match.range(at: idx)
        guard r.location != NSNotFound, let swiftRange = Range(r, in: text) else { return "" }
        return String(text[swiftRange])
    }
}

private func parseClaudePercent(in line: String) -> Int? {
    if let m = firstMatch(#"(\d+(?:\.\d+)?)\s*%\s*(used|left|remaining)"#, in: line),
       let value = Double(m[1]), (0...100).contains(value) {
        let kind = m[2].lowercased()
        if kind == "used" { return remainingFromUsed(value) }
        return max(0, min(100, Int(value.rounded())))
    }
    if (line.contains("█") || line.contains("░") || line.contains("▓") || line.contains("━")),
       let m = firstMatch(#"(\d+(?:\.\d+)?)\s*%"#, in: line),
       let value = Double(m[1]) {
        return remainingFromUsed(value)
    }
    return nil
}

private func parseClaudeReset(in line: String, now: Double, defaultTimeZone: TimeZone) -> (resetsAt: Double?, resetText: String?)? {
    guard let m = firstMatch(#"resets?\s+(?:in\s+)?(.+)$"#, in: line) else { return nil }
    let full = m[0].trimmingCharacters(in: .whitespacesAndNewlines)
    let rawTail = m[1].trimmingCharacters(in: .whitespacesAndNewlines)
    guard !rawTail.isEmpty else { return nil }

    // Relative: "Resets in 2h 15m", "Resets in 45m", "Resets in 3d 4h"
    if full.lowercased().contains("resets in") || full.lowercased().contains("reset in") {
        var totalSeconds: Double = 0
        var matchedAny = false
        if let d = firstMatch(#"(\d+)\s*d"#, in: rawTail), let days = Double(d[1]) {
            totalSeconds += days * 86400; matchedAny = true
        }
        if let h = firstMatch(#"(\d+)\s*h"#, in: rawTail), let hours = Double(h[1]) {
            totalSeconds += hours * 3600; matchedAny = true
        }
        if let mins = firstMatch(#"(\d+)\s*m"#, in: rawTail), let minutes = Double(mins[1]) {
            totalSeconds += minutes * 60; matchedAny = true
        }
        if matchedAny && totalSeconds > 0 {
            return (now + totalSeconds, nil)
        }
    }

    // Extract optional trailing timezone like "(America/New_York)" or "(UTC)"
    var tz = defaultTimeZone
    var cleaned = rawTail
    if let tzMatch = firstMatch(#"\(([^)]+)\)\s*$"#, in: cleaned) {
        let tzName = tzMatch[1].trimmingCharacters(in: .whitespaces)
        if let parsedTZ = TimeZone(identifier: tzName) ?? TimeZone(abbreviation: tzName) {
            tz = parsedTZ
        }
        cleaned = cleaned.replacingOccurrences(of: tzMatch[0], with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = tz
    let nowDate = Date(timeIntervalSince1970: now)

    // Date + time: "Dec 24, 9:00am", "Dec 24 at 9am", "Dec 24, 9am"
    if let dm = firstMatch(#"^([A-Za-z]{3,9})\s+(\d{1,2})(?:,|\s+at)?\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)$"#, in: cleaned) {
        let monthStr = dm[1]
        if let day = Int(dm[2]), var hour = Int(dm[3]) {
            let minute = Int(dm[4]) ?? 0
            let ampm = dm[5].lowercased()
            if ampm == "pm" && hour < 12 { hour += 12 }
            if ampm == "am" && hour == 12 { hour = 0 }
            let monthFmt = DateFormatter()
            monthFmt.locale = Locale(identifier: "en_US_POSIX")
            monthFmt.dateFormat = monthStr.count > 3 ? "MMMM" : "MMM"
            if let monthDate = monthFmt.date(from: monthStr) {
                let month = Calendar(identifier: .gregorian).component(.month, from: monthDate)
                let year = calendar.component(.year, from: nowDate)
                var comps = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
                if var date = calendar.date(from: comps) {
                    if date.timeIntervalSince1970 < now - 86400 {
                        comps.year = year + 1
                        date = calendar.date(from: comps) ?? date
                    }
                    return (date.timeIntervalSince1970, nil)
                }
            }
        }
    }

    // Time of day: "3pm", "3:30pm", "3:30 PM"
    if let tm = firstMatch(#"^(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)$"#, in: cleaned) {
        if var hour = Int(tm[1]) {
            let minute = Int(tm[2]) ?? 0
            let ampm = tm[3].lowercased()
            if ampm == "pm" && hour < 12 { hour += 12 }
            if ampm == "am" && hour == 12 { hour = 0 }
            var comps = calendar.dateComponents([.year, .month, .day], from: nowDate)
            comps.hour = hour
            comps.minute = minute
            comps.second = 0
            if var date = calendar.date(from: comps) {
                if date.timeIntervalSince1970 <= now {
                    date = calendar.date(byAdding: .day, value: 1, to: date) ?? date
                }
                return (date.timeIntervalSince1970, nil)
            }
        }
    }

    return (nil, "resets \(cleaned)")
}

public func isClaudeUnauthenticatedOutput(_ output: String) -> Bool {
    let lower = stripANSI(output).lowercased()
    return lower.contains("select login method")
        || lower.contains("not logged in")
        || lower.contains("please sign in")
        || lower.contains("authentication required")
        || lower.contains("anthropic_api_key")
        || lower.contains("do you trust the files in this folder")
}

public func parseClaudeUsagePTY(_ output: String, now: Double, timeZone: TimeZone = .current) -> ProviderUsage? {
    let clean = stripANSI(output)
    if isClaudeUnauthenticatedOutput(clean) { return nil }

    let lines = clean.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }

    func extractSection(matching headerPredicate: (String) -> Bool, label: String) -> QuotaWindow? {
        guard let startIdx = lines.firstIndex(where: headerPredicate) else { return nil }
        var remaining: Int?
        var resetsAt: Double?
        var resetText: String?
        let endIdx = min(lines.count, startIdx + 5)
        for idx in startIdx..<endIdx {
            let line = lines[idx]
            if idx > startIdx {
                let lower = line.lowercased()
                if lower.hasPrefix("current session") || lower.hasPrefix("current week") || lower.hasPrefix("extra usage") {
                    break
                }
            }
            if remaining == nil, let pct = parseClaudePercent(in: line) {
                remaining = pct
            }
            if resetsAt == nil && resetText == nil,
               let reset = parseClaudeReset(in: line, now: now, defaultTimeZone: timeZone) {
                resetsAt = reset.resetsAt
                resetText = reset.resetText
            }
        }
        guard let rem = remaining else { return nil }
        return QuotaWindow(label: label, remainingPercent: rem, resetsAt: resetsAt, resetText: resetText)
    }

    let sessionWindow = extractSection(matching: { line in
        let lower = line.lowercased()
        return lower.contains("current session") || lower.hasPrefix("session")
    }, label: UsagePeriod.fiveHour.title)

    let weeklyAllWindow = extractSection(matching: { line in
        let lower = line.lowercased()
        return lower.contains("current week") && lower.contains("all models")
    }, label: UsagePeriod.weekly.title)

    let weeklyFallbackWindow = weeklyAllWindow ?? extractSection(matching: { line in
        let lower = line.lowercased()
        return lower.contains("current week") && !lower.contains("sonnet") && !lower.contains("opus")
    }, label: UsagePeriod.weekly.title)

    var resetCredits: LimitResetCredits?
    for line in lines {
        if let m = firstMatch(#"(\d+)\s+(?:limit\s+)?resets?(?:\s+credits?)?\s+available"#, in: line),
           let count = Int(m[1]), count > 0 {
            var expiresAt: Double?
            if let exp = firstMatch(#"expires?\s+in\s+([^)\n]+)"#, in: line) {
                var secs: Double = 0
                var matched = false
                if let d = firstMatch(#"(\d+)\s*d"#, in: exp[1]), let days = Double(d[1]) { secs += days * 86400; matched = true }
                if let h = firstMatch(#"(\d+)\s*h"#, in: exp[1]), let hours = Double(h[1]) { secs += hours * 3600; matched = true }
                if let mins = firstMatch(#"(\d+)\s*m"#, in: exp[1]), let minutes = Double(mins[1]) { secs += minutes * 60; matched = true }
                if matched && secs > 0 { expiresAt = now + secs }
            }
            resetCredits = LimitResetCredits(available: count, expiresAt: expiresAt)
            break
        }
    }

    var windows: [QuotaWindow] = []
    if let s = sessionWindow { windows.append(s) }
    if let w = weeklyFallbackWindow { windows.append(w) }
    guard !windows.isEmpty else { return nil }
    return ProviderUsage(provider: .claude, at: now, windows: windows, tooltip: "Claude Code CLI",
                         source: "cli", resetCredits: resetCredits)
}

public func parseGeminiQuota(_ data: Data, now: Double) -> ProviderUsage? {
    guard let response = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          response["error"] == nil, let buckets = response["buckets"] as? [[String: Any]] else { return nil }
    var windows: [String: QuotaWindow] = [:]
    for bucket in buckets {
        guard let model = bucket["modelId"] as? String, !model.isEmpty,
              let fraction = bucket["remainingFraction"] as? Double,
              fraction.isFinite, (0...1).contains(fraction) else { continue }
        let type = bucket["tokenType"] as? String ?? "REQUESTS"
        let label = type == "REQUESTS" ? model : "\(model) (\(type))"
        let remaining = Int((fraction * 100).rounded(.down))
        if let existing = windows[label]?.remainingPercent, existing <= remaining { continue }
        windows[label] = QuotaWindow(label: label, remainingPercent: remaining,
                                     resetsAt: parseISO8601(bucket["resetTime"] as? String))
    }
    guard !windows.isEmpty else { return nil }
    return ProviderUsage(provider: .gemini, at: now, windows: windows.values.sorted { $0.label < $1.label }, source: "live")
}

public enum GeminiCredentials: Equatable {
    case valid(String)
    case expired
    case unavailable
}

public func geminiCredentials(home: URL, now: Double) -> GeminiCredentials {
    let url = home.appendingPathComponent(".gemini/oauth_creds.json")
    guard let data = try? Data(contentsOf: url),
          let credentials = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let expiry = credentials["expiry_date"] as? Double, expiry.isFinite,
          let token = credentials["access_token"] as? String, !token.isEmpty else { return .unavailable }
    return expiry / 1000 > now ? .valid(token) : .expired
}

public func geminiAccessToken(home: URL, now: Double) -> String? {
    guard case .valid(let token) = geminiCredentials(home: home, now: now) else { return nil }
    return token
}

public func isGeminiAuthenticationError(statusCode: Int, data: Data?) -> Bool {
    if statusCode == 401 { return true }
    guard let data = data,
          let response = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let error = response["error"] else { return false }
    if let details = error as? [String: Any], details["code"] as? Int == 401 { return true }
    let details = String(describing: error).lowercased()
    return details.contains("unauthenticated") || details.contains("invalid_grant")
        || details.contains("invalid authentication credentials") || details.contains("expired token")
        || details.contains("token expired") || details.contains("token has expired")
}

public func geminiLoginHint(now: Double) -> ProviderUsage {
    ProviderUsage(provider: .gemini, at: now, windows: [
        QuotaWindow(label: "Expired", remainingPercent: nil, resetText: "Run gemini in Terminal to refresh",
                    tooltip: "Gemini CLI login expired or was rejected. Run gemini in Terminal to refresh login.")
    ])
}
