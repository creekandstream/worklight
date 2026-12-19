import AppKit
import WorklightCore

let args = Array(CommandLine.arguments.dropFirst())
let hookHome = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory(),
                   isDirectory: true)
if args.first == "--observe-hook" {
    if args.count == 4, let provider = HookProvider(rawValue: args[1]) {
        // Hook failures must stay silent and must never change an agent's decision.
        try? HookReceiver.receive(provider, expected: args[2], matcher: args[3], home: hookHome)
    }
} else if args.first == "--hooks" {
    exit(runHookCommand(Array(args.dropFirst()), home: hookHome))
} else if args.first == "--simulate", args.count == 2 {
    do {
        let scenario = try JSONDecoder().decode(Scenario.self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        FileHandle.standardOutput.write(try encoder.encode(simulate(scenario)))
        print()
    } catch { fputs("Invalid Worklight scenario\n", stderr); exit(2) }
} else if args.first == "--glyph-sheet", args.count == 2 {
    do {
        try writeGlyphSheet(to: URL(fileURLWithPath: args[1]))
    } catch {
        fputs("Worklight glyph sheet: \(error.localizedDescription)\n", stderr)
        exit(2)
    }
} else if args.first == "--menu-sheet", args.count == 2 {
    do {
        try writeMenuSheets(in: URL(fileURLWithPath: args[1], isDirectory: true))
    } catch {
        fputs("Worklight menu sheet: \(error.localizedDescription)\n", stderr)
        exit(2)
    }
} else if args.first == "--demo-screenshots", args.count == 2 {
    do {
        try writeDemoScreenshots(in: URL(fileURLWithPath: args[1], isDirectory: true))
    } catch {
        fputs("Worklight demo screenshots: \(error.localizedDescription)\n", stderr)
        exit(2)
    }
} else if args == ["--headless-idle"] {
    let monitor = Monitor(home: FileManager.default.temporaryDirectory, demo: true)
    if ProcessInfo.processInfo.environment["WORKLIGHT_DEBUG"] == "1" {
        monitor.update = { _, _, initialRead in
            if initialRead { fputs("Worklight status: headless monitor read completed\n", stderr) }
        }
    }
    monitor.start()
    withExtendedLifetime(monitor) { dispatchMain() }
} else if args.first == "--headless-exit-proof", args.count == 2 {
    let home = URL(fileURLWithPath: args[1], isDirectory: true)
    let monitor = Monitor(home: home, demo: false)
    var wasWorking = false
    monitor.update = { [weak monitor] _, _, _ in
        guard let monitor = monitor else { return }
        let working = monitor.model.display(at: Date().timeIntervalSince1970).rows.contains { $0.state == .working }
        if working != wasWorking {
            fputs(working ? "working\n" : "gone\n", stderr)
            wasWorking = working
        }
    }
    monitor.start()
    withExtendedLifetime(monitor) { dispatchMain() }
} else if args.isEmpty || args == ["--demo-idle"] || args == ["--demo"] {
    let app = NSApplication.shared
    let delegate = MenuApp(demo: !args.isEmpty, demoFixture: args == ["--demo"])
    app.delegate = delegate; app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
} else {
    fputs("Usage: Worklight [--demo | --demo-idle | --demo-screenshots directory | --headless-idle | --simulate scenario.json | --glyph-sheet output.png | --menu-sheet directory]\n", stderr); exit(2)
}
