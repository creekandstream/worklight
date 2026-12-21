import Foundation
import WorklightCore
#if SWIFT_PACKAGE
@testable import Worklight
#endif

private let testNow = 1_797_576_443.0

func checkProviderStatusParsing() throws {
    let fallback = "https://status.openai.com"

    // Operational: returns nil so UI stays clean
    let operational = """
    {
      "page": { "name": "OpenAI", "url": "https://status.openai.com" },
      "status": { "indicator": "none", "description": "All Systems Operational" },
      "incidents": []
    }
    """
    try check(parseStatuspageSummary(Data(operational.utf8), fallbackURL: fallback) == nil,
              "operational statuspage returns nil")

    // Resolved incident with operational status stays clean
    let resolvedOnly = """
    {
      "page": { "url": "https://status.claude.com" },
      "status": { "indicator": "none", "description": "All Systems Operational" },
      "incidents": [
        { "name": "Earlier latency spike", "status": "resolved", "impact": "minor", "shortlink": "https://stspg.io/abc" }
      ]
    }
    """
    try check(parseStatuspageSummary(Data(resolvedOnly.utf8), fallbackURL: "https://status.claude.com") == nil,
              "resolved incidents are ignored when operational")

    // Degraded (minor) with active incident
    let degraded = """
    {
      "page": { "url": "https://status.claude.com" },
      "status": { "indicator": "minor", "description": "Minor Service Outage" },
      "incidents": [
        { "name": "Elevated API latency", "status": "investigating", "impact": "minor", "shortlink": "https://stspg.io/lat1" }
      ]
    }
    """
    guard let degradedIncident = parseStatuspageSummary(Data(degraded.utf8), fallbackURL: "https://status.claude.com") else {
        throw CheckError.failed("parse degraded statuspage payload", #line)
    }
    try check(degradedIncident.severity == .degraded && !degradedIncident.severity.isSevere, "degraded severity")
    try check(degradedIncident.severity.badgeLabel == "Degraded", "degraded badge label")
    try check(degradedIncident.summary == "Elevated API latency", "degraded summary from active incident")
    try check(degradedIncident.statusPageURL == "https://stspg.io/lat1", "degraded incident shortlink")

    // Major outage (no incidents array, falls back to status description and page url)
    let major = """
    {
      "page": { "url": "https://status.openai.com" },
      "status": { "indicator": "major", "description": "Partial System Outage" },
      "incidents": []
    }
    """
    guard let majorIncident = parseStatuspageSummary(Data(major.utf8), fallbackURL: fallback) else {
        throw CheckError.failed("parse major outage payload", #line)
    }
    try check(majorIncident.severity == .majorOutage && majorIncident.severity.isSevere, "major outage severity")
    try check(majorIncident.severity.badgeLabel == "Major outage", "major outage badge label")
    try check(majorIncident.summary == "Partial System Outage", "major outage falls back to status description")
    try check(majorIncident.statusPageURL == "https://status.openai.com", "major outage falls back to page URL")

    // Critical incident overrides minor top-level indicator
    let critical = """
    {
      "page": { "url": "https://status.x.ai" },
      "status": { "indicator": "minor", "description": "Minor" },
      "incidents": [
        { "name": "API unreachable", "status": "identified", "impact": "critical" }
      ]
    }
    """
    guard let criticalIncident = parseStatuspageSummary(Data(critical.utf8), fallbackURL: "https://status.x.ai") else {
        throw CheckError.failed("parse critical outage payload", #line)
    }
    try check(criticalIncident.severity == .criticalOutage && criticalIncident.severity.isSevere, "critical outage severity")
    try check(criticalIncident.summary == "API unreachable", "critical outage summary")
    try check(criticalIncident.statusPageURL == "https://status.x.ai", "critical outage fallback URL")

    // Malformed / non-statuspage / 404 HTML payloads degrade silently to nil
    try check(parseStatuspageSummary(Data("<html>404 Not Found</html>".utf8), fallbackURL: fallback) == nil,
              "HTML 404 returns nil")
    try check(parseStatuspageSummary(Data("{}".utf8), fallbackURL: fallback) == nil,
              "empty JSON object returns nil")
    try check(parseStatuspageSummary(Data("not json".utf8), fallbackURL: fallback) == nil,
              "malformed JSON returns nil")

    // Google Cloud incidents feed: active AI incident surfaced, ended & unrelated ignored
    let gcpFeed = """
    [
      {
        "end": "2026-12-18T01:00:00Z",
        "external_desc": "Resolved Vertex AI issue",
        "severity": "high",
        "status_impact": "SERVICE_OUTAGE",
        "affected_products": [{ "title": "Vertex AI" }]
      },
      {
        "end": null,
        "external_desc": "Cloud Storage regional latency",
        "severity": "medium",
        "status_impact": "SERVICE_DISRUPTION",
        "affected_products": [{ "title": "Google Cloud Storage" }]
      },
      {
        "end": null,
        "external_desc": "Elevated error rates for Gemini API",
        "severity": "high",
        "status_impact": "SERVICE_OUTAGE",
        "uri": "incidents/gemini-123",
        "affected_products": [{ "title": "Vertex AI Gemini API" }]
      }
    ]
    """
    guard let gcpIncident = parseGoogleCloudIncidents(Data(gcpFeed.utf8), fallbackURL: "https://status.cloud.google.com") else {
        throw CheckError.failed("parse active Google Cloud AI incident", #line)
    }
    try check(gcpIncident.severity == .majorOutage, "Google Cloud outage severity")
    try check(gcpIncident.summary == "Elevated error rates for Gemini API", "Google Cloud incident summary")
    try check(gcpIncident.statusPageURL == "https://status.cloud.google.com/incidents/gemini-123", "Google Cloud resolved incident URI")

    let gcpClean = """
    [
      {
        "end": null,
        "external_desc": "Unrelated BigQuery maintenance",
        "severity": "low",
        "status_impact": "SERVICE_DISRUPTION",
        "affected_products": [{ "title": "BigQuery" }]
      }
    ]
    """
    try check(parseGoogleCloudIncidents(Data(gcpClean.utf8), fallbackURL: "https://status.cloud.google.com") == nil,
              "unrelated Google Cloud incidents ignored")
    try check(parseGoogleCloudIncidents(Data("bad".utf8), fallbackURL: "https://status.cloud.google.com") == nil,
              "malformed Google Cloud feed returns nil")
}

func checkResetCreditsAndRelativeCountdowns() throws {
    // Relative reset countdown formatting
    try check(formatRelativeReset(resetsAt: testNow + 4 * 3600 + 12 * 60 + 20, now: testNow) == "Resets in 4h 12m",
              "hours and minutes countdown")
    try check(formatRelativeReset(resetsAt: testNow + 6 * 86400 + 23 * 3600 + 1800, now: testNow) == "Resets in 6d 23h",
              "days and hours countdown")
    try check(formatRelativeReset(resetsAt: testNow + 45, now: testNow) == "Resets <1m",
              "imminent countdown under 1 minute")
    try check(formatRelativeReset(resetsAt: testNow + 25 * 60, now: testNow) == "Resets in 25m",
              "minutes-only countdown")
    try check(formatRelativeReset(resetsAt: testNow + 2 * 3600, now: testNow) == "Resets in 2h",
              "exact hours countdown")

    // UsageRow relativeResetText falls back to clock text when resetsAt is absent
    let withEpoch = UsageRow(text: "resets 5:59 AM", remaining: 75, resetsAt: testNow + 4 * 3600 + 12 * 60)
    try check(withEpoch.relativeResetText(now: testNow) == "Resets in 4h 12m", "UsageRow uses relative countdown")
    let withoutEpoch = UsageRow(text: "resets 5:59 AM", remaining: 75, resetsAt: nil)
    try check(withoutEpoch.relativeResetText(now: testNow) == "resets 5:59 AM", "UsageRow falls back to clock text")

    // LimitResetCredits hides cleanly when 0 or negative
    try check(LimitResetCredits(available: 0) == nil, "0 reset credits returns nil")
    try check(LimitResetCredits(available: -1) == nil, "negative reset credits returns nil")

    // Codex RPC payload with resetCredits object + expiry
    let primaryResetAt: Double = testNow + 3600
    let creditExpiresAt: Double = testNow + 4 * 3600 + 12 * 60 + 5
    let codexWithCredits = """
    {
      "id": 2,
      "result": {
        "rateLimits": {
          "limitId": "codex",
          "primary": { "usedPercent": 20, "windowDurationMins": 300, "resetsAt": \(primaryResetAt) },
          "resetCredits": { "available": 1, "expiresAt": \(creditExpiresAt) }
        }
      }
    }
    """
    guard let codexUsage = parseCodexRateLimitsRPC(Data(codexWithCredits.utf8), now: testNow),
          let credits = codexUsage.resetCredits else {
        throw CheckError.failed("parse Codex resetCredits object", #line)
    }
    try check(credits.available == 1, "Codex reset credit count")
    try check(credits.summary(now: testNow) == "1 reset available · expires in 4h 12m",
              "Codex reset credit summary with expiry: \(credits.summary(now: testNow))")

    // Codex RPC payload with integer resetCredits and zero resetCredits
    let codexIntCredits = """
    {
      "result": {
        "rateLimits": {
          "limitId": "codex",
          "primary": { "usedPercent": 10, "windowDurationMins": 300, "resetsAt": \(primaryResetAt) },
          "limitResetCredits": 2
        }
      }
    }
    """
    guard let codexTwo = parseCodexRateLimitsRPC(Data(codexIntCredits.utf8), now: testNow) else {
        throw CheckError.failed("parse integer limitResetCredits", #line)
    }
    try check(codexTwo.resetCredits?.summary(now: testNow) == "2 resets available", "plural reset credits summary")

    let codexZeroCredits = """
    {
      "result": {
        "rateLimits": {
          "limitId": "codex",
          "primary": { "usedPercent": 10, "windowDurationMins": 300, "resetsAt": \(primaryResetAt) },
          "resetCredits": { "available": 0 }
        }
      }
    }
    """
    guard let codexZero = parseCodexRateLimitsRPC(Data(codexZeroCredits.utf8), now: testNow) else {
        throw CheckError.failed("parse zero resetCredits", #line)
    }
    try check(codexZero.resetCredits == nil, "zero reset credits hidden cleanly")

    // Real Codex app-server payload shape: result.rateLimitResetCredits with availableCount + credits[]
    let secondaryResetAt: Double = testNow + 86400
    let creditGrantedAt: Double = testNow - 3600
    let realCreditExpiresAt: Double = testNow + 7 * 86400 + 21 * 3600 + 30
    let codexRealResetCredits = """
    {
      "id": 2,
      "result": {
        "ordinaryUsageAllowed": true,
        "rateLimits": {
          "limitId": "codex",
          "primary": { "usedPercent": 12, "windowDurationMins": 300, "resetsAt": \(primaryResetAt) },
          "secondary": { "usedPercent": 76, "windowDurationMins": 10080, "resetsAt": \(secondaryResetAt) },
          "planType": "plus"
        },
        "rateLimitResetCredits": {
          "availableCount": 1,
          "credits": [
            {
              "id": "RateLimitResetCredit_fixture",
              "resetType": "codexRateLimits",
              "status": "available",
              "grantedAt": \(creditGrantedAt),
              "expiresAt": \(realCreditExpiresAt),
              "title": "Full reset (Weekly + 5 hr)"
            }
          ]
        }
      }
    }
    """
    guard let codexReal = parseCodexRateLimitsRPC(Data(codexRealResetCredits.utf8), now: testNow),
          let realCredits = codexReal.resetCredits else {
        throw CheckError.failed("parse real Codex result.rateLimitResetCredits payload", #line)
    }
    try check(realCredits.available == 1, "real Codex rateLimitResetCredits availableCount")
    try check(realCredits.summary(now: testNow) == "1 reset available · expires in 7d 21h",
              "real Codex rateLimitResetCredits summary with credit expiry: \(realCredits.summary(now: testNow))")

    // Claude PTY payload with reset credit line
    let claudeWithReset = """
    Current session
    50% used
    Resets in 2h 10m
    1 reset available (expires in 6d 23h)
    """
    guard let claudeUsage = parseClaudeUsagePTY(claudeWithReset, now: testNow) else {
        throw CheckError.failed("parse Claude PTY with reset credits", #line)
    }
    try check(claudeUsage.resetCredits?.available == 1, "Claude reset credit count parsed")
    try check(claudeUsage.resetCredits?.summary(now: testNow) == "1 reset available · expires in 6d 23h",
              "Claude reset credit expiry parsed: \(claudeUsage.resetCredits?.summary(now: testNow) ?? "nil")")

    // Settings default for providerStatus is ON
    let suite = "worklight-status-test-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = Settings(defaults: defaults)
    try check(settings.providerStatusEnabled, "provider status defaults to ON")
}

func checkCompactUsageLayoutAndFormatting() throws {
    let utc = TimeZone(secondsFromGMT: 0)!
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    // 2026-12-19 15:30:00 UTC (Saturday)
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 15, minute: 30))!.timeIntervalSince1970
    let sameDayReset = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 19, minute: 38))!.timeIntervalSince1970
    let sameDayMorning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 4, minute: 38))!.timeIntervalSince1970
    let nextWeekReset = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 4, minute: 20))!.timeIntervalSince1970

    // Compact window labels
    try check(compactWindowLabel("5-hour") == "5h", "5-hour compacts to 5h")
    try check(compactWindowLabel("Weekly") == "Wk", "Weekly compacts to Wk")
    try check(compactWindowLabel("Daily") == "Day", "Daily compacts to Day")
    try check(compactWindowLabel("Monthly") == "Mo", "Monthly compacts to Mo")
    try check(compactWindowLabel("Gemini 2.5 Pro") == "Gemini 2.5 Pro", "custom label preserved")

    // Compact reset timestamps
    try check(formatCompactResetTimestamp(sameDayReset, now: now, timeZone: utc) == "7:38p",
              "same-day PM compact reset")
    try check(formatCompactResetTimestamp(sameDayMorning, now: now, timeZone: utc) == "4:38a",
              "same-day AM compact reset")
    try check(formatCompactResetTimestamp(nextWeekReset, now: now, timeZone: utc) == "Thu 4:20a",
              "other-day compact reset")

    // UsageRow compactResetText and fullTooltip
    let activeRow = UsageRow(text: "resets 7:38 PM", remaining: 82, resetsAt: sameDayReset)
    try check(activeRow.compactResetText(now: now, timeZone: utc) == "7:38p", "active row uses compact reset")
    try check(activeRow.fullTooltip == "resets 7:38 PM", "active row preserves full reset in tooltip")

    let fullUntouched = UsageRow(text: "", remaining: 100)
    try check(fullUntouched.compactResetText(now: now, timeZone: utc) == "Full", "untouched 100% pool shows Full")

    let explicitFull = UsageRow(text: "Full", remaining: 100, tooltip: "Untouched pool")
    try check(explicitFull.compactResetText(now: now, timeZone: utc) == "Full", "explicit Full preserved")
    try check(explicitFull.fullTooltip == "Untouched pool", "explicit tooltip preserved")

    // UsageSection.layoutRows pairs 5-hour + Weekly side-by-side and leaves single windows unsplit
    let fiveHourEntry = UsageRowEntry(name: "5-hour", row: activeRow)
    let weeklyEntry = UsageRowEntry(name: "Weekly", row: UsageRow(text: "resets Thu 4:20 AM", remaining: 64, resetsAt: nextWeekReset))
    let detailEntry = UsageRowEntry(name: "Plan", row: UsageRow(text: "Plus"))
    let pairedSection = UsageSection(title: "Gemini", rows: [fiveHourEntry, weeklyEntry, detailEntry])
    try check(pairedSection.layoutRows == [
        .pair(left: fiveHourEntry, right: weeklyEntry),
        .single(detailEntry),
    ], "5-hour and Weekly pair side-by-side while trailing detail stays single")

    let reversedSection = UsageSection(title: nil, rows: [weeklyEntry, fiveHourEntry])
    try check(reversedSection.layoutRows == [
        .pair(left: fiveHourEntry, right: weeklyEntry),
    ], "Weekly then 5-hour still orders 5-hour on left and Weekly on right")

    let grokEntry = UsageRowEntry(name: "Daily", row: activeRow)
    let singleSection = UsageSection(title: nil, rows: [grokEntry])
    try check(singleSection.layoutRows == [.single(grokEntry)], "single-window provider stays single row")
}
