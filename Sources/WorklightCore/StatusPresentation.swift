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

public struct ProviderCycle: Equatable {
    public static let holdDuration: TimeInterval = 2.75
    public static let fadeDuration: TimeInterval = 0.35

    public private(set) var providers: [Agent] = []
    public private(set) var currentIndex: Int = 0
    public private(set) var previousAgent: Agent?
    public private(set) var transitionProgress: CGFloat = 1

    public init() {}

    public var shouldCycle: Bool { providers.count > 1 }
    public var currentAgent: Agent? { providers.isEmpty ? nil : providers[currentIndex] }
    public var isTransitioning: Bool { previousAgent != nil && transitionProgress < 1 }

    public mutating func update(providers: [Agent]) {
        guard providers != self.providers else { return }
        let preserved = currentAgent
        self.providers = providers
        if providers.count <= 1 {
            currentIndex = 0
        } else if let preserved, let index = providers.firstIndex(of: preserved) {
            currentIndex = index
        } else {
            currentIndex = 0
        }
        previousAgent = nil
        transitionProgress = 1
    }

    public mutating func advance(reduceMotion: Bool) {
        guard providers.count > 1 else {
            previousAgent = nil
            transitionProgress = 1
            return
        }
        let outgoing = providers[currentIndex]
        currentIndex = (currentIndex + 1) % providers.count
        if reduceMotion {
            previousAgent = nil
            transitionProgress = 1
        } else {
            previousAgent = outgoing
            transitionProgress = 0
        }
    }

    public mutating func setTransitionProgress(_ progress: CGFloat) {
        guard previousAgent != nil else {
            transitionProgress = 1
            return
        }
        let clamped = min(max(progress, 0), 1)
        if clamped >= 1 {
            previousAgent = nil
            transitionProgress = 1
        } else {
            transitionProgress = clamped
        }
    }
}

public struct StatusButtonValues {
    public struct Pill: Equatable {
        public let title: String
        public let color: StatusRGBA?
        public let marks: [GlyphKey]
        public let crossFadeFrom: GlyphKey?
        public let crossFadeProgress: CGFloat

        public init(title: String, color: StatusRGBA?, marks: [GlyphKey],
                    crossFadeFrom: GlyphKey? = nil, crossFadeProgress: CGFloat = 1) {
            self.title = title
            self.color = color
            self.marks = marks
            self.crossFadeFrom = crossFadeFrom
            self.crossFadeProgress = crossFadeProgress
        }
    }

    public let idleGlyph: GlyphKey?
    public let pills: [Pill]
    public var accessibilityLabel: String {
        pills.isEmpty ? "Worklight" : pills.map(\.title).joined(separator: ", ")
    }

    public init(display: Display, frame: Int = 0, highContrast: Bool = false,
                idleAppearanceName: String? = nil, providerCycle: ProviderCycle? = nil,
                color: (State) -> StatusRGBA?) {
        idleGlyph = display.pills.isEmpty
            ? GlyphKey(agent: nil, highContrast: highContrast, appearanceName: highContrast ? nil : idleAppearanceName)
            : nil
        let white = GlyphRendering.colored(StatusRGBA(red: 1, green: 1, blue: 1, alpha: 1))
        pills = display.pills.enumerated().map { index, pill in
            let markFrame = pill.state == .working ? frame : 0
            let marks: [GlyphKey]
            var crossFadeFrom: GlyphKey?
            var crossFadeProgress: CGFloat = 1
            if index > 0 || pill.agents.isEmpty {
                marks = []
            } else if pill.agents.count > 1 {
                let activeAgent: Agent
                if let cycle = providerCycle, cycle.providers == pill.agents, let current = cycle.currentAgent {
                    activeAgent = current
                    if let outgoing = cycle.previousAgent, cycle.transitionProgress < 1 {
                        crossFadeFrom = GlyphKey(agent: outgoing, frame: markFrame, rendering: white)
                        crossFadeProgress = cycle.transitionProgress
                    }
                } else {
                    activeAgent = pill.agents[0]
                }
                marks = [GlyphKey(agent: activeAgent, frame: markFrame, rendering: white)]
            } else {
                marks = [GlyphKey(agent: pill.agents[0], frame: markFrame, rendering: white)]
            }
            return Pill(title: pill.title, color: color(pill.state), marks: marks,
                        crossFadeFrom: crossFadeFrom, crossFadeProgress: crossFadeProgress)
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
