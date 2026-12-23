import Darwin
import Foundation
import WorklightCore

enum ProbeResult {
    case snapshot(ProviderUsage)
    case unavailable
    case rateLimited
    case failure
}

struct UsageProbes {
    let home: URL
    let timeout: Double

    init(home: URL, timeout: Double = 7.0) {
        self.home = home
        self.timeout = timeout
    }

    func locate(_ provider: UsageProvider) -> String? {
        BinaryLocator.locate(provider, home: home)
    }

    func probe(_ provider: UsageProvider, now: Double = Date().timeIntervalSince1970) -> ProbeResult {
        if provider == .gemini { return GeminiQuota(home: home, timeout: timeout).probe(now: now) }
        guard let executable = locate(provider) else { return .unavailable }
        switch provider {
        case .gemini: return .unavailable
        case .codex:
            return probeCodex(executable: executable, now: now)
        case .antigravity:
            return probeAntigravity(executable: executable, now: now)
        case .grok:
            return probeGrok(executable: executable, now: now)
        case .claude:
            return probeClaude(executable: executable, now: now)
        case .muse:
            return probeMuse(executable: executable, now: now)
        }
    }

    // MARK: - Provider Probes

    private func probeCodex(executable: String, now: Double) -> ProbeResult {
        let steps: [(write: [String], waitID: Int)] = [
            (
                write: [#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"worklight","version":"\#(AppVersion.current)"}}}"#],
                waitID: 1
            ),
            (
                write: [
                    #"{"jsonrpc":"2.0","method":"initialized","params":{}}"#,
                    #"{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}"#
                ],
                waitID: 2
            )
        ]
        let rpc = runJSONRPC(executable: executable, arguments: ["app-server"], steps: steps, timeout: timeout)
        if let response = rpc.finalResponse {
            if let errorText = rpcErrorText(response) {
                return isRateLimitText(errorText) ? .rateLimited : .failure
            }
            if let usage = parseCodexRateLimitsRPC(response, now: now) {
                return .snapshot(usage)
            }
        }
        if isRateLimitText(rpc.stderrText) { return .rateLimited }
        return .failure
    }

    private func probeAntigravity(executable: String, now: Double) -> ProbeResult {
        let result = runCommand(executable: executable, arguments: ["usage", "--json"], timeout: max(timeout, 8.0))
        if !result.stdout.isEmpty, let usage = parseAntigravityUsageJSON(result.stdout, now: now) {
            return .snapshot(usage)
        }
        let combined = String(data: result.stderr, encoding: .utf8) ?? ""
        if isRateLimitText(combined) { return .rateLimited }
        if combined.lowercased().contains("not logged in") || combined.lowercased().contains("sign in") {
            return .unavailable
        }
        return .failure
    }

    private func probeGrok(executable: String, now: Double) -> ProbeResult {
        let steps: [(write: [String], waitID: Int)] = [
            (
                write: [#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":1}}"#],
                waitID: 1
            ),
            (
                write: [#"{"jsonrpc":"2.0","id":2,"method":"_x.ai/billing","params":{}}"#],
                waitID: 2
            )
        ]
        let rpc = runJSONRPC(executable: executable, arguments: ["agent", "stdio"], steps: steps, timeout: timeout)
        if let response = rpc.finalResponse {
            if let errorText = rpcErrorText(response) {
                if isRateLimitText(errorText) { return .rateLimited }
                let lower = errorText.lowercased()
                if lower.contains("invalid or expired credentials") || lower.contains("unauthenticated") || lower.contains("permissiondenied") {
                    return .unavailable
                }
            } else if let usage = parseGrokBillingRPC(response, now: now) {
                return .snapshot(usage)
            }
        }
        if isRateLimitText(rpc.stderrText) { return .rateLimited }

        // Fallback: `grok usage --json`
        let fallback = runCommand(executable: executable, arguments: ["usage", "--json"], timeout: min(timeout, 5.0))
        if fallback.exitCode == 0, !fallback.stdout.isEmpty,
           let usage = parseGrokUsageJSON(fallback.stdout, now: now) {
            return .snapshot(usage)
        }
        let errText = String(data: fallback.stderr, encoding: .utf8) ?? ""
        if isRateLimitText(errText) { return .rateLimited }
        return .failure
    }

    private func probeClaude(executable: String, now: Double) -> ProbeResult {
        let output = runClaudePTY(executable: executable, timeout: max(timeout, 7.0))
        if output.isEmpty { return .failure }
        if isClaudeUnauthenticatedOutput(output) { return .unavailable }
        if isRateLimitText(output) { return .rateLimited }
        if let usage = parseClaudeUsagePTY(output, now: now) {
            return .snapshot(usage)
        }
        return .failure
    }

    private func probeMuse(executable: String, now: Double) -> ProbeResult {
        let result = runCommand(executable: executable, arguments: ["usage", "--json"], timeout: min(timeout, 6.0))
        if !result.stdout.isEmpty {
            if let usage = parseMuseUsageJSON(result.stdout, now: now) {
                return .snapshot(usage)
            }
            // Valid JSON with null allowance or empty windows means no active quota to display.
            if let obj = try? JSONSerialization.jsonObject(with: result.stdout) as? [String: Any],
               obj["schemaVersion"] != nil || obj.keys.contains("allowance") {
                return .unavailable
            }
        }
        let errText = String(data: result.stderr, encoding: .utf8) ?? ""
        if isRateLimitText(errText) { return .rateLimited }
        return .failure
    }

    // MARK: - Process Runners

    private struct CommandOutput {
        let exitCode: Int32
        let stdout: Data
        let stderr: Data
        let timedOut: Bool
    }

    private struct RPCOutput {
        let finalResponse: Data?
        let stderrText: String
    }

    private func cleanEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["NO_COLOR"] = "1"
        if env["HOME"] == nil { env["HOME"] = home.path }
        return env
    }

    private func terminateProcess(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        let deadline = Date().addingTimeInterval(0.25)
        while process.isRunning && Date() < deadline {
            usleep(20_000)
        }
        if process.isRunning && pid > 1 {
            kill(pid, SIGKILL)
        }
        process.waitUntilExit()
    }

    private func runCommand(executable: String, arguments: [String], timeout: Double) -> CommandOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.environment = cleanEnvironment()
        process.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }

        var stdoutData = Data()
        var stderrData = Data()
        let drainGroup = DispatchGroup()
        let drainQueue = DispatchQueue(label: "Worklight.usage.drain", qos: .utility, attributes: .concurrent)

        do {
            try process.run()
        } catch {
            return CommandOutput(exitCode: -1, stdout: Data(), stderr: Data(), timedOut: false)
        }

        drainGroup.enter()
        drainQueue.async {
            stdoutData = readBounded(from: outPipe.fileHandleForReading, limit: 1_048_576)
            drainGroup.leave()
        }
        drainGroup.enter()
        drainQueue.async {
            stderrData = readBounded(from: errPipe.fileHandleForReading, limit: 262_144)
            drainGroup.leave()
        }

        let timedOut = done.wait(timeout: .now() + timeout) == .timedOut
        if timedOut {
            terminateProcess(process)
        }
        _ = drainGroup.wait(timeout: .now() + 0.5)
        try? outPipe.fileHandleForReading.close()
        try? errPipe.fileHandleForReading.close()
        return CommandOutput(exitCode: timedOut ? -1 : process.terminationStatus,
                             stdout: stdoutData, stderr: stderrData, timedOut: timedOut)
    }

