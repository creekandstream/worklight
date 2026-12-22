import AppKit
import SwiftUI
import Darwin
import LibProc
import UserNotifications
import WorklightCore

private final class MenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class MenuApp: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var status: NSStatusItem?
    private let popoverState = PopoverState()
    private let panel = MenuPanel(contentRect: NSRect(x: 0, y: 0, width: 356, height: 200),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private lazy var panelContent = NSHostingController(rootView: WorklightPopover(
        state: popoverState, settings: settings,
        icon: { [weak self] agent in self?.glyph(for: GlyphKey(agent: agent)) ?? NSImage() },
        focus: { [weak self] row in self?.closePanel(); self?.activate(row) },
        setKeepAwake: { [weak self] mode in self?.setKeepAwakeMode(mode) },
        refreshExpiredProvider: { [weak self] provider in self?.refreshExpiredProvider(provider) },
        refresh: { [weak self] in self?.refreshRequested() },
        openSettings: { [weak self] in self?.showSettings() },
        openStatusPage: { [weak self] url in self?.closePanel(); NSWorkspace.shared.open(url) },
        quit: { NSApp.terminate(nil) }))
    private var isPanelOpen = false
    private var lastOutsideDismissalAt: TimeInterval?
    private var statusMouseUp: NSEvent.EventType?
    private var settingsWindow: NSWindow?
    private lazy var settings = Settings()
    private lazy var monitor = Monitor(home: FileManager.default.homeDirectoryForCurrentUser, demo: demo)
    private lazy var usagePoller = UsagePoller(home: FileManager.default.homeDirectoryForCurrentUser)
    private lazy var statusPoller = ProviderStatusPoller()
    private let keepAwake = KeepAwakeController(power: SystemPowerAssertions())
    private var localCodexUsage: UsageReading?, liveUsage: [UsageProvider: ProviderUsage] = [:]
    private var providerIncidents: [UsageProvider: ProviderIncident] = [:]
    private var quotaAlerts = QuotaAlertTracker()
    private var enabledProviders = Set<UsageProvider>()
    private var animation: Timer?, frame = 0
    private var providerCycle = ProviderCycle()
    private var providerCycleTimer: Timer?
    private var providerFadeTimer: Timer?
    private var providerFadeStartedAt: TimeInterval?
    private var doneSeenAt: Double?
    private var menuTimer: Timer?
    private var globalEventMonitor: Any?
    private var localEventMonitor: Any?
    private var appliedQuota: Int?
    private var origins: [String: NSRunningApplication] = [:]
    private var center: UNUserNotificationCenter?
    private var glyphs: [GlyphKey: NSImage] = [:]
    private var statusAppearanceObservation: NSKeyValueObservation?
    private var appliedStatus: StatusButtonValues?
    private let debugStatus = ProcessInfo.processInfo.environment["WORKLIGHT_DEBUG"] == "1"
    private var lastRefreshAt: Double?
    private let demo: Bool
    private let demoFixture: Bool
    init(demo: Bool, demoFixture: Bool = false) {
        self.demo = demo
        self.demoFixture = demoFixture
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status?.button?.imagePosition = .imageOnly
        statusAppearanceObservation = status?.button?.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            self?.refresh()
        }
        logStatus("created status item")
        configurePanel()
        status?.button?.target = self
        status?.button?.action = #selector(statusButtonAction)
        // Mouse toggles belong to the local monitor. Keep the action for non-mouse activation.
        status?.button?.sendAction(on: [])
        // Consume status-button mouse presses before NSButtonCell begins tracking.
        localEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .keyDown]
        ) { [weak self] event in
            guard let self = self else { return event }
            return self.handleLocalEvent(event)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(appDidResignActive),
            name: NSApplication.didResignActiveNotification, object: nil
        )
        settings.changed = { [weak self] in self?.settingsChanged() }
        if !demo { settings.migrateConnectionsAtLaunch() }
        if !demo && Bundle.main.bundleIdentifier != nil {
            settings.reconcileLoginAtLaunch()
            center = UNUserNotificationCenter.current()
            center?.delegate = self
        }
        monitor.update = { [weak self] alerts, usage, _ in
            guard let self = self else { return }
            let now = Date().timeIntervalSince1970
            self.localCodexUsage = usage
            let rows = self.monitor.model.display(at: now).rows
            self.captureOrigins(rows)
            // A request already resolved within this read has nothing left to review.
            for alert in alerts where rows.contains(where: { $0.id == alert.id && $0.agent == alert.agent && $0.state == alert.state }) {
                self.deliver(alert)
            }
            self.refresh(updateMenu: true, updatePower: true)
        }
        if !demo {
            usagePoller.onUpdate = { [weak self] snapshots in
                guard let self = self else { return }
                self.liveUsage = snapshots.filter { self.enabledProviders.contains($0.key) }
                for (provider, snapshot) in snapshots where self.enabledProviders.contains(provider) {
                    for alert in self.quotaAlerts.observe(snapshot) { self.deliverQuota(alert, provider: provider) }
                }
                self.refresh(updateMenu: true)
            }
            enabledProviders = settings.enabledProviders
            usagePoller.setEnabled(enabledProviders)
            usagePoller.start()
            statusPoller.onUpdate = { [weak self] incidents in
                guard let self = self else { return }
                self.providerIncidents = incidents
                self.refresh(updateMenu: true)
            }
            statusPoller.setEnabled(settings.providerStatusEnabled)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(applicationActivated(_:)),
                                                          name: NSWorkspace.didActivateApplicationNotification, object: nil)
        refresh(updateMenu: true, updatePower: true)
        monitor.start()
    }
    func applicationWillTerminate(_ notification: Notification) {
        closePanel()
        stopProviderCycling()
        if let localEventMonitor = localEventMonitor { NSEvent.removeMonitor(localEventMonitor) }
        keepAwake.update(mode: .off, working: false, now: ProcessInfo.processInfo.systemUptime, quit: true)
    }
    @objc private func woke() {
        monitor.model.expire(at: Date().timeIntervalSince1970); refresh(updatePower: true); monitor.wake()
        if !demo {
            usagePoller.wake()
            statusPoller.wake()
        }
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
        let fixture = demoFixture ? makeDemoFixture() : nil
        let now = fixture?.now ?? Date().timeIntervalSince1970
        let display = fixture?.display ?? monitor.model.display(at: now, doneSeenAt: doneSeenAt)
        if updatePower { updateKeepAwake(rows: display.rows) }
        guard let button = status?.button else { return }
        if updateMenu {
            if let fixture = fixture {
                popoverState.rows = fixture.rows
                popoverState.clickableRowIdentities = fixture.clickableRowIdentities
                popoverState.usage = fixture.usage
                popoverState.incidents = [:]
                popoverState.now = fixture.now
                popoverState.lastUpdatedAt = fixture.usage.compactMap(\.observedAt).max() ?? fixture.now
                popoverState.keepAwakeMode = fixture.keepAwakeMode
            } else {
                let visibleRows = deduplicateDoneRows(display.rows)
                popoverState.rows = visibleRows
                popoverState.clickableRowIdentities = Set(visibleRows.compactMap { row in
                    resolveClickTarget(for: row, allowProcessScan: false) != nil ? key(row) : nil
                })
                let readings = resolvedUsageReadings()
                popoverState.usage = readings
                popoverState.incidents = settings.providerStatusEnabled ? providerIncidents : [:]
                popoverState.now = now
                popoverState.lastUpdatedAt = readings.compactMap(\.observedAt).max() ?? lastRefreshAt ?? now
                popoverState.keepAwakeMode = settings.keepAwakeMode
            }
        }
        let moving = display.pills.first?.state == .working && settings.defaults.bool(forKey: "animation")
        if moving && animation == nil {
            let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                self.frame = (self.frame + 1) % 4; self.refresh()
            }
            t.tolerance = 0.04; RunLoop.main.add(t, forMode: .common); animation = t
        } else if !moving { animation?.invalidate(); animation = nil; frame = 0 }
        updateProviderCycling(for: display.pills.first?.agents ?? [])
        var values: StatusButtonValues?
        button.effectiveAppearance.performAsCurrentDrawingAppearance {
            values = StatusButtonValues(display: display, frame: frame,
                                        highContrast: settings.defaults.bool(forKey: "highContrast"),
                                        idleAppearanceName: idleAppearanceName(button.effectiveAppearance),
                                        providerCycle: providerCycle) {
                settings.statusTint(for: $0)?.statusRGBA
            }
        }
        guard let values = values else { return }
        let changes = values.changes(from: appliedStatus)
        let quota = settings.mode == .quota ? liveUsage.values
            .filter { enabledProviders.contains($0.provider) }
            .flatMap { $0.windows.filter { $0.resetsAt.map { $0 > now } != false }.compactMap(\.remainingPercent) }.min() : nil
        if changes.contains(.image) || quota != appliedQuota {
            let image = renderStatusImage(values, glyph: glyph(for:))
            button.image = quota.map { renderQuotaBar(image, remaining: $0) } ?? image
            logStatus("image title=\(String(reflecting: display.title)), frame=\(frame), highContrast=\(values.idleGlyph?.highContrast == true)")
        }
        if changes.contains(.accessibilityLabel) || quota != appliedQuota {
            button.setAccessibilityLabel(values.accessibilityLabel + (quota.map { ", tightest quota \($0)%" } ?? ""))
            logStatus("accessibilityLabel=\(String(reflecting: values.accessibilityLabel))")
        }
        appliedStatus = values
        appliedQuota = quota
        if updateMenu { positionPanel() }
    }
    private func updateProviderCycling(for providers: [Agent]) {
        let previousProviders = providerCycle.providers
        providerCycle.update(providers: providers)
        if !providerCycle.shouldCycle {
            stopProviderCycling()
            return
        }
        if previousProviders != providers {
            stopProviderFade()
        }
        if providerCycleTimer == nil {
            let timer = Timer(timeInterval: ProviderCycle.holdDuration, repeats: true) { [weak self] _ in
                self?.advanceProviderCycle()
            }
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            providerCycleTimer = timer
        }
    }

    private func advanceProviderCycle() {
        guard providerCycle.shouldCycle else {
            stopProviderCycling()
            return
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        providerCycle.advance(reduceMotion: reduceMotion)
        if reduceMotion {
            stopProviderFade()
            refresh()
        } else {
            startProviderFade()
        }
    }

    private func startProviderFade() {
        stopProviderFade()
        providerFadeStartedAt = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            guard let startedAt = self.providerFadeStartedAt else {
                self.stopProviderFade()
                return
            }
            let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
            let progress = CGFloat(elapsed / ProviderCycle.fadeDuration)
            self.providerCycle.setTransitionProgress(progress)
            if !self.providerCycle.isTransitioning {
                self.stopProviderFade()
            }
            self.refresh()
        }
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        providerFadeTimer = timer
        refresh()
    }

    private func stopProviderFade() {
        providerFadeTimer?.invalidate()
        providerFadeTimer = nil
        providerFadeStartedAt = nil
    }

    private func stopProviderCycling() {
        providerCycleTimer?.invalidate()
        providerCycleTimer = nil
        stopProviderFade()
    }

    private func settingsChanged() {
        let providers = settings.enabledProviders
        for provider in enabledProviders.subtracting(providers) {
            quotaAlerts.forget(provider)
            liveUsage[provider] = nil
        }
        enabledProviders = providers
        if !settings.providerStatusEnabled { providerIncidents = [:] }
        if !demo {
            usagePoller.setEnabled(providers)
            statusPoller.setEnabled(settings.providerStatusEnabled)
        }
        refresh(updateMenu: true, updatePower: true)
    }

    private func setKeepAwakeMode(_ mode: KeepAwakeMode) {
        guard settings.keepAwakeMode != mode else { return }
        settings.defaults.set(mode.rawValue, forKey: KeepAwakeMode.defaultsKey)
        settingsChanged()
    }

    private func refreshExpiredProvider(_ provider: UsageProvider) {
        closePanel()
        let command = expiredProviderRefreshCommand(for: provider)
        openTerminalRunningCommand(command)
    }

    private func openTerminalRunningCommand(_ command: String) {
        let script = """
        on run argv
            tell application "Terminal"
                activate
                do script (item 1 of argv)
            end tell
        end run
        """
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script, command]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }
    }

    private func updateKeepAwake(rows: [Row]) {
        keepAwake.update(mode: settings.keepAwakeMode, working: rows.contains { $0.state == .working },
                         now: ProcessInfo.processInfo.systemUptime)
    }

    private func configurePanel() {
        panel.isReleasedWhenClosed = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false

        let material = NSVisualEffectView(frame: panel.contentRect(forFrameRect: panel.frame))
        material.material = .menu
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = 12
        material.layer?.cornerCurve = .continuous
        material.layer?.masksToBounds = true
        let cornerRadius: CGFloat = 12
        let maskSize = NSSize(width: 2 * cornerRadius + 1, height: 2 * cornerRadius + 1)
        let mask = NSImage(size: maskSize, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        mask.isTemplate = true
        mask.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius,
                                     bottom: cornerRadius, right: cornerRadius)
        mask.resizingMode = .stretch
        material.maskImage = mask
        let container = NSViewController()
        container.view = material
        container.addChild(panelContent)
        panel.contentViewController = container
        panelContent.sizingOptions = []
        let hosting = panelContent.view
        hosting.frame = material.bounds
        hosting.autoresizingMask = [.width, .height]
        material.addSubview(hosting)
        hosting.layoutSubtreeIfNeeded()
    }

    private func positionPanel() {
        guard let button = status?.button, let window = button.window, let screen = window.screen else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = screen.visibleFrame
        let top = min(anchor.minY - 2, visible.maxY)
        let availableHeight = max(1, top - visible.minY)
        let size = panelContent.sizeThatFits(in: NSSize(width: 356, height: availableHeight))
        let height = min(ceil(size.height), availableHeight)
        let x = max(visible.minX, min(anchor.midX - size.width / 2, visible.maxX - size.width))
        let frame = NSRect(x: x, y: top - height, width: size.width, height: height)
        if panel.frame != frame { panel.setFrame(frame, display: panel.isVisible, animate: false) }
        panelContent.view.layoutSubtreeIfNeeded()
    }

    @objc private func statusButtonAction() {
        togglePanel()
    }

    private func togglePanel(mouseDownAt: TimeInterval? = nil) {
        if isPanelOpen {
            closePanel()
            return
        }
        if let mouseDownAt = mouseDownAt,
           shouldSuppressPopoverOpening(mouseDownAt: mouseDownAt, dismissedAt: lastOutsideDismissalAt) {
            return
        }
        guard let button = status?.button, button.window?.screen != nil else { return }
        isPanelOpen = true
        button.highlight(true)
        button.displayIfNeeded()
        let now = Date().timeIntervalSince1970
        monitor.checkOwners(at: now)
        doneSeenAt = now
        refresh(updateMenu: true, updatePower: true)
        globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            guard let self = self else { return }
            let statusItemRect = self.status?.button?.window?.frame
            if shouldDismissPopover(mouseLocation: NSEvent.mouseLocation, statusButtonRect: statusItemRect,
                                    panelRect: self.panel.frame) {
                self.closePanel(outsideDismissal: true)
            }
        }
        if !demo { usagePoller.refreshIfStale() }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.refresh(updateMenu: true)
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        menuTimer = timer
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    private func closePanel(outsideDismissal: Bool = false) {
        guard isPanelOpen else { return }
        if outsideDismissal { lastOutsideDismissalAt = ProcessInfo.processInfo.systemUptime }
        isPanelOpen = false
        status?.button?.highlight(false)
        status?.button?.displayIfNeeded()
        panel.orderOut(nil)
        menuTimer?.invalidate()
        menuTimer = nil
        if let globalEventMonitor = globalEventMonitor { NSEvent.removeMonitor(globalEventMonitor) }
        globalEventMonitor = nil
    }

    @objc private func appDidResignActive() {
        closePanel(outsideDismissal: true)
    }

    @objc private func applicationActivated(_ notification: Notification) {
        if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app != NSRunningApplication.current {
            closePanel(outsideDismissal: true)
        }
    }

    private func handleLocalEvent(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            statusMouseUp = nil
            if event.type != .otherMouseDown, let button = status?.button,
               let window = button.window, event.window == window,
               isStatusItemHit(mouseLocation: event.locationInWindow,
                               statusItemRect: NSRect(origin: .zero, size: window.frame.size)) {
                statusMouseUp = event.type == .leftMouseDown ? .leftMouseUp : .rightMouseUp
                togglePanel(mouseDownAt: event.timestamp)
                return nil
            }
            if isPanelOpen && event.window != panel { closePanel(outsideDismissal: true) }
        case .leftMouseUp, .rightMouseUp:
            if statusMouseUp == event.type {
                statusMouseUp = nil
                return nil
            }
        case .keyDown:
            if isPanelOpen && event.keyCode == 53 { // Escape
                closePanel()
                return nil
            }
        default:
            break
        }
        return event
    }

    private func refreshRequested() {
        lastRefreshAt = Date().timeIntervalSince1970
        monitor.refresh(files: true)
        if !demo {
            usagePoller.refreshNow()
            if settings.providerStatusEnabled { statusPoller.refreshNow() }
        }
        refresh(updateMenu: true)
    }

    private func showSettings() {
        closePanel()
        if settingsWindow == nil {
            let view = WorklightSettingsView(settings: settings, authorize: { [weak self] in
                self?.center?.requestAuthorization(options: [.alert]) { _, _ in }
            })
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Worklight Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
    private func resolvedUsageReadings() -> [ProviderUsageReading] {
        var readings: [ProviderUsageReading] = []
        let codexInstalled = !demo && usagePoller.codexInstalled
        for provider in UsageProvider.allCases where settings.enabledProviders.contains(provider) {
            if provider == .codex {
                if let reading = resolveCodexUsage(live: liveUsage[.codex], local: localCodexUsage,
                                                   codexInstalled: codexInstalled) {
                    if case .codexLocal(.problem) = reading { continue }
                    readings.append(reading)
                }
            } else if let snapshot = liveUsage[provider] {
                readings.append(.snapshot(snapshot))
            }
        }
        return readings
    }

    private func key(_ row: Row) -> String { row.agent.rawValue + "/" + row.id }

    private func captureOrigins(_ rows: [Row]) {
        let keys = Set(rows.map(key))
        origins = origins.filter { keys.contains($0.key) && !$0.value.isTerminated }
        for row in rows {
            if let owner = row.owner, processLiveness(owner) == .alive,
               let app = originatingApplication(pid: owner.pid) {
                origins[key(row)] = app
            }
        }
    }

    private func originatingApplication(pid: pid_t) -> NSRunningApplication? {
        var current = pid
        var visited = Set<pid_t>()
        while current > 1 && visited.insert(current).inserted {
            if let app = NSRunningApplication(processIdentifier: current),
               app.activationPolicy != .prohibited, app.bundleIdentifier != nil { return app }
            var info = kinfo_proc()
            var size = MemoryLayout.size(ofValue: info)
            var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, current]
            guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0,
                  size == MemoryLayout.size(ofValue: info) else { return nil }
            current = info.kp_eproc.e_ppid
        }
        return nil
    }

    private func interactiveApplication(for row: Row, allowProcessScan: Bool) -> NSRunningApplication? {
        if let app = origins[key(row)], !app.isTerminated {
            return app
        }
        if allowProcessScan, row.owner == nil, !row.desktop, row.state != .done,
           let provider = HookProvider.allCases.first(where: { $0.agent == row.agent }),
           let app = uniqueOrigin(for: provider) {
            return app
        }
        guard row.desktop || row.state == .open || [.desktop, .dot, .bot].contains(row.agent) else { return nil }
        let names = [row.agent.app] + (row.agent == .dot ? ["ChatGPT Classic"] : [])
        return NSWorkspace.shared.runningApplications.first { names.contains($0.localizedName ?? "") }
    }

    private func resolveClickTarget(for row: Row, allowProcessScan: Bool) -> RowClickTarget? {
        let hasInteractive = interactiveApplication(for: row, allowProcessScan: allowProcessScan) != nil
        return resolveRowClickTarget(for: row, hasInteractiveApp: hasInteractive,
                                     home: FileManager.default.homeDirectoryForCurrentUser)
    }

    private func activate(_ row: Row) {
        captureOrigins([row] + monitor.model.display(at: Date().timeIntervalSince1970).rows.filter { key($0) != key(row) })
        if let app = interactiveApplication(for: row, allowProcessScan: true) {
            app.activate(options: [.activateIgnoringOtherApps])
            return
        }
        switch resolveRowClickTarget(for: row, hasInteractiveApp: false,
                                     home: FileManager.default.homeDirectoryForCurrentUser) {
        case .tailLog(let path):
            openTerminalTailingLog(at: path)
        case .openDirectory(let path):
            openDirectoryInTerminalOrFinder(at: path)
        case .interactiveApp, .none:
            return
        }
    }

    private func openTerminalTailingLog(at path: String) {
        let command = tailLogCommand(for: path)
        let script = """
        on run argv
            tell application "Terminal"
                activate
                do script (item 1 of argv)
            end tell
        end run
        """
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script, command]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    DispatchQueue.main.async {
                        NSWorkspace.shared.open(URL(fileURLWithPath: path))
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    NSWorkspace.shared.open(URL(fileURLWithPath: path))
                }
            }
        }
    }

    private func openDirectoryInTerminalOrFinder(at path: String) {
        let dirURL = URL(fileURLWithPath: path, isDirectory: true)
        if let terminalURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            NSWorkspace.shared.open([dirURL], withApplicationAt: terminalURL,
                                    configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if error != nil {
                    DispatchQueue.main.async {
                        NSWorkspace.shared.open(dirURL)
                    }
                }
            }
        } else {
            NSWorkspace.shared.open(dirURL)
        }
    }

    private func uniqueOrigin(for provider: HookProvider) -> NSRunningApplication? {
        let capacity = proc_listallpids(nil, 0) + 64
        guard capacity > 64 else { return nil }
        var pids = [Int32](repeating: 0, count: Int(capacity))
        let count = proc_listallpids(&pids, capacity * 4)
        var path = [CChar](repeating: 0, count: 4096)
        var candidates = [pid_t: NSRunningApplication]()
        for pid in pids.prefix(Int(max(0, count))) {
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0,
                  provider.executables.contains((String(cString: path) as NSString).lastPathComponent),
                  let app = originatingApplication(pid: pid) else { continue }
            candidates[app.processIdentifier] = app
            if candidates.count > 1 { return nil }
        }
        return candidates.values.first
    }

    private func deliverQuota(_ alert: QuotaAlert, provider: UsageProvider) {
        guard !settings.model.silent(at: Date().timeIntervalSince1970) else { return }
        let preference: AlertPreference
        let title: String
        let window: String
        switch alert {
        case .low(let label): preference = .lowQuota; title = "Low quota"; window = label
        case .reset(let label): preference = .quotaReset; title = "Quota reset"; window = label
        }
        guard settings.defaults.bool(forKey: preference.rawValue) else { return }
        let content = UNMutableNotificationContent()
        content.title = provider.rawValue + " · " + title
        content.body = window
        center?.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
    private func deliver(_ alert: WorklightCore.Alert) {
        let name = settings.defaults.string(forKey: alert.state == .waiting ? "needsSound" : "doneSound") ?? "None"
        settings.playSound(name)
        let preference: AlertPreference = alert.state == .waiting ? .needsYou : .done
        guard settings.defaults.bool(forKey: preference.rawValue) else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.agent.rawValue + (alert.state == .waiting ? " needs you" : " done"); content.body = alert.project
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
