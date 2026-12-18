public enum LoginItemStatus {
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

public func loginItemErrorGuidance(bundlePath: String, status: LoginItemStatus,
                                   errorDescription: String) -> LoginItemErrorGuidance {
    if status == .requiresApproval {
        return LoginItemErrorGuidance(
            title: "Approval required for Start at login",
            message: "macOS requires you to allow Worklight in Login Items before it can start at login.",
            showOpenLoginItems: true
        )
    }
    let inApplications = bundlePath.hasPrefix("/Applications/")
        || (bundlePath.hasPrefix("/Users/") && bundlePath.contains("/Applications/"))
    if !inApplications {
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
