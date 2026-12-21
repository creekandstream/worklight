import Foundation

public enum UsageProvider: String, CaseIterable, Hashable, Codable {
    case codex = "Codex"
    case antigravity = "Antigravity"
    case gemini = "Gemini CLI"
    case grok = "Grok"
    case claude = "Claude"
    case muse = "Muse Code"

    public var heading: String {
        "\(rawValue) usage"
    }
}

public struct QuotaWindow: Equatable, Codable {
    public let label: String
    public let remainingPercent: Int?
    public let resetsAt: Double?
    public let resetText: String?
    public let tooltip: String?
    public let group: String?

    public init(label: String, remainingPercent: Int?, resetsAt: Double? = nil,
                resetText: String? = nil, tooltip: String? = nil, group: String? = nil) {
        self.label = label
        self.remainingPercent = remainingPercent.map { max(0, min(100, $0)) }
        self.resetsAt = resetsAt
        self.resetText = resetText
        self.tooltip = tooltip
        self.group = group
    }
}

public struct UsageRowEntry: Equatable {
    public let name: String
    public let row: UsageRow

    public init(name: String, row: UsageRow) {
        self.name = name
        self.row = row
    }
}

public enum UsageLayoutRow: Equatable {
    case pair(left: UsageRowEntry, right: UsageRowEntry)
    case single(UsageRowEntry)
}

public struct UsageSection: Equatable {
    public let title: String?
    public let rows: [UsageRowEntry]

    public init(title: String?, rows: [UsageRowEntry]) {
        self.title = title
        self.rows = rows
    }

    public var layoutRows: [UsageLayoutRow] {
        var result: [UsageLayoutRow] = []
        var index = 0
        while index < rows.count {
            if index + 1 < rows.count {
                let first = rows[index]
                let second = rows[index + 1]
                let firstKey = first.name.lowercased()
                let secondKey = second.name.lowercased()
                if firstKey == "5-hour" && secondKey == "weekly" {
                    result.append(.pair(left: first, right: second))
                    index += 2
                    continue
                }
                if firstKey == "weekly" && secondKey == "5-hour" {
                    result.append(.pair(left: second, right: first))
                    index += 2
                    continue
                }
            }
            result.append(.single(rows[index]))
            index += 1
        }
        return result
    }
}

public struct LimitResetCredits: Equatable, Codable {
    public let available: Int
    public let expiresAt: Double?

    public init?(available: Int, expiresAt: Double? = nil) {
        guard available > 0 else { return nil }
        self.available = available
        self.expiresAt = expiresAt
    }

    public func summary(now: Double) -> String {
        let base = available == 1 ? "1 reset available" : "\(available) resets available"
        if let expiresAt = expiresAt, expiresAt > now {
            let duration = formatRelativeDuration(expiresAt - now)
            if duration == "<1m" {
                return "\(base) · expires <1m"
            }
            return "\(base) · expires in \(duration)"
        }
        return base
    }
}

public struct ProviderUsage: Equatable, Codable {
    public let provider: UsageProvider
    public let at: Double
    public let windows: [QuotaWindow]
    public let detailLabel: String?
    public let detailValue: String?
    public let tooltip: String?
    public let source: String?
    public let resetCredits: LimitResetCredits?

    public init(provider: UsageProvider, at: Double, windows: [QuotaWindow],
                detailLabel: String? = nil, detailValue: String? = nil,
                tooltip: String? = nil, source: String? = nil,
                resetCredits: LimitResetCredits? = nil) {
        self.provider = provider
        self.at = at
        self.windows = windows
        self.detailLabel = detailLabel
        self.detailValue = detailValue
        self.tooltip = tooltip
        self.source = source
        self.resetCredits = resetCredits
    }

    public func updated(now: Double) -> String {
        "updated \(elapsed(now - at)) ago"
    }

    public func rows(now: Double, timeZone: TimeZone = .current) -> [(name: String, row: UsageRow)] {
        var result: [(name: String, row: UsageRow)] = windows.map { window in
            (window.label, formatQuotaWindow(window, provider: provider, observedAt: at, now: now, timeZone: timeZone))
        }
        if let label = detailLabel, let value = detailValue, !label.isEmpty, !value.isEmpty {
            result.append((label, UsageRow(text: value, remaining: nil, tooltip: nil)))
        }
        return result
    }

