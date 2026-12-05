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
            (.working, .systemRed), (.waiting, .systemOrange), (.done, .systemBlue), (.open, .systemGreen)
        ]
        for (state, color) in expected {
            guard settings.rowTint(for: state) == color, settings.statusTint(for: state) == color else {
                throw CheckError.failed("the row and menu bar share the \(state.label) default", #line)
            }
        }

        let green = try components(settings.rowTint(for: .open))
        let rgba = StatusRGBA(red: green[0], green: green[1], blue: green[2], alpha: green[3])
        guard statusGlyphRendering(for: .open, resolvedColor: rgba, onDarkBar: true) == .colored(rgba),
              statusGlyphRendering(for: .open, resolvedColor: rgba, onDarkBar: true, highContrast: true) == .template else {
            throw CheckError.failed("Available renders in green with a high-contrast fallback", #line)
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
