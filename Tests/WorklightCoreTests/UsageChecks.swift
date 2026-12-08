import Foundation
import WorklightCore

private let observed = 1_796_753_649.0 // Tuesday, 1:14:09 PM Eastern
private let eastern = TimeZone(identifier: "America/New_York")!

private func reading(includeWeekly: Bool = true) throws -> UsageReading {
    let weekly = includeWeekly ? """
    ,"secondary":{"window_minutes":10080,"used_percent":91,"resets_at":\(observed + 136_971)}
    """ : ""
    let json = """
    {"type":"event_msg","payload":{"type":"token_count","rate_limits":{
    "primary":{"window_minutes":300,"used_percent":17,"resets_at":\(observed + 698)}\(weekly)}}}
    """
    let record = try JSONDecoder().decode(Record.self, from: Data(json.utf8))
    guard let usage = Usage(record, at: observed) else { throw CocoaError(.fileReadCorruptFile) }
    return .snapshot(usage)
}

func checkCurrentUsageRow() throws {
    let snapshot = try reading()
    let now = observed + 300
    let row = snapshot.row(.fiveHour, now: now, timeZone: eastern)
    try check(row.remaining == 83 && !row.dimmed && row.text == "resets 1:25 PM", "fresh reading at the 300-second boundary")
    try check(snapshot.updated(now: now) == "updated 5m ago", "snapshot age")
}

func checkResetUsageRow() throws {
    let snapshot = try reading()
    let now = observed + 698
    let reset = snapshot.row(.fiveHour, now: now, timeZone: eastern)
    try check(reset.remaining == nil && !reset.dimmed && reset.text == "Reset since last check", "expired at reset boundary")
    try check(reset.tooltip == "5-hour window reset at 1:25 PM; no newer Codex reading since 1:14 PM", "reset tooltip")
    let weekly = snapshot.row(.weekly, now: now, timeZone: eastern)
    try check(weekly.remaining == 9 && weekly.dimmed && weekly.text == "as of 1:14 PM", "weekly window remains current")
}

func checkNotStartedUsageRow() throws {
    let row = try reading(includeWeekly: false).row(.weekly, now: observed, timeZone: eastern)
    try check(row.remaining == nil && row.text == "Not started", "snapshot without a weekly window")
}

func checkUnknownUsageRows() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let reader = Reader(home: home)
    let root = reader.roots[0]
    let now = Date().timeIntervalSince1970
    func expect(_ reason: String) throws {
        _ = reader.scan(now: now)
        guard case .problem(let problem)? = reader.usageReading else { throw CocoaError(.fileReadUnknown) }
        for period in UsagePeriod.allCases {
            let row = UsageReading.problem(problem).row(period, now: now, timeZone: eastern)
            try check(row.remaining == nil && row.text == "—" && row.tooltip == reason, "expected \(reason), got \(row.tooltip ?? row.text)")
        }
    }
    try expect("Codex sessions folder not found")
    try FileManager.default.createDirectory(at: root.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: root)
    try expect("Codex sessions folder unreadable")
    try FileManager.default.removeItem(at: root)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: now))
    let line = """
    {"timestamp":"\(stamp)","type":"event_msg","payload":{"type":"token_count","rate_limits":null}}
    """
    try Data((line + "\n").utf8).write(to: root.appendingPathComponent("rollout-fixture.jsonl"))
    try expect("No usable Codex rate-limit record")
    try expect("No usable Codex rate-limit record")
}

func checkDimmedUsageRows() throws {
    let snapshot = try reading()
    let now = observed + 301
    for period in UsagePeriod.allCases {
        let row = snapshot.row(period, now: now, timeZone: eastern)
        let reset = period == .fiveHour ? "1:25 PM" : "Thu 3:17 AM"
        try check(row.remaining != nil && row.dimmed && row.text == "as of 1:14 PM", "stale \(period.title) reading")
        try check(row.tooltip == "Last reading 1:14 PM; resets \(reset)", "stale \(period.title) tooltip")
    }
}
