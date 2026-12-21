import AppKit
import WorklightCore

// AppKit adds its own margins around custom menu items.
private let itemWidth: CGFloat = 312
private let inset: CGFloat = 14

private func drawMenuText(_ text: String, in rect: NSRect, font: NSFont, color: NSColor,
                          alignment: NSTextAlignment = .left, truncate: NSLineBreakMode = .byTruncatingTail) {
    guard !text.isEmpty else { return }
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = alignment
    paragraph.lineBreakMode = truncate
    let lineHeight = ceil(font.ascender - font.descender + font.leading)
    let line = NSRect(x: rect.minX, y: rect.midY - lineHeight / 2, width: rect.width, height: lineHeight)
    (text as NSString).draw(with: line, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [
        .font: font, .foregroundColor: color, .paragraphStyle: paragraph
    ])
}

final class SessionMenuView: NSView {
    private let icon: NSImage
    private var name = "", state = "", timer = ""
    private var dot = NSColor.secondaryLabelColor

    init(icon: NSImage) {
        self.icon = icon
        super.init(frame: NSRect(x: 0, y: 0, width: itemWidth, height: 44))
        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
    }

    required init?(coder: NSCoder) { nil }

    func update(_ row: Row, now: Double, showTimer: Bool, dot: NSColor) {
        let name = row.project.isEmpty ? row.agent.rawValue : row.project
        let state = row.state == .waiting ? "Needs you" : row.state.label
        self.dot = dot
        let timer = showTimer && row.state != .open ? elapsed(now - row.enteredAt) : ""
        if self.name != name || self.state != state {
            self.name = name
            self.state = state
            let label = "\(name), \(state)"
            setAccessibilityLabel(label)
            enclosingMenuItem?.title = label
        }
        self.timer = timer
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            drawRow()
        }
    }

    private func drawRow() {
        let selected = enclosingMenuItem?.isHighlighted == true
        let primary = selected ? NSColor.selectedMenuItemTextColor : .labelColor
        let secondary = selected ? primary : NSColor.secondaryLabelColor
        if selected {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 0), xRadius: 5, yRadius: 5).fill()
        }

        let iconRect = NSRect(x: inset, y: 13, width: 18, height: 18)
        if let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.clip(to: iconRect)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            icon.draw(in: iconRect)
            context.setBlendMode(.sourceIn)
            context.setFillColor(primary.cgColor)
            context.fill(iconRect)
            context.endTransparencyLayer()
            context.restoreGState()
        }

        let textX = inset + 30
        let right = bounds.width - inset
        let timerWidth: CGFloat = timer.isEmpty ? 0 : 39
        drawMenuText(name, in: NSRect(x: textX, y: 22, width: right - textX - timerWidth, height: 18),
                     font: .boldSystemFont(ofSize: 14), color: primary, truncate: .byTruncatingMiddle)
        drawMenuText(timer, in: NSRect(x: right - timerWidth, y: 22, width: timerWidth, height: 18),
                     font: .monospacedDigitSystemFont(ofSize: 11, weight: .regular), color: secondary, alignment: .right)
        let dotRect = NSRect(x: textX, y: 10, width: 7, height: 7)
        dot.setFill()
        let circle = NSBezierPath(ovalIn: dotRect)
        circle.fill()
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast || selected {
            primary.setStroke()
            circle.lineWidth = 1
            circle.stroke()
        }
        drawMenuText(state, in: NSRect(x: textX + 11, y: 5, width: right - textX - 11, height: 17),
                     font: .systemFont(ofSize: 12), color: secondary)
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { _ = activate() }
    }

    override func accessibilityPerformPress() -> Bool { activate() }

    private func activate() -> Bool {
        guard let item = enclosingMenuItem, item.isEnabled,
              let menu = item.menu, menu.index(of: item) >= 0 else { return false }
        let index = menu.index(of: item)
        menu.cancelTracking()
        menu.performActionForItem(at: index)
        return true
    }
}

final class UsageMenuView: NSView {
    private var heading = "Codex usage"
    private var updated = ""
    private var sections: [UsageSection] = []
    private var showTopDivider = false

