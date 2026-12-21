import Foundation

public enum Agent: String, Codable, CaseIterable {
    case codex = "Codex", claude = "Claude Code", grok = "Grok Build"
    case bot = "Grok Bot", desktop = "Claude Mac app", dot = "dot"
    case antigravity = "Antigravity"

    public var app: String {
        switch self {
        case .desktop, .claude: return "Claude"
        case .dot: return "ChatGPT"
        default: return rawValue
        }
    }
}

public enum State: String, Codable {
    case waiting = "needs-you", working, done, open = "app-open"
    var priority: Int {
        switch self { case .waiting: return 0; case .working: return 1; case .done: return 2; case .open: return 3 }
    }
    public var label: String {
        switch self { case .waiting: return "Waiting"; case .working: return "Working"; case .done: return "Done"; case .open: return "Available" }
    }
}

public enum Evidence {
    case start, progress, pendingApproval, approval, resolved, completed, cancelled, ownerObserved, presence, heartbeat
}

public struct Signal {
    public let agent: Agent
    public let id: String
    public let project: String
    public let event: Evidence
    public let at: Double
    public let desktop: Bool
    public let owner: Owner?
    public let cwd: String?
    public let branch: String?
    public let task: String?
    public let waitReason: String?
    public let logPath: String?
    public let pool: String?
    public init(_ agent: Agent, _ id: String, _ project: String, _ event: Evidence, _ at: Double,
                desktop: Bool = false, owner: Owner? = nil, cwd: String? = nil, branch: String? = nil,
                task: String? = nil, waitReason: String? = nil, logPath: String? = nil, pool: String? = nil) {
        self.agent = agent
        self.id = id
        self.project = project
        self.event = event
        self.at = at
        self.desktop = desktop
        self.owner = owner
        self.cwd = cwd
        self.branch = branch
        self.task = task
        self.waitReason = waitReason
        self.logPath = logPath
        self.pool = pool
    }
}

public func validID(_ id: String) -> Bool {
    let bytes = id.utf8
    return !bytes.isEmpty && bytes.count <= 128 && bytes.first != 45 && bytes.allSatisfy {
        (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
    }
}

public struct Row: Codable {
    public let agent: Agent, id: String
    public var project: String, state: State, enteredAt: Double, lastSeen: Double, ttl: Double
    public var desktop: Bool
    public var owner: Owner?
    public var cwd: String?
    public var branch: String?
    public var task: String?
    public var waitReason: String?
    public var logPath: String?
    public var pool: String?
    public var activeOwner: Owner? { state == .working || state == .waiting ? owner : nil }
    fileprivate var confirmedWait = false
    public var action: String {
        switch state {
        case .waiting: return agent == .antigravity ? "Answer question" : "Review approval"
        case .working: return "Turn in progress"
        case .done: return "Turn completed"
        case .open: return state.label
        }
    }
    public var target: String {
        if agent == .antigravity { return "Open Terminal" }
        if state != .open && validID(id) {
            switch agent {
            case .codex: return desktop ? "codex://threads/\(id)" : "codex resume \(id)"
            case .claude: return "claude --resume \(id)"
            case .grok: return "grok --resume \(id)"
            default: break
            }
        }
        return "Open \(agent.app)"
    }
}

public enum ProcessLiveness {
    case alive, exited, reused, unknown
}

public func rowsWithExitedOwners(_ rows: [Row], liveness: [Owner: ProcessLiveness]) -> [Row] {
    rows.filter { row in
        guard let owner = row.activeOwner else { return false }
        return liveness[owner] == .exited || liveness[owner] == .reused
    }
}

public struct Alert: Codable {
    public let agent: Agent, id: String, project: String, state: State
}

public struct Options {
    public var recent: Double = 600
    public var mute = false, quiet = false
    public var startMinute = 22 * 60, endMinute = 7 * 60
    public init() {}
    public func silent(at time: Double, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: time))
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        let inRange = startMinute < endMinute ? (startMinute..<endMinute).contains(minute) : minute >= startMinute || minute < endMinute
        return mute || (quiet && inRange)
    }
}

public struct Display: Encodable {
    public let title: String
    public let rows: [Row]
    public let pills: [StatusPill]
    public var state: State? { rows.first?.state }

    init(rows: [Row], pills: [StatusPill]) {
        self.rows = rows
        self.pills = pills
        self.title = pills.first?.title ?? ""
    }
}

public struct Model {
    public init() {}
    private var sessions = [String: Row]()
    // Watermarks also cover cancellations, so a late disk read cannot resurrect a turn.
    private var latest = [String: Double]()
    private var owners = [String: (owner: Owner, at: Double)]()
    public var options = Options()

    public mutating func expire(at now: Double) {
        sessions = sessions.filter { now - $0.value.lastSeen < lifetime($0.value) }
        latest = latest.filter { now - $0.value < 86400 }
        owners = owners.filter { now - $0.value.at < 86400 }
    }
    private func lifetime(_ row: Row) -> Double { row.state == .done ? options.recent : row.ttl }

