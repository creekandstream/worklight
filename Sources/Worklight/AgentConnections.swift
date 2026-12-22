import Darwin
import Foundation
import WorklightCore

enum HookProvider: String, CaseIterable {
    case codex, claude, grok, antigravity

    var agent: Agent {
        switch self {
        case .codex: return .codex
        case .claude: return .claude
        case .grok: return .grok
        case .antigravity: return .antigravity
        }
    }

    var config: String {
        switch self {
        case .codex: return ".codex/hooks.json"
        case .claude: return ".claude/settings.json"
        case .grok: return ".grok/hooks/worklight.json"
        case .antigravity: return ".gemini/config/hooks.json"
        }
    }

    var events: [String] {
        switch self {
        case .codex: return ["UserPromptSubmit", "PermissionRequest", "PostToolUse", "Interrupt", "SessionEnd"]
        case .claude: return ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
                              "PermissionDenied", "Notification:permission_prompt", "Notification:idle_prompt",
                              "Stop", "StopFailure", "SessionEnd"]
        case .grok: return ["UserPromptSubmit", "Notification:permission_prompt"]
        case .antigravity: return ["PreInvocation", "PreToolUse:ask_question", "PostToolUse", "Stop"]
        }
    }

    var executables: [String] {
        switch self {
        case .grok: return ["grok", "grok-macos-x86_64", "grok-macos-aarch64"]
        case .antigravity: return ["agy"]
        default: return [rawValue]
        }
    }
}

enum ConnectionStatus: String {
    case notFound = "Not found"
    case notConnected = "Not connected"
    case connected = "Connected"
    case legacy = "Connected (legacy)"
}

enum HookChange: String {
    case install, remove
}

struct AgentConnections {
    private let files = FileManager.default
    let home: URL
    let bundledHelper: URL?
    let searchPaths: [String]

    static let usualSearchPaths = (ProcessInfo.processInfo.environment["PATH"] ?? "")
        .split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        + ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "/usr/bin", "/bin"]
    private var helper: URL { home.appendingPathComponent("Library/Application Support/Worklight/worklight-hook") }

    init(home: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
         bundledHelper: URL? = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/worklight-hook"),
         searchPaths: [String] = AgentConnections.usualSearchPaths) {
        self.home = home
        self.bundledHelper = bundledHelper
        self.searchPaths = searchPaths
    }

    func status(_ provider: HookProvider) throws -> ConnectionStatus {
        try withConfig(provider) { config, _ in
            if config.hasLegacy { return .legacy }
            if config.isConnected { return .connected }
            return isAvailable(provider) ? .notConnected : .notFound
        }
    }

    func change(_ provider: HookProvider, _ action: HookChange) throws {
        try withConfig(provider, action: action) { config, url in
            try config.change(action, at: url, publishHelper: installHelper)
        }
    }

    func migrateAtLaunch() {
        refreshInstalledHelper()
        for provider in HookProvider.allCases {
            // Check and replace under the same lock, without creating missing config directories.
            // A failed migration is reflected by the unchanged config when the menu reads it.
            try? withConfig(provider, exclusive: true) { config, url in
                if config.hasLegacy {
                    try config.change(.install, at: url, publishHelper: installHelper)
                }
            }
        }
    }

    private func refreshInstalledHelper() {
        guard let source = bundledHelper, files.fileExists(atPath: source.path),
              files.fileExists(atPath: helper.path) else { return }
        try? HookFiles.withLock(on: helper.deletingLastPathComponent(), exclusive: true) {
            guard let current = try HookFiles.read(helper) else { return }
            let data = try Data(contentsOf: source)
            if current != data {
                try HookFiles.write(data, to: helper, mode: 0o700)
            }
        }
    }

    private func withConfig<T>(_ provider: HookProvider, action: HookChange? = nil,
                               exclusive: Bool = false,
                               _ body: (HookConfig, URL) throws -> T) throws -> T {
        let url = home.appendingPathComponent(provider.config)
        let folder = url.deletingLastPathComponent()
        func read() throws -> T { try body(HookConfig(provider: provider, helper: helper, url: url), url) }
        if action == .install { try HookFiles.createDirectory(folder) }
        if !files.fileExists(atPath: folder.path) { return try read() }
        return try HookFiles.withLock(on: folder, exclusive: exclusive || action != nil, read)
    }

    private func isAvailable(_ provider: HookProvider) -> Bool {
        let directory = provider == .antigravity ? ".gemini/antigravity-cli" : "." + provider.rawValue
        let configDirectory = home.appendingPathComponent(directory)
        var isDirectory: ObjCBool = false
        if files.fileExists(atPath: configDirectory.path, isDirectory: &isDirectory), isDirectory.boolValue { return true }
        let userPaths = [".local/bin", "bin", ".npm-global/bin", ".npm/bin", ".volta/bin",
                         ".bun/bin", ".asdf/shims", ".local/share/mise/shims", ".grok/bin"].map {
            home.appendingPathComponent($0).path
        }
        let nvm = home.appendingPathComponent(".nvm/versions/node")
        let nodePaths = ((try? files.contentsOfDirectory(atPath: nvm.path)) ?? []).map {
            nvm.appendingPathComponent($0).appendingPathComponent("bin").path
        }
        return (searchPaths + userPaths + nodePaths).contains { directory in
            provider.executables.contains {
                let path = URL(fileURLWithPath: directory).appendingPathComponent($0).path
                var isDirectory: ObjCBool = false
                return files.fileExists(atPath: path, isDirectory: &isDirectory)
                    && !isDirectory.boolValue && files.isExecutableFile(atPath: path)
            }
        }
    }

    private func installHelper() throws {
        guard let source = bundledHelper else {
            throw HookSetupError("The Worklight hook helper is missing from the app bundle.")
        }
        let data = try Data(contentsOf: source)
        let directory = helper.deletingLastPathComponent()
        try HookFiles.createDirectory(directory)
        try HookFiles.withLock(on: directory, exclusive: true) {
            let current = try HookFiles.read(helper)
            if current != data || !files.isExecutableFile(atPath: helper.path) {
                try HookFiles.write(data, to: helper, mode: 0o700)
            }
        }
    }
}

