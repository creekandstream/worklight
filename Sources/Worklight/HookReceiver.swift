import CoreFoundation
import CryptoKit
import Darwin
import Foundation
import LibProc
import WorklightCore

enum HookReceiver {
    static func receive(_ provider: HookProvider, expected: String, matcher: String, home: URL) throws {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              payload["hook_event_name"] as? String == expected,
              let session = payload[provider == .grok ? "sessionId" : "session_id"] as? String,
              validID(session) else { return }

        var event = expected
        if event == "Notification" {
            let snakeCase = payload["notification_type"] as? String
            let notification = snakeCase?.isEmpty == false ? snakeCase : payload["notificationType"] as? String
            guard notification == matcher else { return }
            event = matcher
        }
        if provider == .gemini && event == "AfterAgent" {
            let response = payload["prompt_response"] as? String ?? ""
            if response == "[no response text]" || response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                event = "NoResponse"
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
        let agent: Agent = provider == .claude && host == "Claude" ? .desktop : provider.agent
        let totalTokens = provider == .gemini && event == "AfterAgent"
            ? geminiTokens(payload["transcript_path"] as? String, session: session, home: home) : nil
        let receipt = Hook(owner: owner, agent: agent, id: session, project: basename(payload["cwd"] as? String),
                           event: event, at: date.timeIntervalSince1970,
                           noBackground: (payload["background_tasks"] as? [Any])?.isEmpty == true,
                           desktop: host == "Codex", totalTokens: totalTokens)
        try record(receipt, home: home)
    }

    private static func ancestry(_ provider: HookProvider) -> (host: String?, owner: Owner?) {
        var pid = getppid()
        var seen = Set<pid_t>()
        var host: String?
        var owner: Owner?
        let names = provider.executables + (provider == .gemini ? ["node"] : [])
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

    private static func geminiTokens(_ transcript: String?, session: String, home: URL) -> Int? {
        guard let transcript = transcript, !transcript.isEmpty else { return nil }
        let file = URL(fileURLWithPath: transcript).resolvingSymlinksInPath()
        let chats = file.deletingLastPathComponent()
        let root = chats.deletingLastPathComponent().deletingLastPathComponent()
        guard file.pathExtension == "jsonl", chats.lastPathComponent == "chats",
              [".gemini/tmp", ".cache/.gemini/tmp"].contains(where: {
                  home.appendingPathComponent($0).resolvingSymlinksInPath().path == root.path
              }),
              (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let recording = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? recording.close() }
        do {
            guard let header = try recording.read(upToCount: 65_536),
                  let first = header.split(separator: 0x0a, maxSplits: 1, omittingEmptySubsequences: false).first,
                  (try JSONSerialization.jsonObject(with: Data(first)) as? [String: Any])?["sessionId"] as? String == session
            else { return nil }
            let size = try recording.seekToEnd()
            let start = size > 262_144 ? size - 262_144 : 0
            try recording.seek(toOffset: start)
            let tail = try recording.read(upToCount: Int(size - start)) ?? Data()
            let lines = tail.split(separator: 0x0a, omittingEmptySubsequences: false)
            for line in lines.dropFirst(start > 0 ? 1 : 0).dropLast().reversed() {
                guard let record = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      record["type"] as? String == "gemini",
                      let total = (record["tokens"] as? [String: Any])?["total"] as? NSNumber,
                      CFGetTypeID(total) != CFBooleanGetTypeID(),
                      !CFNumberIsFloatType(unsafeBitCast(total, to: CFNumber.self)),
                      (1...9_007_199_254_740_991).contains(total.int64Value) else { continue }
                return total.intValue
            }
        } catch {
            // A missing or changing transcript must not suppress the completion receipt.
        }
        return nil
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
            try HookFiles.write(JSONEncoder().encode(retained + [receipt]), to: url)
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
