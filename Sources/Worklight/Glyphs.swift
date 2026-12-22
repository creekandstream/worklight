import AppKit
import WorklightCore

private let glyphSide: CGFloat = 18
private let idleSize = NSSize(width: 12, height: 20)
private let providerScales = [1, 2, 3]
private let providerGlyphs: [Agent: NSImage] = {
    var images: [Agent: NSImage] = [:]
    for agent in Agent.allCases {
        guard let name = providerIconResourceName(for: agent) else { continue }
        let image = NSImage(size: NSSize(width: glyphSide, height: glyphSide))
        for scale in providerScales {
            let pixels = Int(glyphSide) * scale
            guard let url = Bundle.main.url(forResource: "\(name)-\(pixels)", withExtension: "png",
                                            subdirectory: "ProviderIcons"),
                  let data = try? Data(contentsOf: url),
                  let bitmap = NSBitmapImageRep(data: data),
                  bitmap.pixelsWide == pixels, bitmap.pixelsHigh == pixels, bitmap.hasAlpha,
                  bitmap.cgImage != nil else {
                if ProcessInfo.processInfo.environment["WORKLIGHT_DEBUG"] == "1" {
                    fputs("Worklight glyphs: could not load ProviderIcons/\(name)-\(pixels).png; using drawn \(name) glyph\n",
                          stderr)
                }
                break
            }
            bitmap.size = image.size
            image.addRepresentation(bitmap)
        }
        guard image.representations.count == providerScales.count else { continue }
        image.isTemplate = true
        images[agent] = image
    }
    return images
}()

private struct Glyph {
    let outline = NSBezierPath()
    let dots = NSBezierPath()

    init(_ agent: Agent) {
        outline.lineWidth = 1.7
        outline.lineJoinStyle = .round
        outline.lineCapStyle = .round

        switch agent {
        case .codex:
            line([(3, 13), (8, 9), (3, 5)])
            line([(9.5, 5), (15, 5)])
        case .claude:
            line([(3, 9), (15, 9)])
            line([(6, 3.8), (12, 14.2)])
            line([(6, 14.2), (12, 3.8)])
        case .grok:
            line([(6, 12), (3, 9), (6, 6)])
            line([(7, 4), (11, 14)])
            line([(12, 12), (15, 9), (12, 6)])
        case .antigravity:
            outline.move(to: NSPoint(x: 3, y: 4))
            outline.curve(to: NSPoint(x: 15, y: 4),
                          controlPoint1: NSPoint(x: 8, y: 10), controlPoint2: NSPoint(x: 7, y: 25))
        case .bot:
            outline.appendRoundedRect(NSRect(x: 3.5, y: 3, width: 11, height: 10), xRadius: 2, yRadius: 2)
            line([(9, 13), (9, 15)])
            dot(x: 6.5, y: 8, diameter: 2)
            dot(x: 11.5, y: 8, diameter: 2)
        case .desktop:
            outline.appendRect(NSRect(x: 3, y: 6, width: 12, height: 9))
            line([(9, 6), (9, 3)])
            line([(6.5, 3), (11.5, 3)])
        case .dot:
            outline.appendOval(in: NSRect(x: 3, y: 3, width: 12, height: 12))
            dot(x: 9, y: 9, diameter: 4)
        }
    }

    private func line(_ points: [(CGFloat, CGFloat)]) {
        guard let first = points.first else { return }
        outline.move(to: NSPoint(x: first.0, y: first.1))
        for (x, y) in points.dropFirst() { outline.line(to: NSPoint(x: x, y: y)) }
    }

    private func dot(x: CGFloat, y: CGFloat, diameter: CGFloat) {
        dots.appendOval(in: NSRect(x: x - diameter / 2, y: y - diameter / 2,
                                   width: diameter, height: diameter))
    }

    func draw(in color: NSColor) {
        color.setStroke()
        outline.stroke()
        if !dots.isEmpty {
            color.setFill()
            dots.fill()
        }
    }
}

func idleAppearanceName(_ appearance: NSAppearance) -> String {
    let match = appearance.bestMatch(from: [.darkAqua, .aqua])
    return (match ?? .aqua).rawValue
}

