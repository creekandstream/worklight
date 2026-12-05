import AppKit
import CoreServices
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
    private let queue = DispatchQueue(label: "Worklight.observer", qos: .utility)
    private let fixture: URL?
    private var stream: FSEventStreamRef?, timer: DispatchSourceTimer?
    private var generation = 0
    private var busy = false, pending = false, initial = true, lastScan = Date.distantPast
    var update: (([Signal], Usage?, Bool) -> Void)?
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
            events += self.reader.checkOwners(now: now) { owner in
                var info = proc_bsdinfo()
                let size = Int32(MemoryLayout.size(ofValue: info))
                let read = proc_pidinfo(owner.pid, PROC_PIDTBSDINFO, 0, &info, size)
                if read != size { return read == 0 && errno == ESRCH }
                return info.pbi_start_tvsec != owner.seconds || info.pbi_start_tvusec != owner.micros
            }
            events += self.presence(now)
            let usage = self.reader.usage
            DispatchQueue.main.async {
                self.update?(events, usage, quiet || revision != self.generation)
                self.busy = false
                if self.pending { self.pending = false; self.refresh(files: true) }
            }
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
        if let fixture = fixture { try? FileManager.default.removeItem(at: fixture) }
        if let stream = stream {
            FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream)
        }
    }
}
