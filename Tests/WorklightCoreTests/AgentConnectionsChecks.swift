import AppKit
#if SWIFT_PACKAGE
@testable import Worklight
#endif

func checkInstalledHelperRefresh() throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.appendingPathComponent("worklight-hook-refresh-" + UUID().uuidString)
    try files.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: home) }
    let bundle = home.appendingPathComponent("bundled-helper")
    let current = Data("current helper".utf8)
    let stale = Data("stale helper".utf8)
    try current.write(to: bundle)
    let connections = AgentConnections(home: home, bundledHelper: bundle, searchPaths: [])
    let directory = home.appendingPathComponent("Library/Application Support/Worklight")
    let helper = directory.appendingPathComponent("worklight-hook")

    connections.migrateAtLaunch()
    guard !files.fileExists(atPath: directory.path) else {
        throw CheckError.failed("launch created the helper directory without a connection", #line)
    }
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    connections.migrateAtLaunch()
    guard !files.fileExists(atPath: helper.path) else {
        throw CheckError.failed("launch installed a missing helper", #line)
    }

    try stale.write(to: helper)
    let oldHandle = try FileHandle(forReadingFrom: helper)
    defer { try? oldHandle.close() }
    connections.migrateAtLaunch()
    let refreshedAttributes = try files.attributesOfItem(atPath: helper.path)
    guard try Data(contentsOf: helper) == current,
          refreshedAttributes[.posixPermissions] as? Int == 0o700,
          oldHandle.readDataToEndOfFile() == stale,
          try files.contentsOfDirectory(atPath: directory.path) == [helper.lastPathComponent] else {
        throw CheckError.failed("stale helper was not atomically replaced with an executable helper", #line)
    }

    connections.migrateAtLaunch()
    let unchangedAttributes = try files.attributesOfItem(atPath: helper.path)
    guard try Data(contentsOf: helper) == current,
          unchangedAttributes[.systemFileNumber] as? NSNumber == refreshedAttributes[.systemFileNumber] as? NSNumber,
          unchangedAttributes[.modificationDate] as? Date == refreshedAttributes[.modificationDate] as? Date else {
        throw CheckError.failed("launch rewrote an already-current helper", #line)
    }

    try files.removeItem(at: bundle)
    connections.migrateAtLaunch()
    guard try Data(contentsOf: helper) == current else {
        throw CheckError.failed("launch changed the installed helper when the bundled helper was missing", #line)
    }
}

func checkAgentConnectionsMenu() throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.appendingPathComponent("worklight-hook-menu-" + UUID().uuidString)
    let bin = home.appendingPathComponent(".local/bin")
    try files.createDirectory(at: bin, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: home) }
    let fixture = home.appendingPathComponent("fixture-helper")
    try Data("fixture".utf8).write(to: fixture)
    let connections = AgentConnections(home: home, bundledHelper: fixture, searchPaths: [])
    let settings = Settings(connections: connections)
    guard let menu = settings.menu().item(withTitle: "Connect agents")?.submenu, menu.delegate === settings else {
        throw CheckError.failed("Connect agents is an Options submenu", #line)
    }

    func row(_ name: String, state: NSControl.StateValue = .off, tooltip: String? = nil) throws -> NSMenuItem {
        settings.menuNeedsUpdate(menu)
        guard menu.items.map(\.title) == ["Codex", "Claude Code", "Grok Build", "Antigravity"],
              let row = menu.item(withTitle: name), row.state == state, row.toolTip == tooltip,
              row.isEnabled == (tooltip == nil), (row.action != nil) == row.isEnabled else {
            throw CheckError.failed("unexpected Connect agents menu state for \(name)", #line)
        }
        return row
    }

    func selectTwice(_ row: NSMenuItem) throws {
        guard let action = row.action, row.target === settings else {
            throw CheckError.failed("missing connection action for \(row.title)", #line)
        }
        _ = settings.perform(action, with: row)
        _ = settings.perform(action, with: row)
    }

    func backups(for config: URL) throws -> [URL] {
        try files.contentsOfDirectory(at: config.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(config.lastPathComponent + ".worklight-backup-") }
    }

    settings.migrateConnectionsAtLaunch()
    for provider in HookProvider.allCases {
        let name = provider.agent.rawValue
        _ = try row(name, tooltip: "Not installed")
        let config = home.appendingPathComponent(provider.config)
        guard !files.fileExists(atPath: config.deletingLastPathComponent().path) else {
            throw CheckError.failed("launch created a missing agent config directory", #line)
        }
        let executable = bin.appendingPathComponent(provider.executables[0])
        guard files.createFile(atPath: executable.path, contents: Data(), attributes: [.posixPermissions: 0o700]) else {
            throw CheckError.failed("could not create fake CLI", #line)
        }
        try selectTwice(row(name))
        try selectTwice(row(name, state: .on))
        _ = try row(name)
        try files.removeItem(at: executable)
        guard !files.fileExists(atPath: config.path), try backups(for: config).count == 1 else {
            throw CheckError.failed("repeated connect and disconnect kept extra config or backup files", #line)
        }
    }

    let legacy = Data("""
    {"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"command","command":"/usr/bin/python3 -IB /old/scripts/observe.py codex UserPromptSubmit -"}]}]},"userSetting":true}
    """.utf8)
    let codex = home.appendingPathComponent(HookProvider.codex.config)
    try legacy.write(to: codex)
    let priorBackups = Set(try backups(for: codex))
    let malformed = Data("{broken".utf8)
    let claude = home.appendingPathComponent(HookProvider.claude.config)
    try malformed.write(to: claude)
    let claudeBackups = try backups(for: claude)

    // Simulate a launch where the installer cannot publish the bundled helper.
    let missingHelper = AgentConnections(home: home, bundledHelper: nil, searchPaths: [])
    let failedLaunch = Settings(connections: missingHelper)
    failedLaunch.migrateConnectionsAtLaunch()
    _ = try row("Codex", tooltip: "Couldn’t update config")
    guard try Data(contentsOf: codex) == legacy, try Set(backups(for: codex)) == priorBackups else {
        throw CheckError.failed("failed migration changed config or created a backup", #line)
    }

    settings.migrateConnectionsAtLaunch()
    _ = try row("Codex", state: .on)
    _ = try row("Claude Code", tooltip: "Couldn’t update config")
    let migrated = try Data(contentsOf: codex)
    let migratedConfig = try JSONSerialization.jsonObject(with: migrated) as? [String: Any]
    let history = Set(try backups(for: codex))
    let newBackups = try history.subtracting(priorBackups).map { try Data(contentsOf: $0) }
    guard migratedConfig?["userSetting"] as? Bool == true, newBackups == [legacy] else {
        throw CheckError.failed("migration lost the original config or unrelated settings", #line)
    }

    settings.migrateConnectionsAtLaunch()
    guard try Data(contentsOf: codex) == migrated, try Set(backups(for: codex)) == history,
          try Data(contentsOf: claude) == malformed, try backups(for: claude) == claudeBackups else {
        throw CheckError.failed("relaunch rewrote the migrated or malformed config or added backups", #line)
    }
    try selectTwice(row("Codex", state: .on))
    _ = try row("Codex")
}
