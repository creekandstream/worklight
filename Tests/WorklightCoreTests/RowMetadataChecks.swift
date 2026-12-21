import Foundation
import WorklightCore

func checkGitBranchResolution() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("worklight-git-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }

    // 1. Normal repo + nested subdirectory
    let normal = root.appendingPathComponent("normal")
    let nested = normal.appendingPathComponent("Sources/Subdir")
    try fm.createDirectory(at: normal.appendingPathComponent(".git"), withIntermediateDirectories: true)
    try fm.createDirectory(at: nested, withIntermediateDirectories: true)
    try Data("ref: refs/heads/agy/multi-provider-usage\n".utf8).write(to: normal.appendingPathComponent(".git/HEAD"))
    try check(resolveGitBranch(for: normal.path) == "agy/multi-provider-usage",
              "normal .git/HEAD resolves branch name")
    try check(resolveGitBranch(for: nested.path) == "agy/multi-provider-usage",
              "nested subdirectory walks up to repo .git/HEAD")

    // 2. Worktree gitdir pointer (absolute + relative)
    let actualGitDir = root.appendingPathComponent("bare/worktrees/wt1")
    try fm.createDirectory(at: actualGitDir, withIntermediateDirectories: true)
    try Data("ref: refs/heads/feature/worktree-branch\n".utf8).write(to: actualGitDir.appendingPathComponent("HEAD"))

    let absWorktree = root.appendingPathComponent("wt-abs")
    try fm.createDirectory(at: absWorktree, withIntermediateDirectories: true)
    try Data("gitdir: \(actualGitDir.path)\n".utf8).write(to: absWorktree.appendingPathComponent(".git"))
    try check(resolveGitBranch(for: absWorktree.path) == "feature/worktree-branch",
              "worktree .git file with absolute gitdir resolves branch")

    let relWorktree = root.appendingPathComponent("wt-rel")
    try fm.createDirectory(at: relWorktree, withIntermediateDirectories: true)
    try Data("gitdir: ../bare/worktrees/wt1\n".utf8).write(to: relWorktree.appendingPathComponent(".git"))
    try check(resolveGitBranch(for: relWorktree.path) == "feature/worktree-branch",
              "worktree .git file with relative gitdir resolves branch")

    // 3. Detached HEAD returns 7-char short SHA
    let detached = root.appendingPathComponent("detached")
    try fm.createDirectory(at: detached.appendingPathComponent(".git"), withIntermediateDirectories: true)
    try Data("a1b2c3d4e5f60718293a4b5c6d7e8f9012345678\n".utf8).write(to: detached.appendingPathComponent(".git/HEAD"))
    try check(resolveGitBranch(for: detached.path) == "a1b2c3d",
              "detached HEAD returns 7-char commit hash")

    // 4. Non-git directory and empty/nil cwd
    let plain = root.appendingPathComponent("plain")
    try fm.createDirectory(at: plain, withIntermediateDirectories: true)
    try check(resolveGitBranch(for: plain.path) == nil, "non-git directory returns nil")
    try check(resolveGitBranch(for: nil) == nil && resolveGitBranch(for: "") == nil, "empty or nil cwd returns nil")
}

