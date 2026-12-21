import AppKit
import SwiftUI
import WorklightCore

struct DemoFixture {
    let now: Double
    let display: Display
    let rows: [Row]
    let clickableRowIdentities: Set<String>
    let usage: [ProviderUsageReading]
    let keepAwakeMode: KeepAwakeMode
}

func makeDemoFixture() -> DemoFixture {
    let calendar = Calendar(identifier: .gregorian)
    let components = DateComponents(year: 2026, month: 12, day: 19, hour: 15, minute: 30, second: 0)
    let now = (calendar.date(from: components) ?? Date()).timeIntervalSince1970

    var model = Model()
    let signals: [Signal] = [
        Signal(.codex, "demo-codex", "worklight", .start, now - 84,
               branch: "main", task: "Add LaunchAgent fallback for Start at login"),
        Signal(.antigravity, "demo-agy", "site-demo", .start, now - 42,
               branch: "feat/hero", task: "Refine landing hero layout and typography", pool: "Claude"),
        Signal(.grok, "demo-grok", "api-worker", .completed, now - 180,
               branch: "fix/retry", task: "Fix exponential backoff on 429 retry responses"),
        Signal(.bot, "demo-bot", "Grok Bot", .presence, now - 5),
    ]
    for signal in signals {
        _ = model.apply(signal, now: now, notify: false)
    }

    let display = model.display(at: now, doneSeenAt: now)
    let visibleRows = deduplicateDoneRows(display.rows)
    let clickable = Set(visibleRows.filter { $0.state == .working || $0.state == .open }.map { $0.agent.rawValue + "/" + $0.id })

    let codexUsage = ProviderUsage(
        provider: .codex,
        at: now - 15,
        windows: [
            QuotaWindow(label: "5-hour", remainingPercent: 82, resetsAt: now + 3 * 3600 + 40 * 60),
            QuotaWindow(label: "Weekly", remainingPercent: 64, resetsAt: now + 4 * 86400 + 12 * 3600),
        ],
        resetCredits: LimitResetCredits(available: 1, expiresAt: now + 4 * 86400 + 21 * 3600)
    )
    let antigravityUsage = ProviderUsage(
        provider: .antigravity,
        at: now - 12,
        windows: [
            QuotaWindow(label: "5-hour", remainingPercent: 91, resetsAt: now + 4 * 3600 + 15 * 60, group: "Gemini"),
            QuotaWindow(label: "Weekly", remainingPercent: 84, resetsAt: now + 5 * 86400 + 6 * 3600, group: "Gemini"),
            QuotaWindow(label: "5-hour", remainingPercent: 100, group: "Claude / GPT"),
            QuotaWindow(label: "Weekly", remainingPercent: 100, group: "Claude / GPT"),
        ]
    )
    let geminiUsage = geminiLoginHint(now: now - 18)
    let grokUsage = ProviderUsage(
        provider: .grok,
        at: now - 20,
        windows: [
            QuotaWindow(label: "Weekly", remainingPercent: 60, resetsAt: now + 4 * 86400 + 14 * 3600),
        ],
        detailLabel: "Prepaid",
        detailValue: "$10.00"
    )

    return DemoFixture(
        now: now,
        display: display,
        rows: visibleRows,
        clickableRowIdentities: clickable,
        usage: [.snapshot(codexUsage), .snapshot(antigravityUsage), .snapshot(geminiUsage), .snapshot(grokUsage)],
        keepAwakeMode: .working
    )
}

func makeDemoPopoverState(_ fixture: DemoFixture) -> PopoverState {
    let state = PopoverState()
    state.rows = fixture.rows
    state.clickableRowIdentities = fixture.clickableRowIdentities
    state.usage = fixture.usage
    state.incidents = [:]
    state.now = fixture.now
    state.lastUpdatedAt = fixture.usage.compactMap(\.observedAt).max() ?? fixture.now
    state.keepAwakeMode = fixture.keepAwakeMode
    return state
}

private enum DemoScreenshotError: Error {
    case appearance
    case bitmap
}

