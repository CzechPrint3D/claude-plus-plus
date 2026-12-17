import AppKit

/// Icon drawing: colored dots for the menu, the menu bar icon, profile icons and the app icon (.icns).
///
/// All of it is Claude++'s own artwork drawn here; nothing is taken from Claude's logo or app (Anthropic's trademark
/// guidelines don't allow altered versions of their logo). A profile icon is a rounded square in the profile color with
/// the first letter of its name. The Claude++ icon is three stacked profile cards, the front one with a person and "++".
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

    /// Two "++" crosses drawn with rounded strokes.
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

    /// The menu bar icon: two stacked profile cards and "++". When a profile's window is in front, it has the profile's
    /// color; otherwise it's a template in the menu bar color like other icons.
    static func menuBar(color: NSColor?) -> NSImage {
        let size = NSSize(width: 30, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let ink = (color ?? .black).usingColorSpace(.sRGB)?.cgColor ?? NSColor.black.cgColor
            let back = CGRect(x: 6.0, y: 5.2, width: 9.8, height: 9.8)
            let front = CGRect(x: 1.8, y: 1.6, width: 10.6, height: 10.6)
            ctx.setFillColor(ink.copy(alpha: 0.45) ?? ink)
            ctx.addPath(CGPath(roundedRect: back, cornerWidth: 2.8, cornerHeight: 2.8, transform: nil))
            ctx.fillPath()
            ctx.setBlendMode(.clear)                              // a gap around the front card
            ctx.addPath(CGPath(roundedRect: front.insetBy(dx: -1.3, dy: -1.3), cornerWidth: 3.6, cornerHeight: 3.6, transform: nil))
            ctx.fillPath()
            ctx.setBlendMode(.normal)
            ctx.setFillColor(ink)
            ctx.addPath(CGPath(roundedRect: front, cornerWidth: 3.0, cornerHeight: 3.0, transform: nil))
            ctx.fillPath()
            strokePlusSigns(in: ctx, firstCenter: CGPoint(x: 19.8, y: 12.6), size: 5, gap: 1, width: 1.3, color: ink)
            return true
        }
        img.isTemplate = (color == nil)
        img.accessibilityDescription = "Claude++"
        return img
    }

    // MARK: - Profile and app icons

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func bitmapContext(_ px: Int) -> CGContext? {
        CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: px * 4, space: sRGB,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// A rounded square with macOS-like proportions.
    private static func card(_ r: CGRect) -> CGPath {
        CGPath(roundedRect: r, cornerWidth: r.width * 0.225, cornerHeight: r.height * 0.225, transform: nil)
    }

    private static func mix(_ c: CGColor, toward target: CGFloat, by f: CGFloat) -> CGColor {
        let rgb = NSColor(cgColor: c)?.usingColorSpace(.sRGB)
        let r: CGFloat = rgb?.redComponent ?? 0.5, g: CGFloat = rgb?.greenComponent ?? 0.5, b: CGFloat = rgb?.blueComponent ?? 0.5
        let nr: CGFloat = r + (target - r) * f, ng: CGFloat = g + (target - g) * f, nb: CGFloat = b + (target - b) * f
        return CGColor(srgbRed: nr, green: ng, blue: nb, alpha: 1)
    }

    /// A card filled with a soft top-to-bottom gradient of the color.
    private static func fillCard(_ ctx: CGContext, _ r: CGRect, _ color: CGColor) {
        ctx.saveGState()
        ctx.addPath(card(r))
        ctx.clip()
        let colors = [mix(color, toward: 1, by: 0.12), mix(color, toward: 0, by: 0.10)] as CFArray
        if let grad = CGGradient(colorsSpace: sRGB, colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: r.midX, y: r.maxY), end: CGPoint(x: r.midX, y: r.minY), options: [])
        }
        ctx.restoreGState()
    }

    /// A person (head and shoulders with a gap between them), drawn on its own layer so the gap doesn't cut the card.
    private static func person(_ ctx: CGContext, in r: CGRect, canvas px: Int) {
        guard let layer = bitmapContext(px) else { return }
        layer.setFillColor(CGColor(gray: 1, alpha: 0.95))
        let headR = r.width * 0.155, cx = r.midX, headCY = r.minY + r.height * 0.62
        layer.fillEllipse(in: CGRect(x: cx - headR, y: headCY - headR, width: headR * 2, height: headR * 2))
        let sw = r.width * 0.58, sh = r.height * 0.42, sy = r.minY + r.height * 0.17
        layer.saveGState()
        layer.clip(to: CGRect(x: r.minX, y: sy, width: r.width, height: r.height))
        layer.fillEllipse(in: CGRect(x: cx - sw / 2, y: sy - sh * 0.38, width: sw, height: sh))
        layer.restoreGState()
        let gap = r.width * 0.022
        layer.setBlendMode(.clear)
        layer.setLineWidth(r.width * 0.045)
        layer.strokeEllipse(in: CGRect(x: cx - headR - gap, y: headCY - headR - gap, width: (headR + gap) * 2, height: (headR + gap) * 2))
        if let img = layer.makeImage() { ctx.draw(img, in: CGRect(x: 0, y: 0, width: px, height: px)) }
    }

    /// The letter shown on a profile icon: the first letter or digit of the name, in upper case.
    static func initial(of name: String) -> String? {
        name.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() }
    }

    /// A profile icon: a rounded square in the profile color with the first letter of its name.
    static func profileIcon(pixels px: Int, color: NSColor, name: String) -> CGImage? {
        guard let ctx = bitmapContext(px) else { return nil }
        let s = CGFloat(px)
        let r = CGRect(x: s * 0.06, y: s * 0.06, width: s * 0.88, height: s * 0.88)
        fillCard(ctx, r, color.usingColorSpace(.sRGB)?.cgColor ?? color.cgColor)
        if let letter = initial(of: name) {
            let font = NSFont.systemFont(ofSize: r.height * 0.58, weight: .semibold)
            let text = NSAttributedString(string: letter, attributes: [.font: font, .foregroundColor: NSColor(white: 1, alpha: 0.97)])
            let line = CTLineCreateWithAttributedString(text)
            let b = CTLineGetImageBounds(line, ctx)
            ctx.textPosition = CGPoint(x: r.midX - b.width / 2 - b.minX, y: r.midY - b.height / 2 - b.minY)
            CTLineDraw(line, ctx)
        }
        return ctx.makeImage()
    }

    /// The Claude++ icon: three stacked profile cards (purple, green, blue), the front one with a person and "++".
    static func appIcon(pixels px: Int) -> CGImage? {
        guard let ctx = bitmapContext(px) else { return nil }
        let s = CGFloat(px), side = s * 0.56
        let cards: [(CGFloat, CGFloat, String)] = [(0.30, 0.34, "#8B5CF6"), (0.22, 0.24, "#22A06B"), (0.14, 0.14, "#3B82F6")]
        for (i, (ox, oy, hex)) in cards.enumerated() {
            let r = CGRect(x: s * ox, y: s * oy, width: side, height: side)
            let color = NSColor(hex: hex)?.usingColorSpace(.sRGB)?.cgColor ?? CGColor(gray: 0.5, alpha: 1)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: CGColor(gray: 0, alpha: 0.28))
            ctx.addPath(card(r))
            ctx.setFillColor(color)
            ctx.fillPath()
            ctx.restoreGState()
            fillCard(ctx, r, color)
            if i == cards.count - 1 {
                let pr = r.insetBy(dx: side * 0.08, dy: side * 0.08).offsetBy(dx: -side * 0.1, dy: -side * 0.02)
                person(ctx, in: pr, canvas: px)
                strokePlusSigns(in: ctx, firstCenter: CGPoint(x: r.maxX - side * 0.30, y: r.maxY - side * 0.25),
                                size: side * 0.16, gap: side * 0.03, width: side * 0.055, color: CGColor(gray: 1, alpha: 0.95))
            }
        }
        return ctx.makeImage()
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
        for (name, hex) in profiles { save(profileIcon(pixels: 256, color: NSColor(hex: hex) ?? .gray, name: name), "profile-\(name).png") }
        for (name, color) in [("template", nil), ("orange", NSColor(hex: Palette.brandOrange)), ("blue", NSColor(hex: "#3B82F6"))] {
            let img = menuBar(color: color)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(img.size.width * 6), pixelsHigh: Int(img.size.height * 6), bitsPerSample: 8,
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
