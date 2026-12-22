import AppKit
import AudioToolbox
import ServiceManagement
import WorklightCore

private final class SystemSoundPlayer {
    private var ids: [String: SystemSoundID] = [:]

    deinit {
        for id in ids.values { AudioServicesDisposeSystemSoundID(id) }
    }

    func play(_ name: String) {
        if let id = ids[name] {
            AudioServicesPlaySystemSound(id)
            return
        }
        guard let url = soundURL(named: name) else { return }
        var id: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(url as CFURL, &id) == kAudioServicesNoError else { return }
        ids[name] = id
        AudioServicesPlaySystemSound(id)
    }

    private func soundURL(named name: String) -> URL? {
        let files = FileManager.default
        let names = [name] + ["aiff", "aif", "caf", "wav"].map { "\(name).\($0)" }
        for name in names {
            if let url = Bundle.main.url(forResource: name, withExtension: nil) { return url }
        }
        let domains: [FileManager.SearchPathDomainMask] = [.userDomainMask, .localDomainMask, .networkDomainMask, .systemDomainMask]
        for domain in domains {
            for library in files.urls(for: .libraryDirectory, in: domain) {
                let sounds = library.appendingPathComponent("Sounds", isDirectory: true)
                for name in names {
                    let url = sounds.appendingPathComponent(name, isDirectory: false)
                    if files.isReadableFile(atPath: url.path) { return url }
                }
            }
        }
        return nil
    }
}

final class Settings: NSObject, NSMenuDelegate {
    private static let loginKey = "startAtLogin"
    let defaults: UserDefaults
    private let soundPlayer: (String) -> Void
    let supportURL = "https://ko-fi.com/creekandstream"
    static let palette: [(State, NSColor)] = [(.working, .systemRed), (.waiting, .systemOrange), (.done, .systemBlue), (.open, .systemGreen)]
    var changed: (() -> Void)?
    private var editingColor: State?
    private let updates = UpdateCheck()
    private let connections: AgentConnections
    private let launchAgent: LoginLaunchAgent
    private var connectionErrors: Set<HookProvider> = []

    private struct ConnectionAction {
        let provider: HookProvider
        let change: HookChange
    }
    init(defaults: UserDefaults = .standard, soundPlayer: @escaping (String) -> Void = SystemSoundPlayer().play,
         connections: AgentConnections = AgentConnections(),
         launchAgent: LoginLaunchAgent = LoginLaunchAgent()) {
        self.defaults = defaults
        self.soundPlayer = soundPlayer
        self.connections = connections
        self.launchAgent = launchAgent
        super.init()
        defaults.register(defaults: ["timer": true, "usage": true, "providerStatus": true, "animation": true, "highContrast": false, "needsSound": "Glass",
                                     "doneSound": "Funk", "recent": 10, "start": 1320, "end": 420,
                                     KeepAwakeMode.defaultsKey: KeepAwakeMode.off.rawValue])
        AlertPreference.register(in: defaults)
        defaults.register(defaults: [MenuBarMode.defaultsKey: MenuBarMode.pills.rawValue])
        migrateColors()
    }
    var version: String { updates.version }
    var mode: MenuBarMode {
        MenuBarMode(rawValue: defaults.string(forKey: MenuBarMode.defaultsKey) ?? "") ?? .pills
    }
    var providerStatusEnabled: Bool {
        defaults.bool(forKey: "providerStatus")
    }
    var enabledProviders: Set<UsageProvider> {
        guard defaults.bool(forKey: "usage") else { return [] }
        return Set(UsageProvider.allCases.filter { defaults.object(forKey: "provider." + $0.rawValue) as? Bool ?? true })
    }
    func providerEnabled(_ provider: UsageProvider) -> Bool {
        defaults.object(forKey: "provider." + provider.rawValue) as? Bool ?? true
    }
    func setProvider(_ provider: UsageProvider, enabled: Bool) {
        defaults.set(enabled, forKey: "provider." + provider.rawValue)
        changed?()
    }
    func connectionStatus(_ provider: HookProvider) -> String {
        if connectionErrors.contains(provider) { return "Couldn’t update config" }
        switch try? connections.status(provider) {
        case .connected: return "Connected"
        case .notConnected: return "Not connected"
        case .notFound: return "Not installed"
        default: return "Couldn’t read config"
        }
    }
    func toggleConnection(_ provider: HookProvider) {
        let status = try? connections.status(provider)
        guard status == .connected || status == .notConnected else { return }
        let sender = NSMenuItem()
        sender.representedObject = ConnectionAction(provider: provider, change: status == .connected ? .remove : .install)
        changeConnection(sender)
    }
    var loginEnabled: Bool {
        effectiveLoginStatus().isRegistered
    }
    func setLogin(_ enabled: Bool) {
        guard enabled != loginEnabled else { return }
        let sender = NSMenuItem()
        sender.state = enabled ? .off : .on
        toggleLogin(sender)
    }
    func updateVersion() { checkForUpdates() }
    func openSupport() { support() }