private func renderSwiftUIView<V: View>(
    _ view: V,
    width: CGFloat,
    appearance: NSAppearance,
    dark: Bool,
    scale: Int = 2
) throws -> NSBitmapImageRep {
    let cardBackground = dark
        ? NSColor(srgbRed: 0.145, green: 0.153, blue: 0.173, alpha: 1)
        : NSColor(srgbRed: 0.975, green: 0.978, blue: 0.985, alpha: 1)
    let styled = view
        .background(Color(nsColor: cardBackground))
        .preferredColorScheme(dark ? .dark : .light)

    let hosting = NSHostingView(rootView: styled)
    hosting.appearance = appearance

    let previousAppAppearance = NSApp.appearance
    NSApp.appearance = appearance
    defer { NSApp.appearance = previousAppAppearance }

    let window = NSWindow(
        contentRect: NSRect(x: -10000, y: -10000, width: width, height: 900),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.appearance = appearance
    window.isOpaque = true
    window.backgroundColor = cardBackground
    window.contentView = hosting

    hosting.layoutSubtreeIfNeeded()
    let fitting = hosting.fittingSize
    let height = max(1, ceil(fitting.height))
    let size = NSSize(width: width, height: height)
    window.setContentSize(size)
    hosting.frame = NSRect(origin: .zero, size: size)
    hosting.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    hosting.layoutSubtreeIfNeeded()
    window.displayIfNeeded()

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size.width) * scale,
        pixelsHigh: Int(size.height) * scale,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { throw DemoScreenshotError.bitmap }
    rep.size = size

    appearance.performAsCurrentDrawingAppearance {
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
    }
    window.orderOut(nil)
    return rep
}

private func writePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw DemoScreenshotError.bitmap
    }
    try data.write(to: url, options: .atomic)
}

