import Foundation
import WorklightCore
#if SWIFT_PACKAGE
@testable import Worklight
#endif

private let eastern = TimeZone(identifier: "America/New_York")!
private let baseNow = 1_797_576_443.0 // 2026-12-18 01:47:23 EST (06:47:23 UTC)

func checkCodexLiveRPCUsage() throws {
    let payload = """
    {
      "id": 2,
      "result": {
        "ordinaryUsageAllowed": true,
        "rateLimits": {
          "limitId": "codex",
          "primary": {
            "usedPercent": 0,
            "windowDurationMins": 300,
            "resetsAt": 1797594444
          },
          "secondary": {
            "usedPercent": 74,
            "windowDurationMins": 10080,
            "resetsAt": 1797979488
          },
          "planType": "plus"
        }
      }
    }
    """
    guard let usage = parseCodexRateLimitsRPC(Data(payload.utf8), now: baseNow) else {
        throw CheckError.failed("parse live Codex RPC payload", #line)
    }
    try check(usage.provider == .codex && usage.source == "live", "Codex provider and live source")
    try check(usage.windows.count == 2, "Codex exposes 5-hour and Weekly windows")
    try check(usage.windows[0].label == "5-hour" && usage.windows[0].remainingPercent == 100 && usage.windows[0].resetsAt == 1_797_594_444,
              "Codex 5-hour window parsed")
    try check(usage.windows[1].label == "Weekly" && usage.windows[1].remainingPercent == 26 && usage.windows[1].resetsAt == 1_797_979_488,
              "Codex Weekly window parsed")
    try check(usage.tooltip == "Codex Plus (live)", "Codex plan tooltip")

    // Fallback to rateLimitsByLimitId["codex"] and missing secondary -> Not started
    let byIdPayload = """
    {
      "id": 2,
      "result": {
        "rateLimits": { "limitId": "other", "primary": { "usedPercent": 99, "windowDurationMins": 300, "resetsAt": 1797594444 } },
        "rateLimitsByLimitId": {
          "codex": {
            "limitId": "codex",
            "primary": { "usedPercent": 35, "windowDurationMins": 300, "resetsAt": 1797594444 }
          }
        }
      }
    }
    """
    guard let partial = parseCodexRateLimitsRPC(Data(byIdPayload.utf8), now: baseNow) else {
        throw CheckError.failed("parse Codex rateLimitsByLimitId payload", #line)
    }
    let partialRows = partial.rows(now: baseNow, timeZone: eastern)
    try check(partialRows[0].row.remaining == 65, "Codex 5-hour from rateLimitsByLimitId")
    try check(partialRows[1].row.remaining == nil && partialRows[1].row.text == "Not started", "missing Codex weekly shows Not started")

    // Resolution between live Codex and local JSONL fallback
    let localJSON = """
    {"type":"event_msg","payload":{"type":"token_count","rate_limits":{
      "primary":{"window_minutes":300,"used_percent":40,"resets_at":\(baseNow + 3600)}
    }}}
    """
    let localRecord = try JSONDecoder().decode(Record.self, from: Data(localJSON.utf8))
    guard let olderLocal = Usage(localRecord, at: baseNow - 300),
          let newerLocal = Usage(localRecord, at: baseNow + 60) else {
        throw CheckError.failed("decode local Codex fixture", #line)
    }
    try check(resolveCodexUsage(live: usage, local: .snapshot(olderLocal), codexInstalled: true) == .snapshot(usage),
              "live Codex wins over older local JSONL")
    try check(resolveCodexUsage(live: usage, local: .snapshot(newerLocal), codexInstalled: true) == .codexLocal(.snapshot(newerLocal)),
              "newer local JSONL wins over older live snapshot")
    try check(resolveCodexUsage(live: nil, local: .snapshot(olderLocal), codexInstalled: true) == .codexLocal(.snapshot(olderLocal)),
              "local JSONL serves as automatic fallback when live is unavailable")
    try check(resolveCodexUsage(live: nil, local: .problem(.missingFolder), codexInstalled: false) == nil,
              "missing Codex folder is omitted when Codex is not installed")
    try check(resolveCodexUsage(live: nil, local: .problem(.missingFolder), codexInstalled: true) == .codexLocal(.problem(.missingFolder)),
              "missing Codex folder reports problem when Codex is installed")
}

func checkAntigravityUsageParsing() throws {
    let payload = """
    {
      "conversation_id": "",
      "status": "SUCCESS",
      "response": "Gemini Models\\tWeekly Limit Remaining\\t100%\\t2026-12-24T09:20:58Z\\nGemini Models\\tFive Hour Limit Remaining\\t99%\\t2026-12-18T11:45:45Z\\n",
      "num_turns": 0,
      "command": {
        "name": "usage",
        "data": {
          "groups": [
            {
              "name": "Gemini Models",
              "buckets": [
                {
                  "id": "gemini-weekly",
                  "name": "Weekly Limit Remaining",
                  "window": "weekly",
                  "remaining_fraction": 0.995883047580719,
                  "reset_time": "2026-12-24T09:20:58Z"
                },
                {
                  "id": "gemini-5h",
                  "name": "Five Hour Limit Remaining",
                  "window": "5h",
                  "remaining_fraction": 0.9856117367744446,
                  "reset_time": "2026-12-18T11:45:45Z"
                }
              ]
            },
            {
              "name": "Claude and GPT models",
              "buckets": [
                {
                  "id": "3p-weekly",
                  "name": "Weekly Limit Remaining",
                  "window": "weekly",
                  "remaining_fraction": 1
                },
                {
                  "id": "3p-5h",
                  "name": "Five Hour Limit Remaining",
                  "window": "5h",
                  "remaining_fraction": 1
                }
              ]
            }
          ]
        }
      }
    }
    """
    guard let usage = parseAntigravityUsageJSON(Data(payload.utf8), now: baseNow) else {
        throw CheckError.failed("parse live agy usage --json payload", #line)
    }
    try check(usage.provider == .antigravity, "Antigravity provider")
    try check(usage.windows.count == 4, "Antigravity exposes both Gemini and Claude / GPT pools")
    try check(usage.windows[0].group == "Gemini" && usage.windows[0].label == "5-hour" && usage.windows[0].remainingPercent == 99 && usage.windows[0].resetsAt != nil,
              "Antigravity Gemini 5-hour bucket")
    try check(usage.windows[1].group == "Gemini" && usage.windows[1].label == "Weekly" && usage.windows[1].remainingPercent == 100 && usage.windows[1].resetsAt != nil,
              "Antigravity Gemini Weekly bucket")
    try check(usage.windows[2].group == "Claude / GPT" && usage.windows[2].label == "5-hour" && usage.windows[2].remainingPercent == 100 && usage.windows[2].resetsAt == nil,
              "Antigravity Claude / GPT 5-hour bucket without reset_time")
    try check(usage.windows[3].group == "Claude / GPT" && usage.windows[3].label == "Weekly" && usage.windows[3].remainingPercent == 100 && usage.windows[3].resetsAt == nil,
              "Antigravity Claude / GPT Weekly bucket without reset_time")

    let sections = usage.sections(now: baseNow, timeZone: eastern)
    try check(sections.count == 2, "Antigravity renders two sub-group sections")
    try check(sections[0].title == "Gemini" && sections[0].rows.map(\.name) == ["5-hour", "Weekly"],
              "Antigravity Gemini section rows")
    try check(sections[1].title == "Claude / GPT" && sections[1].rows.map(\.name) == ["5-hour", "Weekly"],
              "Antigravity Claude / GPT section rows")
    try check(sections[1].rows[0].row.remaining == 100 && sections[1].rows[0].row.text == "Full",
              "Untouched Claude / GPT 5-hour bucket displays Full cleanly")
    try check(sections[1].rows[1].row.remaining == 100 && sections[1].rows[1].row.text == "Full",
              "Untouched Claude / GPT Weekly bucket displays Full cleanly")
    try check(usage.tooltip?.contains("Gemini Models") == true && usage.tooltip?.contains("Claude and GPT models") == true,
              "Antigravity tooltip summarizes both groups")

    // Single-group fallback: untouched 100% bucket with no reset_time formats as Full without sub-group header
    let untouched = """
    {
      "status": "SUCCESS",
      "command": {
        "name": "usage",
        "data": {
          "groups": [{
            "name": "Gemini Models",
            "buckets": [{ "id": "gemini-5h", "window": "5h", "remaining_fraction": 1 }]
          }]
        }
      }
    }
    """
    guard let fullUsage = parseAntigravityUsageJSON(Data(untouched.utf8), now: baseNow) else {
        throw CheckError.failed("parse untouched agy bucket", #line)
    }
    let fullSections = fullUsage.sections(now: baseNow, timeZone: eastern)
    try check(fullSections.count == 1 && fullSections[0].title == nil,
              "single-group agy payload falls back cleanly without sub-group header")
    let fullRows = fullUsage.rows(now: baseNow, timeZone: eastern)
    try check(fullRows.count == 1 && fullRows[0].row.remaining == 100 && fullRows[0].row.text == "Full",
              "untouched 100% bucket displays Full")

    // TSV response fallback (single group)
    let tsvOnly = """
    {
      "status": "SUCCESS",
      "response": "Gemini Models\\tFive Hour Limit Remaining\\t72%\\t2026-12-18T11:45:45Z\\nGemini Models\\tWeekly Limit Remaining\\t88%\\t2026-12-24T09:20:58Z\\n"
    }
    """
    guard let tsvUsage = parseAntigravityUsageJSON(Data(tsvOnly.utf8), now: baseNow) else {
        throw CheckError.failed("parse agy TSV fallback", #line)
    }
    try check(tsvUsage.windows.map(\.remainingPercent) == [72, 88], "TSV fallback parses both windows")
    try check(tsvUsage.sections(now: baseNow, timeZone: eastern).count == 1 && tsvUsage.sections(now: baseNow, timeZone: eastern)[0].title == nil,
              "single-group TSV fallback has no sub-group header")

    // TSV response fallback (multi-group grouped by column 1)
    let multiGroupTSV = """
    {
      "status": "SUCCESS",
      "response": "Gemini Models\\tFive Hour Limit Remaining\\t72%\\t2026-12-18T11:45:45Z\\nGemini Models\\tWeekly Limit Remaining\\t88%\\t2026-12-24T09:20:58Z\\nClaude and GPT models\\tFive Hour Limit Remaining\\t100%\\nClaude and GPT models\\tWeekly Limit Remaining\\t95%\\t2026-12-24T09:20:58Z\\n"
    }
    """
    guard let multiTSVUsage = parseAntigravityUsageJSON(Data(multiGroupTSV.utf8), now: baseNow) else {
        throw CheckError.failed("parse multi-group agy TSV fallback", #line)
    }
    let multiTSVSections = multiTSVUsage.sections(now: baseNow, timeZone: eastern)
    try check(multiTSVSections.count == 2, "multi-group TSV fallback produces two sections")
    try check(multiTSVSections[0].title == "Gemini" && multiTSVSections[0].rows.map(\.row.remaining) == [72, 88],
              "multi-group TSV Gemini pool")
    try check(multiTSVSections[1].title == "Claude / GPT" && multiTSVSections[1].rows.map(\.row.remaining) == [100, 95],
              "multi-group TSV Claude / GPT pool")

    // Non-SUCCESS rejected
    let failed = #"{"status":"ERROR","command":{"data":{"groups":[]}}}"#
    try check(parseAntigravityUsageJSON(Data(failed.utf8), now: baseNow) == nil, "non-SUCCESS agy payload returns nil")
}

func checkGrokUsageParsing() throws {
    let payload = """
    {
      "jsonrpc": "2.0",
      "id": 2,
      "result": {
        "config": {
          "creditUsagePercent": 9.0,
          "currentPeriod": {
            "type": "USAGE_PERIOD_TYPE_WEEKLY",
            "start": "2026-12-17T08:07:22.575+00:00",
            "end": "2026-12-24T08:07:22.575+00:00"
          },
          "prepaidBalance": {
            "val": 1000
          },
          "isUnifiedBillingUser": true,
          "billingPeriodStart": "2026-12-17T08:07:22.575+00:00",
          "billingPeriodEnd": "2026-12-24T08:07:22.575+00:00"
        },
        "subscription_tier": "SuperGrok"
      }
    }
    """
    guard let usage = parseGrokBillingRPC(Data(payload.utf8), now: baseNow) else {
        throw CheckError.failed("parse live Grok _x.ai/billing payload", #line)
    }
    try check(usage.provider == .grok && usage.source == "rpc", "Grok provider and RPC source")
    try check(usage.windows.count == 1 && usage.windows[0].label == "Weekly" && usage.windows[0].remainingPercent == 91,
              "Grok weekly remaining percent")
    try check(usage.windows[0].resetsAt != nil, "Grok weekly reset timestamp parsed")
    try check(usage.detailLabel == "Prepaid" && usage.detailValue == "$10.00", "Grok prepaid balance formatted")
    try check(usage.tooltip == "Grok SuperGrok", "Grok tier tooltip")
    let rows = usage.rows(now: baseNow, timeZone: eastern)
    try check(rows.count == 2 && rows[0].name == "Weekly" && rows[0].row.remaining == 91 &&
              rows[1].name == "Prepaid" && rows[1].row.text == "$10.00",
              "Grok rows include weekly bar and prepaid balance")

    // Zero prepaid balance omits extra row
    let zeroPrepaid = """
    {"result":{"config":{"creditUsagePercent":25,"prepaidBalance":{"val":0},"billingPeriodEnd":"2026-12-24T08:07:22Z"}}}
    """
    guard let noPrepaid = parseGrokBillingRPC(Data(zeroPrepaid.utf8), now: baseNow) else {
        throw CheckError.failed("parse Grok zero prepaid payload", #line)
    }
    try check(noPrepaid.detailLabel == nil && noPrepaid.rows(now: baseNow, timeZone: eastern).count == 1,
              "zero prepaid balance omitted")

    // Fallback CLI JSON format
    let fallbackJSON = """
    {"weekly":{"usedPercent":42,"resetsAtMs":1798099642000},"prepaidCents":2550,"tier":"Pro"}
    """
    guard let fallback = parseGrokUsageJSON(Data(fallbackJSON.utf8), now: baseNow) else {
        throw CheckError.failed("parse Grok CLI JSON fallback", #line)
    }
    try check(fallback.windows[0].remainingPercent == 58 && fallback.detailValue == "$25.50" && fallback.source == "cli",
              "Grok CLI JSON fallback parsed cleanly")
    try check(parseGrokUsageJSON(Data("not json".utf8), now: baseNow) == nil, "malformed Grok output returns nil")
}

func checkClaudePTYUsageParsing() throws {
    let ansiOutput = """
    \u{1b}[2J\u{1b}[H\u{1b}[1mClaude Code Usage\u{1b}[0m

    Current session
    \u{1b}[32m████████████░░░░░░░░░░░░░░░░░░░░░░░░░░░░\u{1b}[0m  24% used
    Resets 3:30pm (America/New_York)

    Current week (all models)
    \u{1b}[33m██████████████████████████████░░░░░░░░░░\u{1b}[0m  61% used
    Resets Dec 24, 9:00am (America/New_York)

    Current week (Sonnet only)
    ██░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░  5% used
    Resets Dec 24, 9:00am (America/New_York)
    """
    guard let usage = parseClaudeUsagePTY(ansiOutput, now: baseNow, timeZone: eastern) else {
        throw CheckError.failed("parse Claude PTY /usage output", #line)
    }
    try check(usage.provider == .claude && usage.windows.count == 2, "Claude 5-hour and Weekly windows")
    try check(usage.windows[0].label == "5-hour" && usage.windows[0].remainingPercent == 76 && usage.windows[0].resetsAt != nil,
              "Claude session window parsed with reset epoch")
    try check(usage.windows[1].label == "Weekly" && usage.windows[1].remainingPercent == 39 && usage.windows[1].resetsAt != nil,
              "Claude weekly (all models) preferred over Sonnet only")
    let rows = usage.rows(now: baseNow, timeZone: eastern)
    try check(rows[0].row.text == "resets 3:30 PM", "Claude session reset formatted cleanly: \(rows[0].row.text)")
    try check(rows[1].row.text == "resets Thu 9:00 AM", "Claude weekly reset formatted cleanly: \(rows[1].row.text)")

    // Relative reset + "% left" format
    let relativeOutput = """
    Current session
    82% left
    Resets in 2h 15m
    """
    guard let relative = parseClaudeUsagePTY(relativeOutput, now: baseNow, timeZone: eastern) else {
        throw CheckError.failed("parse Claude relative reset output", #line)
    }
    try check(relative.windows.count == 1 && relative.windows[0].remainingPercent == 82, "Claude % left parsed")
    try check(relative.windows[0].resetsAt == baseNow + 2 * 3600 + 15 * 60, "Claude relative reset timestamp")

    // Unauthenticated / login / trust prompts fail silently (nil)
    try check(isClaudeUnauthenticatedOutput("Select login method:\n1. Claude account") &&
              parseClaudeUsagePTY("Select login method:\n1. Claude account", now: baseNow, timeZone: eastern) == nil,
              "unauthenticated Claude output returns nil")
    try check(parseClaudeUsagePTY("Do you trust the files in this folder?", now: baseNow, timeZone: eastern) == nil,
              "Claude trust prompt returns nil")
    try check(isRateLimitText("HTTP 429 Too Many Requests") && !isRateLimitText("Everything ok"),
              "rate-limit detection")
}

func checkMuseUsageParsing() throws {
    let payload = """
    {
      "schemaVersion": 1,
      "allowance": {
        "tier": "Muse Code Max Usage",
        "window": {
          "usedPercent": 0,
          "resetsAtMs": 1796452519000
        },
        "weekly": {
          "usedPercent": 90,
          "resetsAtMs": 1796601600000
        },
        "asOfMs": 1796435012227,
        "source": "mint"
      },
      "reason": null,
      "hint": null
    }
    """
    guard let usage = parseMuseUsageJSON(Data(payload.utf8), now: baseNow) else {
        throw CheckError.failed("parse Muse usage --json payload", #line)
    }
    try check(usage.provider == .muse && usage.source == "mint", "Muse provider and source")
    try check(usage.at == 1_796_435_012.227, "Muse asOfMs converted to seconds")
    try check(usage.tooltip == "Muse Code Max Usage", "Muse tier tooltip")
    try check(usage.windows.count == 2, "Muse 5-hour and Weekly windows")
    try check(usage.windows[0].label == "5-hour" && usage.windows[0].remainingPercent == 100 && usage.windows[0].resetsAt == 1_796_452_519.0,
              "Muse 5-hour window parsed")
    try check(usage.windows[1].label == "Weekly" && usage.windows[1].remainingPercent == 10 && usage.windows[1].resetsAt == 1_796_601_600.0,
              "Muse weekly window parsed")

    // Idle / empty windows and unauthenticated responses return nil cleanly
    let unauthed = #"{"schemaVersion":1,"allowance":null,"reason":"not_authenticated","hint":"Run muse login"}"#
    try check(parseMuseUsageJSON(Data(unauthed.utf8), now: baseNow) == nil, "null Muse allowance returns nil")
    let emptyWindows = #"{"schemaVersion":1,"allowance":{"tier":"Muse Code","window":null,"weekly":null}}"#
    try check(parseMuseUsageJSON(Data(emptyWindows.utf8), now: baseNow) == nil, "empty Muse windows return nil")

    // Partial window (5-hour only)
    let partial = #"{"schemaVersion":1,"allowance":{"window":{"usedPercent":15,"resetsAtMs":1797600000000}}}"#
    guard let partialUsage = parseMuseUsageJSON(Data(partial.utf8), now: baseNow) else {
        throw CheckError.failed("parse partial Muse payload", #line)
    }
    try check(partialUsage.windows.count == 1 && partialUsage.windows[0].remainingPercent == 85, "partial Muse window parsed")
}

func checkBinaryLocatorAndPollBackoff() throws {
    let tempHome = FileManager.default.temporaryDirectory.appendingPathComponent("worklight-bin-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tempHome) }
    let localBin = tempHome.appendingPathComponent(".local/bin")
    let grokBin = tempHome.appendingPathComponent(".grok/bin")
    let customPathDir = tempHome.appendingPathComponent("custom-bin")
    let nodeBin = tempHome.appendingPathComponent(".local/node/bin")
    try FileManager.default.createDirectory(at: localBin, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: grokBin, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: customPathDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: nodeBin, withIntermediateDirectories: true)

    let agyFile = localBin.appendingPathComponent("agy")
    let grokFile = grokBin.appendingPathComponent("grok")
    let museFile = customPathDir.appendingPathComponent("muse")
    let nonExecClaude = localBin.appendingPathComponent("claude")
    let geminiFile = nodeBin.appendingPathComponent("gemini")
    for url in [agyFile, grokFile, museFile, nonExecClaude, geminiFile] {
        try Data("#!/bin/sh\n".utf8).write(to: url)
    }
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: agyFile.path)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: grokFile.path)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: museFile.path)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: nonExecClaude.path)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: geminiFile.path)

    try check(BinaryLocator.locate(.antigravity, home: tempHome, pathEnv: "") == agyFile.path, "locates agy in ~/.local/bin")
    try check(BinaryLocator.locate(.grok, home: tempHome, pathEnv: "") == grokFile.path, "locates grok in ~/.grok/bin")
    try check(BinaryLocator.locate(.muse, home: tempHome, pathEnv: customPathDir.path) == museFile.path, "locates muse via PATH")
    try check(BinaryLocator.locate(.gemini, home: tempHome, pathEnv: "") == geminiFile.path, "locates gemini in ~/.local/node/bin")
    try check(BinaryLocator.locate(.claude, home: tempHome, pathEnv: "") == nil, "ignores non-executable claude file")

    // Poll policy & backoff state machine
    let policy = UsagePollPolicy()
    var state = ProviderPollState()
    try check(state.shouldPoll(now: 1000, menuOpen: false, policy: policy), "initial poll allowed")
    state.record(.success, at: 1000, policy: policy)
    try check(!state.shouldPoll(now: 1030, menuOpen: true, policy: policy), "fresh data (<60s) skips menu-open poll")
    try check(state.shouldPoll(now: 1061, menuOpen: true, policy: policy), "stale data (>60s) triggers menu-open poll")
    try check(!state.shouldPoll(now: 1200, menuOpen: false, policy: policy), "background poll waits 5 minutes")
    try check(state.shouldPoll(now: 1300, menuOpen: false, policy: policy), "background poll runs at 5 minutes")

    // Error exponential backoff
    state.record(.error, at: 1300, policy: policy)
    try check(!state.shouldPoll(now: 1419, menuOpen: true, policy: policy), "first error backs off 120s")
    try check(state.shouldPoll(now: 1420, menuOpen: true, policy: policy), "retry allowed after 120s")
    state.record(.error, at: 1420, policy: policy)
    try check(!state.shouldPoll(now: 1659, menuOpen: true, policy: policy), "second error doubles backoff to 240s")

    // Rate-limit (429) backoff and wake reset
    state.record(.rateLimited, at: 2000, policy: policy)
    try check(!state.shouldPoll(now: 3000, menuOpen: true, policy: policy), "rate-limit enforces longer backoff")
    state.resetForWake()
    try check(state.shouldPoll(now: 3001, menuOpen: true, policy: policy), "wake clears transient backoff")

    // Missing/unavailable binary cools down for 10 minutes
    state.record(.unavailable, at: 4000, policy: policy)
    try check(!state.shouldPoll(now: 4599, menuOpen: true, policy: policy), "unavailable provider cools down")
    try check(state.shouldPoll(now: 4600, menuOpen: false, policy: policy), "unavailable provider rechecks after cooldown")
}

func checkGeminiQuota() throws {
    let data = Data("""
    {"buckets":[
        {"modelId":"gemini-pro","tokenType":"REQUESTS","remainingFraction":0.42,"resetTime":"2026-12-19T00:00:00Z"},
        {"modelId":"gemini-flash","tokenType":"REQUESTS","remainingFraction":1.0},
        {"modelId":"invalid","remainingFraction":2.0}
    ]}
    """.utf8)
    let usage = parseGeminiQuota(data, now: baseNow)
    try check(usage?.provider == .gemini && usage?.windows.count == 2, "separate Gemini pool")
    try check(usage?.windows.first?.remainingPercent == 100, "full quota without remainingAmount")
    try check(usage?.windows.last?.remainingPercent == 42 && usage?.windows.last?.resetsAt != nil, "fraction and reset time")
    try check(parseGeminiQuota(Data(#"{"error":{"code":401}}"#.utf8), now: baseNow) == nil, "auth failure")
    try check(parseGeminiQuota(Data(#"{"buckets":[]}"#.utf8), now: baseNow) == nil, "empty quota")
    try check(parseGeminiQuota(Data("bad response".utf8), now: baseNow) == nil, "malformed response")
}

func checkGeminiCredentials() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    try check(geminiAccessToken(home: home, now: 10) == nil, "missing credentials")
    let folder = home.appendingPathComponent(".gemini")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent("oauth_creds.json")
    try Data(#"{"access_token":"fixture","expiry_date":20000}"#.utf8).write(to: url)
    try check(geminiAccessToken(home: home, now: 10) == "fixture", "valid cached credentials")
    try check(geminiAccessToken(home: home, now: 20) == nil, "expired credentials")
    try check(geminiCredentials(home: home, now: 20) == .expired, "expired login distinguished from missing credentials")
    let hint = ProviderUsageReading.snapshot(geminiLoginHint(now: 20))
    let rows = hint.rows(now: 20)
    try check(hint.provider == .gemini && rows.count == 1, "Gemini retains a visible login status")
    try check(rows.first?.name == "Expired" && rows.first?.row.text == "Run gemini in Terminal to refresh"
              && rows.first?.row.remaining == nil,
              "login hint instructs refresh without displaying quota")
    try check(isGeminiAuthenticationError(statusCode: 401, data: nil), "HTTP authentication rejection")
    try check(isGeminiAuthenticationError(statusCode: 200, data: Data(#"{"error":{"code":401}}"#.utf8)), "authentication error payload")
    try check(isGeminiAuthenticationError(statusCode: 403, data: Data(#"{"error":{"status":"UNAUTHENTICATED"}}"#.utf8)), "API authentication rejection")
    try check(isGeminiAuthenticationError(statusCode: 400, data: Data(#"{"error":"invalid_grant"}"#.utf8)), "expired grant")
    try check(!isGeminiAuthenticationError(statusCode: 403, data: Data(#"{"error":{"status":"PERMISSION_DENIED"}}"#.utf8)), "permission error is not expired login")
    try check(!isGeminiAuthenticationError(statusCode: 429, data: nil), "rate limit is not expired login")
    try Data("invalid JSON".utf8).write(to: url)
    try check(geminiAccessToken(home: home, now: 10) == nil, "invalid credentials")
    try check(geminiCredentials(home: home, now: 10) == .unavailable, "invalid credentials do not imply expiry")
}

func checkQuotaAlerts() throws {
    var tracker = QuotaAlertTracker()
    func usage(_ remaining: Int, at: Double, reset: Double, provider: UsageProvider = .codex) -> ProviderUsage {
        ProviderUsage(provider: provider, at: at, windows: [
            QuotaWindow(label: "5-hour", remainingPercent: remaining, resetsAt: reset)
        ])
    }
    try check(tracker.observe(usage(30, at: 1, reset: 100)).isEmpty, "baseline")
    try check(tracker.observe(usage(10, at: 2, reset: 100)) == [.low("5-hour")], "threshold crossing")
    try check(tracker.observe(usage(8, at: 3, reset: 100)).isEmpty, "dedupe")
    try check(tracker.observe(usage(20, at: 4, reset: 100)).isEmpty, "temporary recovery")
    try check(tracker.observe(usage(5, at: 5, reset: 100)).isEmpty, "same-window dedupe")
    try check(tracker.observe(usage(100, at: 101, reset: 200)) == [.reset("5-hour")], "reset")
    try check(tracker.observe(usage(100, at: 102, reset: 200)).isEmpty, "reset dedupe")
    try check(tracker.observe(usage(9, at: 103, reset: 200)) == [.low("5-hour")], "new window")
    try check(tracker.observe(usage(9, at: 103, reset: 200, provider: .gemini)).isEmpty, "separate initial state")
    tracker.forget(.codex)
    try check(tracker.observe(usage(9, at: 104, reset: 200)).isEmpty, "disabled provider clears baseline")
}

func checkStandoutDefaultsAndElapsed() throws {
    let suite = "worklight-test-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = Settings(defaults: defaults)
    try check(settings.mode == .pills && settings.enabledProviders == Set(UsageProvider.allCases), "menu bar and provider defaults")
    settings.setProvider(.gemini, enabled: false)
    try check(!settings.enabledProviders.contains(.gemini) && settings.enabledProviders.contains(.antigravity), "independent Gemini toggle")
    try check(AlertPreference.allCases.allSatisfy { !defaults.bool(forKey: $0.rawValue) }, "alerts default off")
    defaults.set(true, forKey: AlertPreference.done.rawValue)
    AlertPreference.register(in: defaults)
    try check(defaults.bool(forKey: AlertPreference.done.rawValue), "saved alert preference")
    try check(elapsed(-2) == "0s" && elapsed(45) == "45s" && elapsed(240) == "4m" &&
              elapsed(4320) == "1h 12m", "elapsed working time")
}
