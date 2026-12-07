import AppKit
import WorklightCore
#if SWIFT_PACKAGE
@testable import Worklight
#endif

func checkStateColors() throws {
    let suite = "Worklight.StateColors.\(UUID())"
    guard let defaults = UserDefaults(suiteName: suite),
          let appearance = NSAppearance(named: .darkAqua) else {
        throw CheckError.failed("state color test setup", #line)
    }
    defer { defaults.removePersistentDomain(forName: suite) }

    func verifyColors() throws {
        func components(_ color: NSColor) throws -> [CGFloat] {
            guard let rgb = color.usingColorSpace(.sRGB) else {
                throw CheckError.failed("sRGB conversion", #line)
            }
            return [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent]
        }
        let custom: [CGFloat] = [0.48, 0.48, 0.48, 1]
        let oldWorking = try components(.systemBlue)
        defaults.set(oldWorking, forKey: "color.working")
        defaults.set(custom, forKey: "color.done")
        defaults.set(try components(.secondaryLabelColor), forKey: "color.app-open")

        let settings = Settings(defaults: defaults)
        guard defaults.object(forKey: "color.working") == nil,
              defaults.object(forKey: "color.app-open") == nil,
              defaults.array(forKey: "color.done") as? [CGFloat] == custom else {
            throw CheckError.failed("migrate legacy defaults and preserve custom colors", #line)
        }
        defaults.removeObject(forKey: "color.done")
        let expected: [(State, NSColor)] = [
            (.working, .systemRed), (.waiting, .systemOrange), (.done, .systemBlue)
        ]
        for (state, color) in expected {
            guard settings.rowTint(for: state) == color, settings.statusTint(for: state) == color else {
                throw CheckError.failed("the row and menu bar share the \(state.label) default", #line)
            }
            let rgb = try components(color)
            let rgba = StatusRGBA(red: rgb[0], green: rgb[1], blue: rgb[2], alpha: rgb[3])
            let rendering = statusGlyphRendering(for: state, resolvedColor: rgba, onDarkBar: true)
            guard rendering == .colored(rgba), !renderGlyph(GlyphKey(agent: .codex, rendering: rendering)).isTemplate else {
                throw CheckError.failed("\(state.label) renders a colored image", #line)
            }
        }

        guard settings.rowTint(for: .open) == .systemGreen else {
            throw CheckError.failed("Available row defaults to green", #line)
        }
        defaults.set(custom, forKey: "color.app-open")
        let available = try components(settings.rowTint(for: .open))
        guard available == custom, settings.statusTint(for: .open) == nil, settings.statusTint(for: nil) == nil else {
            throw CheckError.failed("custom Available colors apply only to rows", #line)
        }
        let idle = Model().display(at: 0)
        let dark = StatusButtonValues(display: idle, idleAppearanceName: NSAppearance.Name.darkAqua.rawValue) { _ in nil }
        let light = StatusButtonValues(display: idle, idleAppearanceName: NSAppearance.Name.aqua.rawValue) { _ in nil }
        let highContrast = StatusButtonValues(display: idle, highContrast: true) { _ in nil }
        guard !renderStatusImage(dark).isTemplate, !renderStatusImage(light).isTemplate,
              renderStatusImage(highContrast).isTemplate, light.changes(from: dark) == .image else {
            throw CheckError.failed("idle uses appearance-specific color and a high-contrast template", #line)
        }
        guard renderGlyph(GlyphKey(agent: .codex, highContrast: true)).isTemplate else {
            throw CheckError.failed("high contrast renders a template badge", #line)
        }

        defaults.set(oldWorking, forKey: "color.working")
        _ = Settings(defaults: defaults)
        guard defaults.array(forKey: "color.working") as? [CGFloat] == oldWorking else {
            throw CheckError.failed("colors chosen after migration are preserved", #line)
        }
    }
    var result: Result<Void, Error> = .success(())
    appearance.performAsCurrentDrawingAppearance {
        result = Result { try verifyColors() }
    }
    try result.get()
}
