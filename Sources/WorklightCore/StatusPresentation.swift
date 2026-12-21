import Foundation

public func statusProviders(in rows: [Row]) -> [Agent] {
    let preferred: [Agent] = [.codex, .claude, .grok]
    let agents = Set(rows.map(\.agent))
    return preferred.filter { agents.contains($0) }
        + agents.subtracting(preferred).sorted { $0.rawValue < $1.rawValue }
}

public struct StatusPill: Encodable {
    public let state: State
    public let count: Int
    public let agents: [Agent]

    public var title: String {
        switch state {
        case .waiting: return "\(count) needs you"
        case .working: return "\(count) running"
        case .done: return "\(count) done"
        case .open: return state.label
        }
    }
}

public func providerIconResourceName(for agent: Agent?) -> String? {
    switch agent {
    case .codex: return "codex"
    case .claude: return "claude"
    case .grok: return "grok"
    case .antigravity: return "antigravity"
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
    public static let accessibilityLabel = Self(rawValue: 1 << 1)
}

public struct StatusButtonValues {
    public struct Pill: Equatable {
        public let title: String
        public let color: StatusRGBA?
        public let marks: [GlyphKey]
    }

    public let idleGlyph: GlyphKey?
    public let pills: [Pill]
    public var accessibilityLabel: String {
        pills.isEmpty ? "Worklight" : pills.map(\.title).joined(separator: ", ")
    }

    public init(display: Display, frame: Int = 0, highContrast: Bool = false,
                idleAppearanceName: String? = nil, color: (State) -> StatusRGBA?) {
        idleGlyph = display.pills.isEmpty
            ? GlyphKey(agent: nil, highContrast: highContrast, appearanceName: highContrast ? nil : idleAppearanceName)
            : nil
        let white = GlyphRendering.colored(StatusRGBA(red: 1, green: 1, blue: 1, alpha: 1))
        pills = display.pills.enumerated().map { index, pill in
            let markFrame = pill.state == .working ? frame : 0
            let marks: [GlyphKey]
            if index > 0 || pill.agents.isEmpty {
                marks = []
            } else if pill.agents.count > 1 {
                marks = [GlyphKey(agent: nil, frame: markFrame, rendering: white)]
            } else {
                marks = [GlyphKey(agent: pill.agents[0], frame: markFrame, rendering: white)]
            }
            return Pill(title: pill.title, color: color(pill.state), marks: marks)
        }
    }

    public func changes(from previous: Self?) -> StatusButtonChanges {
        var changes: StatusButtonChanges = []
        if previous?.pills != pills || previous?.idleGlyph != idleGlyph {
            changes.insert(.image)
        }
        if previous?.accessibilityLabel != accessibilityLabel { changes.insert(.accessibilityLabel) }
        return changes
    }
}
