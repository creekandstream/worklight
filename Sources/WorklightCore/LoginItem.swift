import Foundation

public enum LoginItemStatus: Equatable {
    case enabled, requiresApproval, inactive

    public var isRegistered: Bool { self != .inactive }
}

public enum LoginItemAction: Equatable {
    case migrate(Bool), register, unregister, none
}

public struct LoginItemErrorGuidance: Equatable {
    public let title: String
    public let message: String
    public let showOpenLoginItems: Bool

    public init(title: String, message: String, showOpenLoginItems: Bool) {
        self.title = title
        self.message = message
        self.showOpenLoginItems = showOpenLoginItems
    }
}

public func isBundleInApplications(_ bundlePath: String,
                                   homeDirectory: String = NSHomeDirectory()) -> Bool {
    let standardized = URL(fileURLWithPath: bundlePath).standardizedFileURL.path
    if standardized.hasPrefix("/Applications/") {
        return true
    }
    let userApps = URL(fileURLWithPath: homeDirectory).standardizedFileURL
        .appendingPathComponent("Applications", isDirectory: true).path
    let userAppsPrefix = userApps.hasSuffix("/") ? userApps : userApps + "/"
    return standardized.hasPrefix(userAppsPrefix)
}

public func shouldFallbackToLaunchAgent(bundlePath: String, error: Error,
                                        homeDirectory: String = NSHomeDirectory()) -> Bool {
    guard isBundleInApplications(bundlePath, homeDirectory: homeDirectory) else { return false }
    let nsError = error as NSError
    if nsError.code == Int(EPERM) { return true }
    return error.localizedDescription.localizedCaseInsensitiveContains("operation not permitted")
}

public func effectiveLoginItemStatus(serviceStatus: LoginItemStatus,
                                     launchAgentInstalled: Bool) -> LoginItemStatus {
    if serviceStatus == .enabled || launchAgentInstalled {
        return .enabled
    }
    return serviceStatus
}

public struct LoginLaunchAgent {
    public static let label = "com.creekandstream.worklight"
    public static let plistFilename = "\(label).plist"

    public let directory: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.directory = homeDirectory
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LaunchAgents", isDirectory: true)
    }

    public init(launchAgentsDirectory: URL) {
        self.directory = launchAgentsDirectory
    }

    public var plistURL: URL {
        directory.appendingPathComponent(Self.plistFilename, isDirectory: false)
    }

    public var isInstalled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    public static func plistDictionary(bundlePath: String) -> [String: Any] {
        let executable = URL(fileURLWithPath: bundlePath).standardizedFileURL
            .appendingPathComponent("Contents/MacOS/Worklight", isDirectory: false).path
        return [
            "Label": label,
            "ProgramArguments": [executable],
            "RunAtLoad": true,
            "KeepAlive": false,
        ]
    }

    public static func plistData(bundlePath: String) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: plistDictionary(bundlePath: bundlePath),
            format: .xml,
            options: 0
        )
    }

    public func install(bundlePath: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try Self.plistData(bundlePath: bundlePath)
        try data.write(to: plistURL, options: .atomic)
    }

    public func remove() throws {
        guard FileManager.default.fileExists(atPath: plistURL.path) else { return }
        try FileManager.default.removeItem(at: plistURL)
    }
}

public func loginItemErrorGuidance(bundlePath: String, status: LoginItemStatus,
                                   errorDescription: String,
                                   homeDirectory: String = NSHomeDirectory()) -> LoginItemErrorGuidance {
    if status == .requiresApproval {
        return LoginItemErrorGuidance(
            title: "Approval required for Start at login",
            message: "macOS requires you to allow Worklight in Login Items before it can start at login.",
            showOpenLoginItems: true
        )
    }
    if !isBundleInApplications(bundlePath, homeDirectory: homeDirectory) {
        return LoginItemErrorGuidance(
            title: "Move Worklight to Applications",
            message: "macOS only allows Start at login for apps installed in Applications. Move Worklight.app to /Applications and open it from there, then try again.",
            showOpenLoginItems: false
        )
    }
    return LoginItemErrorGuidance(
        title: "Couldn’t enable Start at login",
        message: "macOS blocked Worklight from registering as a login item (\(errorDescription)). Check System Settings → General → Login Items to allow Worklight.",
        showOpenLoginItems: true
    )
}

public func reconcileLoginItem(savedChoice: Bool?, status: LoginItemStatus,
                               userInitiated: Bool = false) -> LoginItemAction {
    guard let savedChoice = savedChoice else { return .migrate(status.isRegistered) }
    if !savedChoice { return status.isRegistered ? .unregister : .none }
    // A saved preference can outlive the code signature macOS registered.
    if userInitiated && !status.isRegistered { return .register }
    return .none
}
