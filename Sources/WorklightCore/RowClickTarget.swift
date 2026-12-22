import Foundation

public enum RowClickTarget: Equatable {
    case interactiveApp
    case tailLog(path: String)
    case openDirectory(path: String)
}

/// POSIX single-quote escaping for safe shell command construction.
public func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// Builds a safe `tail -f` shell command for a log file path.
public func tailLogCommand(for path: String) -> String {
    "tail -f \(shellQuote(path))"
}

/// AppleScript that runs a shell command in Terminal.app without leaving a spare blank
/// default window open in front when Terminal wasn't running or only has one idle shell.
public func terminalRunCommandScript() -> String {
    """
    on run argv
        set cmd to item 1 of argv
        tell application "Terminal"
            if (count of windows) is 1 and (count of tabs of window 1) is 1 and not (busy of tab 1 of window 1) then
                do script cmd in tab 1 of window 1
                set targetWindow to window 1
            else
                set targetTab to do script cmd
                set targetWindow to front window
                repeat with w in windows
                    if (tabs of w) contains targetTab then
                        set targetWindow to w
                        exit repeat
                    end if
                end repeat
            end if
            set index of targetWindow to 1
            activate
        end tell
    end run
    """
}

/// Resolves the click action for a popover row, or `nil` if the row has no valid target.
public func resolveRowClickTarget(
    for row: Row,
    hasInteractiveApp: Bool,
    home: URL = FileManager.default.homeDirectoryForCurrentUser
) -> RowClickTarget? {
    if hasInteractiveApp {
        return .interactiveApp
    }
    let fm = FileManager.default
    if let explicitLog = expandPath(row.logPath, home: home) {
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: explicitLog, isDirectory: &isDir), !isDir.boolValue {
            return .tailLog(path: explicitLog)
        }
    }
    if let queueLog = resolveRunningQueueLog(for: row.cwd, home: home) {
        return .tailLog(path: queueLog)
    }
    if let dirPath = expandPath(row.cwd, home: home) {
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: dirPath, isDirectory: &isDir), isDir.boolValue {
            return .openDirectory(path: dirPath)
        }
    }
    return nil
}

/// Finds a live log file in `~/Code/queue/logs/<brief>.log` for a running queue brief
/// in `~/Code/queue/running/` whose `dir:` matches `cwd`.
public func resolveRunningQueueLog(
    for cwd: String?,
    home: URL = FileManager.default.homeDirectoryForCurrentUser
) -> String? {
    guard let expandedCwd = expandPath(cwd, home: home) else { return nil }
    let targetPath = canonicalPath(expandedCwd)
    let fm = FileManager.default
    let runningDir = home.appendingPathComponent("Code/queue/running", isDirectory: true)
    let logsDir = home.appendingPathComponent("Code/queue/logs", isDirectory: true)
    guard let entries = try? fm.contentsOfDirectory(
        at: runningDir,
        includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
        options: [.skipsHiddenFiles]
    ) else { return nil }

    let sorted = entries.sorted { lhs, rhs in
        let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        if lDate != rDate { return lDate > rDate }
        return lhs.lastPathComponent > rhs.lastPathComponent
    }

    for entry in sorted {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: entry.path, isDirectory: &isDir), !isDir.boolValue else { continue }
        guard let briefDir = parseQueueBriefDirectory(at: entry, home: home),
              canonicalPath(briefDir) == targetPath else { continue }

        let filename = entry.lastPathComponent
        let baseName = entry.pathExtension.lowercased() == "md"
            ? entry.deletingPathExtension().lastPathComponent
            : filename
        let candidates = baseName == filename ? [baseName] : [baseName, filename]
        for candidate in candidates where !candidate.isEmpty {
            let logURL = logsDir.appendingPathComponent(candidate + ".log")
            var logIsDir: ObjCBool = false
            if fm.fileExists(atPath: logURL.path, isDirectory: &logIsDir), !logIsDir.boolValue {
                return logURL.standardizedFileURL.path
            }
        }
    }
    return nil
}

private func parseQueueBriefDirectory(at url: URL, home: URL) -> String? {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: 8192),
          let text = String(data: data, encoding: .utf8) else { return nil }
    for line in text.components(separatedBy: .newlines) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.lowercased().hasPrefix("dir:") {
            let raw = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            if let expanded = expandPath(raw, home: home) {
                return expanded
            }
        }
    }
    return nil
}

private func expandPath(_ raw: String?, home: URL) -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
        return nil
    }
    let url: URL
    if trimmed == "~" {
        url = home
    } else if trimmed.hasPrefix("~/") {
        url = home.appendingPathComponent(String(trimmed.dropFirst(2)))
    } else {
        url = URL(fileURLWithPath: trimmed)
    }
    return url.standardizedFileURL.path
}

private func canonicalPath(_ path: String) -> String {
    URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
}
