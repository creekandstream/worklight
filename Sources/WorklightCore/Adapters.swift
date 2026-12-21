import Foundation

// Decoding projections keep user messages, tool arguments, and replies out of the model.
public struct Record: Decodable {
    public var type: String?, method: String?, event: String?, ts: String?, timestamp: String?
    public var session_id: String?, turn_number: Int?, phase: String?, outcome: String?, tool_name: String?
    public var title: String?, summary: String?, task: String?, reason: String?
    public var payload: Payload?
}
public struct Payload: Decodable {
    var id: String?, cwd: String?, type: String?, turn_id: String?, rate_limits: Limits?
    var title: String?, summary: String?, task: String?, prompt: String?
    var hasError = false, desktop = false
    enum CodingKeys: String, CodingKey { case id, cwd, type, turn_id, rate_limits, error, source, title, summary, task, prompt }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try? c.decode(String.self, forKey: .id)
        cwd = try? c.decode(String.self, forKey: .cwd)
        type = try? c.decode(String.self, forKey: .type)
        turn_id = try? c.decode(String.self, forKey: .turn_id)
        rate_limits = try? c.decode(Limits.self, forKey: .rate_limits)
        title = try? c.decode(String.self, forKey: .title)
        summary = try? c.decode(String.self, forKey: .summary)
        task = try? c.decode(String.self, forKey: .task)
        prompt = try? c.decode(String.self, forKey: .prompt)
        hasError = c.contains(.error) && (try? c.decodeNil(forKey: .error)) != true
        desktop = (try? c.decode(String.self, forKey: .source)) == "desktop"
    }
}

public struct Limits: Decodable {
    let primary: Window?, secondary: Window?, limit_id: String?
}
public struct Window: Decodable, Equatable {
    public let used_percent: Double, window_minutes: Int, resets_at: Double
    public var remaining: Int { Int((100 - used_percent).rounded()) }
}
public struct Usage: Equatable {
    public let at: Double
    private let windows: [Window]
    public init?(_ record: Record, at: Double) {
        guard record.type == "event_msg", record.payload?.type == "token_count",
              let limits = record.payload?.rate_limits, limits.limit_id == nil || limits.limit_id == "codex" else { return nil }
        windows = [limits.primary, limits.secondary].compactMap { $0 }.filter {
            [300, 10080].contains($0.window_minutes) && (0...100).contains($0.used_percent) && $0.resets_at > 0
        }
        guard !windows.isEmpty else { return nil }
        self.at = at
    }
    public func window(_ minutes: Int) -> Window? {
        windows.first { $0.window_minutes == minutes }
    }
}

public struct Owner: Codable, Hashable {
    public let pid: Int32, seconds: UInt64, micros: UInt64

    public init(pid: Int32, seconds: UInt64, micros: UInt64) {
        self.pid = pid
        self.seconds = seconds
        self.micros = micros
    }
}
public struct Hook: Codable {
    public let owner: Owner?
    public let agent: Agent, id: String, project: String, event: String, at: Double
    public let noBackground: Bool?, desktop: Bool?
    public let cwd: String?, branch: String?, task: String?, waitReason: String?, pool: String?

    public init(owner: Owner?, agent: Agent, id: String, project: String, event: String, at: Double,
                noBackground: Bool?, desktop: Bool?, cwd: String? = nil, branch: String? = nil,
                task: String? = nil, waitReason: String? = nil, pool: String? = nil) {
        self.owner = owner
        self.agent = agent
        self.id = id
        self.project = project
        self.event = event
        self.at = at
        self.noBackground = noBackground
        self.desktop = desktop
        self.cwd = cwd
        self.branch = branch
        self.task = task
        self.waitReason = waitReason
        self.pool = pool
    }
}
public struct Context {
    public var id = "", project = "", desktop = false
    public var cwd: String?, branch: String?, task: String?, pool: String?
    var turn: String?, turnActive = false, pendingStop = false
    var permissionPhase = false, ambiguous = false
    var pendingTool: String?
    public init() {}
}

public enum Input { case record(Record), hook(Hook), presence }

