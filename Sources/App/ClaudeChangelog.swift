import AppKit
import SwiftUI

/// An entry of Claude's official changelog (claude.com/changelog, Desktop filter).
struct ChangelogEntry: Identifiable, Equatable {
    let id: String
    let title: String
    let summary: String
    let date: Date
    let url: URL
}

/// What's new in Claude Desktop. Anthropic doesn't publish notes for specific versions (the update service
/// sends "Production Release - No Notes" for every version), so entries of the official Desktop changelog
/// since the previous update on this Mac are used.
enum ClaudeChangelog {
    static let page = URL(string: "https://claude.com/changelog?surface=desktop")!

    /// Downloads the changelog page (only reads a public page, nothing is sent) and returns its entries.
    static func fetch(userAgentVersion: String) async throws -> [ChangelogEntry] {
        var request = URLRequest(url: page, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Claude++/\(userAgentVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")       // not the languages of this Mac
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 8_000_000 else {
            throw SelfUpdate.Failure(message: String(localized: "The changelog can't be loaded right now."))
        }
        let entries = parse(String(decoding: data, as: UTF8.self))
        guard !entries.isEmpty else { throw SelfUpdate.Failure(message: String(localized: "The changelog has a format Claude++ doesn't recognize.")) }
        return entries
    }

    /// Entries from the page: each `<article>` has a date, a heading linking to /changelog/… and a short description.
    static func parse(_ html: String) -> [ChangelogEntry] {
        let dateFormat = DateFormatter()
        dateFormat.locale = Locale(identifier: "en_US_POSIX")
        dateFormat.timeZone = TimeZone(identifier: "UTC")
        dateFormat.dateFormat = "MMM d, yyyy"
        var result: [ChangelogEntry] = []
        var seen = Set<String>()
        for article in html.components(separatedBy: "<article").dropFirst() {
            let body = article.components(separatedBy: "</article>").first ?? article
            guard let link = firstMatch(#"<a href="/changelog/([a-z0-9-]+)"[^>]*>(.*?)</a>"#, in: body, groups: 2),
                  let dateText = firstMatch(#">([A-Z][a-z]{2} [0-9]{1,2}, [0-9]{4})<"#, in: body, groups: 1)?.first,
                  let date = dateFormat.date(from: dateText),
                  let url = URL(string: "https://claude.com/changelog/\(link[0])"), !seen.contains(link[0]) else { continue }
            seen.insert(link[0])
            let summary = firstMatch(#"<p[^>]*>(.*?)</p>"#, in: body, groups: 1)?.first ?? ""
            result.append(ChangelogEntry(id: link[0], title: text(link[1]), summary: text(summary), date: date, url: url))
        }
        return result
    }

    /// Entries since the date of the previous update (including that day); without a date, the last 6.
    static func since(_ date: Date?, in entries: [ChangelogEntry]) -> [ChangelogEntry] {
        guard let date else { return Array(entries.prefix(6)) }
        let day = Calendar(identifier: .gregorian).startOfDay(for: date).addingTimeInterval(-24 * 3600)
        return Array(entries.filter { $0.date >= day }.prefix(12))
    }

    private static func firstMatch(_ pattern: String, in text: String, groups: Int) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1...groups).compactMap { Range(m.range(at: $0), in: text).map { String(text[$0]) } }
    }

    private static func text(_ html: String) -> String {
        var s = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, char) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#x27;", "'"), ("&#39;", "'"), ("&nbsp;", " ")] {
            s = s.replacingOccurrences(of: entity, with: char)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Changelog loading state for the windows.
@MainActor
final class ChangelogModel: ObservableObject {
    enum State: Equatable { case loading, loaded([ChangelogEntry]), failed }
    @Published var state: State = .loading
    let since: Date?

    init(since: Date?, state: State = .loading) {
        self.since = since
        self.state = state
    }

    func load() {
        let since = since
        Task {
            do {
                let all = try await ClaudeChangelog.fetch(userAgentVersion: SelfUpdate.currentVersion)
                state = .loaded(ClaudeChangelog.since(since, in: all))
            } catch {
                state = .failed
            }
        }
    }
}

/// List of what's new in Claude Desktop (in the progress window and in the window after an automatic update).
struct ChangelogSection: View {
    @ObservedObject var model: ChangelogModel
    var spin: Double

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale.current
        f.timeZone = TimeZone(identifier: "UTC")
        f.setLocalizedDateFormatFromTemplate("dMMM")
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What's New in Claude Desktop").font(.headline)
            switch model.state {
            case .loading:
                HStack(spacing: 8) { Spinner(time: spin, size: 13); Text("Loading the changelog from claude.com…").font(.callout).foregroundStyle(.secondary) }
            case .failed:
                Text("Couldn't load the changelog right now.").font(.callout).foregroundStyle(.secondary)
            case .loaded(let entries) where entries.isEmpty:
                Text("Anthropic hasn't published anything new for Desktop since your previous update.").font(.callout).foregroundStyle(.secondary)
            case .loaded(let entries):
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(entries) { e in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(Self.dayFormat.string(from: e.date)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        .frame(width: 38, alignment: .leading)
                                    Button { NSWorkspace.shared.open(e.url) } label: {
                                        Text(e.title)
                                            .font(.callout.weight(.medium))
                                            .foregroundStyle(Color(nsColor: .linkColor))
                                            .multilineTextAlignment(.leading)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .buttonStyle(.plain)
                                    .onHover { inside in if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
                                }
                                if !e.summary.isEmpty {
                                    Text(e.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                        .padding(.leading, 46)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                }
                .frame(height: min(220, CGFloat(entries.count) * 52 + 16))
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
            Text("Source: Anthropic's official changelog (claude.com). Anthropic doesn't publish notes for specific versions.")
                .font(.caption).foregroundStyle(.tertiary)
        }
    }
}

/// The "Claude Was Updated" window after an update Claude did on its own (overnight, Relaunch to update).
@MainActor
enum ClaudeNewsWindow {
    private static var window: NSWindow?
    private static let lastVersionKey = "claudeLastSeenVersion"
    private static let lastInstallKey = "claudeLastSeenInstallDate"

    /// When the current Claude.app was installed: when the bundle appeared in the Applications folder (ShipIt moves it
    /// during installation; the bundle's modification time comes from the build, so it doesn't help).
    static func installDate() -> Date? {
        guard let url = ClaudeControl.appURL else { return nil }
        return (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
    }

    /// Remembers the current version (after an update via the button, so what's new isn't shown a second time).
    static func remember(version: String?) {
        guard let version else { return }
        UserDefaults.standard.set(version, forKey: lastVersionKey)
        UserDefaults.standard.set(installDate() ?? Date(), forKey: lastInstallKey)
    }

    /// The previous known version and its installation date.
    static var previous: (version: String?, date: Date?) {
        (UserDefaults.standard.string(forKey: lastVersionKey), UserDefaults.standard.object(forKey: lastInstallKey) as? Date)
    }

    /// Called periodically: if Claude has updated itself in the meantime, shows what's new.
    static func checkForSilentUpdate() {
        // only in the running menu bar app, never from a command-line call (no windows there, nothing to remember)
        guard NSApp?.isRunning == true else { return }
        guard let current = ClaudeUpdate.installedVersion() else { return }
        let (last, date) = previous
        guard let last else { remember(version: current); return }      // first launch: just remember
        guard last != current, SelfUpdate.isNewer(current, than: last), !ProfileStore.shared.isUpdating else {
            if last != current { remember(version: current) }
            return
        }
        remember(version: current)
        show(from: last, to: current, since: date)
    }

    /// Before an update: what's new in Claude since the installed version.
    static func showPending(from: String, to: String) {
        let model = ChangelogModel(since: installDate())
        model.load()
        present(ClaudeNewsView(from: from, to: to, changelog: model, onClose: { close() }, isPending: true))
    }

    static func show(from: String, to: String, since: Date?) {
        let model = ChangelogModel(since: since)
        model.load()
        present(ClaudeNewsView(from: from, to: to, changelog: model, onClose: { close() }))
    }

    static func present(_ view: ClaudeNewsView) {
        // A hosting controller sizes the window by its content (and keeps resizing it). An NSHostingView with
        // .preferredContentSize as the content view gave a 0×0 window on macOS 27.3 (21. 12. 2026: the window was invisible).
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        let window = self.window ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300),
                                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = view.title
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setContentSize(host.view.fittingSize)
        if self.window == nil { window.center() }
        self.window = window
        window.orderFrontRegardless()
    }

    static func close() {
        window?.orderOut(nil)
        window = nil
    }
}

struct ClaudeNewsView: View {
    let from: String
    let to: String
    @ObservedObject var changelog: ChangelogModel
    var onClose: () -> Void = {}
    var renderSpin: Double?
    /// The update isn't installed yet.
    var isPending = false

    var title: String { isPending ? String(localized: "What’s New in Claude") : String(localized: "Claude Was Updated") }

    var body: some View {
        Group {
            if let renderSpin {
                content(spin: renderSpin)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: changelog.state != .loading)) { context in
                    content(spin: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func content(spin: Double) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title3.weight(.semibold))
                Text("Claude \(from) → \(to)").font(.callout).foregroundStyle(.secondary)
            }
            ChangelogSection(model: changelog, spin: spin)
            HStack {
                Button("Full Changelog") { NSWorkspace.shared.open(ClaudeChangelog.page) }
                Spacer()
                Button("Close") { onClose() }.keyboardShortcut(.defaultAction)
            }
        }
    }
}
