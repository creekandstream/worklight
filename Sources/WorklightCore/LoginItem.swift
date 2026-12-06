public enum LoginItemStatus {
    case enabled, requiresApproval, inactive
}

public enum LoginItemAction: Equatable {
    case migrate(Bool), register, unregister, none
}

public func reconcileLoginItem(savedChoice: Bool?, status: LoginItemStatus) -> LoginItemAction {
    guard let savedChoice = savedChoice else { return .migrate(status == .enabled) }
    if savedChoice { return status == .enabled ? .none : .register }
    return status == .inactive ? .none : .unregister
}
