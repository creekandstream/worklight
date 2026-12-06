import Foundation

public func providerIconResourceName(for agent: Agent?) -> String? {
    switch agent {
    case .codex: return "codex"
    case .claude: return "claude"
    case .grok: return "grok"
    case .bot: return "grokbot"
    case .desktop, .dot, nil: return nil
    }
}

public struct StatusRGBA: Hashable {
    public let red: CGFloat
    public let green: CGFloat
    public let blue: CGFloat
    public let alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    fileprivate func contrasts(with bar: CGFloat) -> Bool {
        func linear(_ channel: CGFloat) -> CGFloat {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        func composite(_ channel: CGFloat) -> CGFloat {
            linear(channel * alpha + bar * (1 - alpha))
        }
        let foreground = 0.2126 * composite(red) + 0.7152 * composite(green) + 0.0722 * composite(blue)
        let background = linear(bar)
        return (max(foreground, background) + 0.05) / (min(foreground, background) + 0.05) >= 3
    }
}

public enum GlyphRendering: Hashable {
    case template
    case colored(StatusRGBA)

    public var color: StatusRGBA? {
        if case let .colored(color) = self { return color }
        return nil
    }
}

public func statusGlyphRendering(for state: State?, resolvedColor: StatusRGBA?, onDarkBar: Bool,
                                 highContrast: Bool = false) -> GlyphRendering {
    guard !highContrast, state != nil, state != .open, let color = resolvedColor,
          color.contrasts(with: CGFloat(onDarkBar ? 30 : 230) / 255) else { return .template }
    return .colored(color)
}

public struct GlyphKey: Hashable {
    public let agent: Agent?
    public let frame: Int
    public let highContrast: Bool
    public let rendering: GlyphRendering
    public let appearanceName: String?

    public init(agent: Agent?, frame: Int = 0, highContrast: Bool = false,
                rendering: GlyphRendering = .template, appearanceName: String? = nil) {
        self.agent = agent
        self.frame = frame
        self.highContrast = highContrast
        self.rendering = rendering
        self.appearanceName = appearanceName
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
    public static let accessibilityLabel = Self(rawValue: 1 << 3)
}

public struct StatusButtonValues {
    public let image: GlyphKey
    public let title: String
    private let state: State?
    public var titleColor: StatusRGBA? { image.rendering.color }
    public var showsTitle: Bool { !title.isEmpty }
    public var accessibilityLabel: String {
        if showsTitle { return title }
        return state == .open ? "Worklight, \(State.open.label)" : "Worklight"
    }

    public init(image: GlyphKey, title: String, state: State? = nil) {
        self.image = image
        self.title = title
        self.state = state
    }

    public func changes(from previous: Self?) -> StatusButtonChanges {
        var changes: StatusButtonChanges = []
        if previous?.image != image { changes.insert(.image) }
        if previous?.title != title || (showsTitle && previous?.titleColor != titleColor) {
            changes.insert(.title)
        }
        if previous?.showsTitle != showsTitle { changes.insert(.imagePosition) }
        if previous?.accessibilityLabel != accessibilityLabel { changes.insert(.accessibilityLabel) }
        return changes
    }
}
