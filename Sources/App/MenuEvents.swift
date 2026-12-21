import AppKit
import SwiftUI

/// Something the menu shows at the top as a colored card (the most important one) or as a row under it (the others),
/// and as a badge next to the menu bar icon.
@MainActor
struct MenuEvent: Identifiable {
    enum Tone: Equatable {
        case claude, app, attention, problem, done

        /// Badge and symbol.
        var color: NSColor {
            switch self {
            case .claude: return NSColor(srgbRed: 0.18, green: 0.49, blue: 0.98, alpha: 1)
            case .app: return NSColor(srgbRed: 0.56, green: 0.36, blue: 0.95, alpha: 1)
            case .attention: return NSColor(srgbRed: 0.95, green: 0.55, blue: 0.02, alpha: 1)
            case .problem: return NSColor(srgbRed: 0.92, green: 0.24, blue: 0.20, alpha: 1)
            case .done: return NSColor(srgbRed: 0.16, green: 0.66, blue: 0.32, alpha: 1)
            }
        }

        /// Card: darker, so that white text on it is easy to read (contrast at least 4.5 : 1).
        var card: Color {
            switch self {
            case .claude: return Color(.sRGB, red: 0.10, green: 0.38, blue: 0.86)
            case .app: return Color(.sRGB, red: 0.43, green: 0.24, blue: 0.82)
            case .attention: return Color(.sRGB, red: 0.68, green: 0.34, blue: 0.0)
            case .problem: return Color(.sRGB, red: 0.74, green: 0.17, blue: 0.14)
            case .done: return Color(.sRGB, red: 0.07, green: 0.46, blue: 0.20)
            }
        }
    }

    struct Action {
        let title: String
        let run: @MainActor () -> Void
    }

    let id: String
    let tone: Tone
    let symbol: String
    let title: String
    var detail = ""
    /// A Claude update in progress: the current step (1–3) and when it started.
    var step: Int?
    var startedAt: Date?
    /// The Claude++ icon instead of the symbol.
    var showsAppIcon = false
    let primary: Action
    var secondary: Action?

    /// Changes when the card or the row must be drawn again.
    var signature: String { "\(id)|\(title)|\(detail)|\(step ?? 0)|\(primary.title)|\(secondary?.title ?? "")" }
}

/// The card at the top of the menu.
struct EventCard: View {
    let event: MenuEvent
    /// Time for the clock of a running update (the menu moves it on every second).
    var now = Date()
    /// Called before an action: closes the menu.
    var willRun: (@escaping @MainActor () -> Void) -> Void = { action in MainActor.assumeIsolated { action() } }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                if event.showsAppIcon {
                    Image(nsImage: IconCache.app(points: 30))
                } else {
                    Image(systemName: event.symbol)
                        .font(.system(size: 15, weight: .bold))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(.white.opacity(0.22)))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).font(.system(size: 13, weight: .bold))
                    if !detail.isEmpty { Text(detail).font(.system(size: 11.5)).monospacedDigit().opacity(0.9) }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            if let step = event.step {
                HStack(spacing: 4) {
                    ForEach(1..<4) { i in
                        Capsule().fill(.white.opacity(i < step ? 1 : i == step ? 0.65 : 0.25)).frame(height: 5)
                    }
                }
                .accessibilityHidden(true)
            }
            HStack(spacing: 8) {
                Button { willRun(event.primary.run) } label: {
                    Text(event.primary.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(event.tone.card)
                        .padding(.horizontal, 12).frame(height: 24)
                        .background(Capsule().fill(.white))
                        .contentShape(Capsule())
                }
                if let secondary = event.secondary {
                    Button { willRun(secondary.run) } label: {
                        Text(secondary.title)
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 6).frame(height: 24)
                            .contentShape(Rectangle())
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(event.tone.card))
        .padding(.horizontal, 6)
        .padding(.bottom, 5)
    }

    private var detail: String {
        guard let start = event.startedAt else { return event.detail }
        return event.detail + " · " + UpdateProgressView.clock(max(0, now.timeIntervalSince(start)))
    }
}

/// Pictures drawn for the menu and the menu bar.
enum MenuArt {
    static func limitColor(_ left: Int) -> NSColor {
        if left <= UsageLimits.lowLimit { return .systemRed }
        return left <= 40 ? .systemOrange : .systemGreen
    }

    /// A ring that is full when the whole limit is left. nil = no value: a dotted ring.
    private static func ring(_ left: Int?, center c: NSPoint, radius r: CGFloat, width w: CGFloat, stale: Bool) {
        let track = NSBezierPath()
        track.appendArc(withCenter: c, radius: r, startAngle: 0, endAngle: 360)
        track.lineWidth = w
        if left == nil { track.setLineDash([2, 3], count: 2, phase: 0) }
        NSColor.labelColor.withAlphaComponent(0.16).setStroke()
        track.stroke()
        guard let left, left > 0 else { return }
        let arc = NSBezierPath()
        if left >= 100 {
            arc.appendArc(withCenter: c, radius: r, startAngle: 0, endAngle: 360)
        } else {
            arc.appendArc(withCenter: c, radius: r, startAngle: 90, endAngle: 90 - 3.6 * CGFloat(left), clockwise: true)
        }
        arc.lineWidth = w
        arc.lineCapStyle = .round
        (stale ? NSColor.labelColor.withAlphaComponent(0.4) : limitColor(left)).setStroke()
        arc.stroke()
    }

    /// The profile icon in the menu, with a ring of the weekly limit around it (and the 5-hour one inside it).
    @MainActor
    static func profile(hex: String, name: String, running: Bool, display: LimitDisplay, limits: UsageLimits?) -> NSImage {
        let icon = IconCache.profile(hex, name: name, points: 48)
        let size: CGFloat = display == .off ? 24 : display == .both ? 38 : 33
        let iconSize: CGFloat = display == .off ? 24 : 19
        let stale = limits?.isStale() ?? false
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let c = NSPoint(x: rect.midX, y: rect.midY)
            if display != .off { ring(limits?.weekLeft, center: c, radius: size / 2 - 1.5, width: 3, stale: stale) }
            if display == .both { ring(limits?.fiveHourLeft, center: c, radius: size / 2 - 4.7, width: 2, stale: stale) }
            icon.draw(in: NSRect(x: c.x - iconSize / 2, y: c.y - iconSize / 2, width: iconSize, height: iconSize), from: .zero,
                      operation: .sourceOver, fraction: running ? 1 : 0.45)
            return true
        }
        return img
    }

    /// The badge next to the menu bar icon: a colored circle with a symbol; for a running update a ring with its progress.
    static func badge(symbol: String, color: NSColor, step: Int?, points d: CGFloat = 16) -> NSImage {
        NSImage(size: NSSize(width: d, height: d), flipped: false) { rect in
            let c = NSPoint(x: rect.midX, y: rect.midY)
            if let step {
                for (fraction, alpha) in [(1.0, 0.3), (Double(step) / 3, 1.0)] {
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter: c, radius: d / 2 - 2, startAngle: 90, endAngle: 90 - 359.9 * fraction, clockwise: true)
                    arc.lineWidth = 2.8
                    color.withAlphaComponent(alpha).setStroke()
                    arc.stroke()
                }
                return true
            }
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            let config = NSImage.SymbolConfiguration(pointSize: d * 0.52, weight: .bold).applying(.init(paletteColors: [.white]))
            if let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                let s = glyph.size
                glyph.draw(in: NSRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: s.width, height: s.height))
            }
            return true
        }
    }
}