    override init(frame: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: itemWidth, height: 62))
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { nil }

    func update(_ usage: UsageReading, now: Double) {
        update(.codexLocal(usage), now: now, showTopDivider: false)
    }

    func update(_ reading: ProviderUsageReading, now: Double, showTopDivider: Bool = false) {
        self.heading = reading.heading
        self.updated = reading.updated(now: now) ?? ""
        self.sections = reading.sections(now: now)
        self.showTopDivider = showTopDivider
        let allRows = sections.flatMap(\.rows)
        let titleCount = sections.filter { $0.title?.isEmpty == false }.count
        let contentHeight = max(18, allRows.count * 18 + titleCount * 16)
        let targetHeight = CGFloat(26 + contentHeight) + (showTopDivider ? 6 : 0)
        if frame.size.height != targetHeight || frame.size.width != itemWidth {
            frame.size = NSSize(width: itemWidth, height: targetHeight)
        }
        var tips: [String] = []
        if let providerTip = reading.tooltip, !providerTip.isEmpty { tips.append(providerTip) }
        for tip in allRows.compactMap({ $0.row.tooltip }) where !tips.contains(tip) {
            tips.append(tip)
        }
        toolTip = tips.isEmpty ? nil : tips.joined(separator: "\n")
        let details = sections.flatMap { section -> [String] in
            let prefix = section.title.map { "\($0), " } ?? ""
            return section.rows.map { entry in
                let percent = entry.row.remaining.map { "\($0)% remaining, " } ?? ""
                let reason = entry.row.tooltip.map { ", \($0)" } ?? ""
                return "\(prefix)\(entry.name), \(percent)\(entry.row.text)\(reason)"
            }
        }
        let headerParts = updated.isEmpty ? [heading] : [heading, updated]
        setAccessibilityLabel((headerParts + details).joined(separator: ", "))
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            drawRow()
        }
    }

    private func drawRow() {
        let font = NSFont.systemFont(ofSize: 11)
        let secondary = NSColor.secondaryLabelColor
        let right = bounds.width - inset
        if showTopDivider {
            NSColor.separatorColor.setFill()
            NSRect(x: inset, y: bounds.height - 3, width: bounds.width - 2 * inset, height: 0.5).fill()
        }
        let headerY = bounds.height - (showTopDivider ? 26 : 20)
        drawMenuText(heading, in: NSRect(x: inset, y: headerY, width: 140, height: 17),
                     font: .systemFont(ofSize: 12, weight: .medium), color: .labelColor)
        drawMenuText(updated, in: NSRect(x: right - 140, y: headerY, width: 140, height: 17),
                     font: font, color: secondary, alignment: .right)
        var y = headerY - 19
        for section in sections {
            if let title = section.title, !title.isEmpty {
                drawMenuText(title, in: NSRect(x: inset, y: y + 1, width: right - inset, height: 15),
                             font: .systemFont(ofSize: 11, weight: .semibold), color: secondary)
                y -= 16
            }
            for entry in section.rows {
                drawMenuText(entry.name, in: NSRect(x: inset, y: y, width: 56, height: 17), font: font, color: secondary)
                if let remaining = entry.row.remaining {
                    let bar = NSRect(x: inset + 58, y: y + 5, width: 76, height: 7)
                    let track = NSBezierPath(roundedRect: bar, xRadius: 3.5, yRadius: 3.5)
                    NSColor.tertiaryLabelColor.setFill()
                    track.fill()
                    if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
                        secondary.setStroke()
                        track.stroke()
                    }
                    if remaining > 0 {
                        let fill = NSRect(x: bar.minX, y: bar.minY, width: bar.width * CGFloat(remaining) / 100, height: bar.height)
                        NSColor.labelColor.setFill()
                        NSBezierPath(roundedRect: fill, xRadius: min(3.5, fill.width / 2), yRadius: 3.5).fill()
                    }
                    drawMenuText("\(remaining)%", in: NSRect(x: bar.maxX + 6, y: y, width: 34, height: 17),
                                 font: .monospacedDigitSystemFont(ofSize: 11, weight: .medium), color: .labelColor)
                }
                let textLeft = entry.row.remaining == nil ? inset + 58 : right - 116
                drawMenuText(entry.row.text, in: NSRect(x: textLeft, y: y, width: right - textLeft, height: 17),
                             font: font, color: secondary, alignment: .right)
                y -= 18
            }
        }
    }
}

