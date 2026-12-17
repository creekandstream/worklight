import Foundation

struct HookConfig {
    private typealias Object = [String: Any]

    private struct Entry {
        let event: String
        let matcher: String?
        let provider: HookProvider
        let helper: URL

        var group: Object {
            // Antigravity uses direct handlers for lifecycle events and grouped tool matchers.
            let command = ([helper.path, "--observe-hook", provider.rawValue, event, matcher ?? "-"]).map(quote).joined(separator: " ")
            let handler = ["type": "command", "command": command]
            if provider == .antigravity && event != "PreToolUse" && event != "PostToolUse" {
                return handler
            }
            var group: Object = ["hooks": [handler]]
            if provider == .antigravity { group["matcher"] = matcher ?? "*" }
            if let matcher = matcher { group["matcher"] = matcher }
            return group
        }

        private func quote(_ word: String) -> String {
            if word.range(of: #"\A[A-Za-z0-9_@%+=:,./-]+\z"#, options: .regularExpression) != nil { return word }
            return "'" + word.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
        }

        func isCurrent(_ candidate: Any) -> Bool {
            (candidate as? NSDictionary)?.isEqual(to: group) == true
        }

        func isLegacy(_ candidate: Any) -> Bool {
            guard provider != .antigravity else { return false }
            let prefix = "/usr/bin/python3 -IB "
            let suffix = " \(provider.rawValue) \(event) \(matcher ?? "-")"
            let matching: Object = matcher.map { ["matcher": $0] } ?? [:]
            guard var group = candidate as? Object,
                  let commands = group.removeValue(forKey: "hooks") as? [Object], commands.count == 1,
                  commands[0].count == 2, commands[0]["type"] as? String == "command",
                  let command = commands[0]["command"] as? String, command.hasPrefix(prefix), command.hasSuffix(suffix),
                  (group as NSDictionary).isEqual(to: matching) else { return false }
            let word = String(command.dropFirst(prefix.count).dropLast(suffix.count))
            let path = word.hasPrefix("'") && word.hasSuffix("'")
                ? String(word.dropFirst().dropLast()).replacingOccurrences(of: "'\"'\"'", with: "'")
                : word
            return path.hasPrefix("/") && path.hasSuffix("/scripts/observe.py") && quote(path) == word
        }
    }

    private struct Install: Codable {
        let backup: String?
        let mode: Int
    }

    private let original: Data?
    private let config: Object
    private let hooks: Object
    private let hookKey: String
    private var enabled: Bool { hookKey != "worklight" || hooks["enabled"] as? Bool != false }
    private let entries: [Entry]
    private let marker: URL
    private let install: Install?
    private let mode: Int

    init(provider: HookProvider, helper: URL, url: URL) throws {
        entries = provider.events.map { spec in
            let parts = spec.split(separator: ":", maxSplits: 1)
            return Entry(event: String(parts[0]), matcher: parts.count == 2 ? String(parts[1]) : nil,
                         provider: provider, helper: helper)
        }
        original = try HookFiles.read(url)
        config = try Self.decode(original, at: url)
        let key = provider == .antigravity ? "worklight" : "hooks"
        hookKey = key
        let hooks = config[key] as? Object ?? [:]
        self.hooks = hooks
        guard config[key] == nil || config[key] is Object,
              entries.allSatisfy({ hooks[$0.event] == nil || hooks[$0.event] is [Any] }) else {
            throw Self.invalid(url)
        }
        marker = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".worklight-install")
        if let data = try HookFiles.read(marker) {
            guard let state = try? JSONDecoder().decode(Install.self, from: data),
                  (0...0o777).contains(state.mode),
                  state.backup.map({ $0.hasPrefix(url.lastPathComponent + ".worklight-backup-")
                      && !$0.contains("/") }) ?? true else { throw Self.invalid(marker) }
            install = state
        } else {
            install = nil
        }
        mode = original == nil ? 0o600 :
            (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int ?? 0o600) & 0o777
    }

    var isConnected: Bool {
        enabled && entries.allSatisfy { entry in groups(entry.event).contains(where: entry.isCurrent) }
    }

    var hasLegacy: Bool {
        entries.contains { entry in groups(entry.event).contains(where: entry.isLegacy) }
    }

    private func groups(_ event: String) -> [Any] { hooks[event] as? [Any] ?? [] }