    private func runJSONRPC(executable: String, arguments: [String],
                            steps: [(write: [String], waitID: Int)], timeout: Double) -> RPCOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.environment = cleanEnvironment()

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = errPipe

        var stderrData = Data()
        let errDone = DispatchGroup()
        errDone.enter()
        DispatchQueue.global(qos: .utility).async {
            stderrData = readBounded(from: errPipe.fileHandleForReading, limit: 65_536)
            errDone.leave()
        }

        do {
            try process.run()
        } catch {
            try? inPipe.fileHandleForWriting.close()
            try? outPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForReading.close()
            return RPCOutput(finalResponse: nil, stderrText: "")
        }

        let outFD = outPipe.fileHandleForReading.fileDescriptor
        let deadline = Date().addingTimeInterval(timeout)
        var buffer = Data()
        var finalResponse: Data?

        func readUntilID(_ targetID: Int) -> Data? {
            var chunk = [UInt8](repeating: 0, count: 4096)
            while Date() < deadline {
                if let matched = extractLineWithID(targetID, from: &buffer) {
                    return matched
                }
                let remainingMs = max(10, Int32(min(100, deadline.timeIntervalSinceNow * 1000)))
                var pfd = pollfd(fd: outFD, events: Int16(POLLIN), revents: 0)
                let ready = poll(&pfd, 1, remainingMs)
                if ready > 0 {
                    if (pfd.revents & Int16(POLLIN)) != 0 {
                        let count = read(outFD, &chunk, chunk.count)
                        if count > 0 {
                            buffer.append(contentsOf: chunk[0..<count])
                            if buffer.count > 1_048_576 { return nil }
                        } else if count == 0 {
                            return extractLineWithID(targetID, from: &buffer)
                        }
                    } else if (pfd.revents & Int16(POLLHUP | POLLERR)) != 0 {
                        return extractLineWithID(targetID, from: &buffer)
                    }
                } else if !process.isRunning {
                    return extractLineWithID(targetID, from: &buffer)
                }
            }
            return extractLineWithID(targetID, from: &buffer)
        }