private enum MenuSheetError: LocalizedError {
    case width(CGFloat), fixture, bitmap, visibility(String, NSAppearance.Name)

    var errorDescription: String? {
        switch self {
        case .width(let width): return "Menu width \(width) pt is outside the 1–320 pt range"
        case .fixture: return "Could not prepare the menu fixture"
        case .bitmap: return "Could not render the menu PNG"
        case .visibility(let element, let appearance):
            return "\(element) lacks visible appearance-aware pixels in \(appearance.rawValue)"
        }
    }
}

private func renderBitmap(bounds: NSRect, scale: Int, appearance: NSAppearance,
                          draw: (CGContext) -> Void) throws -> NSBitmapImageRep {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(bounds.width) * scale, pixelsHigh: Int(bounds.height) * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw MenuSheetError.bitmap }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let cg = context.cgContext
    cg.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    appearance.performAsCurrentDrawingAppearance {
        cg.clear(bounds)
        draw(cg)
    }
    NSGraphicsContext.restoreGraphicsState()
    bitmap.size = bounds.size
    return bitmap
}

private func writeSheet(to file: URL, bounds: NSRect, scale: Int, appearance: NSAppearance,
                        draw: (CGContext) -> Void) throws {
    let bitmap = try renderBitmap(bounds: bounds, scale: scale, appearance: appearance, draw: draw)
    guard let png = bitmap.representation(using: .png, properties: [:]) else { throw MenuSheetError.bitmap }
    try png.write(to: file, options: .atomic)
}

// Draw the live view on clear pixels with the opposite ambient appearance.
private func verifyRow(_ view: NSView, dark: Bool, ambient: NSAppearance,
                       regions: [(String, NSRect, CGFloat)]) throws {
    let scale = 2
    let bitmap = try renderBitmap(bounds: view.bounds, scale: scale, appearance: ambient) { _ in
        view.draw(view.bounds)
    }
    for (element, rect, minimumAlpha) in regions {
        var visiblePixels = 0
        for y in Int(rect.minY) * scale..<Int(rect.maxY) * scale {
            for x in Int(rect.minX) * scale..<Int(rect.maxX) * scale {
                guard let pixel = bitmap.colorAt(x: x, y: bitmap.pixelsHigh - y - 1),
                      pixel.alphaComponent >= minimumAlpha else { continue }
                let brightness = (pixel.redComponent + pixel.greenComponent + pixel.blueComponent) / 3
                if dark ? brightness > 0.6 : brightness < 0.4 { visiblePixels += 1 }
            }
        }
        guard visiblePixels >= 8 else {
            throw MenuSheetError.visibility(element, view.effectiveAppearance.name)
        }
    }
}

private func writeMenuBarStates(in directory: URL) throws {
    guard let appearance = NSAppearance(named: .darkAqua) else { throw MenuSheetError.bitmap }
    let columns: [(String, Display, CGFloat)] = [
        ("Working", statusFixture([(.codex, .start)]), 89),
        ("Needs you", statusFixture([(.codex, .approval)]), 105),
        ("Done", statusFixture([(.codex, .completed)]), 73),
        ("Available", statusFixture([]), 53)
    ]
    let bounds = NSRect(x: 0, y: 0, width: 320, height: 50)
    let availableWidth = columns[3].2
    let bitmap = try renderBitmap(bounds: bounds, scale: 2, appearance: appearance) { _ in
        let shade: CGFloat = 30 / 255
        NSColor(srgbRed: shade, green: shade, blue: shade, alpha: 1).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
        var x: CGFloat = 0
        for (label, display, columnWidth) in columns {
            drawStatusPreview(display, in: NSRect(x: x, y: 20, width: columnWidth, height: 27))
            drawMenuText(label, in: NSRect(x: x, y: 5, width: columnWidth, height: 15),
                         font: .systemFont(ofSize: 11), color: .labelColor, alignment: .center)
            x += columnWidth
        }
    }

    let available = NSRect(x: bounds.width - availableWidth, y: 20, width: availableWidth, height: 27)
    var yellowPixels = 0
    for y in Int(bounds.maxY - available.maxY) * 2..<Int(bounds.maxY - available.minY) * 2 {
        for x in Int(available.minX) * 2..<Int(available.maxX) * 2 {
            if isBulbYellow(bitmap.colorAt(x: x, y: y)) { yellowPixels += 1 }
        }
    }
    guard yellowPixels > 0 else { throw MenuSheetError.visibility("Available bulb", appearance.name) }
    print("Verified Available column has \(yellowPixels) yellow bulb pixels")

    guard let png = bitmap.representation(using: .png, properties: [:]) else { throw MenuSheetError.bitmap }
    try png.write(to: directory.appendingPathComponent("menubar-states-2x.png"), options: .atomic)
}

