import Foundation

public enum AlertPreference: String, CaseIterable {
    case needsYou, done, lowQuota, quotaReset

    public static func register(in defaults: UserDefaults) {
        defaults.register(defaults: Dictionary(uniqueKeysWithValues: allCases.map { ($0.rawValue, false) }))
    }
}

public enum MenuBarMode: String, CaseIterable {
    case pills = "Pills only"
    case quota = "Pills + tightest quota bar"

    public static let defaultsKey = "menuBarMode"
}

public enum QuotaAlert: Equatable {
    case low(String)
    case reset(String)
}

public struct QuotaAlertTracker {
    private struct Reading {
        var remaining: Int
        var resetsAt: Double?
        var warned: Bool
    }
    private var previous: [UsageProvider: [String: Reading]] = [:]

    public init() {}

    public mutating func forget(_ provider: UsageProvider) {
        previous[provider] = nil
    }

    public mutating func observe(_ usage: ProviderUsage) -> [QuotaAlert] {
        var alerts: [QuotaAlert] = []
        for window in usage.windows {
            guard let remaining = window.remainingPercent,
                  window.resetsAt.map({ $0 > usage.at }) != false else { continue }
            let windowKey = window.group.flatMap { $0.isEmpty ? nil : "\($0) \(window.label)" } ?? window.label
            let old = previous[usage.provider]?[windowKey]
            let reset = old.map { $0.remaining < 100 && remaining == 100 &&
                ($0.resetsAt == nil || $0.resetsAt! <= usage.at) } ?? false
            let newWindow = old.map { $0.resetsAt != window.resetsAt &&
                ($0.resetsAt ?? .infinity) <= usage.at } ?? false
            var warned = (reset || newWindow) ? false : old?.warned ?? false
            if reset { alerts.append(.reset(windowKey)) }
            if remaining <= 10 && !warned {
                if let old = old, old.remaining > 10 || newWindow {
                    alerts.append(.low(windowKey))
                }
                warned = true
            }
            previous[usage.provider, default: [:]][windowKey] =
                Reading(remaining: remaining, resetsAt: window.resetsAt, warned: warned)
        }
        return alerts
    }
}
