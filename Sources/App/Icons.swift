import AppKit

/// Icon drawing: colored dots for the menu, the menu bar icon and app icons (.icns).
///
/// Launcher icons are Claude's icon recolored to the profile color (no letters or badges).
/// The Claude++ icon is a stack of three differently colored Claude icons – a symbol of multiple profiles.
enum Icons {
    // MARK: - Menu

    static func dot(_ color: NSColor, filled: Bool, size: CGFloat = 12) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let r = rect.insetBy(dx: 1.5, dy: 1.5)
            let path = NSBezierPath(ovalIn: r)
            if filled {
                color.setFill()
                path.fill()
            } else {
                color.setStroke()
                path.lineWidth = 1.5
                path.stroke()
            }
            return true
        }
        img.isTemplate = false
        return img
    }

    // MARK: - Menu bar

    /// Claude's glyph from its bundle (read-only; TrayIconTemplate is a black template with transparency).
    private static let claudeGlyph: NSImage? = {
        guard let url = ClaudeControl.appURL, let bundle = Bundle(url: url) else { return nil }
        return bundle.image(forResource: "TrayIconTemplate")
    }()

    /// Two "++" crosses drawn with rounded strokes (the same style as the rays of Claude's glyph).
    static func strokePlusSigns(in ctx: CGContext, firstCenter c: CGPoint, size p: CGFloat, gap: CGFloat,
                                width w: CGFloat, color: CGColor) {
        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setLineWidth(w)
        ctx.setLineCap(.round)
        let arm = p / 2 - w / 2
        for k in 0..<2 {
            let x = c.x + CGFloat(k) * (p + gap)
            ctx.move(to: CGPoint(x: x - arm, y: c.y))
            ctx.addLine(to: CGPoint(x: x + arm, y: c.y))
            ctx.move(to: CGPoint(x: x, y: c.y - arm))
            ctx.addLine(to: CGPoint(x: x, y: c.y + arm))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// The "Claude++" menu bar icon: Claude's glyph followed by "++" as a superscript.
    /// When a profile's window is in front, it has the profile's color; otherwise it's a template
    /// in the menu bar color like other icons.
    static func menuBar(color: NSColor?) -> NSImage {
        let glyphSide: CGFloat = 15.5, plus: CGFloat = 5.0, gapGlyph: CGFloat = 0.6, gapPlus: CGFloat = 1.0
        let size = NSSize(width: ceil(glyphSide + gapGlyph + plus * 2 + gapPlus) + 0.5, height: 18)
        let img = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let glyphRect = NSRect(x: 0, y: (size.height - glyphSide) / 2, width: glyphSide, height: glyphSide)
            if let glyph = claudeGlyph {
                glyph.draw(in: glyphRect, from: .zero, operation: .sourceOver, fraction: 1)
            } else {
                NSColor.black.setFill()
                NSBezierPath(ovalIn: glyphRect.insetBy(dx: 2, dy: 2)).fill()
            }
            strokePlusSigns(in: ctx,
                            firstCenter: CGPoint(x: glyphRect.maxX + gapGlyph + plus / 2, y: glyphRect.midY + 3.9),
                            size: plus, gap: gapPlus, width: 1.3, color: NSColor.black.cgColor)
            if let color {
                color.setFill()
                rect.fill(using: .sourceAtop)
            }
            return true
        }
        img.isTemplate = (color == nil)
        img.accessibilityDescription = "Claude++"
        return img
    }

    // MARK: - Claude icon

    /// Claude's icon: the .icns file from its bundle (reliable even from the command line),
    /// otherwise the icon Finder shows.
    static func claudeIcon() -> NSImage {
        if let url = ClaudeControl.appURL,
           let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
           var file = info["CFBundleIconFile"] as? String {
            if !file.hasSuffix(".icns") { file += ".icns" }
            if let img = NSImage(contentsOf: url.appendingPathComponent("Contents/Resources/\(file)")),
               !img.representations.isEmpty {
                return img
            }
        }
        if let url = ClaudeControl.appURL { return NSWorkspace.shared.icon(forFile: url.path) }
        return NSImage(named: NSImage.applicationIconName) ?? NSImage()
    }

    /// Claude's icon, loaded once.
    private static let baseIcon = claudeIcon()

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func bitmapContext(_ px: Int) -> CGContext? {
        CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: px * 4, space: sRGB,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Claude's icon recolored to `color`: the orange background gets the new color (with its shading
    /// preserved); the white glyph and the shadow stay. `nil` = original colors.
    static func claudeIcon(pixels px: Int, color: NSColor?) -> CGImage? {
        guard let ctx = bitmapContext(px) else { return nil }
        var rect = CGRect(x: 0, y: 0, width: px, height: px)
        guard let source = baseIcon.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(source, in: rect)
        guard let color, let target = color.usingColorSpace(.sRGB),
              let data = ctx.data?.bindMemory(to: UInt8.self, capacity: px * px * 4) else { return ctx.makeImage() }

        func hsv(_ i: Int) -> (r: Float, g: Float, b: Float, a: Float, s: Float, v: Float) {
            let a = Float(data[i + 3]) / 255
            let r = Float(data[i]) / 255 / a, g = Float(data[i + 1]) / 255 / a, b = Float(data[i + 2]) / 255 / a
            let mx = max(r, g, b), mn = min(r, g, b)
            return (r, g, b, a, mx > 0 ? (mx - mn) / mx : 0, mx)
        }

        // typical saturation and brightness of the orange background
        var sats: [Float] = [], vals: [Float] = []
        let step = max(1, px / 64)
        for y in stride(from: 0, to: px, by: step) {
            for x in stride(from: 0, to: px, by: step) {
                let i = (y * px + x) * 4
                guard data[i + 3] > 240 else { continue }
                let p = hsv(i)
                if p.s > 0.3 { sats.append(p.s); vals.append(p.v) }
            }
        }
        guard !sats.isEmpty else { return ctx.makeImage() }
        sats.sort(); vals.sort()
        let s0 = sats[sats.count / 2], v0 = vals[vals.count / 2]
        let tr = Float(target.redComponent), tg = Float(target.greenComponent), tb = Float(target.blueComponent)

        for i in stride(from: 0, to: px * px * 4, by: 4) where data[i + 3] > 0 {
            let p = hsv(i)
            if p.s < 0.12 && p.v < 0.55 { continue }          // shadow and dark edges unchanged
            let white = min(max(1 - p.s / s0, 0), 1)            // share of the white glyph
            let shade = min(max(p.v / v0, 0.55), 1.3)           // preserved background shading
            let out = [min(tr * shade, 1), min(tg * shade, 1), min(tb * shade, 1)]
                .map { $0 * (1 - white) + p.v * white }
            for c in 0..<3 { data[i + c] = UInt8(min(max(out[c] * p.a, 0), 1) * 255 + 0.5) }
        }
        return ctx.makeImage()
    }

    /// The Claude++ icon: Claude's tile, its glyph scaled down on the left followed by "++" as a superscript –
    /// in the same cream color and with rounded strokes as thick as the rays.
    /// `color` changes only the tile color (profile launchers); `nil` = Claude's original orange.
    static func appIcon(pixels px: Int, color: NSColor? = nil) -> CGImage? {
        guard let src = bitmapContext(px) else { return nil }
        var full = CGRect(x: 0, y: 0, width: px, height: px)
        guard let source = baseIcon.cgImage(forProposedRect: &full, context: nil, hints: nil) else { return nil }
        src.interpolationQuality = .high
        src.draw(source, in: full)
        guard let data = src.data?.bindMemory(to: UInt8.self, capacity: px * px * 4),
              let bgCtx = bitmapContext(px), let sparkCtx = bitmapContext(px),
              let bg = bgCtx.data?.bindMemory(to: UInt8.self, capacity: px * px * 4),
              let sp = sparkCtx.data?.bindMemory(to: UInt8.self, capacity: px * px * 4) else { return nil }
        let count = px * px * 4
        bg.update(from: data, count: count)

        func rgb(_ i: Int) -> (Float, Float, Float, Float) {
            let a = Float(data[i + 3]) / 255
            return (Float(data[i]) / 255 / a, Float(data[i + 1]) / 255 / a, Float(data[i + 2]) / 255 / a, a)
        }
        func sat(_ r: Float, _ g: Float, _ b: Float) -> (s: Float, v: Float) {
            let mx = max(r, g, b), mn = min(r, g, b)
            return (mx > 0 ? (mx - mn) / mx : 0, mx)
        }

        // background color (median of orange pixels) and glyph color (median of white pixels)
        var bgR: [Float] = [], bgG: [Float] = [], bgB: [Float] = [], sats: [Float] = []
        var spR: [Float] = [], spG: [Float] = [], spB: [Float] = []
        for i in stride(from: 0, to: count, by: 4 * 3) where data[i + 3] > 240 {
            let (r, g, b, _) = rgb(i)
            let (s, v) = sat(r, g, b)
            if s > 0.3 { bgR.append(r); bgG.append(g); bgB.append(b); sats.append(s) }
            if s < 0.12 && v > 0.85 { spR.append(r); spG.append(g); spB.append(b) }
        }
        func median(_ a: [Float]) -> Float { a.isEmpty ? 1 : a.sorted()[a.count / 2] }
        let s0 = median(sats)
        var bgColor = (median(bgR), median(bgG), median(bgB))
        if let target = color?.usingColorSpace(.sRGB) {
            bgColor = (Float(target.redComponent), Float(target.greenComponent), Float(target.blueComponent))
        }
        let sparkColor = (median(spR), median(spG), median(spB))

        // split into a background without the glyph and a glyph mask; also the glyph's bounding box
        var minX = px, maxX = 0, minRow = px, maxRow = 0
        for i in stride(from: 0, to: count, by: 4) where data[i + 3] > 0 {
            let (r, g, b, a) = rgb(i)
            let (s, v) = sat(r, g, b)
            if s < 0.12 && v < 0.55 { continue }                      // shadow
            // background: plain tile color (no traces of the original glyph)
            bg[i] = UInt8(min(bgColor.0 * a, 1) * 255)
            bg[i + 1] = UInt8(min(bgColor.1 * a, 1) * 255)
            bg[i + 2] = UInt8(min(bgColor.2 * a, 1) * 255)
            let t = min(max((s0 * 0.8 - s) / (s0 * 0.55), 0), 1)      // 1 = pure glyph, 0 = background
            let w = t * t * (3 - 2 * t)
            guard w > 0 else { continue }
            let pa = w * a
            sp[i] = UInt8(sparkColor.0 * pa * 255); sp[i + 1] = UInt8(sparkColor.1 * pa * 255)
            sp[i + 2] = UInt8(sparkColor.2 * pa * 255); sp[i + 3] = UInt8(pa * 255)
            if w > 0.5 {
                let p = i / 4, x = p % px, row = p / px
                minX = min(minX, x); maxX = max(maxX, x); minRow = min(minRow, row); maxRow = max(maxRow, row)
            }
        }
        guard maxX > minX, let bgImage = bgCtx.makeImage(), let sparkImage = sparkCtx.makeImage(),
              let out = bitmapContext(px) else { return nil }

        // layout in canvas units (0…1, y up): [glyph] ⁺⁺, group optically centered
        let S = CGFloat(px)
        let sparkBox = CGRect(x: CGFloat(minX), y: S - CGFloat(maxRow) - 1,
                              width: CGFloat(maxX - minX + 1), height: CGFloat(maxRow - minRow + 1))
        let d: CGFloat = 0.45 * S                                   // diameter of the scaled-down glyph
        let k = d / max(sparkBox.width, sparkBox.height)
        let plus: CGFloat = 0.125 * S, gapSpark: CGFloat = -0.035 * S, gapPlus: CGFloat = 0.022 * S
        let groupWidth = d + gapSpark + plus * 2 + gapPlus
        let sparkCenter = CGPoint(x: (S - groupWidth) / 2 + d / 2, y: 0.47 * S)

        out.interpolationQuality = .high
        out.draw(bgImage, in: full)
        out.saveGState()
        out.translateBy(x: sparkCenter.x, y: sparkCenter.y)
        out.scaleBy(x: k, y: k)
        out.translateBy(x: -sparkBox.midX, y: -sparkBox.midY)
        out.draw(sparkImage, in: full)
        out.restoreGState()

        let stroke = max(0.029 * S, 1.2)
        let cream = CGColor(srgbRed: CGFloat(sparkColor.0), green: CGFloat(sparkColor.1), blue: CGFloat(sparkColor.2), alpha: 1)
        strokePlusSigns(in: out,
                        firstCenter: CGPoint(x: sparkCenter.x + d / 2 + gapSpark + plus / 2, y: sparkCenter.y + 0.29 * d),
                        size: plus, gap: gapPlus, width: stroke, color: cream)
        return out.makeImage()
    }

    // MARK: - .icns

    private static let icnsEntries: [(String, Int)] = [
        ("icp4", 16), ("icp5", 32), ("ic11", 32), ("icp6", 64), ("ic12", 64),
        ("ic07", 128), ("ic13", 256), ("ic08", 256), ("ic14", 512), ("ic09", 512), ("ic10", 1024),
    ]

    /// An .icns file made of PNG images (a format supported by macOS since 10.7).
    static func icns(render: (Int) -> CGImage?) -> Data? {
        var pngs: [Int: Data] = [:]
        var body = Data()
        for (type, px) in icnsEntries {
            if pngs[px] == nil {
                guard let img = render(px),
                      let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { return nil }
                pngs[px] = png
            }
            let png = pngs[px]!
            body.append(contentsOf: Array(type.utf8))
            body.append(bigEndian32(png.count + 8))
            body.append(png)
        }
        var out = Data("icns".utf8)
        out.append(bigEndian32(body.count + 8))
        out.append(body)
        return out
    }

    /// Profile launcher icon: the same Claude++ icon, just in the profile color.
    static func profileIcns(color: NSColor) -> Data? {
        icns { appIcon(pixels: $0, color: color) }
    }

    private static func bigEndian32(_ value: Int) -> Data {
        withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) }
    }

    /// The icon of the Claude++ app itself (build.sh calls it via --render-app-icon).
    static func writeAppIcon(to url: URL) -> Bool {
        guard let data = icns(render: { appIcon(pixels: $0) }) else { return false }
        return (try? data.write(to: url)) != nil
    }

    /// Icon previews into a folder (for checking the look: --render-previews <folder>).
    static func writePreviews(to dir: URL, profiles: [(String, String)]) {
        func save(_ img: CGImage?, _ name: String) {
            guard let img, let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { return }
            try? png.write(to: dir.appendingPathComponent(name))
        }
        save(appIcon(pixels: 256), "app.png")
        for (name, hex) in profiles { save(appIcon(pixels: 256, color: NSColor(hex: hex)), "profile-\(name).png") }
        for (name, color) in [("template", nil), ("orange", NSColor(hex: Palette.brandOrange)), ("blue", NSColor(hex: "#3B82F6"))] {
            let img = menuBar(color: color)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 168, pixelsHigh: 144, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                       bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = img.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor(white: 0.93, alpha: 1).setFill()
            NSRect(origin: .zero, size: img.size).fill()
            img.draw(in: NSRect(origin: .zero, size: img.size))
            NSGraphicsContext.restoreGraphicsState()
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("menubar-\(name).png"))
        }
    }
}