func checkTaskSummarySanitization() throws {
    try check(sanitizeTaskSummary("   Fix\tpopover\n  alignment   ") == "Fix popover alignment",
              "whitespace and newlines collapse to single spaces")
    try check(sanitizeTaskSummary("## Ship agent row metadata") == "Ship agent row metadata",
              "leading markdown heading markers are stripped")
    try check(sanitizeTaskSummary("- Add branch pill") == "Add branch pill",
              "leading markdown bullet markers are stripped")
    try check(sanitizeTaskSummary("   \n\t  ") == nil && sanitizeTaskSummary(nil) == nil,
              "blank or nil task summaries return nil")

    let long = "Implement git branch resolution and deduplicated relative done timestamps across all agent rows"
    let truncated = sanitizeTaskSummary(long, maxLength: 48)
    try check(truncated != nil && truncated!.count <= 48 && truncated!.hasSuffix("…") && !truncated!.hasSuffix(" …"),
              "long task summaries truncate cleanly to <= 48 chars with ellipsis")

    // Queue TASK-queue-*.md extraction
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("worklight-task-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let taskFile = dir.appendingPathComponent("TASK-queue-99999.md")
    try Data("""
    Queued by: Engineering

    ## Goal
    Add git branch pills and relative Done timestamps to agent rows.
    """.utf8).write(to: taskFile)
    let extracted = extractTaskQueueSummary(in: dir.path)
    try check(extracted == "Add git branch pills and relative Done timestam…",
              "TASK-queue-*.md goal line is extracted and truncated cleanly")
}

func checkDoneRelativeTimeAndDedupe() throws {
    try check(relativeDoneTime(from: 1000, now: 1000) == "just now", "0s formats as just now")
    try check(relativeDoneTime(from: 1000, now: 1045) == "just now", "<60s formats as just now")
    try check(relativeDoneTime(from: 1000, now: 1240) == "4m ago", "4 minutes formats as 4m ago")
    try check(relativeDoneTime(from: 1000, now: 4600) == "1h ago", "1 hour formats as 1h ago")
    try check(relativeDoneTime(from: 1000, now: 90000) == "1d ago", "1 day formats as 1d ago")

    var model = Model()
    let now = 2000.0
    // Two empty-task Done rows in same (cwd, provider) -> keep only the newer one (d2)
    _ = model.apply(Signal(.antigravity, "d1", "worklight", .completed, 1800, cwd: "/scratch/worklight"), now: now, notify: false)
    _ = model.apply(Signal(.antigravity, "d2", "worklight", .completed, 1900, cwd: "/scratch/worklight"), now: now, notify: false)
    // Two identical-task Done rows in same (cwd, provider) -> keep only the newer one (d4)
    _ = model.apply(Signal(.codex, "d3", "worklight", .completed, 1810, cwd: "/scratch/worklight", task: "Fix tests"), now: now, notify: false)
    _ = model.apply(Signal(.codex, "d4", "worklight", .completed, 1920, cwd: "/scratch/worklight", task: "Fix tests"), now: now, notify: false)
    // Distinct task in same (cwd, provider) -> kept separately (d5)
    _ = model.apply(Signal(.codex, "d5", "worklight", .completed, 1850, cwd: "/scratch/worklight", task: "Refactor UI"), now: now, notify: false)
    // Active working row in same (cwd, provider) -> always preserved
    _ = model.apply(Signal(.antigravity, "w1", "worklight", .start, 1950, cwd: "/scratch/worklight"), now: now, notify: false)

    let rawRows = model.display(at: now).rows
    try check(rawRows.count == 6, "model retains all raw rows before popover deduplication")
    let deduped = deduplicateDoneRows(rawRows)
    try check(deduped.map(\.id) == ["w1", "d4", "d2", "d5"],
              "deduplicateDoneRows keeps newest duplicate Done per (cwd, provider, task) and preserves distinct tasks and active rows")
}

func checkNeedsYouReasonExtraction() throws {
    try check(formatNeedsYouReason(tool: "Bash") == "Needs approval · shell", "Bash maps to shell approval")
    try check(formatNeedsYouReason(tool: "run_command") == "Needs approval · shell", "run_command maps to shell approval")
    try check(formatNeedsYouReason(tool: "write_file") == "Needs approval · edit", "write_file maps to edit approval")
    try check(formatNeedsYouReason(tool: "ask_question") == "Waiting for input", "ask_question maps to Waiting for input")
    try check(formatNeedsYouReason(tool: "mcp__github__create_issue") == "Needs approval · create_issue",
              "MCP tool name is shortened cleanly")
    try check(formatNeedsYouReason(event: "AskQuestion") == "Waiting for input", "AskQuestion event maps to Waiting for input")
    try check(formatNeedsYouReason(event: "PermissionRequest") == "Needs approval", "PermissionRequest maps to Needs approval")
    try check(formatNeedsYouReason(message: "Waiting for permission to run shell command") == "Needs approval · shell",
              "permission shell message classifies safely")
    try check(formatNeedsYouReason(message: "private-fixture-text") == nil,
              "arbitrary private message is never echoed and falls back cleanly")
    try check(formatNeedsYouReason() == nil, "empty inputs fall back cleanly to nil")

    // Verify Model propagates waitReason on waiting and clears it on working/done
    var model = Model()
    _ = model.apply(Signal(.claude, "s1", "worklight", .approval, 100, waitReason: "Needs approval · shell"), now: 100, notify: false)
    try check(model.display(at: 100).rows.first?.waitReason == "Needs approval · shell",
              "waiting row carries waitReason")
    _ = model.apply(Signal(.claude, "s1", "worklight", .progress, 105), now: 105, notify: false)
    try check(model.display(at: 105).rows.first?.waitReason == nil,
              "transition to working clears waitReason")
}

func checkTaskSummaryResolutionAndPersistence() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("worklight-summary-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }

    let runningDir = root.appendingPathComponent("queue/running", isDirectory: true)
    let repoA = root.appendingPathComponent("repo-a", isDirectory: true)
    let repoB = root.appendingPathComponent("repo-b", isDirectory: true)
    let repoMain = root.appendingPathComponent("repo-main", isDirectory: true)
    let repoFeature = root.appendingPathComponent("repo-feature", isDirectory: true)
    for dir in [runningDir, repoA, repoB, repoMain, repoFeature] {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    // 1. Running queue brief frontmatter `message:` (stripping quotes) takes priority over generic wrapper metadata
    let briefA = runningDir.appendingPathComponent("job-101.md")
    try Data("""
    ---
    dir: "\(repoA.path)"
    message: "Show concise task summary on active and recent Worklight rows"
    ---
    ## Goal
    Fallback goal text that should not be used when message is present.
    """.utf8).write(to: briefA)
    let resolvedA = resolveTaskSummary(
        cwd: repoA.path,
        metadata: ["Do TASK-queue-101.md. Stay on the current branch."],
        runningQueueDirectory: runningDir
    )
    try check(resolvedA == "Show concise task summary on active and recent Worklight rows",
              "running queue brief frontmatter message is extracted with quotes stripped")

    // 2. Running queue brief without `message:` falls back to first non-empty line under `## Goal` / `# Goal`
    let briefB = runningDir.appendingPathComponent("job-102.md")
    try Data("""
    ---
    dir: \(repoB.path)
    ---
    # Goal

    Add hover tooltips for truncated task summaries in the popover.
    """.utf8).write(to: briefB)
    let resolvedB = resolveTaskSummary(cwd: repoB.path, runningQueueDirectory: runningDir)
    try check(resolvedB == "Add hover tooltips for truncated task summaries in the popover.",
              "running queue brief falls back to # Goal first line when message is absent")

    // 3. Git branch fallback ignores main/master and uses feature branch when no brief or usable metadata exists
    try fm.createDirectory(at: repoMain.appendingPathComponent(".git"), withIntermediateDirectories: true)
    try Data("ref: refs/heads/main\n".utf8).write(to: repoMain.appendingPathComponent(".git/HEAD"))
    try check(resolveTaskSummary(cwd: repoMain.path, metadata: ["Do TASK-queue-999.md"], runningQueueDirectory: runningDir) == nil,
              "main branch and generic TASK-queue wrapper resolve to nil")

    try fm.createDirectory(at: repoFeature.appendingPathComponent(".git"), withIntermediateDirectories: true)
    try Data("ref: refs/heads/codex/popover-polish\n".utf8).write(to: repoFeature.appendingPathComponent(".git/HEAD"))
    try check(resolveTaskSummary(cwd: repoFeature.path, metadata: ["Do TASK-queue-999.md"], runningQueueDirectory: runningDir) == "codex/popover-polish",
              "non-main git branch is used as fallback task summary")

    // Usable hook metadata is used when no queue brief matches
    try check(resolveTaskSummary(cwd: repoFeature.path, metadata: ["Refactor usage card layout"], runningQueueDirectory: runningDir) == "Refactor usage card layout",
              "non-generic hook metadata takes priority over git branch fallback")

    // 4. Receipt persistence of task summary for finished (Done) rows
    let home = root.appendingPathComponent("home", isDirectory: true)
    let hooksDir = home.appendingPathComponent("Library/Caches/Worklight/hooks", isDirectory: true)
    try fm.createDirectory(at: hooksDir, withIntermediateDirectories: true)
    let now = Date().timeIntervalSince1970
    let receipts: [Hook] = [
        Hook(owner: nil, agent: .antigravity, id: "job-done-1", project: "worklight",
             event: "PreInvocation", at: now - 30, noBackground: nil, desktop: false,
             cwd: repoMain.path, branch: "codex/popover-polish",
             task: "Persist task summary across Done receipts"),
        Hook(owner: nil, agent: .antigravity, id: "job-done-1", project: "worklight",
             event: "Stop", at: now - 5, noBackground: nil, desktop: false,
             cwd: repoMain.path, branch: "codex/popover-polish",
             task: "Persist task summary across Done receipts"),
    ]
    let receiptFile = hooksDir.appendingPathComponent(String(repeating: "a", count: 64) + ".json")
    try JSONEncoder().encode(receipts).write(to: receiptFile)

    let reader = Reader(home: home)
    let signals = reader.scan(now: now)
    var model = Model()
    for signal in signals {
        _ = model.apply(signal, now: now, notify: false)
    }
    let doneRow = model.display(at: now).rows.first(where: { $0.id == "job-done-1" })
    try check(doneRow?.state == .done && doneRow?.task == "Persist task summary across Done receipts",
              "Done row retains persisted task summary from hook receipts")
}