    public func sections(now: Double, timeZone: TimeZone = .current, includeDetailRow: Bool = true) -> [UsageSection] {
        var order: [String?] = []
        var grouped: [String?: [UsageRowEntry]] = [:]
        for window in windows {
            let key = window.group?.isEmpty == false ? window.group : nil
            if grouped[key] == nil {
                order.append(key)
                grouped[key] = []
            }
            let row = formatQuotaWindow(window, provider: provider, observedAt: at, now: now, timeZone: timeZone)
            grouped[key]?.append(UsageRowEntry(name: window.label, row: row))
        }
        var result = order.compactMap { key -> UsageSection? in
            guard let entries = grouped[key], !entries.isEmpty else { return nil }
            return UsageSection(title: key, rows: entries)
        }
        if includeDetailRow, let label = detailLabel, let value = detailValue, !label.isEmpty, !value.isEmpty {
            let detailEntry = UsageRowEntry(name: label, row: UsageRow(text: value, remaining: nil, tooltip: nil))
            if let last = result.popLast() {
                result.append(UsageSection(title: last.title, rows: last.rows + [detailEntry]))
            } else {
                result.append(UsageSection(title: nil, rows: [detailEntry]))
            }
        }
        return result
    }
}

public enum ProviderUsageReading: Equatable {
    case snapshot(ProviderUsage)
    case codexLocal(UsageReading)

    public var provider: UsageProvider {
        switch self {
        case .snapshot(let usage): return usage.provider
        case .codexLocal: return .codex
        }
    }

    public var heading: String {
        provider.heading
    }

    public func updated(now: Double) -> String? {
        switch self {
        case .snapshot(let usage): return usage.updated(now: now)
        case .codexLocal(let reading): return reading.updated(now: now)
        }
    }

    public var tooltip: String? {
        switch self {
        case .snapshot(let usage): return usage.tooltip
        case .codexLocal: return nil
        }
    }

    public var resetCredits: LimitResetCredits? {
        switch self {
        case .snapshot(let usage): return usage.resetCredits
        case .codexLocal: return nil
        }
    }

    public func rows(now: Double, timeZone: TimeZone = .current) -> [(name: String, row: UsageRow)] {
        switch self {
        case .snapshot(let usage):
            return usage.rows(now: now, timeZone: timeZone)
        case .codexLocal(let reading):
            return UsagePeriod.allCases.map { ($0.title, reading.row($0, now: now, timeZone: timeZone)) }
        }
    }

    public func sections(now: Double, timeZone: TimeZone = .current, includeDetailRow: Bool = true) -> [UsageSection] {
        switch self {
        case .snapshot(let usage):
            return usage.sections(now: now, timeZone: timeZone, includeDetailRow: includeDetailRow)
        case .codexLocal(let reading):
            let entries = UsagePeriod.allCases.map {
                UsageRowEntry(name: $0.title, row: reading.row($0, now: now, timeZone: timeZone))
            }
            return [UsageSection(title: nil, rows: entries)]
        }
    }

    public var observedAt: Double? {
        switch self {
        case .snapshot(let usage): return usage.at
        case .codexLocal(.snapshot(let usage)): return usage.at
        case .codexLocal(.problem): return nil
        }
    }
}

public func formatRelativeDuration(_ seconds: Double) -> String {
    if !seconds.isFinite || seconds < 60 {
        return "<1m"
    }
    let totalMinutes = Int(seconds / 60)
    let days = totalMinutes / (24 * 60)
    let hours = (totalMinutes % (24 * 60)) / 60
    let minutes = totalMinutes % 60
    if days > 0 {
        return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
    }
    if hours > 0 {
        return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
    }
    return "\(minutes)m"
}

public func formatRelativeReset(resetsAt: Double, now: Double) -> String {
    let delta = resetsAt - now
    if !delta.isFinite || delta < 60 {
        return "Resets <1m"
    }
    return "Resets in \(formatRelativeDuration(delta))"
}

public func compactWindowLabel(_ label: String) -> String {
    switch label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "5-hour": return "5h"
    case "weekly": return "Wk"
    case "daily": return "Day"
    case "monthly": return "Mo"
    default: return label
    }
}

public func formatCompactResetTimestamp(_ resetsAt: Double, now: Double, timeZone: TimeZone = .current) -> String {
    let raw = formatResetTimestamp(resetsAt, now: now, timeZone: timeZone)
    return raw
        .replacingOccurrences(of: " AM", with: "a")
        .replacingOccurrences(of: " PM", with: "p")
}

public func formatResetTimestamp(_ resetsAt: Double, now: Double, timeZone: TimeZone = .current) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "h:mm a"
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let resetDate = Date(timeIntervalSince1970: resetsAt)
    if !calendar.isDate(resetDate, inSameDayAs: Date(timeIntervalSince1970: now)) {
        formatter.dateFormat = "EEE h:mm a"
    }
    return formatter.string(from: resetDate)
}