private func isBulbYellow(_ color: NSColor?) -> Bool {
    guard let rgb = color?.usingColorSpace(.sRGB) else { return false }
    return rgb.redComponent > 0.9 && rgb.greenComponent > 0.7 && rgb.blueComponent < 0.5
}

private func writeStatusPillReviews(in directory: URL) throws {
    let backgrounds: [(String, NSColor, NSAppearance.Name)] = [
        ("blue", NSColor(srgbRed: 0.11, green: 0.22, blue: 0.72, alpha: 1), .darkAqua),
        ("black", .black, .darkAqua),
        ("light", NSColor(white: 0.92, alpha: 1), .aqua)
    ]
    let states: [(Evidence, String)] = [
        (.start, "running"), (.approval, "needs-you"), (.completed, "done")
    ]
    let bounds = NSRect(x: 0, y: 0, width: 160, height: 24)
    for (backgroundName, background, appearanceName) in backgrounds {
        guard let appearance = NSAppearance(named: appearanceName) else { throw MenuSheetError.bitmap }
        for (event, name) in states {
            let display = statusFixture([(.codex, event)])
            let file = directory.appendingPathComponent("pill-\(name)-\(backgroundName).png")
            try writeSheet(to: file, bounds: bounds, scale: 2, appearance: appearance) { _ in
                background.setFill()
                bounds.fill()
                drawStatusPreview(display, in: bounds)
            }
        }
    }
}

private func statusFixture(_ sessions: [(Agent, Evidence)], doneSeen: Bool = false) -> Display {
    var model = Model()
    for (index, session) in sessions.enumerated() {
        _ = model.apply(Signal(session.0, "session-\(index)", "", session.1, 1), now: 1, notify: false)
    }
    return model.display(at: 1, doneSeenAt: doneSeen ? 1 : nil)
}

private func drawStatusPreview(_ display: Display, in bounds: NSRect) {
    let values = StatusButtonValues(display: display,
                                    idleAppearanceName: idleAppearanceName(.currentDrawing())) {
        Settings.defaultColor($0)?.statusRGBA
    }
    let image = renderStatusImage(values)
    image.draw(at: NSPoint(x: bounds.midX - image.size.width / 2, y: bounds.midY - image.size.height / 2),
               from: .zero, operation: .sourceOver, fraction: 1)
}

