public enum LoginItemStatus {
    case enabled, requiresApproval, inactive

    public var isRegistered: Bool { self != .inactive }
}

public enum LoginItemAction: Equatable {
    case migrate(Bool), register, unregister, none
}

public func reconcileLoginItem(savedChoice: Bool?, status: LoginItemStatus,
                               userInitiated: Bool = false) -> LoginItemAction {
    guard let savedChoice = savedChoice else { return .migrate(status.isRegistered) }
    if !savedChoice { return status.isRegistered ? .unregister : .none }
    // A saved preference can outlive the code signature macOS registered.
    if userInitiated && !status.isRegistered { return .register }
    return .none
}
