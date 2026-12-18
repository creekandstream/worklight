import AppKit
import UserNotifications
import WorklightCore

final class MenuApp: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private var status: NSStatusItem?
    private let menu = NSMenu()
    private lazy var settings = Settings()
    private lazy var monitor = Monitor(home: FileManager.default.homeDirectoryForCurrentUser, demo: demo)
    private lazy var usagePoller = UsagePoller(home: FileManager.default.homeDirectoryForCurrentUser)
    private let keepAwake = KeepAwakeController(power: SystemPowerAssertions())
    private var localCodexUsage: UsageReading?, liveUsage: [UsageProvider: ProviderUsage] = [:]
    private var animation: Timer?, frame = 0
    private var doneSeenAt: Double?
    private var menuTimer: Timer?
    private var sessionItems: [MenuRowIdentity: NSMenuItem] = [:]
    private let emptySessions = NSMenuItem(title: "No active sessions", action: nil, keyEquivalent: "")
    private var showUsageSection = false
    private var usageItems: [(provider: UsageProvider, item: NSMenuItem)] = []
    private var usageSeparator = NSMenuItem.separator()
    private weak var highlightedView: NSView?
    private var center: UNUserNotificationCenter?
    private var glyphs: [GlyphKey: NSImage] = [:]
    private var statusAppearanceObservation: NSKeyValueObservation?
    private var appliedStatus: StatusButtonValues?
    private let debugStatus = ProcessInfo.processInfo.environment["WORKLIGHT_DEBUG"] == "1"
    private let demo: Bool
    init(demo: Bool) {
        self.demo = demo
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status?.button?.imagePosition = .imageOnly
        statusAppearanceObservation = status?.button?.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            self?.refresh()
        }
        logStatus("created status item")
        menu.delegate = self
        status?.menu = menu
        settings.changed = { [weak self] in self?.refresh(updatePower: true) }
        if !demo { settings.migrateConnectionsAtLaunch() }
        if !demo && Bundle.main.bundleIdentifier != nil {
            settings.reconcileLoginAtLaunch()
            center = UNUserNotificationCenter.current()
            center?.delegate = self
            center?.requestAuthorization(options: [.alert]) { _, _ in }
        }
        monitor.update = { [weak self] alerts, usage, _ in
            guard let self = self else { return }
            let now = Date().timeIntervalSince1970
            self.localCodexUsage = usage
            let rows = self.monitor.model.display(at: now).rows
            // A request already resolved within this read has nothing left to review.
            for alert in alerts where rows.contains(where: { $0.id == alert.id && $0.agent == alert.agent && $0.state == alert.state }) {
                self.deliver(alert)
            }
            self.refresh(updateMenu: self.menuTimer != nil, updatePower: true)
        }
        if !demo {
            usagePoller.onUpdate = { [weak self] snapshots in
                guard let self = self else { return }
                self.liveUsage = snapshots
                if self.menuTimer != nil {
                    self.refresh(updateMenu: true)
                }
            }
            usagePoller.start()
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        refresh(updatePower: true); monitor.start()
    }
    func applicationWillTerminate(_ notification: Notification) {
        keepAwake.update(mode: .off, working: false, now: ProcessInfo.processInfo.systemUptime, quit: true)
    }
    @objc private func woke() {
        monitor.model.expire(at: Date().timeIntervalSince1970); refresh(updatePower: true); monitor.wake()
        if !demo { usagePoller.wake() }
    }
    private func glyph(for key: GlyphKey) -> NSImage {
        if let image = glyphs[key] { return image }
        let image = renderGlyph(key)
        glyphs[key] = image
        return image
    }

    private func logStatus(_ change: @autoclosure () -> String) {
        guard debugStatus else { return }
        FileHandle.standardError.write(Data("Worklight status: \(change())\n".utf8))
    }

    private func refresh(updateMenu: Bool = false, updatePower: Bool = false) {
        monitor.model.options = settings.model
        let now = Date().timeIntervalSince1970
        let display = monitor.model.display(at: now, doneSeenAt: doneSeenAt)
        if updatePower { updateKeepAwake(rows: display.rows) }
        guard let button = status?.button else { return }
        if updateMenu {
            refreshMenu(rows: display.rows, now: now, showTimer: settings.defaults.bool(forKey: "timer"),
                        tint: settings.rowTint)
        }
        let moving = display.pills.first?.state == .working && settings.defaults.bool(forKey: "animation")
        if moving && animation == nil {
            let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                self.frame = (self.frame + 1) % 4; self.refresh()
            }
            t.tolerance = 0.04; RunLoop.main.add(t, forMode: .common); animation = t
        } else if !moving { animation?.invalidate(); animation = nil; frame = 0 }
        var values: StatusButtonValues?
        button.effectiveAppearance.performAsCurrentDrawingAppearance {
            values = StatusButtonValues(display: display, frame: frame,
                                        highContrast: settings.defaults.bool(forKey: "highContrast"),
                                        idleAppearanceName: idleAppearanceName(button.effectiveAppearance)) {
                settings.statusTint(for: $0)?.statusRGBA
            }
        }
        guard let values = values else { return }
        let changes = values.changes(from: appliedStatus)
        if changes.contains(.image) {
            button.image = renderStatusImage(values, glyph: glyph(for:))
            logStatus("image title=\(String(reflecting: display.title)), frame=\(frame), highContrast=\(values.idleGlyph?.highContrast == true)")
        }
        if changes.contains(.accessibilityLabel) {
            button.setAccessibilityLabel(values.accessibilityLabel)
            logStatus("accessibilityLabel=\(String(reflecting: values.accessibilityLabel))")
        }
        appliedStatus = values
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menuTimer == nil else { return }
        let now = Date().timeIntervalSince1970
        monitor.checkOwners(at: now)
        let rows = monitor.model.display(at: now).rows
        updateKeepAwake(rows: rows)
        rebuildMenu(showUsage: settings.defaults.bool(forKey: "usage"),
                    options: settings.menu(keepAwakeActive: keepAwake.isActive))
        refreshMenu(rows: rows, now: now, showTimer: settings.defaults.bool(forKey: "timer"), tint: settings.rowTint)
    }

    private func updateKeepAwake(rows: [Row]) {
        keepAwake.update(mode: settings.keepAwakeMode, working: rows.contains { $0.state == .working },
                         now: ProcessInfo.processInfo.systemUptime)
    }

    private func rebuildMenu(showUsage: Bool, options: NSMenu) {
        menu.removeAllItems()
        sessionItems.removeAll()
        usageItems.removeAll()
        showUsageSection = showUsage
        menu.addItem(emptySessions)
        if showUsage {
            usageSeparator = .separator()
            usageSeparator.isHidden = true
            menu.addItem(usageSeparator)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Options", action: nil, keyEquivalent: "").submenu = options
    }

    func menuWillOpen(_ menu: NSMenu) {
        let now = Date().timeIntervalSince1970
        doneSeenAt = now
        refresh(updateMenu: true)
        if !demo && settings.defaults.bool(forKey: "usage") {
            usagePoller.refreshIfStale()
        }
        menuTimer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.refresh(updateMenu: true)
        }
        RunLoop.main.add(timer, forMode: .common)
        menuTimer = timer
    }
    func menuDidClose(_ menu: NSMenu) {
        menuTimer?.invalidate()
        menuTimer = nil
    }
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        highlightedView?.needsDisplay = true
        highlightedView = item?.view
        highlightedView?.needsDisplay = true
    }
    private func refreshMenu(rows: [Row], now: Double, showTimer: Bool, tint: (State) -> NSColor) {
        let identities = rows.map(MenuRowIdentity.init)
        if menuRowUpdate(from: Array(sessionItems.keys), to: identities) == .rebuild {
            rebuildSessionItems(identities)
        }
        if emptySessions.isHidden == rows.isEmpty { emptySessions.isHidden = !rows.isEmpty }
        for (identity, row) in zip(identities, rows) {
            guard let item = sessionItems[identity], let view = item.view as? SessionMenuView else { continue }
            view.update(row, now: now, showTimer: showTimer, dot: tint(row.state))
            if item.toolTip != row.target { item.toolTip = row.target }
            item.representedObject = row
        }
        refreshUsage(now: now)
    }
    private func rebuildSessionItems(_ identities: [MenuRowIdentity]) {
        let highlighted = menu.highlightedItem
        // Leave a surviving highlighted item attached while inserting rows around it.
        let preserved = identities.compactMap { sessionItems[$0] }.first { $0 === highlighted }
        for item in sessionItems.values where item !== preserved { menu.removeItem(item) }
        let oldItems = sessionItems
        sessionItems.removeAll()
        for (index, identity) in identities.enumerated() {
            let item = oldItems[identity] ?? NSMenuItem(title: "", action: #selector(openRow), keyEquivalent: "")
            if oldItems[identity] == nil {
                item.view = SessionMenuView(icon: glyph(for: GlyphKey(agent: identity.agent)))
                item.target = self
            }
            if item !== preserved { menu.insertItem(item, at: index) }
            sessionItems[identity] = item
        }
    }
    private func resolvedUsageReadings() -> [ProviderUsageReading] {
        var readings: [ProviderUsageReading] = []
        let codexInstalled = !demo && usagePoller.codexInstalled
        for provider in UsageProvider.allCases {
            if provider == .codex {
                if let reading = resolveCodexUsage(live: liveUsage[.codex], local: localCodexUsage,
                                                   codexInstalled: codexInstalled) {
                    readings.append(reading)
                }
            } else if let snapshot = liveUsage[provider] {
                readings.append(.snapshot(snapshot))
            }
        }
        return readings
    }

    private func refreshUsage(now: Double) {
        guard showUsageSection else { return }
        let readings = resolvedUsageReadings()
        let hidden = readings.isEmpty
        if usageSeparator.isHidden != hidden { usageSeparator.isHidden = hidden }
        let wantedProviders = readings.map(\.provider)
        let currentProviders = usageItems.map(\.provider)
        if wantedProviders != currentProviders {
            for entry in usageItems { menu.removeItem(entry.item) }
            usageItems.removeAll()
            let anchor = menu.index(of: usageSeparator)
            if anchor >= 0 {
                for (offset, reading) in readings.enumerated() {
                    let item = NSMenuItem(title: reading.heading, action: nil, keyEquivalent: "")
                    let view = UsageMenuView(frame: .zero)
                    view.update(reading, now: now, showTopDivider: offset > 0)
                    item.view = view
                    menu.insertItem(item, at: anchor + 1 + offset)
                    usageItems.append((reading.provider, item))
                }
            }
        } else {
            for (offset, (reading, entry)) in zip(readings, usageItems).enumerated() {
                if let view = entry.item.view as? UsageMenuView {
                    view.update(reading, now: now, showTopDivider: offset > 0)
                }
            }
        }
    }
    @objc private func openRow(_ item: NSMenuItem) {
        guard let r = item.representedObject as? Row else { return }
        activate(r)
    }
    private func activate(_ row: Row) {
        let workspace = NSWorkspace.shared
        if row.target.hasPrefix("codex://"), let url = URL(string: row.target), workspace.open(url) { return }
        if row.state != .open && validID(row.id), [.codex, .claude, .grok].contains(row.agent) {
            let command = row.agent == .codex ? "codex resume " + row.id : row.target
            // Only fixed executable/option names and a validated opaque ID enter Terminal.
            var error: NSDictionary?
            let script = "tell application \"Terminal\"\nactivate\ndo script \"\(command)\"\nend tell"
            NSAppleScript(source: script)?.executeAndReturnError(&error)
            if error == nil { return }
        }
        let names = row.agent == .antigravity ? ["Terminal"] :
            [row.agent.app] + (row.agent == .dot ? ["ChatGPT Classic"] : []) +
            ([Agent.codex, .claude, .grok].contains(row.agent) ? ["Terminal"] : [])
        for name in names {
            let running = workspace.runningApplications.first { $0.localizedName == name }
            if running?.activate(options: [.activateIgnoringOtherApps]) == true { return }
            let locations = ["/Applications", NSHomeDirectory() + "/Applications", "/System/Applications/Utilities"]
            for folder in locations {
                let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".app")
                if FileManager.default.fileExists(atPath: url.path) {
                    workspace.openApplication(at: url, configuration: .init()); return
                }
            }
        }
    }
    private func deliver(_ alert: Alert) {
        let name = settings.defaults.string(forKey: alert.state == .waiting ? "needsSound" : "doneSound") ?? "None"
        settings.playSound(name)
        guard alert.state == .waiting else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(alert.agent.rawValue) needs you"; content.body = alert.project
        content.userInfo = ["id": alert.id, "agent": alert.agent.rawValue]
        center?.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion(settings.model.silent(at: Date().timeIntervalSince1970) ? [] : [.banner])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completion: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        DispatchQueue.main.async {
            if let row = self.monitor.model.display(at: Date().timeIntervalSince1970).rows.first(where: {
                $0.id == info["id"] as? String && $0.agent.rawValue == info["agent"] as? String
            }) { self.activate(row) }
            completion()
        }
    }
}
