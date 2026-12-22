import Foundation
import WorklightCore

enum CheckError: Error { case failed(String, UInt) }
func check(_ condition: @autoclosure () throws -> Bool, _ message: String, line: UInt = #line) throws {
    guard try condition() else { throw CheckError.failed(message, line) }
}
private func record(_ json: String) throws -> Record { try JSONDecoder().decode(Record.self, from: Data(json.utf8)) }

struct Checks {
    static func processOwners() throws {
        var model = Model()
        let exited = Owner(pid: 10, seconds: 100, micros: 1)
        let reused = Owner(pid: 11, seconds: 100, micros: 2)
        let alive = Owner(pid: 12, seconds: 100, micros: 3)
        let unknown = Owner(pid: 13, seconds: 100, micros: 4)
        let cases: [(String, Evidence, Owner?)] = [
            ("exited", .start, exited), ("reused", .approval, reused), ("alive", .start, alive),
            ("unknown", .start, unknown), ("legacy", .start, nil), ("done", .completed, exited),
        ]
        for (id, event, owner) in cases {
            _ = model.apply(Signal(.codex, id, "repo", event, 105), now: 105)
            if let owner = owner {
                _ = model.apply(Signal(.codex, id, "repo", .ownerObserved, 104, owner: owner), now: 105)
            }
        }
        _ = model.apply(Signal(.codex, "alive", "repo", .heartbeat, 106), now: 106)
        let answers: [Owner: ProcessLiveness] = [exited: .exited, reused: .reused, alive: .alive, unknown: .unknown]
        let rows = model.display(at: 106).rows
        try check(Set(rowsWithExitedOwners(rows, liveness: answers).map(\.id)) == ["exited", "reused"],
                  "only active rows with a verified exit or PID reuse are dropped")
        try check(model.removeExitedOwners(answers), "verified owner loss removes rows")
        try check(Set(model.display(at: 106).rows.map(\.id)) == ["alive", "unknown", "legacy", "done"],
                  "live or unknown process, legacy row and Done survive")
        _ = model.apply(Signal(.codex, "exited", "repo", .completed, 105.5), now: 107)
        try check(model.display(at: 107).rows.contains { $0.id == "exited" && $0.state == .done },
                  "a completion written before exit can arrive after the process notification")
        model.expire(at: 405)
        try check(!model.display(at: 405).rows.contains { $0.id == "legacy" }, "legacy row expires at its usual TTL")
    }

