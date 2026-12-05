import AppKit
import WorklightCore

private let glyphSide: CGFloat = 18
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

    init(_ agent: Agent?, markSide: CGFloat = glyphSide) {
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
        case nil:
            outline.lineWidth = 1.4
            drawMarkOutline(showFilament: markSide >= 16)
        }
    }

    private func drawMarkOutline(showFilament: Bool) {
        // Use the SVG's top-down coordinates on the same 18-point canvas.
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            NSPoint(x: x, y: glyphSide - y)
        }

        // Bulb and the top band of the screw base.
        outline.move(to: point(6.5, 12.5))
        outline.curve(to: point(2.75, 8), controlPoint1: point(6, 10.5), controlPoint2: point(2.75, 10.5))
        outline.curve(to: point(9, 2.75), controlPoint1: point(2.75, 4.8), controlPoint2: point(5.4, 2.75))
        outline.curve(to: point(15.25, 8), controlPoint1: point(12.6, 2.75), controlPoint2: point(15.25, 4.8))
        outline.curve(to: point(11.5, 12.5), controlPoint1: point(15.25, 10.5), controlPoint2: point(12, 10.5))
        outline.close()

        // Two curved cage ribs and one crossband.
        outline.move(to: point(7, 3))
        outline.curve(to: point(7.5, 12.5), controlPoint1: point(4.8, 5), controlPoint2: point(5, 10))
        outline.move(to: point(11, 3))
        outline.curve(to: point(10.5, 12.5), controlPoint1: point(13.2, 5), controlPoint2: point(13, 10))
        outline.move(to: point(3, 9.05))
        outline.curve(to: point(15, 9.05), controlPoint1: point(6.25, 10), controlPoint2: point(11.75, 10))

        if showFilament {
            outline.move(to: point(7.5, 6))
            outline.line(to: point(9, 7.4))
            outline.line(to: point(10.5, 6))
        }

        outline.move(to: point(6.9, 14.35))
        outline.line(to: point(11.1, 14.35))
        outline.move(to: point(7.7, 14.35))
        outline.curve(to: point(10.3, 14.35), controlPoint1: point(8, 15.6), controlPoint2: point(10, 15.6))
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

extension StatusRGBA {
    var appKitColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

func renderGlyph(_ key: GlyphKey) -> NSImage {
    let provider = key.agent.flatMap { providerGlyphs[$0] }
    if let provider = provider, !key.highContrast, key.rendering == .template, key.frame == 0 {
        return provider
    }
    let size = key.highContrast ? NSSize(width: 22, height: 16) : NSSize(width: glyphSide, height: glyphSide)
    let image = NSImage(size: size)
    image.isTemplate = !key.highContrast && key.rendering == .template
    let glyphScale: CGFloat = key.highContrast ? 0.75 : 1
    let glyph = provider == nil ? Glyph(key.agent, markSide: glyphSide * glyphScale) : nil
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
        if key.highContrast {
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
        } else {
            glyph?.draw(in: ink)
        }
        cg.restoreGState()
        if key.highContrast {
            cg.setBlendMode(.destinationOver)
            cg.setFillColor(NSColor.white.cgColor)
            cg.addPath(CGPath(roundedRect: bounds, cornerWidth: 4, cornerHeight: 4, transform: nil))
            cg.fillPath()
        }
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

private func markBitmap(side: Int, ink: NSColor) throws -> NSBitmapImageRep {
    guard let bitmap = glyphBitmap(width: side, height: side),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw GlyphSheetError(message: "Could not allocate the \(side)-pixel mark")
    }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    let cg = context.cgContext
    cg.clear(CGRect(x: 0, y: 0, width: side, height: side))
    let scale = CGFloat(side) / glyphSide
    cg.scaleBy(x: scale, y: scale)
    Glyph(nil, markSide: CGFloat(side)).draw(in: ink)
    return bitmap
}

func exportMark(to directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for side in [18, 36, 128, 512] {
        let bitmap = try markBitmap(side: side, ink: .black)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw GlyphSheetError(message: "Could not encode the \(side)-pixel mark as PNG")
        }
        try png.write(to: directory.appendingPathComponent("worklight-mark-\(side).png"), options: .atomic)
    }
}

private func checkGlyphs(_ agents: [Agent?]) throws {
    // Check two points of padding around the stroke and fills.
    let padded = NSRect(x: 2, y: 2, width: glyphSide - 4, height: glyphSide - 4)
    var signatures: [(elements: Int, bounds: NSRect, name: String)] = []
    for agent in agents {
        let name = agent?.rawValue ?? "idle"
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
    try checkGlyphs(agents)

    let cell = 48
    let largeMarkSide = 64
    let markColumn = cell * agents.count
    let width = markColumn + largeMarkSide + 16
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
            let image = renderGlyph(GlyphKey(agent: agent, rendering: rendering))
            for scale in [1, 2] {
                let side = Int(glyphSide) * scale
                guard let rep = image.representations.first(where: { $0.pixelsWide == side }) as? NSBitmapImageRep,
                      let pixels = rep.cgImage else {
                    throw GlyphSheetError(message: "Could not render \(agent?.rawValue ?? "idle") at \(scale)x")
                }
                let offset = (cell - side) / 2
                let y = panelBottom + (2 - scale) * cell + offset
                cg.draw(pixels, in: CGRect(x: column * cell + offset, y: y, width: side, height: side))
            }
        }
        let mark = try markBitmap(side: largeMarkSide, ink: dark ? .white : .black)
        guard let pixels = mark.cgImage else {
            throw GlyphSheetError(message: "Could not render the \(largeMarkSide)-point mark")
        }
        cg.draw(pixels, in: CGRect(x: markColumn + 8, y: panelBottom + (2 * cell - largeMarkSide) / 2,
                                  width: largeMarkSide, height: largeMarkSide))
    }
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw GlyphSheetError(message: "Could not encode the glyph sheet as PNG")
    }
    try png.write(to: url, options: .atomic)
}