private func writeStatusPreviews(in directory: URL) throws {
    guard let dark = NSAppearance(named: .darkAqua), let light = NSAppearance(named: .aqua) else {
        throw MenuSheetError.bitmap
    }
    let strip = NSRect(x: 0, y: 0, width: 256, height: 24)
    let darkBar = NSColor(white: 0.12, alpha: 1)
    let lightBar = NSColor(white: 0.92, alpha: 1)
    let split: [(Agent, Evidence)] = [(.codex, .start), (.grok, .start), (.claude, .completed)]
    let fixtures: [(String, Display)] = [
        ("pill-codex-grok-running", statusFixture([(.codex, .start), (.codex, .start), (.grok, .start)])),
        ("pill-needs-you", statusFixture([(.claude, .approval)])),
        ("pill-done", statusFixture([(.codex, .completed)])),
        ("pill-claude-codex-grok", statusFixture([(.claude, .start), (.codex, .start), (.grok, .start)])),
        ("pill-antigravity", statusFixture([(.antigravity, .start), (.antigravity, .start)])),
        ("split-running-done", statusFixture(split)),
        ("split-three", statusFixture([(.codex, .approval), (.grok, .start), (.claude, .completed)])),
        ("split-after-open", statusFixture(split, doneSeen: true))
    ]
    for (name, display) in fixtures {
        let top = strip.offsetBy(dx: 0, dy: strip.height)
        let file = directory.appendingPathComponent(name + ".png")
        try writeSheet(to: file, bounds: strip.union(top), scale: 2, appearance: dark) { _ in
            darkBar.setFill()
            top.fill()
            drawStatusPreview(display, in: top)
            light.performAsCurrentDrawingAppearance {
                lightBar.setFill()
                strip.fill()
                drawStatusPreview(display, in: strip)
            }
        }
    }

    let idle = statusFixture([])
    let bars = [("dark", dark, darkBar), ("light", light, lightBar)]
    for (name, appearance, bar) in bars {
        let panel = NSRect(x: 0, y: 0, width: 48, height: strip.height)
        let file = directory.appendingPathComponent("idle-\(name).png")
        let bitmap = try renderBitmap(bounds: panel, scale: 2, appearance: appearance) { _ in
            bar.setFill()
            panel.fill()
            drawStatusPreview(idle, in: panel)
        }
        // The 2x lamp begins at (36, 4). The bulb starts at (45, 16)
        // and extends six pixels across and thirteen pixels down.
        var yellowPixels = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard isBulbYellow(bitmap.colorAt(x: x, y: y)) else { continue }
                guard (45..<51).contains(x), (16..<29).contains(y) else {
                    throw MenuSheetError.visibility("Idle bulb color outside its bounds", appearance.name)
                }
                yellowPixels += 1
            }
        }
        guard yellowPixels > 0 else { throw MenuSheetError.visibility("Idle bulb", appearance.name) }
        guard let png = bitmap.representation(using: .png, properties: [:]),
              let pixels = bitmap.cgImage else { throw MenuSheetError.bitmap }
        try png.write(to: file, options: .atomic)
        let zoom = directory.appendingPathComponent("idle-\(name)-zoom.png")
        try writeSheet(to: zoom, bounds: panel, scale: 12, appearance: appearance) { cg in
            cg.interpolationQuality = .none
            cg.draw(pixels, in: panel)
        }
    }
}

