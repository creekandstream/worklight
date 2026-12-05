public struct MenuRowIdentity: Hashable {
    public let agent: Agent
    public let id: String

    public init(_ row: Row) {
        agent = row.agent
        id = row.id
    }
}

public enum MenuRowUpdate {
    case updateTitles, rebuild
}

public func menuRowUpdate(from old: [MenuRowIdentity], to new: [MenuRowIdentity]) -> MenuRowUpdate {
    Set(old) == Set(new) ? .updateTitles : .rebuild
}
