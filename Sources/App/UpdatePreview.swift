import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Previews of the update windows and the menu without showing anything on screen
/// (`ClaudePlusPlus --render-update-preview <folder>`): a PNG of every state and GIFs of the whole flows.
/// Run with `-AppleLanguages "(cs)"` for the Czech version.
@MainActor
enum UpdatePreview {
    static func render(to dir: URL) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let t0 = Date(timeIntervalSinceReferenceDate: 820_000_000)
        // the real changelog from claude.com (since an update on 11 Dec), otherwise a sample
        let entries = liveChangelog() ?? sampleChangelog
        let since = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(identifier: "UTC"),
                                   year: 2026, month: 12, day: 11).date
        let recent = ClaudeChangelog.since(since, in: entries)

        // window states (light appearance, the key ones also dark)
        let states: [(String, (UpdateProgress) -> Void, Double, [NSAppearance.Name])] = [
            ("01-quitting", { p in
                p.set(.quitting, UpdateTexts.quitting())
                p.setState(id("work"), .quit); p.setState(id("personal"), .quitting)
            }, 6, [.aqua, .darkAqua]),
            ("02-not-quitting", { p in
                p.set(.quitting, UpdateTexts.stuck(UpdateTexts.quoted(personal)))
                p.setState(id("work"), .quit); p.setState(id("personal"), .stuck)
            }, 41, [.aqua, .darkAqua]),
            ("02b-confirm-force-quit", { p in
                p.set(.quitting, "")
                p.setState(id("work"), .quit); p.setState(id("personal"), .stuck)
                p.confirmingForce = id("personal")
            }, 44, [.aqua, .darkAqua]),
            ("03-installing", { p in
                p.set(.installing, UpdateTexts.installing())
                p.setState(id("work"), .quit); p.setState(id("personal"), .quit)
            }, 47, [.aqua]),
            ("04-starting", { p in
                p.set(.launching, UpdateTexts.launching())
                p.setState(id("work"), .launched); p.setState(id("personal"), .launching)
            }, 52, [.aqua]),
            ("05-done", { p in
                p.set(.done(installed: true), UpdateTexts.done(took: "0:54", version: "19.28495.1"))
                p.setState(id("work"), .launched); p.setState(id("personal"), .launched)
                p.changelog = ChangelogModel(since: since, state: .loaded(recent))
            }, 54, [.aqua, .darkAqua]),
            ("05b-done-loading-changelog", { p in
                p.set(.done(installed: true), UpdateTexts.done(took: "0:54", version: "19.28495.1"))
                p.setState(id("work"), .launched); p.setState(id("personal"), .launched)
                p.changelog = ChangelogModel(since: since, state: .loading)
            }, 54, [.aqua]),
            ("06-not-installed", { p in
                p.set(.done(installed: false), UpdateTexts.notInstalled("19.9903.1"))
                p.setState(id("work"), .launched); p.setState(id("personal"), .launched)
            }, 50, [.aqua]),
            ("07-waiting-for-download", { p in
                p.set(.waitingForDownload, UpdateTexts.waitingForDownload())
                p.setState(id("work"), .launched); p.setState(id("personal"), .launched)
            }, 80, [.aqua]),
            ("08-installer-still-working", { p in
                p.set(.deferred, UpdateTexts.deferred())
                p.setState(id("work"), .notRelaunched); p.setState(id("personal"), .notRelaunched)
            }, 230, [.aqua]),
            ("09-canceled", { p in
                p.set(.cancelled, UpdateTexts.canceled())
                p.setState(id("work"), .launched); p.setState(id("personal"), .launched)
            }, 20, [.aqua]),
        ]
        for (name, setup, elapsed, looks) in states {
            let p = sample(t0)
            setup(p)
            p.phaseStartedAt = p.phase == .quitting ? t0 : t0.addingTimeInterval(max(0, elapsed - 6))
            for look in looks {
                let suffix = look == .darkAqua ? "-dark" : ""
                if let img = snapshot(UpdateProgressView(progress: p, renderTime: (t0.addingTimeInterval(elapsed), 0.4)), look) {
                    write(img, dir.appendingPathComponent("window-\(name)\(suffix).png"))
                }
            }
        }

        // the Claude++ update window (all states)
        let release = sampleRelease
        let selfStates: [(String, SelfUpdateModel.State, [NSAppearance.Name])] = [
            ("1-offer", .offer(release, current: "1.2.0"), [.aqua, .darkAqua]),
            ("2-downloading", .downloading(release), [.aqua]),
            ("3-installing", .installing(release), [.aqua]),
            ("4-failed", .failed(String(localized: "The downloaded file's digest doesn't match GitHub's; nothing was installed."), release: release), [.aqua]),
            ("5-whats-new-after-restart", .updated(version: "1.3.0", notes: release.notes), [.aqua, .darkAqua]),
            ("6-up-to-date", .upToDate(current: "1.3.0"), [.aqua]),
        ]
        for (name, state, looks) in selfStates {
            for look in looks {
                let suffix = look == .darkAqua ? "-dark" : ""
                if let img = snapshot(SelfUpdateView(model: SelfUpdateModel(state: state), renderSpin: 0.4), look) {
                    write(img, dir.appendingPathComponent("claude-plus-plus-\(name)\(suffix).png"))
                }
            }
        }

        // the “Claude Was Updated” window after an update Claude did by itself
        let news: [(String, ChangelogModel.State)] = [("1-news", .loaded(recent)), ("2-nothing-new", .loaded([])),
                                                      ("3-cannot-load", .failed)]
        for (name, state) in news {
            let view = ClaudeNewsView(from: "19.9903.1", to: "19.28495.1", changelog: ChangelogModel(since: since, state: state), renderSpin: 0.4)
            for look in name == "1-news" ? [NSAppearance.Name.aqua, .darkAqua] : [.aqua] {
                if let img = snapshot(view, look) {
                    write(img, dir.appendingPathComponent("claude-updated-\(name)\(look == .darkAqua ? "-dark" : "").png"))
                }
            }
        }

        // the menu bar menu (a replica: the real macOS menu cannot be drawn off screen)
        for (name, state) in MenuMock.samples {
            for (suffix, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                if let img = snapshot(MenuMock(state: state), look) { write(img, dir.appendingPathComponent("menu-\(name)-\(suffix).png")) }
            }
        }

        renderGIF(to: dir.appendingPathComponent("animation-claude-update.gif"), t0: t0, changelog: recent, since: since)
        renderSelfUpdateGIF(to: dir.appendingPathComponent("animation-claude-plus-plus-update.gif"))
    }

    static let sampleRelease = SelfRelease(
        version: "1.3.0", notes: sampleNotes,
        page: URL(string: "https://github.com/CzechPrint3D/claude-plus-plus/releases/tag/v1.3.0")!,
        dmg: URL(string: "https://github.com/CzechPrint3D/claude-plus-plus/releases/download/v1.3.0/Claude++-1.3.0.dmg")!,
        size: 1_100_000, sha256: String(repeating: "0", count: 64))

    /// Offer → download → install → (restart) → what's new.
    private static func renderSelfUpdateGIF(to url: URL) {
        let fps = 12.0
        let model = SelfUpdateModel(state: .offer(sampleRelease, current: "1.2.0"))
        let scenes: [(Int, SelfUpdateModel.State)] = [
            (36, .offer(sampleRelease, current: "1.2.0")),
            (36, .downloading(sampleRelease)),
            (24, .installing(sampleRelease)),
            (8, .upToDate(current: "")),                       // briefly empty: Claude++ restarts
            (48, .updated(version: "1.3.0", notes: sampleRelease.notes)),
        ]
        var images: [CGImage] = []
        var frame = 0
        for (count, state) in scenes {
            model.state = state
            for _ in 0..<count {
                if case .upToDate = state {
                    if let last = images.last, let blank = blankLike(last) { images.append(blank) }
                } else if let img = snapshot(SelfUpdateView(model: model, renderSpin: Double(frame) / fps), .aqua) {
                    images.append(img)
                }
                frame += 1
            }
        }
        writeGIF(images, fps: fps, to: url)
    }

    private static func blankLike(_ img: CGImage) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(NSColor(white: 0.93, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    /// All frames on one canvas (largest size, content at the top); otherwise the GIF would crop taller frames.
    private static func uniform(_ images: [CGImage]) -> [CGImage] {
        let w = images.map(\.width).max() ?? 0, h = images.map(\.height).max() ?? 0
        var bg = CGColor(gray: 0.93, alpha: 1)
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance { bg = NSColor.windowBackgroundColor.cgColor }
        return images.compactMap { img in
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.setFillColor(bg)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(img, in: CGRect(x: 0, y: h - img.height, width: img.width, height: img.height))
            return ctx.makeImage()
        }
    }

    private static func writeGIF(_ raw: [CGImage], fps: Double, to url: URL) {
        let images = uniform(raw)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, images.count, nil) else { return }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for img in images {
            CGImageDestinationAddImage(dest, img, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / fps]] as CFDictionary)
        }
        CGImageDestinationFinalize(dest)
    }

    private static func id(_ s: String) -> String { s }

    /// Sample profile names in the preview's language.
    private static var work: String { String(localized: "Work") }
    private static var personal: String { String(localized: "Personal") }

    private static func liveChangelog() -> [ChangelogEntry]? {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: [ChangelogEntry]?
        Task.detached {
            result = try? await ClaudeChangelog.fetch(userAgentVersion: "preview")
            done.signal()
        }
        _ = done.wait(timeout: .now() + 25)
        return result
    }

    private static let sampleChangelog: [ChangelogEntry] = [
        ChangelogEntry(id: "a", title: "Sample entry", summary: "Changelog could not be loaded for the preview.",
                       date: Date(timeIntervalSince1970: 1_797_000_000), url: ClaudeChangelog.page),
    ]

    private static func sample(_ t0: Date) -> UpdateProgress {
        let p = UpdateProgress(from: "19.9903.1", to: "19.28495.1")
        p.startedAt = t0
        p.add(id: "work", name: work, colorHex: "#FA6831", pid: 1)
        p.add(id: "personal", name: personal, colorHex: "#3B82F6", pid: 2)
        return p
    }

    /// The whole flow as an animation: the clock runs faster (shortened waiting), the spinners turn at real speed.
    private static func renderGIF(to url: URL, t0: Date, changelog: [ChangelogEntry], since: Date?) {
        struct Scene { let frames: Int; let clockFrom: Double; let clockTo: Double; let setup: (UpdateProgress) -> Void }
        let fps = 12.0
        let scenes: [Scene] = [
            Scene(frames: 30, clockFrom: 0, clockTo: 3, setup: { p in
                p.set(.quitting, UpdateTexts.quitting())
                p.setState("work", .quitting); p.setState("personal", .quitting) }),
            Scene(frames: 24, clockFrom: 3, clockTo: 6, setup: { p in p.setState("work", .quit) }),
            Scene(frames: 18, clockFrom: 6, clockTo: 30, setup: { _ in }),
            Scene(frames: 42, clockFrom: 31, clockTo: 35, setup: { p in
                p.set(.quitting, UpdateTexts.stuck(UpdateTexts.quoted(personal)))
                p.setState("personal", .stuck) }),
            Scene(frames: 30, clockFrom: 35, clockTo: 37, setup: { p in p.confirmingForce = "personal" }),
            Scene(frames: 8, clockFrom: 37, clockTo: 37, setup: { p in p.confirmingForce = nil; p.setState("personal", .quit) }),
            Scene(frames: 30, clockFrom: 37, clockTo: 41, setup: { p in
                p.set(.installing, UpdateTexts.installing()) }),
            Scene(frames: 18, clockFrom: 41, clockTo: 42, setup: { p in
                p.set(.launching, UpdateTexts.launching())
                p.setState("work", .launching) }),
            Scene(frames: 18, clockFrom: 42, clockTo: 43, setup: { p in
                p.setState("work", .launched); p.setState("personal", .launching) }),
            Scene(frames: 14, clockFrom: 44, clockTo: 44, setup: { p in
                p.setState("personal", .launched)
                p.changelog = ChangelogModel(since: since, state: .loading)
                p.set(.done(installed: true), UpdateTexts.done(took: "0:44", version: "19.28495.1")) }),
            Scene(frames: 60, clockFrom: 44, clockTo: 44, setup: { p in
                p.changelog = ChangelogModel(since: since, state: .loaded(changelog)) }),
        ]
        let p = sample(t0)
        var images: [CGImage] = []
        var frame = 0
        for scene in scenes {
            scene.setup(p)
            p.phaseStartedAt = p.phase == .quitting ? t0 : t0.addingTimeInterval(scene.clockFrom)
            for i in 0..<scene.frames {
                let clock = scene.clockFrom + (scene.clockTo - scene.clockFrom) * Double(i) / Double(max(1, scene.frames - 1))
                let view = UpdateProgressView(progress: p, renderTime: (t0.addingTimeInterval(clock), Double(frame) / fps))
                if let img = snapshot(view, .aqua) { images.append(img) }
                frame += 1
            }
        }
        writeGIF(images, fps: fps, to: url)
    }

    private static func snapshot<V: View>(_ view: V, _ look: NSAppearance.Name) -> CGImage? {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        host.appearance = NSAppearance(named: look)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        return snapshot(host)
    }

    private static func snapshot(_ view: NSView) -> CGImage? {
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }

    private static func write(_ img: CGImage, _ url: URL) {
        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: url)
    }

    private static let sampleNotes = """
    ## What's new

    - **Update progress window**: see what Claude++ is waiting for while Claude updates, and force quit a profile that does not quit.
    - **What's new in Claude** after an update.
    - **Updates of Claude++ itself**: Claude++ offers new versions from GitHub and installs them when you say so.
    - Install, update and set up with an AI agent.
    """
}

