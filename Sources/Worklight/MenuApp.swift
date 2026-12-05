import AppKit
import UserNotifications
import WorklightCore

private func glyphPath(_ agent: Agent?) -> NSBezierPath {
    let p = NSBezierPath()
    p.lineWidth = 1.8
    p.lineJoinStyle = .round
    p.lineCapStyle = .round
    func line(_ xy: [(Int, Int)]) {
        for (i, pt) in xy.enumerated() {
            let point = NSPoint(x: pt.0, y: pt.1)
            if i == 0 { p.move(to: point) } else { p.line(to: point) }
        }
    }
    switch agent {
    case .codex: line([(3,4),(3,14),(12,14)]); line([(7,4),(15,4),(15,10)])
    case .claude: line([(2,5),(6,13),(10,5),(14,13)])
    case .grok: line([(3,4),(3,8),(8,8),(8,13),(15,13)])
    case .bot: p.appendRoundedRect(NSRect(x: 3, y: 5, width: 12, height: 8), xRadius: 2, yRadius: 2); line([(6,9),(10,9)])
    case .desktop: line([(3,6),(3,13),(15,13),(15,6),(3,6)]); line([(7,3),(11,3)])
    case .dot: p.appendOval(in: NSRect(x: 3, y: 3, width: 12, height: 12)); p.appendOval(in: NSRect(x: 8, y: 8, width: 2, height: 2))
    case nil:
        p.appendOval(in: NSRect(x: 2, y: 3, width: 14, height: 14))
        line([(9, 1), (9, 3)])
    }
    return p
}

private func renderGlyph(_ key: GlyphKey) -> NSImage {
    let size = key.highContrast ? NSSize(width: 22, height: 16) : NSSize(width: 18, height: 18)
    let image = NSImage(size: size)
    image.isTemplate = !key.highContrast
    let path = glyphPath(key.agent)
    let alpha: [CGFloat] = [1, 0.8, 0.55, 0.8]
    for scale in [1, 2] {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { continue }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let cg = context.cgContext
        cg.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        let bounds = NSRect(origin: .zero, size: size)
        cg.clear(bounds)
        if key.highContrast {
            NSColor.white.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
            let glyphScale: CGFloat = 0.75
            cg.translateBy(x: (size.width - 18 * glyphScale) / 2, y: (size.height - 18 * glyphScale) / 2)
            cg.scaleBy(x: glyphScale, y: glyphScale)
        }
        NSColor.black.withAlphaComponent(alpha[key.frame]).setStroke()
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
        bitmap.size = size
        image.addRepresentation(bitmap)
    }
    return image
}

