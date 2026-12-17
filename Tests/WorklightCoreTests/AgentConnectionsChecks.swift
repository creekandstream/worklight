import AppKit
#if SWIFT_PACKAGE
@testable import Worklight
#endif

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

    func select(_ title: String) throws {
        settings.menuNeedsUpdate(menu)
        guard let item = menu.item(withTitle: title), let action = item.action, item.target === settings else {
            throw CheckError.failed("missing connection action for \(title)", #line)
        }
        _ = settings.perform(action, with: item)
    }

    for provider in HookProvider.allCases {
        let name = provider.agent.rawValue
        settings.menuNeedsUpdate(menu)
        guard let missing = menu.item(withTitle: "\(name) · Not found"), missing.action == nil else {
            throw CheckError.failed("missing CLI appears as Not found", #line)
        }
        let executable = bin.appendingPathComponent(provider.executables[0])
        guard files.createFile(atPath: executable.path, contents: Data(), attributes: [.posixPermissions: 0o700]) else {
            throw CheckError.failed("could not create fake CLI", #line)
        }
        try select("\(name) · Not connected · Connect")
        if provider == .antigravity {
            try files.createDirectory(at: home.appendingPathComponent(".gemini/antigravity-cli"),
                                      withIntermediateDirectories: true)
        }
        try files.removeItem(at: executable)
        try select("\(name) · Connected · Disconnect")
        let status = try connections.status(provider)
        guard status == .notConnected, !files.fileExists(atPath: home.appendingPathComponent(provider.config).path) else {
            throw CheckError.failed("disconnect returns to Not connected with only the config directory present", #line)
        }
    }
}