public func formatQuotaWindow(_ window: QuotaWindow, provider: UsageProvider, observedAt: Double,
                              now: Double, timeZone: TimeZone = .current) -> UsageRow {
    guard let remaining = window.remainingPercent else {
        return UsageRow(text: window.resetText ?? "Not started", remaining: nil, tooltip: window.tooltip)
    }
    if let resetsAt = window.resetsAt, resetsAt > 0 {
        let reset = formatResetTimestamp(resetsAt, now: now, timeZone: timeZone)
        if resetsAt <= now {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            formatter.dateFormat = "h:mm a"
            let observed = formatter.string(from: Date(timeIntervalSince1970: observedAt))
            let tip = "\(window.label) window reset at \(reset); no newer \(provider.rawValue) reading since \(observed)"
            return UsageRow(text: "Reset since last check", remaining: nil, tooltip: window.tooltip ?? tip)
        }
        return UsageRow(text: "resets \(reset)", remaining: remaining, tooltip: window.tooltip, resetsAt: resetsAt)
    }
    if let resetText = window.resetText, !resetText.isEmpty {
        return UsageRow(text: resetText, remaining: remaining, tooltip: window.tooltip)
    }
    let fallbackText = remaining == 100 ? "Full" : ""
    return UsageRow(text: fallbackText, remaining: remaining, tooltip: window.tooltip)
}

public func resolveCodexUsage(live: ProviderUsage?, local: UsageReading?, codexInstalled: Bool) -> ProviderUsageReading? {
    if let live = live {
        if case .snapshot(let localSnapshot) = local, localSnapshot.at > live.at {
            return .codexLocal(.snapshot(localSnapshot))
        }
        return .snapshot(live)
    }
    if let local = local {
        switch local {
        case .snapshot:
            return .codexLocal(local)
        case .problem(let problem):
            if codexInstalled || problem != .missingFolder {
                return .codexLocal(local)
            }
            return nil
        }
    }
    return nil
}

public enum UsageProbeOutcome: Equatable {
    case success
    case unavailable
    case rateLimited
    case error
}

public struct UsagePollPolicy: Equatable {
    public let pollInterval: Double
    public let staleOnMenuOpen: Double
    public let unavailableInterval: Double
    public let baseErrorBackoff: Double
    public let maxErrorBackoff: Double
    public let baseRateLimitBackoff: Double
    public let maxRateLimitBackoff: Double

    public init(pollInterval: Double = 300,
                staleOnMenuOpen: Double = 60,
                unavailableInterval: Double = 600,
                baseErrorBackoff: Double = 120,
                maxErrorBackoff: Double = 900,
                baseRateLimitBackoff: Double = 600,
                maxRateLimitBackoff: Double = 1800) {
        self.pollInterval = pollInterval
        self.staleOnMenuOpen = staleOnMenuOpen
        self.unavailableInterval = unavailableInterval
        self.baseErrorBackoff = baseErrorBackoff
        self.maxErrorBackoff = maxErrorBackoff
        self.baseRateLimitBackoff = baseRateLimitBackoff
        self.maxRateLimitBackoff = maxRateLimitBackoff
    }
}

public struct ProviderPollState: Equatable {
    public var lastSuccess: Double?
    public var lastAttempt: Double?
    public var consecutiveFailures: Int = 0
    public var nextAllowedAttempt: Double = -.infinity

    public init() {}

    public func shouldPoll(now: Double, menuOpen: Bool, policy: UsagePollPolicy = UsagePollPolicy()) -> Bool {
        if now < nextAllowedAttempt { return false }
        guard let lastAttempt = lastAttempt else { return true }
        if menuOpen {
            let reference = lastSuccess ?? lastAttempt
            return now - reference >= policy.staleOnMenuOpen
        }
        return now - lastAttempt >= policy.pollInterval
    }

    public mutating func record(_ outcome: UsageProbeOutcome, at now: Double, policy: UsagePollPolicy = UsagePollPolicy()) {
        lastAttempt = now
        switch outcome {
        case .success:
            lastSuccess = now
            consecutiveFailures = 0
            nextAllowedAttempt = now
        case .unavailable:
            consecutiveFailures = 0
            nextAllowedAttempt = now + policy.unavailableInterval
        case .error:
            consecutiveFailures += 1
            let multiplier = pow(2.0, Double(max(0, consecutiveFailures - 1)))
            let delay = min(policy.maxErrorBackoff, policy.baseErrorBackoff * multiplier)
            nextAllowedAttempt = now + delay
        case .rateLimited:
            consecutiveFailures += 1
            let multiplier = pow(2.0, Double(max(0, consecutiveFailures - 1)))
            let delay = min(policy.maxRateLimitBackoff, policy.baseRateLimitBackoff * multiplier)
            nextAllowedAttempt = now + delay
        }
    }

    public mutating func resetForWake() {
        consecutiveFailures = 0
        nextAllowedAttempt = -.infinity
    }
}