private func drawIdleGlyph(dark: Bool, highContrast: Bool) {
    func rect(_ x: CGFloat, _ top: CGFloat, _ width: CGFloat, _ height: CGFloat) -> NSRect {
        NSRect(x: x, y: idleSize.height - top - height, width: width, height: height)
    }
    let cage = rect(0, 0, idleSize.width, 16.5)
    let radius: CGFloat = 4.3
    let stroke: CGFloat = highContrast ? 1.5 : 1
    let outline = NSBezierPath(roundedRect: cage, xRadius: radius, yRadius: radius)
    outline.appendRoundedRect(cage.insetBy(dx: stroke, dy: stroke), xRadius: radius - stroke, yRadius: radius - stroke)
    outline.windingRule = .evenOdd

    // Straight edges sit on the half-point grid for the 2x representation.
    let barTops: [CGFloat] = [3, 6, 9.5, 12.5]
    let barHeight: CGFloat = highContrast ? 1.5 : 0.5
    let ink: NSColor = dark && !highContrast ? .white : .black
    let bulb = NSColor(srgbRed: 1, green: CGFloat(dark ? 214 : 204) / 255,
                       blue: CGFloat(dark ? 90 : 0) / 255, alpha: 1)
    (highContrast ? ink : bulb).setFill()
    rect(4.5, 6, 3, 6.5).fill()

    ink.setFill()
    outline.fill()
    rect(5.5, 12.5, 1, 4).fill()
    for top in barTops { rect(0.5, top, 11, barHeight).fill() }
    NSBezierPath(roundedRect: rect(2.5, 17.5, 7, 2.5), xRadius: 0.75, yRadius: 0.75).fill()
}

private func drawPillBulb(in ink: NSColor, side: CGFloat) {
    // The idle lamp geometry in solid ink, scaled to fit the square and centered.
    let scale = side / idleSize.height
    let cg = NSGraphicsContext.current?.cgContext
    cg?.translateBy(x: (side - idleSize.width * scale) / 2, y: 0)
    cg?.scaleBy(x: scale, y: scale)
    func rect(_ x: CGFloat, _ top: CGFloat, _ width: CGFloat, _ height: CGFloat) -> NSRect {
        NSRect(x: x, y: idleSize.height - top - height, width: width, height: height)
    }
    let cage = rect(0, 0, idleSize.width, 16.5)
    let stroke: CGFloat = 1.5
    let outline = NSBezierPath(roundedRect: cage, xRadius: 4.3, yRadius: 4.3)
    outline.appendRoundedRect(cage.insetBy(dx: stroke, dy: stroke), xRadius: 4.3 - stroke, yRadius: 4.3 - stroke)
    outline.windingRule = .evenOdd
    ink.setFill()
    outline.fill()
    rect(4.5, 6, 3, 6.5).fill()
    rect(5.5, 12.5, 1, 4).fill()
    NSBezierPath(roundedRect: rect(2.5, 17.5, 7, 2.5), xRadius: 0.75, yRadius: 0.75).fill()
}

extension StatusRGBA {
    var appKitColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

extension NSColor {
    var statusRGBA: StatusRGBA? {
        guard let color = usingColorSpace(.sRGB) else { return nil }
        return StatusRGBA(red: color.redComponent, green: color.greenComponent,
                          blue: color.blueComponent, alpha: color.alphaComponent)
    }
}

func renderStatusImage(_ values: StatusButtonValues, glyph: (GlyphKey) -> NSImage = renderGlyph) -> NSImage {
    if let idleGlyph = values.idleGlyph { return glyph(idleGlyph) }
    let pillGap: CGFloat = 3
    let markGap: CGFloat = 2
    let markSide: CGFloat = 16
    let pillHeight: CGFloat = 18
    let padding: CGFloat = 7
    let markPadding: CGFloat = 4
    var width: CGFloat = 0
    let pills = values.pills.map { value -> (rect: NSRect, marks: [NSImage], crossFadeFrom: NSImage?, crossFadeProgress: CGFloat, text: NSAttributedString, textX: CGFloat, color: NSColor) in
        let marks = value.marks.map(glyph)
        let crossFadeFrom = value.crossFadeFrom.map(glyph)
        let text = NSAttributedString(string: value.title, attributes: [
            .font: NSFont.menuBarFont(ofSize: 0),
            .foregroundColor: NSColor.white
        ])
        let textX = marks.isEmpty ? padding : markPadding + CGFloat(marks.count) * (markSide + markGap) + 1
        let pillWidth = ceil(textX + text.size().width + padding)
        let rect = NSRect(x: width, y: 0, width: pillWidth, height: pillHeight)
        width += pillWidth + pillGap
        return (rect, marks, crossFadeFrom, value.crossFadeProgress, text, textX, value.color?.appKitColor ?? .secondaryLabelColor)
    }
    let size = NSSize(width: width - pillGap, height: pillHeight)
    return NSImage(size: size, flipped: false) { bounds in
        for (rect, marks, crossFadeFrom, crossFadeProgress, text, textX, color) in pills {
            let rect = rect.offsetBy(dx: bounds.minX, dy: bounds.minY)
            let pill = NSBezierPath(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), xRadius: 9, yRadius: 9)
            color.setFill()
            pill.fill()
            NSColor.black.withAlphaComponent(0.28).setStroke()
            pill.lineWidth = 0.5
            pill.stroke()
            for (index, mark) in marks.enumerated() {
                let x = rect.minX + markPadding + CGFloat(index) * (markSide + markGap)
                let markRect = NSRect(x: x, y: rect.midY - markSide / 2, width: markSide, height: markSide)
                if index == 0, let outgoing = crossFadeFrom, crossFadeProgress < 1 {
                    let t = min(max(crossFadeProgress, 0), 1)
                    let eased = t * t * (3 - 2 * t)
                    outgoing.draw(in: markRect, from: .zero, operation: .sourceOver, fraction: 1 - eased)
                    mark.draw(in: markRect, from: .zero, operation: .sourceOver, fraction: eased)
                } else {
                    mark.draw(in: markRect, from: .zero, operation: .sourceOver, fraction: 1)
                }
            }
            text.draw(at: NSPoint(x: rect.minX + textX, y: rect.midY - text.size().height / 2))
        }
        return true
    }
}