    static func statusPills() throws {
        var model = Model()
        func apply(_ agent: Agent, _ event: Evidence, at time: Double, id: String) {
            _ = model.apply(Signal(agent, id, "", event, time), now: time, notify: false)
        }
        apply(.codex, .completed, at: 10, id: "old")
        try check(model.display(at: 10).title == "1 done", "unseen Done shows a pill")
        let acknowledged = model.display(at: 10, doneSeenAt: 10)
        try check(acknowledged.title.isEmpty && acknowledged.pills.isEmpty, "opening at the completion time clears Done")
        try check(acknowledged.rows.map(\.state) == [.done], "acknowledged Done stays in the menu")
        try check(model.display(at: 609, doneSeenAt: 10).rows.count == 1 &&
                  model.display(at: 610, doneSeenAt: 10).rows.isEmpty, "acknowledged Done keeps its usual lifetime")

        apply(.grok, .completed, at: 11, id: "new")
        let laterDone = model.display(at: 11, doneSeenAt: 10)
        try check(laterDone.title == "1 done" && laterDone.pills.first?.agents == [.grok],
                  "only the new completion and its provider return to the pill")
        apply(.codex, .start, at: 12, id: "first")
        try check(model.display(at: 12, doneSeenAt: 12).title == "1 running", "Working remains after opening")
        apply(.grok, .start, at: 13, id: "second")
        let split = model.display(at: 13, doneSeenAt: 10)
        try check(split.pills.map(\.state) == [.working, .done] && split.pills.map(\.count) == [2, 1],
                  "Working and unseen Done have separate counts")
        let opened = model.display(at: 13, doneSeenAt: 13)
        try check(opened.pills.map(\.state) == [.working] && opened.pills.map(\.count) == [2],
                  "opening the menu removes only the Done pill")
        let splitValues = StatusButtonValues(display: split) { _ in nil }
        try check(splitValues.accessibilityLabel == "2 running, 1 done" &&
                  splitValues.pills.map { $0.marks.map(\.agent) } == [[.codex], []],
                  "the split item labels both pills and shows one provider mark only in the first")
        let multiMark = splitValues.pills[0].marks[0]
        try check(multiMark.agent == .codex && multiMark.rendering == .colored(StatusRGBA(red: 1, green: 1, blue: 1, alpha: 1)),
                  "a multi-agent pill has one white active provider mark")

        apply(.claude, .approval, at: 14, id: "review")
        _ = model.apply(Signal(.grok, "second", "", .cancelled, 14), now: 14, notify: false)
        let triplet = model.display(at: 14, doneSeenAt: 10)
        try check(triplet.title == "1 needs you" && triplet.pills.map(\.state) == [.waiting, .working, .done] &&
                  triplet.pills.map(\.count) == [1, 1, 1], "all three pills appear in priority order")
        try check(StatusButtonValues(display: triplet) { _ in nil }.pills.map { $0.marks.compactMap(\.agent) } ==
                  [[.claude], [], []], "the Needs you pill gets the only marks")
        try check(model.display(at: 14, doneSeenAt: 14).pills.map(\.state) == [.waiting, .working],
                  "opening the menu never acknowledges Needs you")

        apply(.codex, .start, at: 15, id: "third")
        apply(.grok, .start, at: 16, id: "fourth")
        let running = model.display(at: 16).rows.filter { $0.state == .working }
        try check(running.count == 3 && statusProviders(in: running) == [.codex, .grok] &&
                  statusProviders(in: Array(running.reversed())) == [.codex, .grok],
                  "provider marks are unique and their order does not depend on row order")
        apply(.dot, .presence, at: 17, id: "app")
        apply(.desktop, .presence, at: 17, id: "desktop")
        try check(statusProviders(in: model.display(at: 17).rows) == [.codex, .claude, .grok, .desktop, .dot],
                  "additional providers follow the preferred providers in raw-value order")
        apply(.antigravity, .start, at: 18, id: "first")
        apply(.antigravity, .start, at: 18, id: "second")
        let withAntigravity = model.display(at: 18)
        try check(withAntigravity.rows.filter { $0.id == "first" }.count == 2, "provider-scoped session IDs")
        try check(withAntigravity.pills.first(where: { $0.state == .working })?.agents == [.codex, .grok, .antigravity],
                  "two Antigravity sessions share one mark and keep provider order")
    }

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
        try check(menuBarTint(for: .open, customColor: mediumGray) == .template, "Available ignores custom menu bar tint")
        for state in [State.working, .waiting, .done] {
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
        try check(openRow.project == "Grok Bot" && openRow.target == "Open Grok Bot", "presence falls back to the app name and launch target")
        try check(RenderedRow(openRow, now: 15).action == "Available", "presence action")

        _ = presence.apply(Signal(.desktop, "active", "", .start, 10), now: 10)
        guard let activeRow = presence.display(at: 10).rows.first else {
            throw CheckError.failed("working desktop row", #line)
        }
        try check(activeRow.project == "Claude Mac app" && activeRow.target == "Open Claude",
                  "active desktop row uses the app name and launch target")

        for id in ["one", "two", "three"] { _ = apply(.start, 10, id: id) }
        let running = m.display(at: 15)
        try check(running.title == "3 running", "running count")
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
        try check(m.display(at: 326).title == "2 done", "recently done count")
        m.options.recent = 60
        try check(m.display(at: 326).rows.isEmpty, "configurable recent")
        var replay = Model()
        _ = replay.apply(Signal(.codex, "s", "repo", .start, 100), now: 510)
        _ = replay.apply(Signal(.codex, "s", "repo", .heartbeat, 350), now: 510)
        try check(replay.display(at: 510).rows.first?.enteredAt == 100, "replay preserves state age across fresh evidence")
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
        let originalTimer = RenderedRow(before[0], now: 15).timer
        let laterTimer = RenderedRow(later[0], now: 16).timer
        let original = before.map(MenuRowIdentity.init)
        try check(originalTimer != laterTimer && menuRowUpdate(from: original, to: later.map(MenuRowIdentity.init)) == .updateTitles,
                  "elapsed time updates the row in place")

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
        let providerNames: [Agent: String] = [
            .codex: "codex", .claude: "claude", .grok: "grok", .bot: "grokbot", .antigravity: "antigravity"
        ]
        for agent in Agent.allCases {
            try check(providerIconResourceName(for: agent) == providerNames[agent],
                      "\(agent.rawValue) maps to the expected provider resource or drawn glyph")
        }
        try check(providerIconResourceName(for: nil) == nil, "idle uses a drawn glyph")

        let blue = StatusRGBA(red: 0, green: 0.48, blue: 1, alpha: 1)
        let green = StatusRGBA(red: 0.19, green: 0.82, blue: 0.35, alpha: 1)
        let black = StatusRGBA(red: 0, green: 0, blue: 0, alpha: 1)
        let translucent = StatusRGBA(red: 0, green: 0.48, blue: 1, alpha: 0.2)
        for state in [State.working, .waiting, .done] {
            try check(statusGlyphRendering(for: state, resolvedColor: blue, onDarkBar: true) == .colored(blue),
                      "active states draw in the passing color")
            for color in [black, translucent, nil] {
                try check(statusGlyphRendering(for: state, resolvedColor: color, onDarkBar: true) == .template,
                          "missing or low-contrast colors use the template")
            }
        }
        try check(statusGlyphRendering(for: nil, resolvedColor: green, onDarkBar: true) == .template,
                  "idle uses the template even with a passing color")
        try check(statusGlyphRendering(for: .open, resolvedColor: green, onDarkBar: true) == .template,
                  "Available uses the template even with a passing color")
        try check(statusGlyphRendering(for: .working, resolvedColor: black, onDarkBar: false) == .colored(black),
                  "contrast uses the current bar appearance")
        try check(statusGlyphRendering(for: .working, resolvedColor: blue, onDarkBar: true, highContrast: true) == .template,
                  "the high-contrast badge uses no state color")

        let first = GlyphKey(agent: .codex, frame: 0)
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

        var model = Model()
        let idle = StatusButtonValues(display: model.display(at: 0)) { _ in nil }
        _ = model.apply(Signal(.grok, "available", "", .presence, 1), now: 1)
        let available = StatusButtonValues(display: model.display(at: 1)) { _ in nil }
        _ = model.apply(Signal(.codex, "first", "", .start, 2), now: 2)
        let display = model.display(at: 2)
        let running = StatusButtonValues(display: display) { _ in blue }
        let animated = StatusButtonValues(display: display, frame: 1) { _ in blue }
        let recolored = StatusButtonValues(display: display, frame: 1) { _ in green }
        _ = model.apply(Signal(.codex, "second", "", .start, 3), now: 3)
        let twoRunning = StatusButtonValues(display: model.display(at: 3), frame: 1) { _ in blue }
        try check(idle.accessibilityLabel == "Worklight" && available.accessibilityLabel == "Worklight",
                  "empty activity uses the Worklight label")
        try check(available.changes(from: idle).isEmpty, "Available uses the same idle lamp")
        try check(idle.changes(from: nil) == [.image, .accessibilityLabel], "first application initializes both fields")
        try check(running.changes(from: running).isEmpty, "unchanged status needs no assignments")
        try check(running.changes(from: idle) == [.image, .accessibilityLabel], "activity updates the image and label")
        try check(animated.changes(from: running) == [.image], "an animation frame updates only the image")
        try check(recolored.changes(from: animated) == [.image], "a new pill color redraws the image")
        try check(twoRunning.changes(from: animated) == [.image, .accessibilityLabel],
                  "a count change redraws the pill and updates the label")
    }

    static func loginItem() throws {
        for status in [LoginItemStatus.enabled, .requiresApproval] {
            try check(reconcileLoginItem(savedChoice: nil, status: status) == .migrate(true),
                      "preserve enabled or pending registration when migrating")
            try check(reconcileLoginItem(savedChoice: true, status: status) == .none,
                      "relaunch leaves enabled or pending registration alone")
            try check(reconcileLoginItem(savedChoice: true, status: status, userInitiated: true) == .none,
                      "repeated enable leaves enabled or pending registration alone")
            try check(reconcileLoginItem(savedChoice: false, status: status) == .unregister,
                      "a saved off choice removes enabled or pending registration")
            try check(reconcileLoginItem(savedChoice: false, status: status, userInitiated: true) == .unregister,
                      "explicit disable removes enabled or pending registration")
        }
        try check(reconcileLoginItem(savedChoice: nil, status: .inactive) == .migrate(false),
                  "migrate a fresh install with login disabled")
        try check(reconcileLoginItem(savedChoice: true, status: .inactive) == .none,
                  "a rebuild with no visible registration waits for explicit enable")
        try check(reconcileLoginItem(savedChoice: true, status: .inactive, userInitiated: true) == .register,
                  "explicit enable may register an inactive service")
        try check(reconcileLoginItem(savedChoice: false, status: .inactive) == .none &&
                  reconcileLoginItem(savedChoice: false, status: .inactive, userInitiated: true) == .none,
                  "relaunch and repeated disable leave unregistered builds alone")

        let outside = loginItemErrorGuidance(bundlePath: "/tmp/out/Worklight.app",
                                             status: .inactive,
                                             errorDescription: "Operation not permitted")
        try check(outside.title == "Move Worklight to Applications" && !outside.showOpenLoginItems,
                  "running outside Applications guides user to move app")

        let approval = loginItemErrorGuidance(bundlePath: "/Applications/Worklight.app",
                                              status: .requiresApproval,
                                              errorDescription: "Operation not permitted")
        try check(approval.showOpenLoginItems && approval.title.contains("Approval"),
                  "requiresApproval shows Open Login Items guidance")

        let blocked = loginItemErrorGuidance(bundlePath: "/Applications/Worklight.app",
                                             status: .inactive,
                                             errorDescription: "Operation not permitted")
        try check(blocked.showOpenLoginItems && blocked.message.contains("Operation not permitted"),
                  "blocked in Applications includes reason and Open Login Items")

        let fixtureHome = "/tmp/worklight-fixture-home"
        try check(isBundleInApplications("/Applications/Worklight.app", homeDirectory: fixtureHome),
                  "system Applications bundle is allowed")
        try check(isBundleInApplications(fixtureHome + "/Applications/Worklight.app", homeDirectory: fixtureHome),
                  "user Applications bundle is allowed")
        try check(!isBundleInApplications("/tmp/out/Worklight.app", homeDirectory: fixtureHome),
                  "bundle outside Applications is rejected")

        let eperm = NSError(domain: "SMAppServiceErrorDomain", code: Int(EPERM),
                            userInfo: [NSLocalizedDescriptionKey: "Operation not permitted"])
        let otherError = NSError(domain: "SMAppServiceErrorDomain", code: 99,
                                 userInfo: [NSLocalizedDescriptionKey: "Service unavailable"])
        try check(shouldFallbackToLaunchAgent(bundlePath: "/Applications/Worklight.app",
                                              error: eperm, homeDirectory: fixtureHome),
                  "EPERM in /Applications triggers LaunchAgent fallback")
        try check(shouldFallbackToLaunchAgent(bundlePath: fixtureHome + "/Applications/Worklight.app",
                                              error: eperm, homeDirectory: fixtureHome),
                  "EPERM in user Applications triggers LaunchAgent fallback")
        try check(!shouldFallbackToLaunchAgent(bundlePath: "/tmp/out/Worklight.app",
                                               error: eperm, homeDirectory: fixtureHome),
                  "EPERM outside Applications does not trigger LaunchAgent fallback")
        try check(!shouldFallbackToLaunchAgent(bundlePath: "/Applications/Worklight.app",
                                               error: otherError, homeDirectory: fixtureHome),
                  "unrelated error does not trigger LaunchAgent fallback")

        try check(effectiveLoginItemStatus(serviceStatus: .inactive, launchAgentInstalled: true) == .enabled,
                  "installed LaunchAgent marks login enabled when SMAppService is inactive")
        try check(effectiveLoginItemStatus(serviceStatus: .requiresApproval, launchAgentInstalled: true) == .enabled,
                  "installed LaunchAgent marks login enabled")
        try check(effectiveLoginItemStatus(serviceStatus: .requiresApproval, launchAgentInstalled: false) == .requiresApproval,
                  "requiresApproval preserved without LaunchAgent")
        try check(effectiveLoginItemStatus(serviceStatus: .inactive, launchAgentInstalled: false) == .inactive,
                  "inactive when neither SMAppService nor LaunchAgent is active")

        let tempHome = FileManager.default.temporaryDirectory.appendingPathComponent("worklight-login-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempHome) }
        let launchAgent = LoginLaunchAgent(homeDirectory: tempHome)
        try check(!launchAgent.isInstalled, "LaunchAgent is absent initially")
        try launchAgent.install(bundlePath: "/Applications/Worklight.app")
        try check(launchAgent.isInstalled, "LaunchAgent plist exists after install")
        try check(launchAgent.plistURL.lastPathComponent == "com.creekandstream.worklight.plist",
                  "LaunchAgent uses expected plist filename")
        let plistRaw = try Data(contentsOf: launchAgent.plistURL)
        let parsed = try PropertyListSerialization.propertyList(from: plistRaw, format: nil) as? [String: Any]
        try check(parsed?["Label"] as? String == "com.creekandstream.worklight", "plist Label matches")
        try check(parsed?["ProgramArguments"] as? [String] == ["/Applications/Worklight.app/Contents/MacOS/Worklight"],
                  "plist ProgramArguments targets bundled executable")
        try check(parsed?["RunAtLoad"] as? Bool == true, "plist RunAtLoad is true")
        try check(parsed?["KeepAlive"] as? Bool == false, "plist KeepAlive is false")

        let activeStatus = effectiveLoginItemStatus(serviceStatus: .inactive, launchAgentInstalled: launchAgent.isInstalled)
        try check(reconcileLoginItem(savedChoice: true, status: activeStatus) == .none,
                  "reconcile keeps enabled LaunchAgent")
        try check(reconcileLoginItem(savedChoice: false, status: activeStatus, userInitiated: true) == .unregister,
                  "turning off triggers unregister when LaunchAgent is installed")

        try launchAgent.remove()
        try check(!launchAgent.isInstalled, "LaunchAgent plist removed cleanly")
        try launchAgent.remove()
        try check(!launchAgent.isInstalled, "repeated LaunchAgent remove is a no-op")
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
            case .antigravity:
                try check(try hook("PreInvocation") == .start, "Antigravity turn start")
                try check(try hook("AskQuestion") == .approval && hook("PostToolUse") == .progress, "Antigravity question")
                try check(try hook("Stop") == .completed && hook("TurnCancelled") == .cancelled, "Antigravity turn end")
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
        try check(reader.usage?.window(300)?.remaining == 85 && reader.usage?.window(10080)?.remaining == 19, "remaining windows")
        try check(reader.scan(now: now + 10).isEmpty, "unchanged rollout at reset")
        let expired = reader.usage?.window(300)
        try check(expired?.remaining == 85 && expired?.resets_at == Double(Int(now) + 10), "expired usage retains its last stored values")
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
        let antigravityPath = reader.roots[2].appendingPathComponent(String(repeating: "b", count: 64) + ".json")
        let antigravity = """
        [{"agent":"Antigravity","id":"alpha","project":"orchard","event":"Stop","at":\(now)}]
        """
        try Data(antigravity.utf8).write(to: antigravityPath)
        try check(reader.scan(now: now).first?.event == .completed && reader.scan(now: now).isEmpty,
                  "Antigravity completion receipt is ingested once")
    }
}
