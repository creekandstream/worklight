public struct GlyphKey: Hashable {
    public let agent: Agent?
    public let frame: Int
    public let highContrast: Bool

    public init(agent: Agent?, frame: Int = 0, highContrast: Bool = false) {
        self.agent = agent
        self.frame = frame
        self.highContrast = highContrast
    }
}

public struct StatusButtonChanges: OptionSet {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let image = Self(rawValue: 1 << 0)
    public static let title = Self(rawValue: 1 << 1)
    public static let imagePosition = Self(rawValue: 1 << 2)
    public static let tint = Self(rawValue: 1 << 3)
    public static let accessibilityLabel = Self(rawValue: 1 << 4)
}

public struct StatusButtonValues<Tint: Equatable> {
    public let image: GlyphKey
    public let title: String
    public let tint: Tint?
    public var showsTitle: Bool { !title.isEmpty }
    public var accessibilityLabel: String { showsTitle ? title : "Worklight" }

    public init(image: GlyphKey, title: String, tint: Tint?) {
        self.image = image
        self.title = title
        self.tint = tint
    }

    public func changes(from previous: Self?) -> StatusButtonChanges {
        var changes: StatusButtonChanges = []
        if previous?.image != image { changes.insert(.image) }
        if previous?.title != title { changes.insert(.title) }
        if previous?.showsTitle != showsTitle { changes.insert(.imagePosition) }
        if previous == nil || previous?.tint != tint { changes.insert(.tint) }
        if previous?.accessibilityLabel != accessibilityLabel { changes.insert(.accessibilityLabel) }
        return changes
    }
}