func renderGlyph(_ key: GlyphKey) -> NSImage {
    let provider = key.agent.flatMap { providerGlyphs[$0] }
    if let provider = provider, !key.highContrast, key.rendering == .template, key.frame == 0 {
        return provider
    }
    let badge = key.highContrast && key.agent != nil
    let providerSize = NSSize(width: glyphSide, height: glyphSide)
    let pillBulb = key.agent == nil && key.rendering.color != nil && !key.highContrast
    let size = pillBulb ? NSSize(width: 16, height: 16) : key.agent == nil ? idleSize : badge ? NSSize(width: 22, height: 16) : providerSize
    let image = NSImage(size: size)
    image.isTemplate = key.highContrast || (key.agent != nil && key.rendering == .template)
    let glyph = provider == nil ? key.agent.map(Glyph.init) : nil
    let alpha: [CGFloat] = [1, 0.8, 0.55, 0.8]
    let color = key.highContrast ? NSColor.black : key.rendering.color?.appKitColor ?? .black
    let ink = color.withAlphaComponent(color.alphaComponent * alpha[key.frame])
    let markBounds = NSRect(x: 0, y: 0, width: glyphSide, height: glyphSide)
    let scales = provider == nil ? [1, 2] : providerScales
    for scale in scales {
        guard let bitmap = glyphBitmap(width: Int(size.width) * scale, height: Int(size.height) * scale),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { continue }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let cg = context.cgContext
        cg.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        let bounds = NSRect(origin: .zero, size: size)
        cg.clear(bounds)
        cg.saveGState()
        if badge {
            cg.setFillColor(NSColor.black.cgColor)
            cg.addPath(CGPath(roundedRect: bounds, cornerWidth: 4, cornerHeight: 4, transform: nil))
            cg.fillPath()
            cg.setBlendMode(.destinationOut)
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            let glyphScale: CGFloat = 0.75
            cg.translateBy(x: (size.width - glyphSide * glyphScale) / 2,
                           y: (size.height - glyphSide * glyphScale) / 2)
            cg.scaleBy(x: glyphScale, y: glyphScale)
        }
        if let source = provider?.representations.first(where: { $0.pixelsWide == Int(glyphSide) * scale })
            as? NSBitmapImageRep, let pixels = source.cgImage {
            cg.draw(pixels, in: markBounds)
            cg.setBlendMode(.sourceIn)
            cg.setFillColor(ink.cgColor)
            cg.fill(markBounds)
        } else if pillBulb {
            drawPillBulb(in: ink, side: size.height)
        } else if key.agent == nil {
            drawIdleGlyph(dark: key.appearanceName == NSAppearance.Name.darkAqua.rawValue,
                          highContrast: key.highContrast)
        } else {
            glyph?.draw(in: ink)
        }
        if badge { cg.endTransparencyLayer() }
        cg.restoreGState()
        NSGraphicsContext.restoreGraphicsState()
        bitmap.size = size
        image.addRepresentation(bitmap)
    }
    return image
}

private func glyphBitmap(width: Int, height: Int) -> NSBitmapImageRep? {
    NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )
}

