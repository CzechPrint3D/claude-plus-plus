import AppKit
import CryptoKit
import SwiftUI

/// A new Claude++ version on GitHub (CzechPrint3D/claude-plus-plus releases).
struct SelfRelease: Equatable {
    let version: String
    let notes: String
    let page: URL
    let dmg: URL
    let size: Int
    let sha256: String
}

/// Offering new Claude++ versions (nothing installs automatically).
///
/// Once a day it asks GitHub for the latest release (public API only, no sign-in and no data whatsoever
/// about the user). It offers a new version once in a window and then keeps showing it in the menu. "Install and Restart"
/// downloads the DMG, verifies its SHA-256 against the digest GitHub lists for the file, checks the app inside,
/// replaces the current app with it and restarts Claude++. Running Claude profiles aren't affected.
@MainActor
enum SelfUpdate {
    nonisolated static let repository = "CzechPrint3D/claude-plus-plus"
    nonisolated static let bundleID = "local.ClaudePlusPlus"
    nonisolated static let api = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    private nonisolated static let maxDMGSize = 50 * 1024 * 1024
    private static let enabledKey = "selfUpdateCheck"
    private static let lastCheckKey = "selfUpdateLastCheck"
    private static let skippedKey = "selfUpdateSkipped"
    private static let offeredKey = "selfUpdateOffered"
    private static let installedNotesKey = "selfUpdateInstalled"
    private static var checking = false

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// Is `a` a newer version than `b`? Compares dot-separated numbers (1.10 > 1.9).
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }, pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    // MARK: - Checking for a new version

    /// The latest release from GitHub, with all checks (version, DMG name and URL, digest, size).
    nonisolated static func fetchLatest(userAgentVersion: String) async throws -> SelfRelease {
        var request = URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Claude++/\(userAgentVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")       // not the languages of this Mac
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 1_000_000,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String, json["draft"] as? Bool != true, json["prerelease"] as? Bool != true,
              let pageText = json["html_url"] as? String, let page = URL(string: pageText),
              page.scheme == "https", page.host == "github.com",
              let assets = json["assets"] as? [[String: Any]] else {
            throw Failure(message: String(localized: "GitHub returned an unexpected response."))
        }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard version.range(of: #"^[0-9]+(\.[0-9]+){0,3}$"#, options: .regularExpression) != nil else {
            throw Failure(message: String(localized: "Invalid version number on GitHub."))
        }
        guard let asset = assets.first(where: { ($0["name"] as? String) == "Claude++-\(version).dmg" }),
              let urlText = asset["browser_download_url"] as? String, let dmg = URL(string: urlText),
              dmg.scheme == "https", dmg.host == "github.com",
              dmg.path.hasPrefix("/\(repository)/releases/download/"),
              let size = asset["size"] as? Int, size > 0, size < maxDMGSize,
              let digest = asset["digest"] as? String, digest.hasPrefix("sha256:"),
              digest.dropFirst(7).range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
            throw Failure(message: String(localized: "Release \(version) on GitHub has no valid Claude++-\(version).dmg file with a digest."))
        }
        var notes = (json["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if notes.count > 4000 { notes = String(notes.prefix(4000)) + "…" }
        return SelfRelease(version: version, notes: notes, page: page, dmg: dmg, size: size, sha256: String(digest.dropFirst(7)))
    }

    /// Checks at most once every 20 hours (called by a timer). A new version is offered once in a window, then it stays in the menu.
    static func checkIfDue(force: Bool = false) {
        guard enabled || force, !checking else { return }
        let last = UserDefaults.standard.object(forKey: lastCheckKey) as? Date ?? .distantPast
        guard force || Date().timeIntervalSince(last) > 20 * 3600 else { return }
        checking = true
        let current = currentVersion
        Task {
            defer { checking = false }
            do {
                let release = try await fetchLatest(userAgentVersion: current)
                UserDefaults.standard.set(Date(), forKey: lastCheckKey)
                let store = ProfileStore.shared
                guard isNewer(release.version, than: current) else {
                    store.selfUpdate = nil
                    if force { SelfUpdateWindow.show(SelfUpdateModel(state: .upToDate(current: current))) }
                    return
                }
                let skipped = UserDefaults.standard.string(forKey: skippedKey)
                store.selfUpdate = (skipped == release.version && !force) ? nil : release
                if force || (skipped != release.version && UserDefaults.standard.string(forKey: offeredKey) != release.version) {
                    UserDefaults.standard.set(release.version, forKey: offeredKey)
                    if store.isUpdating && !force { return }        // don't interrupt a Claude update; it stays in the menu
                    offer(release)
                }
            } catch {
                log.notice("Self update check failed: \(error.localizedDescription, privacy: .public)")
                if force { SelfUpdateWindow.show(SelfUpdateModel(state: .failed(error.localizedDescription, release: nil))) }
            }
        }
    }

    static func offer(_ release: SelfRelease) {
        SelfUpdateWindow.show(SelfUpdateModel(state: .offer(release, current: currentVersion)))
    }

    static func skip(_ release: SelfRelease) {
        UserDefaults.standard.set(release.version, forKey: skippedKey)
        ProfileStore.shared.selfUpdate = nil
    }

    // MARK: - Installation

    /// Downloads the DMG, verifies its size and SHA-256 and returns its path. On a mismatch it deletes the file and throws.
    nonisolated static func downloadVerified(_ release: SelfRelease, to folder: URL, userAgentVersion: String) async throws -> URL {
        var request = URLRequest(url: release.dmg, timeoutInterval: 120)
        request.setValue("Claude++/\(userAgentVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")       // not the languages of this Mac
        let (temp, response) = try await URLSession(configuration: .ephemeral).download(for: request)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let host = http.url?.host, host == "github.com" || host.hasSuffix(".githubusercontent.com") else {
            throw Failure(message: String(localized: "Download failed (unexpected server response)."))
        }
        let data = try Data(contentsOf: temp, options: .mappedIfSafe)
        guard data.count == release.size else { throw Failure(message: String(localized: "The downloaded file's size differs from what GitHub lists.")) }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hash == release.sha256 else {
            throw Failure(message: String(localized: "The downloaded file's digest doesn't match GitHub's; nothing was installed."))
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where old.pathExtension == "dmg" && old.lastPathComponent.hasPrefix("Claude++-") {
            try? FileManager.default.removeItem(at: old)               // older downloaded versions
        }
        let target = folder.appendingPathComponent("Claude++-\(release.version).dmg")
        try data.write(to: target, options: .atomic)
        return target
    }

    @discardableResult
    nonisolated private static func run(_ tool: String, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        guard p.terminationStatus == 0 else {
            throw Failure(message: String(localized: "\(URL(fileURLWithPath: tool).lastPathComponent) failed: \(String(text.prefix(300)))"))
        }
        return text
    }

    /// Mounts the DMG read-only, checks the app inside (identifier, version, signature) and copies it next to
    /// the target app under a temporary name. Returns the path to the copy; the target app isn't changed yet.
    nonisolated static func stage(dmg: URL, version: String, next target: URL) throws -> URL {
        let mount = FileManager.default.temporaryDirectory.appendingPathComponent("claudeplusplus-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        defer {
            _ = try? run("/usr/bin/hdiutil", ["detach", "-quiet", mount.path])
            rmdir(mount.path)                    // only the empty folder, never what might still be mounted in it
        }
        try run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, dmg.path])
        let app = mount.appendingPathComponent("Claude++.app")
        try check(app, version: version)
        let folder = target.deletingLastPathComponent()
        removeStaged(in: folder)
        let staged = folder.appendingPathComponent(".Claude++-\(version)-\(UUID().uuidString.prefix(8)).new.app")
        do {
            try run("/usr/bin/ditto", [app.path, staged.path])
            try check(staged, version: version)          // the copy that will really be used
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
        return staged
    }

    /// The app is Claude++ in the expected version and nothing in it was changed after it was signed.
    nonisolated private static func check(_ app: URL, version: String) throws {
        guard let data = SafeFile.read(app.appendingPathComponent("Contents/Info.plist"), max: 1_000_000),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == bundleID,
              info["CFBundleShortVersionString"] as? String == version else {
            throw Failure(message: String(localized: "The installer disk doesn't contain the expected Claude++ \(version) app."))
        }
        try run("/usr/bin/codesign", ["--verify", "--strict", app.path])
    }

    /// Copies prepared by an update that never finished (the names are Claude++'s own).
    nonisolated private static func removeStaged(in folder: URL) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        where name.hasPrefix(".Claude++-") && name.hasSuffix(".new.app") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Once process `pid` ends, swaps the app for the prepared copy and (optionally) launches it. On error it restores the original.
    nonisolated static func scheduleSwap(staged: URL, target: URL, after pid: Int32, launch: Bool) throws {
        let script = """
        pid=$1; new=$2; target=$3; old="$target.old-$$"
        i=0; while kill -0 "$pid" 2>/dev/null && [ $i -lt 300 ]; do /bin/sleep 0.1; i=$((i+1)); done
        if kill -0 "$pid" 2>/dev/null; then /bin/rm -rf "$new"; exit 1; fi   # Claude++ still running: change nothing
        if /bin/mv "$target" "$old"; then
          if /bin/mv "$new" "$target"; then /bin/rm -rf "$old"; /usr/bin/touch "$target"   # touch: Dock and Finder refresh the icon
          else /bin/mv "$old" "$target"; /bin/rm -rf "$new"; fi
        else /bin/rm -rf "$new"; fi
        [ "$4" = 1 ] && /usr/bin/open "$target"
        exit 0
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "sh", String(pid), staged.path, target.path, launch ? "1" : "0"]
        try p.run()
    }

    /// After Claude++ quits, swaps the app for the prepared copy and launches it.
    static func swapAndRelaunch(staged: URL, target: URL) throws {
        try scheduleSwap(staged: staged, target: target, after: ProcessInfo.processInfo.processIdentifier, launch: true)
        NSApp.terminate(nil)
    }

    /// The whole installation from the window: download, verification, staging, swap and restart.
    static func install(_ release: SelfRelease, model: SelfUpdateModel) {
        let target = Bundle.main.bundleURL
        let folder = target.deletingLastPathComponent()
        guard target.pathExtension == "app", FileManager.default.isWritableFile(atPath: folder.path),
              !target.path.hasPrefix("/Volumes/"), !target.path.contains("/AppTranslocation/") else {
            model.state = .failed(String(localized: """
                Claude++ is running from a location that can't be written to (\(folder.path)). Download the new version \
                from the release page and drag it to Applications.
                """), release: release)
            return
        }
        let busy = String(localized: "Claude++ is updating Claude right now. Install the new Claude++ when that finishes.")
        let store = ProfileStore.shared
        guard !store.isUpdating, !store.isRelaunchingAfterUpdate else {
            model.state = .failed(busy, release: release)
            return
        }
        model.state = .downloading(release)
        let current = currentVersion
        Task {
            do {
                let dmg = try await downloadVerified(release, to: Paths.ownSupport.appendingPathComponent("Updates"),
                                                     userAgentVersion: current)
                defer { try? FileManager.default.removeItem(at: dmg) }        // also when the installation fails
                model.state = .installing(release)
                let staged = try await Task.detached { try stage(dmg: dmg, version: release.version, next: target) }.value
                guard !store.isUpdating, !store.isRelaunchingAfterUpdate else {
                    // a Claude update started during the download: don't quit in the middle of it
                    try? FileManager.default.removeItem(at: staged)
                    model.state = .failed(busy, release: release)
                    return
                }
                UserDefaults.standard.set(["version": release.version, "notes": release.notes], forKey: installedNotesKey)
                log.notice("Self update \(release.version, privacy: .public) verified and staged, restarting")
                try swapAndRelaunch(staged: staged, target: target)
            } catch {
                model.state = .failed(error.localizedDescription, release: release)
            }
        }
    }

    /// After restarting into the new version, shows what's new in it (once).
    static func showInstalledNotesIfNeeded() {
        guard let info = UserDefaults.standard.dictionary(forKey: installedNotesKey),
              let version = info["version"] as? String else { return }
        UserDefaults.standard.removeObject(forKey: installedNotesKey)
        guard version == currentVersion else { return }
        ProfileStore.shared.selfUpdate = nil
        SelfUpdateWindow.show(SelfUpdateModel(state: .updated(version: version, notes: info["notes"] as? String ?? "")))
    }

    /// Release notes without Markdown markup (for plain text in the window).
    nonisolated static func plainNotes(_ md: String) -> String {
        md.replacingOccurrences(of: #"\*\*([^*]+)\*\*"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: #"(?m)^#+ *"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)^[-*] "#, with: "• ", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

// MARK: - Window

@MainActor
final class SelfUpdateModel: ObservableObject {
    enum State {
        case offer(SelfRelease, current: String)
        case downloading(SelfRelease)
        case installing(SelfRelease)
        case failed(String, release: SelfRelease?)
        case updated(version: String, notes: String)
        case upToDate(current: String)
    }
    @Published var state: State
    init(state: State) { self.state = state }
}

@MainActor
enum SelfUpdateWindow {
    private static var window: NSWindow?

    static func show(_ model: SelfUpdateModel) {
        // A hosting controller sizes the window by its content (and keeps resizing it). An NSHostingView with
        // .preferredContentSize as the content view gave a 0×0 window on macOS 27.3 (21. 12. 2026: the window was invisible).
        let host = NSHostingController(rootView: SelfUpdateView(model: model, onClose: { close() }))
        host.sizingOptions = [.preferredContentSize]
        let window = self.window ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 360),
                                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = String(localized: "Claude++ Update")
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setContentSize(host.view.fittingSize)
        if self.window == nil { window.center() }
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    static func close() {
        window?.orderOut(nil)
        window = nil
    }
}

struct SelfUpdateView: View {
    @ObservedObject var model: SelfUpdateModel
    var onClose: () -> Void = {}
    /// Previews only: time for spinning the indicator.
    var renderSpin: Double?

    var body: some View {
        Group {
            if let renderSpin {
                content(spin: renderSpin)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: busy == nil)) { context in
                    content(spin: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    @ViewBuilder
    private func content(spin: Double) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                Image(nsImage: IconCache.app(points: 52))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.title3.weight(.semibold))
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let notes {
                ScrollView {
                    Text(SelfUpdate.plainNotes(notes))
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(10)
                }
                .frame(height: 170)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
            if let busy {
                HStack(spacing: 8) {
                    Spinner(time: spin, size: 15)
                    Text(busy).font(.callout)
                }
            }
            if case .failed(let message, _) = model.state {
                Text(message).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            buttons
        }
    }

    private var title: String {
        switch model.state {
        case .offer(let r, _): return String(localized: "Claude++ \(r.version) Is Available")
        case .downloading(let r), .installing(let r): return String(localized: "Installing Claude++ \(r.version)")
        case .failed: return String(localized: "Claude++ Update Failed")
        case .updated(let v, _): return String(localized: "Claude++ Updated to \(v)")
        case .upToDate: return String(localized: "Claude++ Is Up to Date")
        }
    }

    private var subtitle: String {
        switch model.state {
        case .offer(_, let current):
            return String(localized: """
                You have version \(current). Nothing installs automatically: when it suits you, click Install and Restart. \
                Claude++ will close and reopen briefly; Claude profiles keep running.
                """)
        case .downloading, .installing:
            return String(localized: "Claude++ will close and reopen briefly. Claude profiles keep running.")
        case .failed:
            return String(localized: "Nothing has changed; the current version keeps running.")
        case .updated:
            return String(localized: "What's new:")
        case .upToDate(let current):
            return String(localized: "You have version \(current); there's no newer one on GitHub.")
        }
    }

    private var notes: String? {
        switch model.state {
        case .offer(let r, _): return r.notes
        case .updated(_, let n): return n.isEmpty ? nil : n
        default: return nil
        }
    }

    private var busy: String? {
        switch model.state {
        case .downloading: return String(localized: "Downloading from GitHub and verifying the SHA-256 digest…")
        case .installing: return String(localized: "Checking the app and replacing it…")
        default: return nil
        }
    }

    @ViewBuilder
    private var buttons: some View {
        HStack {
            switch model.state {
            case .offer(let r, _):
                Button("Skip This Version") { SelfUpdate.skip(r); onClose() }
                Spacer()
                Button("Later") { onClose() }
                Button("Install and Restart") { SelfUpdate.install(r, model: model) }
                    .keyboardShortcut(.defaultAction)
            case .downloading, .installing:
                Spacer()
            case .failed(_, let r):
                if let r {
                    Button("Open Release Page") { NSWorkspace.shared.open(r.page) }
                }
                Spacer()
                Button("Close") { onClose() }.keyboardShortcut(.defaultAction)
            case .updated, .upToDate:
                Spacer()
                Button("Close") { onClose() }.keyboardShortcut(.defaultAction)
            }
        }
    }
}
