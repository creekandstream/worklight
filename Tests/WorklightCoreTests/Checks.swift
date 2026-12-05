import Foundation
import WorklightCore

enum CheckError: Error { case failed(String, UInt) }
private func check(_ condition: @autoclosure () throws -> Bool, _ message: String, line: UInt = #line) throws {
    guard try condition() else { throw CheckError.failed(message, line) }
}
private func record(_ json: String) throws -> Record { try JSONDecoder().decode(Record.self, from: Data(json.utf8)) }

struct Checks {
    static func model() throws {
        try statusPresentation()
        try menuRowUpdates()
        var m = Model()
        func apply(_ e: Evidence, _ t: Double, id: String = "one") -> Alert? {
            m.apply(Signal(.codex, id, "orchard", e, t), now: t)
        }
        try check(m.display(at: 0).title.isEmpty, "quiet idle")
        let mediumGray: (CGFloat, CGFloat, CGFloat, CGFloat) = (0.48, 0.48, 0.48, 1)
        try check(menuBarTint(for: m.display(at: 0).state, customColor: nil) == .template, "idle uses template tint")
        for state in [State.working, .waiting, .done, .open] {
            try check(menuBarTint(for: state, customColor: nil) == .system, "active state uses the dynamic default")
            try check(menuBarTint(for: state, customColor: mediumGray) == .custom, "custom tint contrasts with both bars")
            try check(menuBarTint(for: state, customColor: (0.02, 0.02, 0.02, 1)) == .template, "near-black tint fails on a dark bar")
            try check(menuBarTint(for: state, customColor: (0.98, 0.98, 0.98, 1)) == .template, "near-white tint fails on a light bar")
            try check(menuBarTint(for: state, customColor: (0.48, 0.48, 0.48, 0.2)) == .template, "translucent tint loses contrast")
        }

        var presence = Model()
        _ = presence.apply(Signal(.bot, "presence", "", .presence, 10), now: 10)
        guard let openRow = presence.display(at: 10).rows.first else {
            throw CheckError.failed("Grok Bot presence row", #line)
        }
        let openTitle = menuRowTitle(RenderedRow(openRow, now: 15), showTimer: true)
        try check(openRow.project == "Grok Bot" && openRow.target == "Open Grok Bot", "presence falls back to the app name and launch target")
        try check(openTitle == "Grok Bot — Available", "Available title omits repeated name, target and timer")

        _ = presence.apply(Signal(.desktop, "active", "", .start, 10), now: 10)
        guard let activeRow = presence.display(at: 10).rows.first else {
            throw CheckError.failed("working desktop row", #line)
        }
        let activeTitle = menuRowTitle(RenderedRow(activeRow, now: 15), showTimer: false)
        try check(activeRow.target == "Open Claude" && activeTitle == "Claude Mac app — Turn in progress",
                  "active title omits the repeated name and launch target")

        for id in ["one", "two", "three"] { _ = apply(.start, 10, id: id) }
        let running = m.display(at: 15)
        try check(running.title == "3 running", "running count")
        let codex = RenderedRow(running.rows[0], now: 15)
        try check(menuRowTitle(codex, showTimer: false) == "Codex · orchard — Turn in progress", "working title")
        try check(menuRowTitle(codex, showTimer: true) == "Codex · orchard — Turn in progress · Working 5s", "working title with timer")
        try check(apply(.pendingApproval, 16) == nil, "unvalidated file prompt stays silent")
        try check(apply(.approval, 16) != nil && apply(.approval, 17) == nil, "one alert per wait")
        let display = m.display(at: 18)
        try check(display.title == "1 needs you" && display.rows.first?.id == "one", "approval first")
        try check(RenderedRow(display.rows[0], now: 496).timer == "Waiting 8m", "state timer")
        _ = apply(.resolved, 20)
        try check(apply(.approval, 21) != nil, "new wait alerts again")
        _ = apply(.completed, 22, id: "two")
        try check(m.display(at: 23).rows.map(\.state) == [.waiting,.working,.done], "sort")
        m.options.mute = true
        try check(apply(.completed, 24) == nil && apply(.approval, 25, id: "three") == nil, "mute")
        m.expire(at: 326)
        try check(m.display(at: 326).rows.allSatisfy { $0.state == .done }, "expired wait clears silently")
        m.options.recent = 60
        try check(m.display(at: 326).rows.isEmpty, "configurable recent")
        var replay = Model()
        _ = replay.apply(Signal(.codex, "s", "repo", .start, 100), now: 510)
        _ = replay.apply(Signal(.codex, "s", "repo", .heartbeat, 350), now: 510)
        try check(replay.display(at: 510).rows.first?.enteredAt == 100, "replay preserves state age across fresh evidence")
        try check(replay.apply(Signal(.codex, "s", "repo", .ownerLost, 510), now: 510) == nil &&
                  replay.display(at: 510).rows.isEmpty, "verified owner loss clears silently")
        var o = Options()
        o.quiet = true
        let utc = Calendar(identifier: .iso8601)
        var calendar = utc; calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        for (minute, silent) in [(1319,false),(1320,true),(0,true),(419,true),(420,false)] {
            try check(o.silent(at: Double(minute * 60), calendar: calendar) == silent, "overnight quiet hours")
        }
        o.startMinute = 600; o.endMinute = 720
        try check(o.silent(at: 39600, calendar: calendar) && !o.silent(at: 43200, calendar: calendar), "daytime quiet hours")
        m.options = o; m.options.startMinute = 0; m.options.endMinute = 0
        try check(apply(.approval, 1000) == nil, "quiet wait")
        _ = apply(.cancelled, 1005)
        _ = m.apply(Signal(.codex,"one","orchard",.start,1002), now: 1006)
        try check(m.display(at: 1006).rows.isEmpty, "late start after cancellation")
    }

    private static func menuRowUpdates() throws {
        var model = Model()
        _ = model.apply(Signal(.codex, "shared", "orchard", .start, 10), now: 10)
        let before = model.display(at: 15).rows
        let later = model.display(at: 16).rows
        let originalTitle = menuRowTitle(RenderedRow(before[0], now: 15), showTimer: true)
        let laterTitle = menuRowTitle(RenderedRow(later[0], now: 16), showTimer: true)
        let original = before.map(MenuRowIdentity.init)
        try check(originalTitle != laterTitle && menuRowUpdate(from: original, to: later.map(MenuRowIdentity.init)) == .updateTitles,
                  "elapsed time changes the title in place")

        _ = model.apply(Signal(.grok, "shared", "garden", .start, 16), now: 16)
        let added = model.display(at: 16).rows.map(MenuRowIdentity.init)
        try check(menuRowUpdate(from: original, to: added) == .rebuild, "adding a session rebuilds the rows")
        try check(menuRowUpdate(from: added, to: Array(added.reversed())) == .updateTitles,
                  "priority changes keep the same items in their current order")
        _ = model.apply(Signal(.codex, "shared", "orchard", .cancelled, 17), now: 17)
        let removed = model.display(at: 17).rows.map(MenuRowIdentity.init)
        try check(menuRowUpdate(from: added, to: removed) == .rebuild, "removing a session rebuilds the rows")
        try check(menuRowUpdate(from: original, to: removed) == .rebuild, "the same session ID from a different agent rebuilds the rows")
    }

    private static func statusPresentation() throws {
        let providerNames: [Agent: String] = [.codex: "codex", .claude: "claude", .grok: "grok", .bot: "grokbot"]
        for agent in Agent.allCases {
            try check(providerIconResourceName(for: agent) == providerNames[agent],
                      "\(agent.rawValue) maps to the expected provider resource or drawn glyph")
        }
        try check(providerIconResourceName(for: nil) == nil, "idle uses a drawn glyph")

        let blue = StatusRGBA(red: 0, green: 0.48, blue: 1, alpha: 1)
        let green = StatusRGBA(red: 0.19, green: 0.82, blue: 0.35, alpha: 1)
        let black = StatusRGBA(red: 0, green: 0, blue: 0, alpha: 1)
        let translucent = StatusRGBA(red: 0, green: 0.48, blue: 1, alpha: 0.2)
        for state in [State.working, .waiting, .done, .open] {
            try check(statusGlyphRendering(for: state, resolvedColor: blue, onDarkBar: true) == .colored(blue),
                      "active states draw in the passing color")
            for color in [black, translucent, nil] {
                try check(statusGlyphRendering(for: state, resolvedColor: color, onDarkBar: true) == .template,
                          "missing or low-contrast colors use the template")
            }
        }
        try check(statusGlyphRendering(for: nil, resolvedColor: green, onDarkBar: true) == .template,
                  "idle uses the template even with a passing color")
        try check(statusGlyphRendering(for: .open, resolvedColor: green, onDarkBar: true) == .colored(green),
                  "Available renders green on a dark bar")
        try check(statusGlyphRendering(for: .open, resolvedColor: green, onDarkBar: true, highContrast: true) == .template,
                  "Available uses the template in high contrast")
        try check(statusGlyphRendering(for: .working, resolvedColor: black, onDarkBar: false) == .colored(black),
                  "contrast uses the current bar appearance")
        try check(statusGlyphRendering(for: .working, resolvedColor: blue, onDarkBar: true, highContrast: true) == .template,
                  "the high-contrast badge uses no state color")

        let first = GlyphKey(agent: .codex, frame: 0)
        let runningKey = GlyphKey(agent: .codex, rendering: .colored(blue), appearanceName: "Dark")
        let next = GlyphKey(agent: .codex, frame: 1, rendering: .colored(blue), appearanceName: "Dark")
        let otherColor = GlyphKey(agent: .codex, frame: 1, rendering: .colored(green), appearanceName: "Dark")
        let otherAppearance = GlyphKey(agent: .codex, frame: 1, rendering: .colored(blue), appearanceName: "Light")
        let fallback = GlyphKey(agent: .codex, frame: 1, highContrast: true)
        let cache = [first: "first", next: "next", fallback: "fallback", GlyphKey(agent: .grok): "Grok"]
        try check(cache[GlyphKey(agent: .codex, frame: 0)] == "first", "equal agent and frame reuse the cache key")
        try check(cache.count == 4, "frames, badge and agent glyphs have distinct cache keys")
        try check(cache[GlyphKey(agent: .codex, frame: 1, rendering: .colored(blue), appearanceName: "Dark")] == "next",
                  "identical inputs reuse the colored cache key")
        try check(cache[otherColor] == nil && cache[otherAppearance] == nil,
                  "color and appearance each change the cache key")

        let idle = StatusButtonValues(image: GlyphKey(agent: nil), title: "")
        let running = StatusButtonValues(image: runningKey, title: "1 running")
        let available = StatusButtonValues(image: otherColor, title: "", state: .open)
        try check(available.accessibilityLabel == "Worklight, Available", "the Available glyph has a state label")
        let needsYou = StatusButtonValues(image: otherColor, title: "1 needs you")
        for values in [running, needsYou] {
            try check(values.titleColor == values.image.rendering.color && values.titleColor != nil,
                      "the status title uses the glyph color")
        }
        let animated = StatusButtonValues(image: next, title: "1 running")
        let highContrast = StatusButtonValues(image: fallback, title: "1 running")
        let twoRunning = StatusButtonValues(image: next, title: "2 running")
        let recolored = StatusButtonValues(image: otherColor, title: animated.title)
        let appearanceChanged = StatusButtonValues(image: otherAppearance, title: animated.title)
        try check(idle.changes(from: nil) == [.image, .title, .imagePosition, .accessibilityLabel],
                  "first application initializes all fields")
        try check(running.changes(from: running).isEmpty && idle.changes(from: idle).isEmpty,
                  "unchanged status needs no assignments")
        try check(running.changes(from: idle) == [.image, .title, .imagePosition, .accessibilityLabel],
                  "an idle-to-running change updates each affected field")
        try check(animated.changes(from: running) == [.image], "an animation frame updates only the image")
        try check(highContrast.changes(from: animated) == [.image, .title], "high contrast changes the image and title style")
        try check(recolored.changes(from: animated) == [.image, .title], "a color change redraws the image and the title")
        try check(appearanceChanged.changes(from: animated) == [.image], "the image redraws after an appearance change")
        try check(twoRunning.changes(from: animated) == [.title, .accessibilityLabel],
                  "a title change preserves the position when the title stays visible")
    }

    static func adapters() throws {
        for agent in Agent.allCases {
            let a = adapter(agent)
            var c = Context(); c.id = "fixture"; c.project = "orchard"
            func hook(_ event: String, empty: Bool = false) throws -> Evidence? {
                let envelope: [String: Any] = ["agent": agent.rawValue, "id": c.id, "project": c.project,
                                               "event": event, "at": 10, "noBackground": empty]
                let data = try JSONSerialization.data(withJSONObject: envelope)
                let h = try JSONDecoder().decode(Hook.self, from: data)
                return a.read(.hook(h), context: &c, at: 10)?.event
            }
            func read(_ json: String) throws -> Evidence? {
                a.read(.record(try record(json)), context: &c, at: 10)?.event
            }
            try check(a.read(.presence, context: &c, at: 10)?.event == .presence, "presence")
            switch agent {
            case .bot, .dot:
                for e in ["UserPromptSubmit","permission_prompt","Stop","SessionEnd"] {
                    try check(try hook(e) == nil, "presence-only hook")
                }
                for e in ["turn_started","permission_requested","turn_ended","turn_aborted"] {
                    try check(try read("{\"type\":\"\(e)\"}") == nil, "presence-only record")
                }
            case .codex:
                try check(try read(#"{"type":"event_msg","payload":{"type":"task_started","turn_id":"a"}}"#) == .start, "start")
                try check(try hook("PermissionRequest") == .approval && hook("PostToolUse") == .resolved, "approval lifecycle")
                try check(try read(#"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"b"}}"#) == nil, "old turn")
                try check(try read(#"{"type":"event_msg","payload":{"type":"task_complete","error":{"message":"fixture"}}}"#) == .cancelled, "failed completion")
                try check(try read(#"{"type":"event_msg","payload":{"type":"turn_aborted"}}"#) == .cancelled, "abort")
                try check(try read(#"{"type":"event_msg","payload":{"type":"task_complete"}}"#) == .completed, "confirmed completion")
            case .claude, .desktop:
                try check(try hook("UserPromptSubmit") == .start && hook("permission_prompt") == .approval, "Claude wait")
                try check(try hook("PermissionDenied") == .progress, "clear prompt")
                try check(try hook("Stop") == nil && hook("idle_prompt") == nil, "ambiguous gate")
                try check(try hook("Stop", empty: true) == nil && hook("PostToolUse") == .progress && hook("idle_prompt") == nil, "continuation")
                try check(try hook("Stop", empty: true) == nil && hook("idle_prompt") == .completed, "settled stop")
                try check(try hook("StopFailure") == .cancelled && hook("SessionEnd") == .cancelled, "Claude failure and exit")
            case .grok:
                try check(try read(#"{"type":"turn_started","turn_number":1}"#) == .start, "Grok start")
                try check(try read(#"{"type":"phase_changed","phase":"permission_prompt"}"#) == nil, "policy phase alone")
                try check(try read(#"{"type":"permission_requested","tool_name":"fixture"}"#) == .pendingApproval, "paired phase and request")
                try check(try hook("permission_prompt") == .approval, "visible approval")
                try check(try read(#"{"type":"permission_resolved","tool_name":"fixture"}"#) == .resolved, "Grok resolution")
                try check(try read(#"{"type":"turn_ended","outcome":"completed"}"#) == .completed, "Grok done")
                try check(try read(#"{"type":"turn_ended","outcome":"cancelled"}"#) == .cancelled, "Grok cancellation")
            }
        }
    }

    static func disk() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let reader = Reader(home: home)
        for root in reader.roots { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
        let url = reader.roots[0].appendingPathComponent("rollout-fixture.jsonl")
        let now = Date().timeIntervalSince1970
        let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: now))
        func line(_ type: String, _ payload: String) -> String {
            "{\"timestamp\":\"\(stamp)\",\"type\":\"\(type)\",\"payload\":\(payload)}"
        }
        let meta = line("session_meta", #"{"id":"alpha","cwd":"/scratch/orchard"}"#)
        let start = line("event_msg", #"{"type":"task_started","turn_id":"a"}"#)
        let limits = line("event_msg", """
        {"type":"token_count","rate_limits":{"secondary":{"window_minutes":300,"used_percent":15,"resets_at":\(Int(now)+10)},"primary":{"window_minutes":10080,"used_percent":81,"resets_at":\(Int(now)+100)}}}
        """)
        try Data((meta + "\n" + start).utf8).write(to: url)
        try check(reader.scan(now: now).isEmpty, "partial JSONL")
        let f = try FileHandle(forWritingTo: url)
        try f.seekToEnd(); try f.write(contentsOf: Data(("\n" + limits + "\n").utf8)); try f.close()
        let signals = reader.scan(now: now)
        try check(signals.first?.id == "alpha" && signals.first?.project == "orchard", "rollout identity")
        try check(reader.scan(now: now).isEmpty, "append cursor deduplication")
        try check(reader.usage?.window(300, now: now)?.remaining == 85 && reader.usage?.window(10080, now: now)?.remaining == 19, "remaining windows")
        try check(reader.usage?.window(300, now: now+10) == nil, "expired usage")
        try Data((meta + "\n" + start + "\n").utf8).write(to: url, options: .atomic)
        try check(reader.scan(now: now).first?.event == .start, "rotation")
        let dir = reader.roots[1].appendingPathComponent("repo/session")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"info":{"id":"groksession","cwd":"/scratch/garden"}}"#.utf8).write(to: dir.appendingPathComponent("summary.json"))
        try Data("{\"ts\":\"\(stamp)\",\"type\":\"turn_started\",\"turn_number\":1}\n".utf8).write(to: dir.appendingPathComponent("events.jsonl"))
        try check(reader.scan(now: now).first?.project == "garden", "Grok summary plus events")
        let path = reader.roots[2].appendingPathComponent(String(repeating: "a", count: 64) + ".json")
        let h = "[{\"agent\":\"Codex\",\"id\":\"alpha\",\"project\":\"orchard\",\"event\":\"PermissionRequest\",\"at\":\(now)}]"
        try Data(h.utf8).write(to: path)
        try check(reader.scan(now: now).first?.event == .approval && reader.scan(now: now).isEmpty, "hook ingestion")
    }
}