private struct GlyphSheetError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private func checkGlyphs(_ agents: [Agent]) throws {
    // Check two points of padding around the stroke and fills.
    let padded = NSRect(x: 2, y: 2, width: glyphSide - 4, height: glyphSide - 4)
    var signatures: [(elements: Int, bounds: NSRect, name: String)] = []
    for agent in agents {
        let name = agent.rawValue
        let glyph = Glyph(agent)
        let outline = glyph.outline
        let inset = -outline.lineWidth / 2
        let strokedBounds = outline.bounds.insetBy(dx: inset, dy: inset)
        let inkBounds = glyph.dots.isEmpty ? strokedBounds : strokedBounds.union(glyph.dots.bounds)
        guard !outline.isEmpty, !outline.bounds.isEmpty, padded.contains(inkBounds) else {
            throw GlyphSheetError(message: "\(name) glyph is empty or exceeds the padded bounds")
        }
        let elements = outline.elementCount + glyph.dots.elementCount
        let bounds = glyph.dots.isEmpty ? outline.bounds : outline.bounds.union(glyph.dots.bounds)
        if let match = signatures.first(where: { $0.elements == elements && $0.bounds == bounds }) {
            throw GlyphSheetError(message: "\(name) and \(match.name) glyphs share the same path signature")
        }
        signatures.append((elements, bounds, name))
    }
}

func writeGlyphSheet(to url: URL) throws {
    let agents: [Agent?] = Agent.allCases.map(Optional.some) + [nil]
    try checkGlyphs(Agent.allCases)

    let cell = 48
    let width = cell * agents.count
    let height = cell * 4
    guard let bitmap = glyphBitmap(width: width, height: height),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw GlyphSheetError(message: "Could not allocate the glyph sheet")
    }
    let cg = context.cgContext
    cg.interpolationQuality = .none
    for (index, dark) in [false, true].enumerated() {
        let panelBottom = (1 - index) * 2 * cell
        cg.setFillColor((dark ? NSColor(white: 0.18, alpha: 1) : .white).cgColor)
        cg.fill(CGRect(x: 0, y: panelBottom, width: width, height: 2 * cell))
        let channel: CGFloat = dark ? 1 : 0
        let rendering = GlyphRendering.colored(StatusRGBA(red: channel, green: channel, blue: channel, alpha: 1))
        for (column, agent) in agents.enumerated() {
            let image = renderGlyph(GlyphKey(agent: agent, rendering: rendering,
                                             appearanceName: dark ? NSAppearance.Name.darkAqua.rawValue : nil))
            for scale in [1, 2] {
                let pixelWidth = Int(image.size.width) * scale
                let pixelHeight = Int(image.size.height) * scale
                guard let rep = image.representations.first(where: {
                    $0.pixelsWide == pixelWidth && $0.pixelsHigh == pixelHeight
                }) as? NSBitmapImageRep,
                      let pixels = rep.cgImage else {
                    throw GlyphSheetError(message: "Could not render \(agent?.rawValue ?? "idle") at \(scale)x")
                }
                let x = column * cell + (cell - pixelWidth) / 2
                let y = panelBottom + (2 - scale) * cell + (cell - pixelHeight) / 2
                cg.draw(pixels, in: CGRect(x: x, y: y, width: pixelWidth, height: pixelHeight))
            }
        }
    }
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw GlyphSheetError(message: "Could not encode the glyph sheet as PNG")
    }
    try png.write(to: url, options: .atomic)
}

func renderQuotaBar(_ image: NSImage, remaining: Int) -> NSImage {
    let size = NSSize(width: image.size.width + 28, height: max(18, image.size.height))
    return NSImage(size: size, flipped: false) { bounds in
        image.draw(in: NSRect(x: 0, y: (size.height - image.size.height) / 2,
                              width: image.size.width, height: image.size.height))
        let track = NSRect(x: image.size.width + 4, y: (size.height - 6) / 2, width: 24, height: 6)
        let outline = NSBezierPath(roundedRect: track, xRadius: 3, yRadius: 3)
        NSColor.gray.withAlphaComponent(0.45).setFill()
        outline.fill()
        NSGraphicsContext.saveGraphicsState()
        outline.addClip()
        (remaining <= 10 ? NSColor.systemOrange : NSColor.systemGreen.withAlphaComponent(0.70)).setFill()
        NSBezierPath(rect: NSRect(x: track.minX, y: track.minY,
                                  width: track.width * CGFloat(remaining) / 100, height: track.height)).fill()
        NSGraphicsContext.restoreGraphicsState()
        return true
    }
}