    @discardableResult
    public mutating func removeExitedOwners(_ liveness: [Owner: ProcessLiveness]) -> Bool {
        let rows = rowsWithExitedOwners(Array(sessions.values), liveness: liveness)
        for row in rows {
            // Leave the event watermark alone so a completion already on disk can still arrive.
            sessions[row.agent.rawValue + "/" + row.id] = nil
        }
        return !rows.isEmpty
    }

    public mutating func apply(_ s: Signal, now: Double, notify: Bool = true) -> Alert? {
        let key = s.agent.rawValue + "/" + s.id
        guard validID(s.id), s.at <= now + 1, now - s.at < 86400 else { return nil }
        if s.event == .ownerObserved {
            if let owner = s.owner, owner.pid > 1, owner.seconds > 0, owner.micros < 1_000_000,
               s.at >= owners[key]?.at ?? -.infinity {
                owners[key] = (owner, s.at)
                sessions[key]?.owner = owner
            }
            return nil
        }
        guard s.at >= latest[key, default: -.infinity] else { return nil }
        var old = sessions[key]
        if let row = old, s.at - row.lastSeen >= lifetime(row) { old = nil; sessions[key] = nil }
        let state: State
        switch s.event {
        case .ownerObserved: return nil
        case .cancelled:
            latest[key] = s.at
            sessions[key] = nil
            return nil
        case .approval, .pendingApproval: state = .waiting
        case .start, .progress: state = .working
        case .resolved:
            guard old?.state == .waiting || old?.state == .working else { return nil }
            state = .working
        case .heartbeat:
            guard old == nil || old?.state == .working else { return nil }
            state = .working
        case .completed: state = .done
        case .presence: state = .open
        }
        guard ![Agent.bot, .dot].contains(s.agent) || state == .open else { return nil }
        latest[key] = s.at
        let ttl = state == .open ? 15.0 : state == .done ? options.recent : 300
        let entered = old?.state == state ? old!.enteredAt : s.at
        let project = s.project.isEmpty ? old?.project ?? s.agent.rawValue : s.project
        let cwd = (s.cwd?.isEmpty == false) ? s.cwd : old?.cwd
        let branch = (s.branch?.isEmpty == false) ? s.branch : old?.branch
        let task = (s.task?.isEmpty == false) ? s.task : old?.task
        let waitReason: String? = state == .waiting
            ? ((s.waitReason?.isEmpty == false) ? s.waitReason : (old?.state == .waiting ? old?.waitReason : nil))
            : nil
        let logPath = (s.logPath?.isEmpty == false) ? s.logPath : old?.logPath
        sessions[key] = Row(agent: s.agent, id: s.id, project: project, state: state,
                            enteredAt: entered, lastSeen: s.at, ttl: ttl, desktop: s.desktop || old?.desktop == true,
                            owner: owners[key]?.owner, cwd: cwd, branch: branch, task: task, waitReason: waitReason,
                            logPath: logPath, pool: (s.pool?.isEmpty == false) ? s.pool : old?.pool)
        let alreadyConfirmed = old?.state == .waiting && old?.confirmedWait == true
        if state == .waiting {
            sessions[key]?.confirmedWait = alreadyConfirmed || s.event == .approval
        }
        let newAlert = (s.event == .approval && !alreadyConfirmed) || (state == .done && old?.state != .done)
        guard notify, newAlert, now - s.at < ttl, !options.silent(at: now) else { return nil }
        return Alert(agent: s.agent, id: s.id, project: project, state: state)
    }

    public func display(at now: Double, doneSeenAt: Double? = nil) -> Display {
        let fresh = sessions.values.filter { now - $0.lastSeen < lifetime($0) }
        let activeAgents = Set(fresh.filter { $0.state != .open }.map(\.agent))
        let rows = fresh.filter { $0.state != .open || !activeAgents.contains($0.agent) }.sorted {
            if $0.state != $1.state { return $0.state.priority < $1.state.priority }
            if $0.enteredAt != $1.enteredAt { return $0.enteredAt > $1.enteredAt }
            return ($0.agent.rawValue, $0.id) < ($1.agent.rawValue, $1.id)
        }
        let pills = [State.waiting, .working, .done].compactMap { state -> StatusPill? in
            let counted = rows.filter {
                $0.state == state && (state != .done || $0.enteredAt > (doneSeenAt ?? -.infinity))
            }
            guard !counted.isEmpty else { return nil }
            return StatusPill(state: state, count: counted.count, agents: statusProviders(in: counted))
        }
        return Display(rows: rows, pills: pills)
    }
}

public func elapsed(_ seconds: Double) -> String {
    let n = Int(max(0, seconds))
    if n < 60 { return "\(n)s" }
    if n < 3600 { return "\(n / 60)m" }
    let minutes = n % 3600 / 60
    return minutes == 0 ? "\(n / 3600)h" : "\(n / 3600)h \(minutes)m"
}
