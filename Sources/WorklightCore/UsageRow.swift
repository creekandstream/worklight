import Foundation

public enum UsageProblem: String, Equatable {
    case missingFolder = "Codex sessions folder not found"
    case unreadableFolder = "Codex sessions folder unreadable"
    case noUsableRecord = "No usable Codex rate-limit record"
}

public enum UsageReading: Equatable {
    case snapshot(Usage)
    case problem(UsageProblem)

    public func updated(now: Double) -> String? {
        guard case .snapshot(let usage) = self else { return nil }
        return "updated \(elapsed(now - usage.at)) ago"
    }

    public func row(_ period: UsagePeriod, now: Double, timeZone: TimeZone = .current) -> UsageRow {
        switch self {
        case .problem(let problem):
            return UsageRow(text: "—", tooltip: problem.rawValue)
        case .snapshot(let usage):
            guard let window = usage.window(period.rawValue) else {
                return UsageRow(text: "Not started")
            }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            formatter.dateFormat = "h:mm a"
            let observed = formatter.string(from: Date(timeIntervalSince1970: usage.at))
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let resetDate = Date(timeIntervalSince1970: window.resets_at)
            if !calendar.isDate(resetDate, inSameDayAs: Date(timeIntervalSince1970: now)) {
                formatter.dateFormat = "EEE h:mm a"
            }
            let reset = formatter.string(from: resetDate)
            if window.resets_at <= now {
                return UsageRow(text: "Reset since last check",
                                tooltip: "\(period.title) window reset at \(reset); no newer Codex reading since \(observed)")
            }
            return UsageRow(text: "resets \(reset)", remaining: window.remaining, resetsAt: window.resets_at)
        }
    }
}

public enum UsagePeriod: Int, CaseIterable {
    case fiveHour = 300
    case weekly = 10080

    public var title: String { self == .fiveHour ? "5-hour" : "Weekly" }
}

public struct UsageRow: Equatable {
    public let text: String
    public var remaining: Int? = nil
    public var tooltip: String? = nil
    public var resetsAt: Double? = nil

    public init(text: String, remaining: Int? = nil, tooltip: String? = nil, resetsAt: Double? = nil) {
        self.text = text
        self.remaining = remaining
        self.tooltip = tooltip
        self.resetsAt = resetsAt
    }

    public func relativeResetText(now: Double) -> String {
        if let resetsAt = resetsAt, resetsAt > now {
            return formatRelativeReset(resetsAt: resetsAt, now: now)
        }
        return text
    }

    public func compactResetText(now: Double, timeZone: TimeZone = .current) -> String {
        if let resetsAt = resetsAt, resetsAt > now {
            return formatCompactResetTimestamp(resetsAt, now: now, timeZone: timeZone)
        }
        if text.isEmpty && remaining == 100 {
            return "Full"
        }
        return text
    }

    public var fullTooltip: String {
        if let tooltip = tooltip, !tooltip.isEmpty { return tooltip }
        if resetsAt != nil, !text.isEmpty { return text }
        return ""
    }
}