    var keepAwakeMode: KeepAwakeMode {
        defaults.string(forKey: KeepAwakeMode.defaultsKey).flatMap(KeepAwakeMode.init(rawValue:)) ?? .off
    }
    private func migrateColors() {
        let migrationKey = "statePaletteMigrated"
        guard !defaults.bool(forKey: migrationKey) else { return }
        let legacy: [(State, NSColor)] = [(.working, .systemBlue), (.done, .systemGreen), (.open, .secondaryLabelColor)]
        let appearances: [NSAppearance.Name] = [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]
        for (state, oldColor) in legacy {
            guard let saved = customColor(state) else { continue }
            let matches = appearances.contains { name in
                var resolved: NSColor?
                NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                    resolved = oldColor.usingColorSpace(.sRGB)
                }
                return saved == resolved
            }
            if matches { defaults.removeObject(forKey: "color." + state.rawValue) }
        }
        defaults.set(true, forKey: migrationKey)
    }
    var model: Options {
        var o = Options()
        o.mute = defaults.bool(forKey: "mute"); o.quiet = defaults.bool(forKey: "quiet")
        o.startMinute = defaults.integer(forKey: "start"); o.endMinute = defaults.integer(forKey: "end")
        o.recent = Double(defaults.integer(forKey: "recent") * 60)
        return o
    }
    private func customColor(_ state: State) -> NSColor? {
        guard let rgba = defaults.array(forKey: "color." + state.rawValue) as? [CGFloat], rgba.count == 4 else { return nil }
        return NSColor(srgbRed: rgba[0], green: rgba[1], blue: rgba[2], alpha: rgba[3])
    }
    static func defaultColor(_ state: State?) -> NSColor? {
        palette.first { $0.0 == state }?.1
    }
    func rowTint(for state: State) -> NSColor {
        customColor(state) ?? Self.defaultColor(state) ?? .secondaryLabelColor
    }
    func statusTint(for state: State?) -> NSColor? {
        guard let state = state, state != .open else { return nil }
        return rowTint(for: state)
    }
    private func item(_ title: String, _ action: Selector, data: Any? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self; i.representedObject = data
        return i
    }
    private func toggle(_ menu: NSMenu, _ name: String, _ key: String) {
        let i = item(name, #selector(flip), data: key)
        i.state = defaults.bool(forKey: key) ? .on : .off; menu.addItem(i)
    }
    private func choices(_ menu: NSMenu, _ title: String, _ key: String, _ values: [(String, Any)],
                         selectedValue: Any? = nil, action: Selector = #selector(selectValue)) {
        let sub = NSMenu()
        let selected = (selectedValue ?? defaults.object(forKey: key)) as? NSObject
        for (name, value) in values {
            let i = item(name, action, data: [key: value])
            i.state = selected?.isEqual(value) == true ? .on : .off
            sub.addItem(i)
        }
        menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = sub
    }
    func menu(keepAwakeActive: Bool = false) -> NSMenu {
        let m = NSMenu()
        toggle(m, "Show state timers", "timer"); toggle(m, "Show usage", "usage")
        toggle(m, "Animate working agents", "animation")
        toggle(m, "High-contrast icon", "highContrast")
        choices(m, "Recently done", "recent", [5, 10, 15, 30, 60].map { ("\($0) minutes", $0) })
        m.addItem(.separator())
        let files = (try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? []
        let sounds = ["None"] + files.filter { $0.hasSuffix(".aiff") }.sorted().map { String($0.dropLast(5)) }
        choices(m, "Needs-you sound", "needsSound", sounds.map { ($0, $0) }, action: #selector(selectSound))
        choices(m, "Done sound", "doneSound", sounds.map { ($0, $0) }, action: #selector(selectSound))
        toggle(m, "Mute sounds and notifications", "mute")
        toggle(m, "Quiet hours", "quiet")
        let times: [(String, Any)] = stride(from: 0, to: 1440, by: 30).map { (String(format: "%02d:%02d", $0 / 60, $0 % 60), $0) }
        choices(m, "Quiet hours start", "start", times); choices(m, "Quiet hours end", "end", times)
        let colors = NSMenu()
        for (state, _) in Self.palette {
            colors.addItem(item(state == .waiting ? "Needs you…" : state.label + "…", #selector(pickColor), data: state.rawValue))
        }
        colors.addItem(item("Reset colors", #selector(resetColors)))
        m.addItem(withTitle: "Colors", action: nil, keyEquivalent: "").submenu = colors
        m.addItem(.separator())
        choices(m, keepAwakeActive ? "Keep Mac awake (active)" : "Keep Mac awake", KeepAwakeMode.defaultsKey,
                [("Off", KeepAwakeMode.off.rawValue), ("While agents are working", KeepAwakeMode.working.rawValue),
                 ("Always", KeepAwakeMode.always.rawValue)], selectedValue: keepAwakeMode.rawValue)
        let agents = NSMenu(title: "Connect agents")
        agents.delegate = self
        agents.autoenablesItems = false
        m.addItem(withTitle: agents.title, action: nil, keyEquivalent: "").submenu = agents
        let login = item("Start at login", #selector(toggleLogin(_:)))
        switch effectiveLoginStatus() {
        case .enabled: login.state = .on
        case .requiresApproval:
            login.state = .mixed
            login.toolTip = "Allow Worklight in System Settings → General → Login Items"
        case .inactive: login.state = .off
        }
        m.addItem(login)
        if !supportURL.isEmpty { m.addItem(item("Support Worklight", #selector(support))) }
        m.addItem(item("Check for Updates", #selector(checkForUpdates)))
        m.addItem(withTitle: "Worklight \(updates.version)", action: nil, keyEquivalent: "")
        m.addItem(withTitle: "Quit Worklight", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return m
    }
    func migrateConnectionsAtLaunch() {
        connections.migrateAtLaunch()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for provider in HookProvider.allCases {
            let name = provider.agent.rawValue
            let status = try? connections.status(provider)
            switch status {
            case .connected, .notConnected:
                let connected = status == .connected
                let action = ConnectionAction(provider: provider, change: connected ? .remove : .install)
                let row = item(name, #selector(changeConnection), data: action)
                row.state = connected ? .on : .off
                if connectionErrors.contains(provider) { row.toolTip = "Couldn’t update config" }
                menu.addItem(row)
            case .notFound, .legacy, nil:
                let row = NSMenuItem(title: name, action: nil, keyEquivalent: "")
                row.isEnabled = false
                row.toolTip = status == .notFound ? "Not installed" : "Couldn’t update config"
                menu.addItem(row)
            }
        }
    }

    @objc private func changeConnection(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? ConnectionAction else { return }
        do {
            try connections.change(action.provider, action.change)
            connectionErrors.remove(action.provider)
        } catch {
            connectionErrors.insert(action.provider)
        }
    }

    @objc private func flip(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        defaults.set(!defaults.bool(forKey: key), forKey: key); changed?()
    }
    @objc private func selectValue(_ sender: NSMenuItem) {
        guard let pair = (sender.representedObject as? [String: Any])?.first else { return }
        defaults.set(pair.value, forKey: pair.key); changed?()
    }
    @objc private func selectSound(_ sender: NSMenuItem) {
        guard let pair = (sender.representedObject as? [String: String])?.first,
              defaults.string(forKey: pair.key) != pair.value else { return }
        defaults.set(pair.value, forKey: pair.key)
        playSound(pair.value)
        changed?()
    }
    func playSound(_ name: String) {
        if name != "None" { soundPlayer(name) }
    }
    @objc private func checkForUpdates() { updates.check() }
    @objc private func pickColor(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let state = State(rawValue: name),
              let color = customColor(state) ?? Self.defaultColor(state) else { return }
        editingColor = state
        let panel = NSColorPanel.shared
        panel.color = color; panel.setTarget(self); panel.setAction(#selector(saveColor))
        NSApp.activate(ignoringOtherApps: true); panel.makeKeyAndOrderFront(nil)
    }
    @objc private func saveColor(_ panel: NSColorPanel) {
        guard let state = editingColor, let c = panel.color.usingColorSpace(.sRGB) else { return }
        defaults.set([c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent], forKey: "color." + state.rawValue); changed?()
    }
    @objc private func resetColors() {
        for (state, _) in Self.palette { defaults.removeObject(forKey: "color." + state.rawValue) }
        changed?()
    }
    @objc private func support() { if let url = URL(string: supportURL), !supportURL.isEmpty { NSWorkspace.shared.open(url) } }
    func reconcileLoginAtLaunch() {
        let savedChoice = defaults.object(forKey: Self.loginKey) as? Bool
        do {
            try reconcileLogin(savedChoice: savedChoice)
        } catch {
            NSLog("Worklight could not reconcile Start at Login: %@", error.localizedDescription)
        }
    }

    private func loginItemStatus(_ service: SMAppService) -> LoginItemStatus {
        switch service.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        default: return .inactive
        }
    }

    private func effectiveLoginStatus(_ service: SMAppService = .mainApp) -> LoginItemStatus {
        effectiveLoginItemStatus(serviceStatus: loginItemStatus(service),
                                 launchAgentInstalled: launchAgent.isInstalled)
    }

    private func reconcileLogin(savedChoice: Bool?, userInitiated: Bool = false) throws {
        let service = SMAppService.mainApp
        let status = effectiveLoginStatus(service)
        switch reconcileLoginItem(savedChoice: savedChoice, status: status, userInitiated: userInitiated) {
        case .migrate(let enabled):
            defaults.set(enabled, forKey: Self.loginKey)
        case .register:
            if defaults.bool(forKey: Self.loginKey) {
                try unregisterLoginItem(service)
            }
            guard !effectiveLoginStatus(service).isRegistered else { return }
            do {
                try service.register()
            } catch {
                if loginItemStatus(service).isRegistered { return }
                let bundlePath = Bundle.main.bundlePath
                if shouldFallbackToLaunchAgent(bundlePath: bundlePath, error: error) {
                    try launchAgent.install(bundlePath: bundlePath)
                } else {
                    throw error
                }
            }
        case .unregister:
            try unregisterLoginItem(service)
        case .none:
            break
        }
    }

    private func unregisterLoginItem(_ service: SMAppService) throws {
        if loginItemStatus(service).isRegistered {
            do {
                try service.unregister()
            } catch let error as NSError {
                // The error domain constant is only available on newer SDKs.
                guard error.domain == "SMAppServiceErrorDomain", error.code == kSMErrorJobNotFound else { throw error }
            }
        }
        try launchAgent.remove()
    }

    @objc private func toggleLogin(_ sender: NSMenuItem) {
        let enabled = sender.state == .off
        do {
            try reconcileLogin(savedChoice: enabled, userInitiated: true)
            defaults.set(enabled, forKey: Self.loginKey)
            if enabled && effectiveLoginStatus(SMAppService.mainApp) == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
        } catch {
            let guidance = loginItemErrorGuidance(bundlePath: Bundle.main.bundlePath,
                                                  status: effectiveLoginStatus(SMAppService.mainApp),
                                                  errorDescription: error.localizedDescription)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = guidance.title
            alert.informativeText = guidance.message
            if guidance.showOpenLoginItems {
                alert.addButton(withTitle: "Open Login Items")
                alert.addButton(withTitle: "OK")
                if alert.runModal() == .alertFirstButtonReturn {
                    SMAppService.openSystemSettingsLoginItems()
                }
            } else {
                alert.addButton(withTitle: "OK")
                alert.runModal()
            }
        }
    }
}
