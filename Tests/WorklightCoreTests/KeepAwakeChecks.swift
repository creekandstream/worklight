import AppKit
import WorklightCore
#if SWIFT_PACKAGE
@testable import Worklight
#endif

private final class FakePowerAssertions: PowerAsserting {
    private(set) var reasons: [String] = []
    private(set) var released: [UInt32] = []
    private var held = Set<UInt32>()
    private(set) var maximumHeld = 0
    var releaseSucceeds = true

    func create(reason: String) -> UInt32? {
        reasons.append(reason)
        let id = UInt32(reasons.count)
        held.insert(id)
        maximumHeld = max(maximumHeld, held.count)
        return id
    }

    func release(_ id: UInt32) -> Bool {
        guard releaseSucceeds, held.remove(id) != nil else { return false }
        released.append(id)
        return true
    }
}

func checkKeepAwakePersistence() throws {
    let suite = "Worklight.KeepAwake.\(UUID())"
    guard let defaults = UserDefaults(suiteName: suite) else {
        throw CheckError.failed("keep-awake suite setup", #line)
    }
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = Settings(defaults: defaults)
    let key = KeepAwakeMode.defaultsKey
    let titles = ["Off", "While agents are working", "Always"]
    let submenu = settings.menu().item(withTitle: "Keep Mac awake")?.submenu
    try check(defaults.string(forKey: key) == "off" && settings.keepAwakeMode == .off, "registered default is Off")
    try check(submenu?.items.map(\.title) == titles, "all three choices appear in order")
    for (mode, title) in zip([KeepAwakeMode.working, .always, .off], [titles[1], titles[2], titles[0]]) {
        guard let item = submenu?.item(withTitle: title), let action = item.action,
              let reloadedDefaults = UserDefaults(suiteName: suite) else {
            throw CheckError.failed("cannot select or reload awake mode", #line)
        }
        _ = settings.perform(action, with: item)
        let reloaded = Settings(defaults: reloadedDefaults)
        try check(reloadedDefaults.string(forKey: key) == mode.rawValue && reloaded.keepAwakeMode == mode,
                  "choice saves and reloads")
        let activeOptions = reloaded.menu(keepAwakeActive: true)
        guard let activeChoices = activeOptions.item(withTitle: "Keep Mac awake (active)")?.submenu else {
            throw CheckError.failed("active menu title is missing", #line)
        }
        try check(activeChoices.items.filter { $0.state == .on }.map(\.title) == [title],
                  "only the selected choice is checked")
        try check(activeOptions.size.width <= 320 && activeChoices.size.width <= 320,
                  "Options and Keep Mac awake menus are at most 320 pt wide")
    }
    defaults.set("unknown", forKey: key)
    try check(settings.keepAwakeMode == .off, "unknown stored value falls back to Off")
    let selected = settings.menu().item(withTitle: "Keep Mac awake")?.submenu?.items.filter { $0.state == .on }.map(\.title)
    try check(selected == ["Off"], "an unknown choice still displays one checkmark")
}

func checkKeepAwakeOff() throws {
    let power = FakePowerAssertions()
    let controller = KeepAwakeController(power: power)
    controller.update(mode: .off, working: false, now: 0)
    controller.update(mode: .off, working: true, now: 1)
    try check(!controller.isActive && power.reasons.isEmpty, "Off never acquires an assertion")
}

func checkKeepAwakeAlways() throws {
    let power = FakePowerAssertions()
    let controller = KeepAwakeController(power: power)
    controller.update(mode: .always, working: false, now: 0)
    try check(controller.isActive, "Always acquires on launch even while idle")
    controller.update(mode: .always, working: true, now: 1)
    controller.update(mode: .always, working: false, now: 300)
    try check(power.reasons == ["Worklight: keeping Mac awake"] && power.released.isEmpty && controller.isActive,
              "agent activity does not change Always")
    controller.update(mode: .off, working: true, now: 301)
    try check(!controller.isActive && power.released == [1], "Off releases immediately")
}

func checkKeepAwakeWorkingGrace() throws {
    let power = FakePowerAssertions()
    let controller = KeepAwakeController(power: power)
    controller.update(mode: .working, working: false, now: 0)
    try check(!controller.isActive, "working mode starts idle")
    controller.update(mode: .working, working: true, now: 10)
    try check(controller.isActive, "a working row acquires an assertion")
    controller.update(mode: .working, working: false, now: 20)
    controller.update(mode: .working, working: true, now: 50)
    controller.update(mode: .working, working: true, now: 80)
    try check(controller.isActive && power.reasons == ["Worklight: keeping Mac awake while agents work"] &&
              power.released.isEmpty, "resuming at 30 seconds keeps the same assertion past the original deadline")
    controller.update(mode: .working, working: false, now: 100)
    controller.update(mode: .working, working: false, now: 159)
    try check(controller.isActive, "the new grace period still holds at 59 seconds")
    controller.update(mode: .working, working: false, now: 160)
    try check(!controller.isActive && power.released == [1], "the assertion releases at 60 seconds")
}

func checkKeepAwakeModeChanges() throws {
    let power = FakePowerAssertions()
    let controller = KeepAwakeController(power: power)
    controller.update(mode: .working, working: true, now: 0)
    power.releaseSucceeds = false
    controller.update(mode: .always, working: true, now: 1)
    try check(controller.isActive && power.reasons.count == 1, "a failed release prevents a second assertion")
    power.releaseSucceeds = true
    controller.update(mode: .always, working: true, now: 2)
    controller.update(mode: .working, working: true, now: 3)
    controller.update(mode: .always, working: false, now: 4)
    try check(power.reasons == ["Worklight: keeping Mac awake while agents work", "Worklight: keeping Mac awake",
                                "Worklight: keeping Mac awake while agents work", "Worklight: keeping Mac awake"] &&
              power.maximumHeld == 1, "active mode changes replace the reason without overlapping assertions")
    controller.update(mode: .working, working: false, now: 5)
    try check(!controller.isActive && power.released == [1, 2, 3, 4], "switching to working while idle releases immediately")
}

func checkKeepAwakeQuit() throws {
    let power = FakePowerAssertions()
    let controller = KeepAwakeController(power: power)
    controller.update(mode: .working, working: true, now: 0)
    controller.update(mode: .working, working: false, now: 1)
    controller.update(mode: .working, working: false, now: 2, quit: true)
    controller.update(mode: .always, working: true, now: 3, quit: true)
    try check(!controller.isActive && power.reasons.count == 1 && power.released == [1],
              "quit releases during grace and never acquires")
}