public protocol Adapter {
    var agent: Agent { get }
    func read(_ input: Input, context: inout Context, at: Double) -> Signal?
}
public extension Adapter {
    func signal(_ c: Context, _ e: Evidence, _ at: Double, waitReason: String? = nil) -> Signal {
        Signal(agent, c.id, c.project, e, at, desktop: c.desktop,
               cwd: c.cwd, branch: c.branch, task: c.task, waitReason: waitReason, pool: c.pool)
    }
    func open(_ at: Double) -> Signal { Signal(agent, "_presence", agent.app, .presence, at) }
}

public struct CodexAdapter: Adapter {
    public let agent = Agent.codex
    public func read(_ input: Input, context c: inout Context, at: Double) -> Signal? {
        switch input {
        case .presence: return open(at)
        case .hook(let h):
            switch h.event {
            case "PermissionRequest": return signal(c, .approval, at, waitReason: h.waitReason ?? formatNeedsYouReason(event: h.event))
            case "PostToolUse": return signal(c, .resolved, at)
            case "Interrupt", "SessionEnd": return signal(c, .cancelled, at)
            default: return nil
            }
        case .record(let r):
            guard let p = r.payload else { return nil }
            if r.type == "session_meta" {
                c.id = p.id ?? ""
                c.project = basename(p.cwd)
                c.cwd = p.cwd
                c.branch = resolveGitBranch(for: p.cwd)
                c.task = resolveTaskSummary(cwd: p.cwd, metadata: [p.title, p.summary, p.task], branch: c.branch)
                c.desktop = p.desktop
                return nil
            }
            guard r.type == "event_msg", validID(c.id) else { return nil }
            if p.type == "task_started" {
                c.turnActive = true
                c.turn = p.turn_id
                if let branch = resolveGitBranch(for: c.cwd) { c.branch = branch }
                if let summary = resolveTaskSummary(cwd: c.cwd, metadata: [p.title, p.summary, p.task, p.prompt], branch: c.branch) {
                    c.task = summary
                }
                return signal(c, .start, at)
            }
            guard p.turn_id == nil || c.turn == nil || p.turn_id == c.turn else { return nil }
            switch p.type {
            case "task_complete":
                c.turnActive = false
                return signal(c, p.hasError ? .cancelled : .completed, at)
            case "turn_aborted":
                c.turnActive = false
                return signal(c, .cancelled, at)
            case "token_count" where c.turnActive: return signal(c, .heartbeat, at)
            default: return nil
            }
        }
    }
}

private func claudeEvent(_ input: Input, _ adapter: Adapter, _ c: inout Context, _ at: Double) -> Signal? {
    if case .presence = input { return adapter.open(at) }
    guard case .hook(let h) = input else { return nil }
    let pending = c.pendingStop
    c.pendingStop = false
    let event: Evidence
    switch h.event {
    case "UserPromptSubmit": event = .start
    case "permission_prompt": event = .approval
    case "PostToolUse", "PostToolUseFailure", "PermissionDenied": event = .progress
    case "Stop":
        // A Stop handler can still request continuation. Wait for the idle notification.
        c.pendingStop = h.noBackground == true
        return nil
    case "idle_prompt" where pending: event = .completed
    case "SessionEnd", "StopFailure": event = .cancelled
    default: return nil
    }
    return adapter.signal(c, event, at, waitReason: event == .approval ? h.waitReason : nil)
}

