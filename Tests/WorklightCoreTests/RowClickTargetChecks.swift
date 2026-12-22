import Foundation
import WorklightCore

func checkRowClickTargetResolution() throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("worklight-click-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: home) }

    let repoDir = home.appendingPathComponent("Code/demo-repo", isDirectory: true)
    let runningDir = home.appendingPathComponent("Code/queue/running", isDirectory: true)
    let logsDir = home.appendingPathComponent("Code/queue/logs", isDirectory: true)
    try fm.createDirectory(at: repoDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: runningDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: logsDir, withIntermediateDirectories: true)

    let explicitLog = home.appendingPathComponent("custom log's/agent.log")
    try fm.createDirectory(at: explicitLog.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("started\n".utf8).write(to: explicitLog)

    func makeRow(id: String, cwd: String?, logPath: String? = nil) -> Row {
        var model = Model()
        _ = model.apply(Signal(.codex, id, "demo-repo", .start, 100, cwd: cwd, logPath: logPath), now: 100)
        return model.display(at: 100).rows[0]
    }

    // 1. Interactive app always wins over logPath and cwd.
    let interactiveRow = makeRow(id: "interactive-1", cwd: repoDir.path, logPath: explicitLog.path)
    try check(resolveRowClickTarget(for: interactiveRow, hasInteractiveApp: true, home: home) == .interactiveApp,
              "interactive app takes precedence over log and cwd")

    // 2. Explicit logPath on Signal/Row resolves to .tailLog and quotes safely.
    try check(resolveRowClickTarget(for: interactiveRow, hasInteractiveApp: false, home: home) == .tailLog(path: explicitLog.standardizedFileURL.path),
              "explicit logPath resolves to tailLog")
    try check(tailLogCommand(for: "/tmp/my log's/run.log") == "tail -f '/tmp/my log'\\''s/run.log'",
              "tailLogCommand safely single-quotes spaces and apostrophes")

    // 3. Running queue job matching cwd resolves to ~/Code/queue/logs/<brief>.log.
    let briefFile = runningDir.appendingPathComponent("task-999.md")
    let queueLog = logsDir.appendingPathComponent("task-999.log")
    try Data("dir: ~/Code/demo-repo\nmodel: test\n".utf8).write(to: briefFile)
    try Data("queue running\n".utf8).write(to: queueLog)

    let queueRow = makeRow(id: "queue-1", cwd: repoDir.path)
    try check(resolveRowClickTarget(for: queueRow, hasInteractiveApp: false, home: home) == .tailLog(path: queueLog.standardizedFileURL.path),
              "running queue brief matching cwd resolves to queue log")

    // 4. Without a matching log file, existing local cwd resolves to .openDirectory.
    try fm.removeItem(at: queueLog)
    try check(resolveRowClickTarget(for: queueRow, hasInteractiveApp: false, home: home) == .openDirectory(path: repoDir.standardizedFileURL.path),
              "existing cwd without log falls back to openDirectory")

    // 5. Missing cwd / nil cwd without interactive app or log is non-clickable (nil).
    let missingDirRow = makeRow(id: "dead-1", cwd: home.appendingPathComponent("Code/does-not-exist").path)
    try check(resolveRowClickTarget(for: missingDirRow, hasInteractiveApp: false, home: home) == nil,
              "missing directory without app or log is non-clickable")

    let nilCwdRow = makeRow(id: "dead-2", cwd: nil)
    try check(resolveRowClickTarget(for: nilCwdRow, hasInteractiveApp: false, home: home) == nil,
              "nil cwd without app or log is non-clickable")
}

func checkTerminalLaunchScript() throws {
    let script = terminalRunCommandScript()
    let doScriptRange = script.range(of: "do script")
    let activateRange = script.range(of: "activate")
    try check(doScriptRange != nil && activateRange != nil,
              "terminalRunCommandScript must contain both do script and activate")
    if let doScriptRange, let activateRange {
        try check(doScriptRange.lowerBound < activateRange.lowerBound,
                  "activate must run after do script so Terminal does not spawn a spare blank window first")
    }
    try check(script.contains("not (busy of tab 1 of window 1)"),
              "script must reuse an idle single-tab window 1 when present")
    try check(script.contains("do script cmd in tab 1 of window 1"),
              "script must target tab 1 of window 1 when reusing an idle window")
    try check(script.contains("set index of targetWindow to 1"),
              "script must bring the target Terminal window to the front")
}