        var succeeded = true
        for (index, step) in steps.enumerated() {
            for message in step.write {
                let line = Data((message + "\n").utf8)
                do {
                    try inPipe.fileHandleForWriting.write(contentsOf: line)
                } catch {
                    succeeded = false
                    break
                }
            }
            guard succeeded else { break }
            guard let response = readUntilID(step.waitID) else {
                succeeded = false
                break
            }
            if index == steps.count - 1 {
                finalResponse = response
            }
        }

        try? inPipe.fileHandleForWriting.close()
        terminateProcess(process)
        try? outPipe.fileHandleForReading.close()
        _ = errDone.wait(timeout: .now() + 0.3)
        try? errPipe.fileHandleForReading.close()
        let stderrText = String(data: stderrData, encoding: .utf8) ?? ""
        return RPCOutput(finalResponse: finalResponse, stderrText: stderrText)
    }

    private func runClaudePTY(executable: String, timeout: Double) -> String {
        var masterFD: Int32 = -1
        var slaveFD: Int32 = -1
        var winSize = winsize(ws_row: 40, ws_col: 120, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&masterFD, &slaveFD, nil, nil, &winSize) == 0 else { return "" }

        let slaveHandle = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = []
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        var env = cleanEnvironment()
        env["TERM"] = "xterm-256color"
        env["COLUMNS"] = "120"
        env["LINES"] = "40"
        process.environment = env
        process.standardInput = slaveHandle
        process.standardOutput = slaveHandle
        process.standardError = slaveHandle

        do {
            try process.run()
        } catch {
            close(masterFD)
            return ""
        }
        try? slaveHandle.close()

        let deadline = Date().addingTimeInterval(timeout)
        let sendAt = Date().addingTimeInterval(0.8)
        var sentUsage = false
        var collected = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)

        while Date() < deadline {
            if !sentUsage && Date() >= sendAt {
                let cmd = Data("/usage\r".utf8)
                cmd.withUnsafeBytes { raw in
                    if let base = raw.baseAddress { _ = write(masterFD, base, cmd.count) }
                }
                sentUsage = true
            }
            var pfd = pollfd(fd: masterFD, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, 100)
            if ready > 0 && (pfd.revents & Int16(POLLIN)) != 0 {
                let n = read(masterFD, &chunk, chunk.count)
                if n > 0 {
                    collected.append(contentsOf: chunk[0..<n])
                    if collected.count > 262_144 { break }
                    if let text = String(data: collected, encoding: .utf8) {
                        if isClaudeUnauthenticatedOutput(text) { break }
                        let clean = stripANSI(text).lowercased()
                        if sentUsage && (clean.contains("current session") || clean.contains("current week"))
                            && clean.contains("%") && clean.contains("reset") {
                            // Give a brief 150ms window for the final line to flush.
                            usleep(150_000)
                            var tailPfd = pollfd(fd: masterFD, events: Int16(POLLIN), revents: 0)
                            if poll(&tailPfd, 1, 50) > 0 {
                                let more = read(masterFD, &chunk, chunk.count)
                                if more > 0 { collected.append(contentsOf: chunk[0..<more]) }
                            }
                            break
                        }
                    }
                } else {
                    break
                }
            } else if ready > 0 && (pfd.revents & Int16(POLLHUP | POLLERR)) != 0 {
                break
            } else if !process.isRunning {
                break
            }
        }

        var ctrlC: UInt8 = 0x03
        _ = write(masterFD, &ctrlC, 1)
        terminateProcess(process)
        close(masterFD)
        return String(data: collected, encoding: .utf8) ?? ""
    }
}

private func readBounded(from handle: FileHandle, limit: Int) -> Data {
    var result = Data()
    while result.count < limit {
        guard let chunk = try? handle.read(upToCount: min(16_384, limit - result.count)),
              !chunk.isEmpty else { break }
        result.append(chunk)
    }
    return result
}

private func extractLineWithID(_ targetID: Int, from buffer: inout Data) -> Data? {
    while let newline = buffer.firstIndex(of: 10) {
        let lineData = Data(buffer[buffer.startIndex..<newline])
        buffer.removeSubrange(buffer.startIndex...newline)
        guard !lineData.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
              let id = json["id"] as? Int, id == targetID else { continue }
        return lineData
    }
    return nil
}

