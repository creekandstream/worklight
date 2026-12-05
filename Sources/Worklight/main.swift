import AppKit
import WorklightCore

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--simulate", args.count == 2 {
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
} else if args.first == "--export-mark", args.count == 2 {
    do {
        try exportMark(to: URL(fileURLWithPath: args[1], isDirectory: true))
    } catch {
        fputs("Worklight mark export: \(error.localizedDescription)\n", stderr)
        exit(2)
    }
} else if args.isEmpty || args == ["--demo-idle"] {
    let app = NSApplication.shared
    let delegate = MenuApp(demo: !args.isEmpty)
    app.delegate = delegate; app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
} else {
    fputs("Usage: Worklight [--demo-idle | --simulate scenario.json | --glyph-sheet output.png | --export-mark dir]\n", stderr); exit(2)
}
