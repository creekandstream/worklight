public enum KeepAwakeMode: String, CaseIterable, Hashable {
    case off, working, always

    public static let defaultsKey = "keepAwake"

    public static let segmentModes: [KeepAwakeMode] = [.off, .working, .always]

    public var segmentTitle: String {
        switch self {
        case .off: return "Off"
        case .working: return "Working"
        case .always: return "Always"
        }
    }
}

struct KeepAwakePolicy {
    private var stoppedWorkingAt: Double?
    private var wasWorking = false

    mutating func reason(mode: KeepAwakeMode, working: Bool, now: Double, quit: Bool) -> String? {
        guard !quit, mode == .working else {
            wasWorking = false
            stoppedWorkingAt = nil
            return !quit && mode == .always ? "Worklight: keeping Mac awake" : nil
        }
        if working {
            stoppedWorkingAt = nil
        } else if wasWorking {
            stoppedWorkingAt = now
        }
        wasWorking = working
        if working || stoppedWorkingAt.map({ now - $0 < 60 }) == true {
            return "Worklight: keeping Mac awake while agents work"
        }
        return nil
    }
}

public protocol PowerAsserting {
    func create(reason: String) -> UInt32?
    func release(_ id: UInt32) -> Bool
}

public final class KeepAwakeController {
    private let power: PowerAsserting
    private var policy = KeepAwakePolicy()
    private var held: (id: UInt32, reason: String)?

    public init(power: PowerAsserting) {
        self.power = power
    }

    public var isActive: Bool { held != nil }

    public func update(mode: KeepAwakeMode, working: Bool, now: Double, quit: Bool = false) {
        let reason = policy.reason(mode: mode, working: working, now: now, quit: quit)
        guard reason != held?.reason else { return }
        if let held = held {
            guard power.release(held.id) else { return }
            self.held = nil
        }
        if let reason = reason, let id = power.create(reason: reason) {
            held = (id, reason)
        }
    }
}
