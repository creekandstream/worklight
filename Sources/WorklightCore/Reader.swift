import Foundation

private final class Cursor {
    var offset: UInt64 = 0, tail = Data(), skipping = false, context = Context()
    var sawTokenCount = false
    let inode: UInt64
    init(_ inode: UInt64) { self.inode = inode }

    func consume(_ data: Data, line: (Data) -> Void) {
        var start = data.startIndex
        while start != data.endIndex {
            let end = data[start...].firstIndex(of: 10) ?? data.endIndex
            // A tool result can occupy megabytes. Discard an oversized line as a unit.
            if tail.count + end - start > 2_097_152 { skipping = true; tail.removeAll() }
            if !skipping { tail.append(data[start..<end]) }
            if end == data.endIndex { break }
            if !skipping { line(tail) }
            tail.removeAll(keepingCapacity: false)
            skipping = false
            start = end + 1
        }
    }
}

private struct Summary: Decodable {
    struct Info: Decodable {
        let id: String, cwd: String
        let title: String?, summary: String?, task: String?
    }
    let info: Info
}

public final class Reader {
    public let roots: [URL]
    public private(set) var usage: Usage?
    public private(set) var usageReading: UsageReading?
    private let fm = FileManager.default, decoder = JSONDecoder()
    private var cursors = [URL: Cursor]()
    private var hookVersions = [URL: Date]()
    private var hookTimes = [URL: Double]()
    private let iso = ISO8601DateFormatter(), fractional = ISO8601DateFormatter()
    public init(home: URL) {
        roots = [".codex/sessions", ".grok/sessions", "Library/Caches/Worklight/hooks"].map { home.appendingPathComponent($0) }
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    // Called on one background queue. Files are append-only except the atomic hook snapshots.
    public func scan(now: Double) -> [Signal] {
        var signals = [Signal]()
        var discovered = Set<URL>()
        var usageProblem: UsageProblem?
        for (index, root) in roots.enumerated() {
            if index == 0 {
                do {
                    let attributes = try fm.attributesOfItem(atPath: root.path)
                    guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                        usageProblem = .unreadableFolder
                        continue
                    }
                } catch {
                    let error = error as NSError
                    usageProblem = error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError
                        ? .missingFolder : .unreadableFolder
                    continue
                }
            }
            guard let entries = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey],
                                              options: [.skipsHiddenFiles], errorHandler: { _, _ in
                if index == 0 { usageProblem = .unreadableFolder }
                return true
            }) else {
                if index == 0 { usageProblem = .unreadableFolder }
                continue
            }
            var files = [(URL, Date)]()
            for case let url as URL in entries {
                let name = url.lastPathComponent
                guard let keys = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                      keys.isSymbolicLink != true else { entries.skipDescendants(); continue }
                guard keys.isRegularFile == true,
                      (index == 0 && name.hasPrefix("rollout-") && name.hasSuffix(".jsonl")) ||
                      (index == 1 && name == "events.jsonl") || (index == 2 && name.hasSuffix(".json") && name.count == 69 && name.dropLast(5).allSatisfy(\.isHexDigit)),
                      let date = keys.contentModificationDate, now - date.timeIntervalSince1970 < (index == 0 ? 8 * 86400 : 86400) else { continue }
                files.append((url, date))
                discovered.insert(url)
            }
            for (url, date) in files.sorted(by: { $0.1 > $1.1 }) {
                if index == 2 {
                    if hookVersions[url] != date {
                        readHooks(url, into: &signals)
                        hookVersions[url] = date
                    }
                } else {
                    if now - date.timeIntervalSince1970 > 3600 && (index == 1 || date.timeIntervalSince1970 < usage?.at ?? 0) { continue }
                    readLog(url, agent: index == 0 ? .codex : .grok, now: now, into: &signals)
                }
            }
        }
        cursors = cursors.filter { discovered.contains($0.key) }
        if let usage = usage {
            usageReading = .snapshot(usage)
        } else if let problem = usageProblem {
            usageReading = .problem(problem)
        } else if cursors.values.contains(where: \.sawTokenCount) {
            usageReading = .problem(.noUsableRecord)
        } else {
            usageReading = nil
        }
        hookVersions = hookVersions.filter { discovered.contains($0.key) }
        hookTimes = hookTimes.filter { discovered.contains($0.key) }
        // Stable source order for records sharing a timestamp.
        return signals.enumerated().sorted {
            ($0.element.at, $0.offset) < ($1.element.at, $1.offset)
        }.map(\.element)
    }

    private func readHooks(_ url: URL, into signals: inout [Signal]) {
        guard let data = try? Data(contentsOf: url), data.count <= 262144,
              let hooks = try? decoder.decode([Hook].self, from: data) else { return }
        var context = Context()
        for h in hooks where validID(h.id) {
            context.id = h.id; context.project = h.project; context.desktop = h.desktop == true
            if let cwd = h.cwd, !cwd.isEmpty { context.cwd = cwd }
            if let branch = h.branch, !branch.isEmpty {
                context.branch = branch
            } else if context.branch == nil, let branch = resolveGitBranch(for: context.cwd) {
                context.branch = branch
            }
            if let task = sanitizeTaskSummary(h.task, maxLength: 240), !isGenericTaskQueueWrapper(task) {
                context.task = task
            } else if context.task == nil,
                      let task = resolveTaskSummary(cwd: context.cwd, branch: context.branch) {
                context.task = task
            }
            // Replay the bounded prefix to reconstruct a pending Stop without alerting twice.
            let signal = adapter(h.agent).read(.hook(h), context: &context, at: h.at)
            if h.at > hookTimes[url, default: -.infinity] {
                if let owner = h.owner {
                    signals.append(Signal(h.agent, h.id, h.project, .ownerObserved, h.at, owner: owner))
                }
                if let signal = signal { signals.append(signal) }
                hookTimes[url] = h.at
            }
        }
    }

    private func readLog(_ url: URL, agent: Agent, now: Double, into signals: inout [Signal]) {
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value,
              let size = (attrs[.size] as? NSNumber)?.uint64Value else { return }
        let cursor: Cursor
        if let old = cursors[url], old.inode == inode && size >= old.offset { cursor = old }
        else {
            cursor = Cursor(inode)
            if agent == .grok {
                let summaryURL = url.deletingLastPathComponent().appendingPathComponent("summary.json")
                guard let properties = try? summaryURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                      properties.isRegularFile == true, properties.isSymbolicLink != true,
                      let bytes = try? Data(contentsOf: summaryURL),
                      let info = try? decoder.decode(Summary.self, from: bytes).info else { return }
                cursor.context.id = info.id; cursor.context.project = basename(info.cwd)
                cursor.context.cwd = info.cwd
                cursor.context.branch = resolveGitBranch(for: info.cwd)
                cursor.context.task = resolveTaskSummary(
                    cwd: info.cwd,
                    metadata: [info.title, info.summary, info.task],
                    branch: cursor.context.branch
                )
            }
            cursors[url] = cursor
        }
        guard size > cursor.offset, let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: cursor.offset)
            while cursor.offset < size {
                guard let chunk = try handle.read(upToCount: Int(min(size - cursor.offset, 65536))), !chunk.isEmpty else { break }
                cursor.offset += UInt64(chunk.count)
                autoreleasepool { cursor.consume(chunk) { line in
                    guard let r = try? decoder.decode(Record.self, from: line) else { return }
                    if agent == .codex, r.type == "event_msg", r.payload?.type == "token_count" {
                        cursor.sawTokenCount = true
                    }
                    guard let stamp = r.timestamp ?? r.ts,
                          (agent == .codex ? r.type == "session_meta" || r.type == "event_msg" : true),
                          let date = fractional.date(from: stamp) ?? iso.date(from: stamp) else { return }
                    let at = date.timeIntervalSince1970
                    guard at <= now + 1 else { return }
                    if agent == .codex, at >= usage?.at ?? 0, let reading = Usage(r, at: at) { usage = reading }
                    let signal = adapter(agent).read(.record(r), context: &cursor.context, at: at)
                    if let signal = signal, now - at < 3600 { signals.append(signal) }
                } }
            }
        } catch { return }
    }
}