struct HookSetupError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum HookFiles {
    static func createDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    static func read(_ url: URL) throws -> Data? {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard info.st_mode & S_IFMT == S_IFREG else {
            throw HookSetupError("Expected a regular file at \(url.path).")
        }
        return try Data(contentsOf: url)
    }

    static func withLock<T>(on folder: URL, exclusive: Bool, _ body: () throws -> T) throws -> T {
        let fd = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        guard flock(fd, exclusive ? LOCK_EX : LOCK_SH) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return try body()
    }

    static func write(_ data: Data, to url: URL, mode: Int = 0o600) throws {
        let files = FileManager.default
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".worklight-" + UUID().uuidString)
        defer { try? files.removeItem(at: temporary) }
        guard files.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: mode]) else {
            throw HookSetupError("Could not write \(url.path).")
        }
        if chmod(temporary.path, mode_t(mode)) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        if rename(temporary.path, url.path) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

func runHookCommand(_ arguments: [String], home: URL) -> Int32 {
    guard (1...2).contains(arguments.count),
          let command = arguments.first, command == "status" || HookChange(rawValue: command) != nil else {
        fputs("Usage: scripts/hooks.sh install|remove|status [codex|claude|grok|antigravity]\n", stderr)
        return 2
    }
    let providers: [HookProvider]
    if arguments.count == 2 {
        guard let provider = HookProvider(rawValue: arguments[1]) else {
            fputs("Unknown Worklight hook provider.\n", stderr)
            return 2
        }
        providers = [provider]
    } else {
        providers = HookProvider.allCases
    }

    let connections = AgentConnections(home: home)
    var result: Int32 = 0
    for provider in providers {
        do {
            if let change = HookChange(rawValue: command) {
                try connections.change(provider, change)
            }
            print(provider.rawValue, try connections.status(provider).rawValue)
        } catch {
            fputs("\(provider.rawValue): \(error.localizedDescription)\n", stderr)
            result = 1
        }
    }
    return result
}