    func change(_ action: HookChange, at url: URL, publishHelper: () throws -> Void) throws {
        switch action {
        case .install:
            guard enabled else {
                throw HookSetupError("Enable the worklight hook in Antigravity’s /hooks menu and try again.")
            }
            try publishHelper()
            if isConnected && !hasLegacy && install != nil { return }

            var updated = hooks
            for entry in entries {
                var groups = updated[entry.event] as? [Any] ?? []
                groups.removeAll(where: entry.isLegacy)
                if !groups.contains(where: entry.isCurrent) { groups.append(entry.group) }
                updated[entry.event] = groups
            }
            var result = config
            result[hookKey] = updated
            let data = try Self.encode(result)
            let backup = try makeBackup(of: url)
            let state = install ?? Install(backup: backup, mode: mode)
            if install == nil { try HookFiles.write(JSONEncoder().encode(state), to: marker) }
            try HookFiles.write(data, to: url, mode: mode)
        case .remove:
            try remove(at: url)
        }
    }

    private func remove(at url: URL) throws {
        let priorData: Data?
        if let backup = install?.backup {
            let backupURL = url.deletingLastPathComponent().appendingPathComponent(backup)
            guard let data = try HookFiles.read(backupURL) else {
                throw HookSetupError("The Worklight backup is missing at \(backupURL.path).")
            }
            priorData = data
        } else {
            priorData = nil
        }
        let prior = try Self.decode(priorData, at: url)
        let baseline = withoutWorklight(in: prior, keepingEmptyFrom: [:]) ?? prior
        if let result = withoutWorklight(in: config, keepingEmptyFrom: baseline) {
            // With a marker, recover the exact pre-install bytes when no settings have changed.
            let restored = try install != nil && Self.encode(result) == Self.encode(prior)
            let data = restored ? priorData : try Self.encode(result)
            _ = try makeBackup(of: url)
            if let data = data {
                try HookFiles.write(data, to: url, mode: restored ? install?.mode ?? mode : mode)
            } else {
                try FileManager.default.removeItem(at: url)
            }
        }
        if install != nil { try FileManager.default.removeItem(at: marker) }
    }

    private func withoutWorklight(in config: Object, keepingEmptyFrom baseline: Object) -> Object? {
        var hooks = config[hookKey] as? Object ?? [:]
        let before = baseline[hookKey] as? Object
        var removed = false
        for event in Set(entries.map(\.event)) {
            let eventEntries = entries.filter { $0.event == event }
            guard let groups = hooks[event] as? [Any] else { continue }
            let remaining = groups.filter { group in
                !eventEntries.contains { $0.isCurrent(group) || $0.isLegacy(group) }
            }
            guard remaining.count != groups.count else { continue }
            removed = true
            if remaining.isEmpty && before?[event] == nil {
                hooks.removeValue(forKey: event)
            } else {
                hooks[event] = remaining
            }
        }
        guard removed else { return nil }
        var result = config
        if hooks.isEmpty && before == nil {
            result.removeValue(forKey: hookKey)
        } else {
            result[hookKey] = hooks
        }
        return result
    }

    private func makeBackup(of url: URL) throws -> String? {
        guard let original = original else { return nil }
        let date = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let backup = url.lastPathComponent + ".worklight-backup-" + date + "-" + UUID().uuidString
        try HookFiles.write(original, to: url.deletingLastPathComponent().appendingPathComponent(backup))
        return backup
    }

    private static func decode(_ data: Data?, at url: URL) throws -> Object {
        guard let data = data else { return [:] }
        // Foundation accepts trailing commas in JSON. Reject them without inspecting string contents.
        let pattern = #""(?:[^"\\]|\\.)*"|(,\s*[}\]])"#
        guard let text = String(data: data, encoding: .utf8),
              let tokens = try? NSRegularExpression(pattern: pattern),
              tokens.matches(in: text, range: NSRange(text.startIndex..., in: text))
                  .allSatisfy({ $0.range(at: 1).location == NSNotFound }),
              let value = try? JSONSerialization.jsonObject(with: data) as? Object else { throw invalid(url) }
        return value
    }

    private static func invalid(_ url: URL) -> HookSetupError {
        HookSetupError("Malformed hook configuration at \(url.path). Correct the JSON and try again.")
    }

    private static func encode(_ config: Object) throws -> Data {
        try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            + Data([0x0a])
    }
}
