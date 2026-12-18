import Foundation

/// Resolves the current git branch (or short 7-char hash on detached HEAD) for `cwd`
/// by reading `.git/HEAD` directly, handling worktree `.git` gitdir pointer files
/// without spawning any `git` subprocess.
public func resolveGitBranch(for cwd: String?) -> String? {
    guard let raw = cwd?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
    let fm = FileManager.default
    var dir = URL(fileURLWithPath: raw, isDirectory: true).standardizedFileURL
    for _ in 0..<16 {
        let dotGit = dir.appendingPathComponent(".git")
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath: dotGit.path, isDirectory: &isDirectory) {
            let headURL: URL
            if isDirectory.boolValue {
                headURL = dotGit.appendingPathComponent("HEAD")
            } else {
                guard let pointer = readSmallUTF8(dotGit, limit: 4096) else { return nil }
                let trimmed = pointer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.lowercased().hasPrefix("gitdir:") else { return nil }
                let gitDirPath = trimmed.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !gitDirPath.isEmpty else { return nil }
                let gitDirURL: URL
                if gitDirPath.hasPrefix("/") {
                    gitDirURL = URL(fileURLWithPath: gitDirPath, isDirectory: true).standardizedFileURL
                } else {
                    gitDirURL = dir.appendingPathComponent(gitDirPath, isDirectory: true).standardizedFileURL
                }
                headURL = gitDirURL.appendingPathComponent("HEAD")
            }
            return parseGitHead(readSmallUTF8(headURL, limit: 1024))
        }
        let parent = dir.deletingLastPathComponent()
        if parent.path == dir.path { break }
        dir = parent
    }
    return nil
}

public func parseGitHead(_ content: String?) -> String? {
    guard let raw = content else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if trimmed.hasPrefix("ref: ") {
        let ref = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        if ref.hasPrefix("refs/heads/") {
            let branch = String(ref.dropFirst("refs/heads/".count))
            return branch.isEmpty ? nil : branch
        }
        if ref.hasPrefix("refs/") {
            let shortRef = String(ref.dropFirst("refs/".count))
            return shortRef.isEmpty ? nil : shortRef
        }
        return ref.isEmpty ? nil : ref
    }
    if (7...64).contains(trimmed.count) && trimmed.allSatisfy(\.isHexDigit) {
        return String(trimmed.prefix(7))
    }
    return nil
}

private func readSmallUTF8(_ url: URL, limit: Int) -> String? {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: limit), !data.isEmpty else { return nil }
    return String(data: data, encoding: .utf8)
}

/// Sanitizes and truncates a single-line task/prompt summary.
public func sanitizeTaskSummary(_ raw: String?, maxLength: Int = 48) -> String? {
    guard let raw = raw, maxLength > 1 else { return nil }
    var cleaned = ""
    cleaned.reserveCapacity(min(raw.count, maxLength * 2))
    var lastWasSpace = true
    for scalar in raw.unicodeScalars {
        if CharacterSet.newlines.contains(scalar) || CharacterSet.whitespaces.contains(scalar) {
            if !lastWasSpace {
                cleaned.append(" ")
                lastWasSpace = true
            }
        } else if !CharacterSet.controlCharacters.contains(scalar) {
            cleaned.unicodeScalars.append(scalar)
            lastWasSpace = false
        }
    }
    var trimmed = cleaned.trimmingCharacters(in: .whitespaces)
    while trimmed.hasPrefix("#") {
        trimmed = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
    }
    if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("> ") {
        trimmed = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
    }
    guard !trimmed.isEmpty else { return nil }
    if trimmed.count <= maxLength { return trimmed }
    let prefix = String(trimmed.prefix(maxLength - 1)).trimmingCharacters(in: .whitespaces)
    return prefix.isEmpty ? nil : prefix + "…"
}

/// Extracts a short 1-line summary from the most recent `TASK-queue-*.md` in `cwd`, if present.
public func extractTaskQueueSummary(in cwd: String?) -> String? {
    guard let cwd = cwd, !cwd.isEmpty else { return nil }
    let dir = URL(fileURLWithPath: cwd, isDirectory: true)
    guard let entries = try? FileManager.default.contentsOfDirectory(
        at: dir,
        includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
        options: [.skipsHiddenFiles]
    ) else { return nil }
    let candidates = entries.filter {
        let name = $0.lastPathComponent
        return name.hasPrefix("TASK-queue-") && name.hasSuffix(".md")
    }.sorted { lhs, rhs in
        let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        if lDate != rDate { return lDate > rDate }
        return lhs.lastPathComponent > rhs.lastPathComponent
    }
    guard let file = candidates.first, let text = readSmallUTF8(file, limit: 4096) else { return nil }
    let lines = text.components(separatedBy: .newlines)
    if let goalIdx = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).lowercased() == "## goal" }) {
        for line in lines.dropFirst(goalIdx + 1) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("##") { break }
            if let summary = sanitizeTaskSummary(trimmed) { return summary }
        }
    }
    for line in lines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.lowercased().hasPrefix("queued by:") || trimmed == "---" { continue }
        if let summary = sanitizeTaskSummary(trimmed) { return summary }
    }
    return nil
}