final class MenuApp: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private var status: NSStatusItem!
    private let menu = NSMenu(), settings = Settings()
    private let monitor: Monitor
    private var model = Model(), usage: Usage?, animation: Timer?, frame = 0
    private var center: UNUserNotificationCenter?
    private var glyphs: [GlyphKey: NSImage] = [:]
    private var appliedStatus: StatusButtonValues<NSColor>?
    private let debugStatus = ProcessInfo.processInfo.environment["WORKLIGHT_DEBUG"] == "1"
    let demo: Bool
    init(demo: Bool) {
        self.demo = demo
        monitor = Monitor(home: FileManager.default.homeDirectoryForCurrentUser, demo: demo)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self; status.menu = menu
        settings.changed = { [weak self] in self?.refresh() }
        if !demo && Bundle.main.bundleIdentifier != nil {
            center = UNUserNotificationCenter.current()
            center?.delegate = self
            center?.requestAuthorization(options: [.alert]) { _, _ in }
        }
        monitor.update = { [weak self] signals, usage, quiet in
            guard let self = self else { return }
            let now = Date().timeIntervalSince1970
            self.model.options = self.settings.model
            var alerts = [Alert]()
            for s in signals {
                if let alert = self.model.apply(s, now: now, notify: !quiet) { alerts.append(alert) }
            }
            self.model.expire(at: now); self.usage = usage
            let rows = self.model.display(at: now).rows
            // A request already resolved within this read has nothing left to review.
            for alert in alerts where rows.contains(where: { $0.id == alert.id && $0.agent == alert.agent && $0.state == alert.state }) {
                self.deliver(alert)
            }
            self.refresh()
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        refresh(); monitor.start()
    }
    @objc private func woke() {
        model.expire(at: Date().timeIntervalSince1970); refresh(); monitor.wake()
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

    private func refresh() {
        model.options = settings.model
        let display = model.display(at: Date().timeIntervalSince1970)
        let moving = display.state == .working && settings.defaults.bool(forKey: "animation")
        if moving && animation == nil {
            let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                self.frame = (self.frame + 1) % 4; self.refresh()
            }
            t.tolerance = 0.04; RunLoop.main.add(t, forMode: .common); animation = t
        } else if !moving { animation?.invalidate(); animation = nil; frame = 0 }
        guard let button = status.button else { return }
        let highContrast = settings.defaults.bool(forKey: "highContrast")
        let key = GlyphKey(agent: display.rows.first?.agent, frame: frame, highContrast: highContrast)
        let values = StatusButtonValues(image: key, title: display.title,
                                        tint: highContrast ? nil : settings.statusTint(for: display.state))
        let changes = values.changes(from: appliedStatus)
        if changes.contains(.image) {
            button.image = glyph(for: key)
            logStatus("image key=(agent: \(key.agent?.rawValue ?? "idle"), frame: \(key.frame)), highContrast=\(key.highContrast)")
        }
        if changes.contains(.title) {
            button.title = values.title
            logStatus("title=\(String(reflecting: values.title))")
        }
        if changes.contains(.imagePosition) {
            button.imagePosition = values.showsTitle ? .imageLeading : .imageOnly
            logStatus("imagePosition=\(values.showsTitle ? "imageLeading" : "imageOnly")")
        }
        if changes.contains(.tint) {
            button.contentTintColor = values.tint
            logStatus("tint=\(values.tint?.description ?? "nil")")
        }
        if changes.contains(.accessibilityLabel) {
            button.setAccessibilityLabel(values.accessibilityLabel)
            logStatus("accessibilityLabel=\(String(reflecting: values.accessibilityLabel))")
        }
        appliedStatus = values
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let now = Date().timeIntervalSince1970
        let rows = model.display(at: now).rows
        if rows.isEmpty { menu.addItem(withTitle: "No active sessions", action: nil, keyEquivalent: "") }
        for row in rows {
            let r = RenderedRow(row, now: now)
            let title = menuRowTitle(r, showTimer: settings.defaults.bool(forKey: "timer"))
            let i = NSMenuItem(title: title, action: #selector(openRow), keyEquivalent: "")
            i.image = glyph(for: GlyphKey(agent: row.agent)); i.target = self; i.representedObject = row
            i.toolTip = r.target
            menu.addItem(i)
        }
        if settings.defaults.bool(forKey: "usage") {
            menu.addItem(.separator())
            let windows = [300, 10080].compactMap { usage?.window($0, now: now) }
            if windows.isEmpty { menu.addItem(withTitle: "Usage unavailable", action: nil, keyEquivalent: "") }
            else if let usage = usage {
                for minutes in [300, 10080] {
                    let name = minutes == 300 ? "5 hours" : "Weekly"
                    var label = "Codex \(name) · unavailable"
                    if let w = usage.window(minutes, now: now) {
                        let date = DateFormatter.localizedString(from: Date(timeIntervalSince1970: w.resets_at), dateStyle: .short, timeStyle: .short)
                        label = "Codex \(name) · \(w.remaining)% remaining · resets \(date)"
                    }
                    menu.addItem(withTitle: label, action: nil, keyEquivalent: "")
                }
                menu.addItem(withTitle: "Updated \(elapsed(now - usage.at)) ago", action: nil, keyEquivalent: "")
            }
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Options", action: nil, keyEquivalent: "").submenu = settings.menu()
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
        let names = [row.agent.app] + (row.agent == .dot ? ["ChatGPT Classic"] : []) +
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
        if name != "None" { NSSound(named: NSSound.Name(name))?.play() }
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
            if let row = self.model.display(at: Date().timeIntervalSince1970).rows.first(where: {
                $0.id == info["id"] as? String && $0.agent.rawValue == info["agent"] as? String
            }) { self.activate(row) }
            completion()
        }
    }
}
