import CryptoKit
import Darwin
import Foundation
import LibProc
import WorklightCore

enum HookReceiver {
    static func receive(_ provider: HookProvider, expected: String, matcher: String, home: URL) throws {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        let eventKey = provider == .antigravity ? "hookEventName" : "hook_event_name"
        let sessionKey = provider == .antigravity ? "conversationId" : (provider == .grok ? "sessionId" : "session_id")
        guard let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              payload[eventKey] as? String == expected,
              let session = payload[sessionKey] as? String,
              validID(session) else { return }

        var event = expected
        if event == "Notification" {
            let snakeCase = payload["notification_type"] as? String
            let notification = snakeCase?.isEmpty == false ? snakeCase : payload["notificationType"] as? String
            guard notification == matcher else { return }
            event = matcher
        }
        if provider == .antigravity {
            if event == "PreToolUse" {
                guard (payload["toolCall"] as? [String: Any])?["name"] as? String == "ask_question" else { return }
                event = "AskQuestion"
            } else if event == "Stop" {
                let reason = payload["terminationReason"] as? String
                if reason == "USER_CANCELED" || reason == "ERROR" {
                    event = "TurnCancelled"
                } else if payload["fullyIdle"] as? Bool != true {
                    return
                }
            }
        }

        var date = Date()
        if provider == .grok, let timestamp = payload["timestamp"] as? String {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions.insert(.withFractionalSeconds)
            let fractionalDate = formatter.date(from: timestamp)
            formatter.formatOptions.remove(.withFractionalSeconds)
            guard let parsed = fractionalDate ?? formatter.date(from: timestamp) else { return }
            date = parsed
        }
        let (host, owner) = ancestry(provider)
        var pool: String?
        if provider == .antigravity {
            pool = (payload["model"] as? String).flatMap { antigravityPool(model: $0) }
            if pool == nil, let pid = owner?.pid { pool = antigravityPool(arguments: processArguments(pid)) }
        }
        let agent: Agent = provider == .claude && host == "Claude" ? .desktop : provider.agent
        // The global hook file is shared with the desktop clients.
        if provider == .antigravity && owner == nil { return }
        let cwd = payload["cwd"] as? String
        let branch = resolveGitBranch(for: cwd)
        let task = extractSafeTaskSummary(from: payload, cwd: cwd, branch: branch)
        let waitReason: String?
        if event == "PermissionRequest" || event == "permission_prompt" || event == "AskQuestion" {
            let tool = (payload["tool_name"] as? String)
                ?? (payload["toolName"] as? String)
                ?? ((payload["toolCall"] as? [String: Any])?["name"] as? String)
            let reason = (payload["reason"] as? String)
                ?? (payload["permission_type"] as? String)
                ?? (payload["permissionType"] as? String)
            let message = payload["message"] as? String
            waitReason = formatNeedsYouReason(event: event, tool: tool, reason: reason, message: message)
        } else {
            waitReason = nil
        }
        let receipt = Hook(owner: owner, agent: agent, id: session, project: basename(cwd),
                           event: event, at: date.timeIntervalSince1970,
                           noBackground: (payload["background_tasks"] as? [Any])?.isEmpty == true,
                           desktop: host == "Codex", cwd: cwd, branch: branch, task: task, waitReason: waitReason, pool: pool)
        try record(receipt, home: home)
    }

    /// Argument vector of a process via sysctl (no `ps`, no network, no extra permissions).
    private static func processArguments(_ pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return [] }
        let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
        var parts = buf[4..<size].split(separator: 0, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        guard !parts.isEmpty else { return [] }
        parts.removeFirst()  // executable path
        while let first = parts.first, first.isEmpty { parts.removeFirst() }
        return Array(parts.prefix(argc))
    }

    private static func extractSafeTaskSummary(from payload: [String: Any], cwd: String?, branch: String?) -> String? {
        let keys = ["task_summary", "taskSummary", "task", "session_title", "sessionTitle", "title", "summary", "brief", "prompt"]
        let metadata = keys.map { payload[$0] as? String }
        return resolveTaskSummary(cwd: cwd, metadata: metadata, branch: branch)
    }

    private static func ancestry(_ provider: HookProvider) -> (host: String?, owner: Owner?) {
        var pid = getppid()
        var seen = Set<pid_t>()
        var host: String?
        var owner: Owner?
        let names = provider.executables
        while pid > 1 && seen.insert(pid).inserted {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_pid == pid else { break }
            var buffer = [CChar](repeating: 0, count: 4096)
            if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 {
                let path = String(cString: buffer)
                if host == nil {
                    host = ["Claude", "Codex"].first { path.contains("/\($0).app/Contents/") }
                }
                if owner == nil && names.contains((path as NSString).lastPathComponent) {
                    owner = Owner(pid: pid, seconds: info.pbi_start_tvsec, micros: info.pbi_start_tvusec)
                }
            }
            if owner != nil && host != nil { break }
            pid = pid_t(info.pbi_ppid)
        }
        return (host, owner)
    }

    private static func record(_ receipt: Hook, home: URL) throws {
        let folder = home.appendingPathComponent("Library/Caches/Worklight/hooks")
        try HookFiles.createDirectory(folder)
        let digest = SHA256.hash(data: Data("\(receipt.agent.rawValue)/\(receipt.id)".utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined() + ".json"
        try HookFiles.withLock(on: folder, exclusive: true) {
            let url = folder.appendingPathComponent(name)
            let history = try HookFiles.read(url).map { try JSONDecoder().decode([Hook].self, from: $0) } ?? []
            if let last = history.last, receipt.at < last.at { return }
            let retained = history.suffix(31).filter { $0.at > receipt.at - 3600 }
            let persistedTask = (receipt.task?.isEmpty == false)
                ? receipt.task
                : history.last(where: { $0.task?.isEmpty == false })?.task
            let persistedReceipt = Hook(
                owner: receipt.owner, agent: receipt.agent, id: receipt.id, project: receipt.project,
                event: receipt.event, at: receipt.at, noBackground: receipt.noBackground,
                desktop: receipt.desktop, cwd: receipt.cwd, branch: receipt.branch,
                task: persistedTask, waitReason: receipt.waitReason, pool: receipt.pool
            )
            try HookFiles.write(JSONEncoder().encode(retained + [persistedReceipt]), to: url)
            let files = FileManager.default
            for file in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) {
                if file.lastPathComponent.range(of: #"\A[a-f0-9]{64}\.json\z"#, options: .regularExpression) != nil,
                   let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                   modified.timeIntervalSince1970 < receipt.at - 86_400 {
                    try? files.removeItem(at: file)
                }
            }
        }
    }
}
