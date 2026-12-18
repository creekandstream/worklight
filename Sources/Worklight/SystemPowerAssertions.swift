import Foundation
import WorklightCore

// Tie the assertion to Worklight's lifetime even if the app exits unexpectedly.
final class SystemPowerAssertions: PowerAsserting {
    private var process: Process?

    func create(reason: String) -> UInt32? {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        child.arguments = ["-i", "-w", String(ProcessInfo.processInfo.processIdentifier)]
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        do {
            try child.run()
            process = child
            return UInt32(child.processIdentifier)
        } catch {
            return nil
        }
    }

    func release(_ id: UInt32) -> Bool {
        guard let child = process, UInt32(child.processIdentifier) == id else { return false }
        if child.isRunning { child.terminate(); child.waitUntilExit() }
        process = nil
        return true
    }
}
