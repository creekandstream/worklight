import AppKit
#if SWIFT_PACKAGE
@testable import Worklight
#endif

func checkSoundSelection() throws {
    let suite = "Worklight.SoundSelection.\(UUID())"
    guard let defaults = UserDefaults(suiteName: suite) else {
        throw CheckError.failed("sound selection test setup", #line)
    }
    defer { defaults.removePersistentDomain(forName: suite) }

    var played: [String] = []
    defaults.set("Ping", forKey: "needsSound")
    let settings = Settings(defaults: defaults, soundPlayer: { played.append($0) })
    guard played.isEmpty else { throw CheckError.failed("initializing settings is silent", #line) }

    let menu = settings.menu()
    guard played.isEmpty else { throw CheckError.failed("opening settings is silent", #line) }

    defaults.set("Glass", forKey: "needsSound")
    guard defaults.string(forKey: "needsSound") == "Glass", played.isEmpty else {
        throw CheckError.failed("writing and reading a preference is silent", #line)
    }

    func select(_ submenu: String, _ title: String) throws {
        guard let item = menu.item(withTitle: submenu)?.submenu?.item(withTitle: title),
              let action = item.action, let target = item.target as? Settings else {
            throw CheckError.failed("missing settings menu action for \(title)", #line)
        }
        _ = target.perform(action, with: item)
    }

    try select("Needs-you sound", "Ping")
    guard defaults.string(forKey: "needsSound") == "Ping", played == ["Ping"] else {
        throw CheckError.failed("needs-you selection saves and plays immediately", #line)
    }
    try select("Done sound", "Glass")
    guard defaults.string(forKey: "doneSound") == "Glass", played == ["Ping", "Glass"] else {
        throw CheckError.failed("done selection saves and plays immediately", #line)
    }
    try select("Done sound", "Glass")
    try select("Done sound", "None")
    try select("Recently done", "15 minutes")
    guard defaults.string(forKey: "doneSound") == "None",
          defaults.integer(forKey: "recent") == 15, played == ["Ping", "Glass"] else {
        throw CheckError.failed("unchanged, None, and unrelated selections are silent", #line)
    }
}