/// The menu bar menu drawn as a picture (preview only: a real system menu can't be drawn without opening it).
private struct MenuMock: View {
    let state: MenuState

    /// One state for each kind of card.
    static var samples: [(name: String, state: MenuState)] {
        let update = PendingUpdate(version: "19.28495.1", installed: "19.9903.1", ready: true)
        let release = SelfRelease(version: "2.0.0", notes: "", page: ClaudeChangelog.page, dmg: ClaudeChangelog.page, size: 0, sha256: "")
        let progress = UpdateProgress(from: "19.9903.1", to: "19.28495.1")
        progress.set(.installing, "")
        let low = UsageLimits(fiveHourLeft: 71, weekLeft: 8, at: Date())
        return [
            ("quiet", sample([.front, .running], [])),
            ("claude-update", sample([.front, .running], [MenuState.claudeUpdate(update, running: 2)])),
            ("updating", sample([.restarting, .restarting], [MenuState.updating(progress)])),
            ("updated", sample([.front, .running], [MenuState.finished(FinishedUpdate(from: update.installed, to: update.version, since: nil))])),
            ("app-update", sample([.front, .running], [MenuState.appUpdate(release)])),
            ("chat", sample([.working, .waiting(1)], [MenuState.waitingChat(profile: String(localized: "Personal"), id: "b", open: {})])),
            ("limit", sample([.front, .running], [MenuState.lowLimit(profile: String(localized: "Personal"), id: "b", limits: low, open: {})], week: 8)),
        ]
    }