func writeMenuSheets(in directory: URL) throws {
    let calendar = Calendar.current
    guard let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 20)),
          let hours = calendar.date(bySettingHour: 21, minute: 13, second: 0, of: date)
    else { throw MenuSheetError.fixture }
    let now = date.timeIntervalSince1970
    let limits = """
    {"type":"event_msg","payload":{"type":"token_count","rate_limits":{
      "primary":{"used_percent":35,"window_minutes":300,"resets_at":\(hours.timeIntervalSince1970)}
    }}}
    """
    let record = try JSONDecoder().decode(Record.self, from: Data(limits.utf8))
    guard let usage = Usage(record, at: now - 120) else { throw MenuSheetError.fixture }

    var model = Model()
    for signal in [
        Signal(.codex, "working", "my-app-internationalization-and-accessibility-dashboard", .start, now - 39),
        Signal(.grok, "review", "api-server", .approval, now - 16),
        Signal(.codex, "done", "web-client", .completed, now - 120),
        Signal(.antigravity, "antigravity", "web-client", .completed, now - 121),
        Signal(.bot, "app", "", .presence, now)
    ] { _ = model.apply(signal, now: now, notify: false) }
    // Render the live views directly without creating an NSMenu in a headless session.
    let fixtureRows = model.display(at: now).rows
    let rows = fixtureRows.map { row -> SessionMenuView in
        let view = SessionMenuView(icon: renderGlyph(GlyphKey(agent: row.agent)))
        view.update(row, now: now, showTimer: true, dot: Settings.defaultColor(row.state) ?? .secondaryLabelColor)
        return view
    }
    let usageView = UsageMenuView(frame: .zero)
    usageView.update(.snapshot(usage), now: now)
    let views: [NSView] = rows.map { $0 } + [usageView]
    let width = ceil(views.map { $0.bounds.width }.max() ?? 0)
    guard (1...320).contains(width) else { throw MenuSheetError.width(width) }
    let separatorHeight: CGFloat = 10
    let optionsHeight: CGFloat = 26
    let height = views.reduce(12 + 2 * separatorHeight + optionsHeight) { $0 + $1.bounds.height }
    let bounds = NSRect(x: 0, y: 0, width: width, height: height)

    for (name, appearanceName) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        let dark = appearanceName == .darkAqua
        guard let appearance = NSAppearance(named: appearanceName),
              let ambient = NSAppearance(named: dark ? .aqua : .darkAqua),
              let available = fixtureRows.firstIndex(where: { $0.state == .open }),
              let timed = fixtureRows.firstIndex(where: { $0.state != .open })
        else { throw MenuSheetError.fixture }
        let container = NSView(frame: bounds)
        container.appearance = appearance
        views.forEach { container.addSubview($0) }
        try verifyRow(rows[available], dark: dark, ambient: ambient, regions: [
            ("session title", NSRect(x: 44, y: 23, width: 240, height: 16), 0.35),
            ("Available", NSRect(x: 55, y: 6, width: 75, height: 15), 0.3)
        ])
        try verifyRow(rows[timed], dark: dark, ambient: ambient, regions: [
            ("session timer", NSRect(x: 259, y: 23, width: 39, height: 16), 0.3)
        ])
        try verifyRow(usageView, dark: dark, ambient: ambient, regions: [
            ("usage title", NSRect(x: 14, y: 42, width: 115, height: 17), 0.35),
            ("updated", NSRect(x: 158, y: 42, width: 140, height: 17), 0.3),
            ("5-hour", NSRect(x: 14, y: 23, width: 56, height: 17), 0.3),
            ("Weekly", NSRect(x: 14, y: 5, width: 56, height: 17), 0.3),
            ("resets", NSRect(x: 182, y: 23, width: 116, height: 17), 0.3),
            ("Not started", NSRect(x: 182, y: 5, width: 116, height: 17), 0.3),
            ("usage percentage", NSRect(x: 154, y: 23, width: 28, height: 17), 0.35),
            ("usage track", NSRect(x: 126, y: 30, width: 18, height: 3), 0.15)
        ])
        print("Verified \(name) menu labels and usage track under the opposite ambient appearance")
        for scale in [1, 2] {
            let file = directory.appendingPathComponent("menu-\(name)-\(scale)x.png")
            try writeSheet(to: file, bounds: bounds, scale: scale, appearance: appearance) { cg in
                NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill()
                NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
                var y = height - 6
                func drawSeparator() {
                    y -= separatorHeight
                    NSColor.separatorColor.setFill()
                    NSRect(x: inset, y: y + separatorHeight / 2, width: width - 2 * inset,
                           height: 1 / CGFloat(scale)).fill()
                }
                for view in views {
                    if view === usageView { drawSeparator() }
                    y -= view.bounds.height
                    cg.saveGState()
                    cg.translateBy(x: (width - view.bounds.width) / 2, y: y)
                    view.draw(view.bounds)
                    cg.restoreGState()
                }
                drawSeparator()
                let options = NSRect(x: inset, y: y - optionsHeight, width: width - 2 * inset, height: optionsHeight)
                drawMenuText("Options", in: options, font: .menuFont(ofSize: 0), color: .labelColor)
                drawMenuText("›", in: options, font: .menuFont(ofSize: 0), color: .labelColor, alignment: .right)
            }
        }
        views.forEach { $0.removeFromSuperview() }
    }
    try writeMenuBarStates(in: directory)
    try writeStatusPillReviews(in: directory)
    try writeStatusPreviews(in: directory)
    print("Menu width \(Int(width)) pt (maximum 320 pt)")
}