/// Formats relative completion time for `Done` rows (e.g. `just now`, `4m ago`, `1h ago`).
public func relativeDoneTime(from completedAt: Double, now: Double) -> String {
    let seconds = Int(max(0, now - completedAt))
    if seconds < 60 { return "just now" }
    if seconds < 3600 { return "\(seconds / 60)m ago" }
    if seconds < 86400 { return "\(seconds / 3600)h ago" }
    return "\(seconds / 86400)d ago"
}

private struct DoneDedupeKey: Hashable {
    let scope: String
    let agent: Agent
    let task: String
}

/// Deduplicates `Done` rows sharing the same `(project/cwd, provider)` when their
/// task summaries are identical or empty, keeping only the most recent `Done` row.
/// Distinct non-empty tasks remain separate. Non-`Done` rows are preserved as-is.
public func deduplicateDoneRows(_ rows: [Row]) -> [Row] {
    var bestIndexForKey = [DoneDedupeKey: Int]()
    for (index, row) in rows.enumerated() where row.state == .done {
        let scope: String
        if let cwd = row.cwd, !cwd.isEmpty {
            scope = URL(fileURLWithPath: cwd).standardizedFileURL.path.lowercased()
        } else {
            scope = row.project.lowercased()
        }
        let normalizedTask = sanitizeTaskSummary(row.task)?.lowercased() ?? ""
        let key = DoneDedupeKey(scope: scope, agent: row.agent, task: normalizedTask)
        if let existingIdx = bestIndexForKey[key] {
            let existing = rows[existingIdx]
            if row.enteredAt > existing.enteredAt ||
                (row.enteredAt == existing.enteredAt && row.lastSeen > existing.lastSeen) {
                bestIndexForKey[key] = index
            }
        } else {
            bestIndexForKey[key] = index
        }
    }
    let keptDoneIndices = Set(bestIndexForKey.values)
    return rows.enumerated().compactMap { index, row in
        if row.state != .done { return row }
        return keptDoneIndices.contains(index) ? row : nil
    }
}

/// Maps hook/signal reason, tool, or message metadata into a concise, sanitized 1-line
/// label for `Needs you` rows (e.g. `Needs approval · shell`, `Waiting for input`).
/// Never echoes arbitrary user or message text verbatim; returns `nil` when no recognized detail is present.
public func formatNeedsYouReason(event: String? = nil, tool: String? = nil,
                                 reason: String? = nil, message: String? = nil) -> String? {
    if let tool = tool?.trimmingCharacters(in: .whitespacesAndNewlines), !tool.isEmpty {
        let lower = tool.lowercased()
        switch lower {
        case "ask_question", "askuserquestion", "ask_user":
            return "Waiting for input"
        case "bash", "shell", "run_command", "execute_command", "terminal", "command", "zsh", "sh":
            return "Needs approval · shell"
        case "edit", "edit_file", "write", "write_file", "replace_file_content",
             "multi_replace_file_content", "apply_patch", "notebookedit":
            return "Needs approval · edit"
        case "read", "read_file", "view_file":
            return "Needs approval · read"
        case "webfetch", "web_fetch", "websearch", "search_web", "fetch":
            return "Needs approval · web"
        default:
            if let shortTool = sanitizeToolLabel(tool) {
                return "Needs approval · \(shortTool)"
            }
        }
    }

    if let reason = reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
        let lower = reason.lowercased()
        switch lower {
        case "ask_question", "user_input", "input", "question", "elicitation_dialog":
            return "Waiting for input"
        case "permission_prompt", "permission", "approval", "tool_approval":
            return "Needs approval"
        default:
            break
        }
    }

    if let message = message?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty {
        let lower = message.lowercased()
        if lower.contains("waiting for input") || lower.contains("waiting for user")
            || lower.contains("question") || lower.contains("input required") {
            return "Waiting for input"
        }
        if lower.contains("permission") || lower.contains("approv") {
            if lower.contains("bash") || lower.contains("shell") || lower.contains("command") || lower.contains("terminal") {
                return "Needs approval · shell"
            }
            if lower.contains("edit") || lower.contains("write") || lower.contains("patch") || lower.contains("file") {
                return "Needs approval · edit"
            }
            return "Needs approval"
        }
    }

    if let event = event {
        switch event {
        case "AskQuestion":
            return "Waiting for input"
        case "PermissionRequest":
            return "Needs approval"
        default:
            break
        }
    }

    return nil
}

private func sanitizeToolLabel(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    // Strip common MCP prefixes like `mcp__server__tool` -> `tool`
    let base: String
    if let range = trimmed.range(of: "__", options: .backwards) {
        base = String(trimmed[range.upperBound...])
    } else if let slash = trimmed.lastIndex(of: "/") {
        base = String(trimmed[trimmed.index(after: slash)...])
    } else {
        base = trimmed
    }
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-."))
    guard !base.isEmpty, base.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
    return String(base.prefix(24))
}