private func renderFramedPopover(
    popoverRep: NSBitmapImageRep,
    fixture: DemoFixture,
    settings: Settings,
    appearance: NSAppearance,
    dark: Bool,
    scale: Int = 2
) throws -> NSBitmapImageRep {
    let popoverSize = popoverRep.size
    let paddingX: CGFloat = 28
    let menuBarHeight: CGFloat = 28
    let gap: CGFloat = 6
    let paddingBottom: CGFloat = 28
    let canvasSize = NSSize(
        width: popoverSize.width + paddingX * 2,
        height: menuBarHeight + gap + popoverSize.height + paddingBottom
    )

    guard let canvas = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(canvasSize.width) * scale,
        pixelsHigh: Int(canvasSize.height) * scale,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw DemoScreenshotError.bitmap
    }
    canvas.size = canvasSize
    guard let context = NSGraphicsContext(bitmapImageRep: canvas) else {
        throw DemoScreenshotError.bitmap
    }

    let previous = NSGraphicsContext.current
    NSGraphicsContext.current = context
    defer { NSGraphicsContext.current = previous }

    appearance.performAsCurrentDrawingAppearance {
        let cg = context.cgContext
        cg.setAllowsAntialiasing(true)
        cg.setShouldAntialias(true)

        // Subtle macOS desktop backdrop gradient.
        let bgColors: [NSColor] = dark
            ? [NSColor(srgbRed: 0.10, green: 0.12, blue: 0.16, alpha: 1),
               NSColor(srgbRed: 0.15, green: 0.17, blue: 0.22, alpha: 1)]
            : [NSColor(srgbRed: 0.87, green: 0.90, blue: 0.94, alpha: 1),
               NSColor(srgbRed: 0.92, green: 0.94, blue: 0.97, alpha: 1)]
        if let gradient = NSGradient(colors: bgColors) {
            gradient.draw(in: NSRect(origin: .zero, size: canvasSize), angle: -90)
        }

        // Translucent macOS menu bar strip at the top.
        let barRect = NSRect(x: 0, y: canvasSize.height - menuBarHeight, width: canvasSize.width, height: menuBarHeight)
        let barColor = dark ? NSColor(white: 0.14, alpha: 0.92) : NSColor(white: 0.96, alpha: 0.92)
        barColor.setFill()
        barRect.fill()
        let barBorder = dark ? NSColor(white: 1, alpha: 0.08) : NSColor(white: 0, alpha: 0.08)
        barBorder.setFill()
        NSRect(x: 0, y: barRect.minY, width: canvasSize.width, height: 0.5).fill()

        // Render the real Worklight menu bar status pill centered above the popover.
        let values = StatusButtonValues(
            display: fixture.display,
            frame: 0,
            highContrast: false,
            idleAppearanceName: idleAppearanceName(appearance)
        ) { settings.statusTint(for: $0)?.statusRGBA }
        let pillImage = renderStatusImage(values, glyph: { renderGlyph($0) })
        let pillSize = pillImage.size
        let pillHighlight = NSRect(
            x: (canvasSize.width - pillSize.width - 14) / 2,
            y: barRect.minY + 3,
            width: pillSize.width + 14,
            height: menuBarHeight - 6
        )
        let highlightFill = dark ? NSColor(white: 1, alpha: 0.16) : NSColor(white: 0, alpha: 0.10)
        highlightFill.setFill()
        NSBezierPath(roundedRect: pillHighlight, xRadius: 5, yRadius: 5).fill()
        pillImage.draw(in: NSRect(
            x: (canvasSize.width - pillSize.width) / 2,
            y: barRect.minY + (menuBarHeight - pillSize.height) / 2,
            width: pillSize.width,
            height: pillSize.height
        ))

        // Popover card with soft drop shadow, rounded corners, and hairline border.
        let cardRect = NSRect(x: paddingX, y: paddingBottom, width: popoverSize.width, height: popoverSize.height)
        let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 12, yRadius: 12)
        cg.saveGState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.55 : 0.22)
        shadow.shadowBlurRadius = 22
        shadow.shadowOffset = NSSize(width: 0, height: -8)
        shadow.set()
        let cardFill = dark ? NSColor(srgbRed: 0.145, green: 0.153, blue: 0.173, alpha: 1)
                            : NSColor(srgbRed: 0.975, green: 0.978, blue: 0.985, alpha: 1)
        cardFill.setFill()
        cardPath.fill()
        cg.restoreGState()

        cg.saveGState()
        cardPath.addClip()
        popoverRep.draw(in: cardRect)
        cg.restoreGState()

        let strokeColor = dark ? NSColor(white: 1, alpha: 0.14) : NSColor(white: 0, alpha: 0.12)
        strokeColor.setStroke()
        cardPath.lineWidth = 1
        cardPath.stroke()
    }

    return canvas
}

func writeDemoScreenshots(in directory: URL) throws {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)

    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    let suiteName = "com.creekandstream.worklight.demo.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName) ?? .standard
    defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

    let settings = Settings(defaults: defaults, soundPlayer: { _ in })
    let fixture = makeDemoFixture()
    let state = makeDemoPopoverState(fixture)

    let popoverView = WorklightPopover(
        state: state,
        settings: settings,
        icon: { renderGlyph(GlyphKey(agent: $0)) },
        focus: { _ in },
        setKeepAwake: { _ in },
        refreshExpiredProvider: { _ in },
        refresh: {},
        openSettings: {},
        openStatusPage: { _ in },
        quit: {},
        maxScrollHeight: 760
    )

    let modes: [(filename: String, appearanceName: NSAppearance.Name, dark: Bool)] = [
        ("menu-agents-2x.png", .darkAqua, true),
        ("menu-agents-light-2x.png", .aqua, false),
    ]

    for mode in modes {
        guard let appearance = NSAppearance(named: mode.appearanceName) else {
            throw DemoScreenshotError.appearance
        }
        let popoverRep = try renderSwiftUIView(
            popoverView,
            width: 356,
            appearance: appearance,
            dark: mode.dark,
            scale: 2
        )
        let framed = try renderFramedPopover(
            popoverRep: popoverRep,
            fixture: fixture,
            settings: settings,
            appearance: appearance,
            dark: mode.dark,
            scale: 2
        )
        let outURL = directory.appendingPathComponent(mode.filename)
        try writePNG(framed, to: outURL)
    }
}
