import AppKit
import CoreServices
import Darwin
import LibProc
import WorklightCore

private func fileChanges(_ stream: ConstFSEventStreamRef, _ info: UnsafeMutableRawPointer?, _ count: Int,
                         _ paths: UnsafeMutableRawPointer, _ flags: UnsafePointer<FSEventStreamEventFlags>,
                         _ ids: UnsafePointer<FSEventStreamEventId>) {
    guard let info = info else { return }
    Unmanaged<Monitor>.fromOpaque(info).takeUnretainedValue().refresh(files: true)
}

final class Monitor {
    let reader: Reader
    var model = Model()
    private let queue = DispatchQueue(label: "Worklight.observer", qos: .utility)
    private let fixture: URL?
    private var stream: FSEventStreamRef?, timer: DispatchSourceTimer?
    private var generation = 0
    private var busy = false, pending = false, initial = true, lastScan = Date.distantPast
    private var owners = [Owner: DispatchSourceProcess]()
    private var usage: UsageReading?
    private var geminiTokens: Int?
    var update: (([Alert], UsageReading?, Int?, Bool) -> Void)?
    init(home: URL, demo: Bool) {
        fixture = demo ? FileManager.default.temporaryDirectory.appendingPathComponent("Worklight-" + UUID().uuidString) : nil
        reader = Reader(home: fixture ?? home)
        if demo {
            for url in reader.roots { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        }
    }
    func start() {
        do {
            var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
            stream = FSEventStreamCreate(nil, fileChanges, &context, reader.roots.map(\.path) as CFArray,
                                         FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.8,
                                         UInt32(kFSEventStreamCreateFlagWatchRoot))
            if let stream = stream {
                FSEventStreamSetDispatchQueue(stream, .main)
                FSEventStreamStart(stream)
            }
        }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: .seconds(7), leeway: .seconds(1))
        t.setEventHandler { [weak self] in self?.refresh(files: false) }
        timer = t; t.resume()
    }
    func wake() {
        generation += 1; initial = true
        refresh(files: true)
    }
    func refresh(files: Bool) {
        if busy { pending = pending || files; return }
        busy = true
        let scan = files || initial || Date().timeIntervalSince(lastScan) >= 56
        if scan { lastScan = Date() }
        let revision = generation
        let quiet = initial
        initial = false
        queue.async {
            let now = Date().timeIntervalSince1970
            var events = scan ? self.reader.scan(now: now) : []
            events += self.presence(now)
            let usage = self.reader.usageReading
            let geminiTokens = self.reader.geminiUsage?.tokens
            DispatchQueue.main.async {
                let now = Date().timeIntervalSince1970
                let quiet = quiet || revision != self.generation
                let alerts = events.compactMap { self.model.apply($0, now: now, notify: !quiet) }
                self.model.expire(at: now)
                self.syncOwners(at: now, recheck: false)
                self.usage = usage
                self.geminiTokens = geminiTokens
                self.update?(alerts, usage, geminiTokens, quiet)
                self.busy = false
                if self.pending { self.pending = false; self.refresh(files: true) }
            }
        }
    }

    func checkOwners(at now: Double) {
        syncOwners(at: now, recheck: true)
    }

    private func syncOwners(at now: Double, recheck: Bool) {
        let active = Set(model.display(at: now).rows.compactMap(\.activeOwner))
        var liveness = [Owner: ProcessLiveness]()
        for owner in active {
            if owners[owner] == nil {
                let source = DispatchSource.makeProcessSource(identifier: owner.pid, eventMask: .exit, queue: .main)
                source.setEventHandler { [weak self] in self?.ownerChanged(owner, liveness: .exited) }
                // Check again once registered to catch reuse during registration.
                source.setRegistrationHandler { [weak self] in
                    self?.ownerChanged(owner, liveness: processLiveness(owner))
                }
                owners[owner] = source
                source.resume()
                liveness[owner] = processLiveness(owner)
            } else if recheck {
                liveness[owner] = processLiveness(owner)
            }
        }
        model.removeExitedOwners(liveness)
        cancelUnusedOwners(at: now)
    }

    private func ownerChanged(_ owner: Owner, liveness: ProcessLiveness) {
        guard owners[owner] != nil, model.removeExitedOwners([owner: liveness]) else { return }
        cancelUnusedOwners(at: Date().timeIntervalSince1970)
        update?([], usage, geminiTokens, false)
    }

    private func cancelUnusedOwners(at now: Double) {
        let active = Set(model.display(at: now).rows.compactMap(\.activeOwner))
        for owner in owners.keys where !active.contains(owner) {
            owners.removeValue(forKey: owner)?.cancel()
        }
    }
    private func presence(_ now: Double) -> [Signal] {
        var agents = Set<Agent>()
        let capacity = proc_listallpids(nil, 0) + 64
        guard capacity > 64 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(capacity))
        let count = proc_listallpids(&pids, capacity * 4)
        var path = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(Int(max(0, count))) {
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
            let executable = String(cString: path)
            switch (executable as NSString).lastPathComponent {
            case "codex", "Codex": agents.insert(.codex)
            case "claude": agents.insert(.claude)
            case "grok", "grok-macos-x86_64": agents.insert(.grok)
            case "Grok Bot" where executable.contains("/Grok Bot.app/"): agents.insert(.bot)
            case "Claude" where executable.contains("/Claude.app/"): agents.insert(.desktop)
            case "ChatGPT", "ChatGPT Classic": agents.insert(.dot)
            default: break
            }
        }
        return agents.map { adapter($0).open(now) }
    }
    deinit {
        timer?.cancel()
        for source in owners.values { source.cancel() }
        if let fixture = fixture { try? FileManager.default.removeItem(at: fixture) }
        if let stream = stream {
            FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream)
        }
    }
}

private func processLiveness(_ owner: Owner) -> ProcessLiveness {
    var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, owner.pid]
    var info = kinfo_proc()
    var size = MemoryLayout.size(ofValue: info)
    guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0 else {
        return errno == ESRCH ? .exited : .unknown
    }
    if size == 0 { return .exited }
    guard size == MemoryLayout.size(ofValue: info), info.kp_proc.p_pid == owner.pid else { return .unknown }
    let start = info.kp_proc.p_un.__p_starttime
    guard start.tv_sec == owner.seconds, start.tv_usec == owner.micros else { return .reused }
    return info.kp_proc.p_stat == SZOMB ? .exited : .alive
}