    private static func sample(_ status: [MenuState.Status], _ events: [MenuEvent], week: Int = 83) -> MenuState {
        MenuState(rows: [
            .init(id: "a", name: String(localized: "Work"), hex: "#FA6831", status: status[0],
                  limits: UsageLimits(fiveHourLeft: 89, weekLeft: 97, at: Date()), open: {}),
            .init(id: "b", name: String(localized: "Personal"), hex: "#3B82F6", status: status[1],
                  limits: UsageLimits(fiveHourLeft: 71, weekLeft: week, at: Date()), open: {}),
        ], events: events)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let first = state.events.first { EventCard(event: first) }
            ForEach(Array(state.rows.enumerated()), id: \.element.id) { i, p in
                HStack(spacing: 8) {
                    Image(nsImage: MenuArt.profile(hex: p.hex, name: p.name, running: p.status != .off, display: state.display, limits: p.limits))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(p.name)
                        Text(StatusMenuController.detail(p, display: state.display)).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(verbatim: "⌘\(i + 1)").foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14).padding(.vertical, 3)
            }
            divider
            row(String(localized: "Sign In to a Profile"), "›")
            row(String(localized: "Manage Profiles…"), "⌘,")
            row(String(localized: "Settings"), "›")
            divider
            row("Claude++ \(SelfUpdate.currentVersion)", "", dimmed: true)
            row(String(localized: "Quit Claude++"), "⌘Q")
        }
        .font(.system(size: 13))
        .padding(.vertical, 6)
        .frame(width: 300)
    }

    private var divider: some View { Divider().padding(.vertical, 5).padding(.horizontal, 14) }

    private func row(_ title: String, _ key: String, dimmed: Bool = false) -> some View {
        HStack { Text(title); Spacer(); Text(key).foregroundStyle(.tertiary) }
            .foregroundStyle(dimmed ? .secondary : .primary)
            .padding(.horizontal, 14).padding(.vertical, 4)
    }
}
