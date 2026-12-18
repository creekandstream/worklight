import Foundation

public struct Scenario: Decodable {
    public struct Event: Decodable {
        let agent: Agent, stream: String, at: Double
        let record: Record?, hook: Hook?, presence: Bool?, project: String?
    }
    let now: Double, events: [Event]
}

public struct Snapshot: Encodable {
    public let title: String, rows: [RenderedRow], alerts: [Alert]
}
public struct RenderedRow: Encodable {
    public let agent: Agent, id: String, project: String, state: State
    public let action: String, target: String, timer: String
    public let enteredAt: Double, ttl: Double
    public init(_ row: Row, now: Double) {
        agent = row.agent; id = row.id; project = row.project; state = row.state
        action = row.action; target = row.target; enteredAt = row.enteredAt; ttl = row.ttl
        timer = state.label + " " + elapsed(now - enteredAt)
    }
}
public func simulate(_ scenario: Scenario) -> Snapshot {
    var model = Model(), contexts = [String: Context](), alerts = [Alert]()
    for e in scenario.events where e.at <= scenario.now {
        let key = e.agent.rawValue + "/" + e.stream
        var c = contexts[key] ?? Context()
        let input: Input
        if let r = e.record {
            if e.agent == .grok { c.id = e.stream; c.project = e.project ?? c.project }
            input = .record(r)
        } else if let h = e.hook {
            guard h.id == e.stream && h.agent == e.agent && h.at == e.at else { continue }
            c.id = h.id; c.project = h.project
            if let cwd = h.cwd, !cwd.isEmpty { c.cwd = cwd }
            if let branch = h.branch, !branch.isEmpty { c.branch = branch }
            if let task = sanitizeTaskSummary(h.task) { c.task = task }
            input = .hook(h)
        } else if e.presence == true { input = .presence } else { continue }
        if let s = adapter(e.agent).read(input, context: &c, at: e.at),
           let alert = model.apply(s, now: e.at) { alerts.append(alert) }
        contexts[key] = c
    }
    let display = model.display(at: scenario.now)
    return Snapshot(title: display.title, rows: display.rows.map { RenderedRow($0, now: scenario.now) }, alerts: alerts)
}