private func rpcErrorText(_ data: Data) -> String? {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let error = json["error"] as? [String: Any] else { return nil }
    let message = error["message"] as? String ?? ""
    let detail = error["data"] as? String ?? ""
    let joined = [message, detail].filter { !$0.isEmpty }.joined(separator: ": ")
    return joined.isEmpty ? "RPC error" : joined
}

final class UsagePoller {
    private let probes: UsageProbes
    private let policy: UsagePollPolicy
    private let queue = DispatchQueue(label: "Worklight.usage.poller", qos: .utility)
    private let probeQueue = DispatchQueue(label: "Worklight.usage.probes", qos: .utility, attributes: .concurrent)
    private var timer: DispatchSourceTimer?
    private var pollStates: [UsageProvider: ProviderPollState] = [:]
    private var inFlight: Set<UsageProvider> = []
    private var snapshots: [UsageProvider: ProviderUsage] = [:]
    private var enabled = Set(UsageProvider.allCases)
    private var revisions: [UsageProvider: Int] = [:]
    var onUpdate: (([UsageProvider: ProviderUsage]) -> Void)?

    var codexInstalled: Bool {
        probes.locate(.codex) != nil
    }

    init(home: URL, policy: UsagePollPolicy = UsagePollPolicy()) {
        self.probes = UsageProbes(home: home)
        self.policy = policy
    }

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 2, repeating: .seconds(Int(policy.pollInterval)), leeway: .seconds(30))
        t.setEventHandler { [weak self] in
            self?.poll(menuOpen: false)
        }
        timer = t
        t.resume()
    }

    func setEnabled(_ providers: Set<UsageProvider>) {
        queue.async {
            guard self.enabled != providers else { return }
            for provider in self.enabled.symmetricDifference(providers) {
                self.revisions[provider, default: 0] += 1
                self.snapshots[provider] = nil
                self.pollStates[provider] = nil
            }
            self.enabled = providers
            self.publish()
            self.poll(menuOpen: false)
        }
    }

    private func publish() {
        let copy = snapshots
        DispatchQueue.main.async { self.onUpdate?(copy) }
    }

    func refreshIfStale() {
        queue.async { [weak self] in
            self?.poll(menuOpen: true)
        }
    }

    func refreshNow() {
        queue.async { self.poll(menuOpen: true, force: true) }
    }

    func wake() {
        queue.async { [weak self] in
            guard let self = self else { return }
            for provider in UsageProvider.allCases {
                var state = self.pollStates[provider] ?? ProviderPollState()
                state.resetForWake()
                self.pollStates[provider] = state
            }
            self.poll(menuOpen: false)
        }
    }

    private func poll(menuOpen: Bool, force: Bool = false) {
        let now = Date().timeIntervalSince1970
        let due = UsageProvider.allCases.filter { provider in
            guard enabled.contains(provider), !inFlight.contains(provider) else { return false }
            let state = pollStates[provider] ?? ProviderPollState()
            return force ? now >= state.nextAllowedAttempt : state.shouldPoll(now: now, menuOpen: menuOpen, policy: policy)
        }
        guard !due.isEmpty else { return }

        for provider in due {
            inFlight.insert(provider)
            let revision = revisions[provider, default: 0]
            probeQueue.async { [weak self] in
                guard let self = self else { return }
                let observed = Date().timeIntervalSince1970
                let result = self.probes.probe(provider, now: observed)
                self.queue.async {
                    self.inFlight.remove(provider)
                    guard self.enabled.contains(provider), self.revisions[provider, default: 0] == revision else {
                        self.poll(menuOpen: false)
                        return
                    }
                    var state = self.pollStates[provider] ?? ProviderPollState()
                    let finishTime = Date().timeIntervalSince1970
                    var changed = false
                    switch result {
                    case .snapshot(let usage):
                        state.record(.success, at: finishTime, policy: self.policy)
                        if self.snapshots[provider] != usage {
                            self.snapshots[provider] = usage
                            changed = true
                        }
                    case .unavailable:
                        state.record(.unavailable, at: finishTime, policy: self.policy)
                        if self.snapshots.removeValue(forKey: provider) != nil {
                            changed = true
                        }
                    case .rateLimited:
                        state.record(.rateLimited, at: finishTime, policy: self.policy)
                    case .failure:
                        state.record(.error, at: finishTime, policy: self.policy)
                    }
                    self.pollStates[provider] = state
                    if changed {
                        self.publish()
                    }
                }
            }
        }
    }

    deinit {
        timer?.cancel()
    }
}