public struct ClaudeCodeAdapter: Adapter {
    public let agent = Agent.claude
    public func read(_ input: Input, context: inout Context, at: Double) -> Signal? {
        claudeEvent(input, self, &context, at)
    }
}
public struct ClaudeDesktopAdapter: Adapter {
    public let agent = Agent.desktop
    public func read(_ input: Input, context: inout Context, at: Double) -> Signal? {
        claudeEvent(input, self, &context, at)
    }
}
public struct GrokBuildAdapter: Adapter {
    public let agent = Agent.grok
    public func read(_ input: Input, context c: inout Context, at: Double) -> Signal? {
        switch input {
        case .presence: return open(at)
        case .hook(let h):
            // The matched notification is dispatched for a visible permission prompt.
            if h.event == "permission_prompt" {
                return signal(c, .approval, at, waitReason: h.waitReason ?? formatNeedsYouReason(tool: c.pendingTool))
            }
            return nil
        case .record(let r):
            guard validID(c.id), r.session_id == nil || r.session_id == c.id else { return nil }
            switch r.event ?? r.type {
            case "turn_started":
                c.pendingTool = nil; c.permissionPhase = false; c.ambiguous = false
                c.turn = r.turn_number.map(String.init)
                if let branch = resolveGitBranch(for: c.cwd) { c.branch = branch }
                if let summary = resolveTaskSummary(cwd: c.cwd, metadata: [r.title, r.summary, r.task], branch: c.branch) { c.task = summary }
                return signal(c, .start, at)
            case "turn_ended":
                guard r.turn_number == nil || r.turn_number.map(String.init) == c.turn else { return nil }
                c.turn = nil
                return signal(c, r.outcome == "completed" ? .completed : .cancelled, at)
            case "permission_requested":
                guard c.turn != nil, let tool = r.tool_name else { return nil }
                if c.pendingTool != nil { c.ambiguous = true }
                c.pendingTool = tool
                if c.ambiguous { return signal(c, .cancelled, at) }
                return c.permissionPhase ? signal(c, .pendingApproval, at, waitReason: formatNeedsYouReason(tool: tool, reason: r.reason)) : nil
            case "permission_resolved":
                guard c.turn != nil, let tool = r.tool_name else { return nil }
                let matched = !c.ambiguous && c.pendingTool == tool
                c.pendingTool = nil
                return signal(c, matched ? .resolved : .cancelled, at)
            case "phase_changed":
                guard c.turn != nil else { return nil }
                c.permissionPhase = r.phase == "permission_prompt"
                if c.permissionPhase {
                    return c.pendingTool != nil && !c.ambiguous
                        ? signal(c, .pendingApproval, at, waitReason: formatNeedsYouReason(tool: c.pendingTool, reason: r.reason))
                        : nil
                }
                switch r.phase {
                case "streaming_reasoning", "streaming_text", "tool_execution", "waiting_for_model":
                    return signal(c, .progress, at)
                default: return nil
                }
            default: return nil
            }
        }
    }
}
public struct AntigravityAdapter: Adapter {
    public let agent = Agent.antigravity
    public func read(_ input: Input, context c: inout Context, at: Double) -> Signal? {
        if case .presence = input { return open(at) }
        guard case .hook(let h) = input else { return nil }
        if let pool = h.pool, !pool.isEmpty { c.pool = pool }
        let event: Evidence
        switch h.event {
        case "PreInvocation": event = .start
        case "AskQuestion": event = .approval
        case "PostToolUse": event = .progress
        case "Stop": event = .completed
        case "TurnCancelled": event = .cancelled
        default: return nil
        }
        return signal(c, event, at, waitReason: event == .approval ? (h.waitReason ?? formatNeedsYouReason(event: h.event)) : nil)
    }
}

public struct GrokBotAdapter: Adapter {
    public let agent = Agent.bot
    public func read(_ input: Input, context: inout Context, at: Double) -> Signal? {
        if case .presence = input { return open(at) }
        return nil
    }
}
public struct DotAdapter: Adapter {
    public let agent = Agent.dot
    public func read(_ input: Input, context: inout Context, at: Double) -> Signal? {
        if case .presence = input { return open(at) }
        return nil
    }
}
public func adapter(_ agent: Agent) -> Adapter {
    switch agent {
    case .codex: return CodexAdapter()
    case .claude: return ClaudeCodeAdapter()
    case .desktop: return ClaudeDesktopAdapter()
    case .grok: return GrokBuildAdapter()
    case .bot: return GrokBotAdapter()
    case .dot: return DotAdapter()
    case .antigravity: return AntigravityAdapter()
    }
}
public func basename(_ path: String?) -> String {
    guard let path = path, !path.isEmpty else { return "" }
    return String(URL(fileURLWithPath: path).lastPathComponent.prefix(160))
}
