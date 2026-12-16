import AppKit
import CoreServices

/// Hledání, aktivace a spouštění instancí Claude Desktop.
///
/// Claude.app se nijak nemění: každá instance je originální Claude spuštěný přes
/// LaunchServices s parametrem `--user-data-dir` (výchozí profil bez parametru).
enum ClaudeControl {
    static let bundleID = "com.anthropic.claudefordesktop"

    static var home: String { FileManager.default.homeDirectoryForCurrentUser.path }

    /// Datová složka výchozího Clauda. Claude++ ji nikdy nemění.
    static var defaultDataPath: String { normalize(home + "/Library/Application Support/Claude") }

    static var appURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    private static var claudeExecutable: String? {
        guard let url = appURL, let exe = Bundle(url: url)?.executableURL else { return nil }
        return exe.resolvingSymlinksInPath().path
    }

    // MARK: - Cesty a identita složek

    /// Sjednocený zápis absolutní cesty (bez „..“ a lomítka na konci). Nerozbaluje „~“.
    static func normalize(_ path: String) -> String {
        var p = URL(fileURLWithPath: path).standardizedFileURL.path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    /// Pro porovnání cest, které ještě neexistují: bez ohledu na velikost písmen a tvar Unicode (APFS).
    static func folded(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping.lowercased()
    }

    struct FolderID: Hashable {
        let device: UInt64
        let inode: UInt64
    }

    /// Identita složky (zařízení + inode) po rozbalení symbolických odkazů; `nil`, když neexistuje.
    static func identity(of path: String) -> FolderID? {
        var st = stat()
        guard stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
        return FolderID(device: UInt64(st.st_dev), inode: UInt64(UInt(bitPattern: Int(st.st_ino))))
    }

    static func isSymlink(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
    }

    /// Jde o tutéž složku? Podle identity; když některá ještě neexistuje, podle cesty.
    static func sameFolder(_ a: String, _ b: String) -> Bool {
        if let ia = identity(of: a), let ib = identity(of: b) { return ia == ib }
        return folded(normalize(a)) == folded(normalize(b))
    }

    // MARK: - Argumenty a prostředí běžícího procesu

    struct ProcessSnapshot {
        let arguments: [String]
        let environment: [String: String]
    }

    /// Přečte argv a prostředí procesu stejného uživatele (sysctl KERN_PROCARGS2).
    static func snapshot(of pid: pid_t) -> ProcessSnapshot? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }

        let argc = Int(buffer.withUnsafeBytes { $0.load(as: Int32.self) })
        guard argc > 0 else { return nil }
        var i = MemoryLayout<Int32>.size
        while i < size && buffer[i] != 0 { i += 1 }   // cesta ke spustitelnému souboru
        while i < size && buffer[i] == 0 { i += 1 }   // zarovnání

        func nextString() -> String {
            let start = i
            while i < size && buffer[i] != 0 { i += 1 }
            let s = String(decoding: buffer[start..<i], as: UTF8.self)
            i += 1
            return s
        }

        var args: [String] = []
        while args.count < argc && i < size { args.append(nextString()) }
        guard args.count == argc else { return nil }
        var env: [String: String] = [:]
        while i < size && buffer[i] != 0 {
            let s = nextString()
            if let eq = s.firstIndex(of: "=") {
                env[String(s[..<eq])] = String(s[s.index(after: eq)...])
            }
        }
        return ProcessSnapshot(arguments: args, environment: env)
    }

    /// Datová složka podle argumentů stejně jako v Chromiu: `--user-data-dir=` i `-user-data-dir=`,
    /// platí poslední výskyt, za `--` už nic. Tvar s mezerou Chromium nebere. Bez parametru = výchozí profil.
    /// `nil` = cestu nejde bezpečně určit (relativní nebo s „.“/„..“); taková instance se bere jako nerozpoznaná.
    static func userDataPath(from args: [String]) -> String? {
        var found: String?
        for a in args.dropFirst() {
            if a == "--" { break }
            for prefix in ["--user-data-dir=", "-user-data-dir="] where a.hasPrefix(prefix) {
                found = String(a.dropFirst(prefix.count))
            }
        }
        guard let found, !found.isEmpty else { return defaultDataPath }
        let parts = found.split(separator: "/")
        guard found.hasPrefix("/"), !parts.contains("."), !parts.contains("..") else { return nil }
        return normalize(found)
    }

    // MARK: - Běžící instance

    struct Instance {
        let app: NSRunningApplication
        let dataPath: String
        let codeConfigDir: String?
        var pid: pid_t { app.processIdentifier }
    }

    struct Scan {
        var instances: [Instance] = []
        /// Instance Clauda, jejichž argumenty nejde přečíst. Dokud existují, nic se nespouští.
        var unreadable: [NSRunningApplication] = []
    }

    static func isClaude(_ app: NSRunningApplication) -> Bool {
        if app.bundleIdentifier == bundleID { return true }
        guard let exe = app.executableURL?.resolvingSymlinksInPath().path, let claude = claudeExecutable else { return false }
        return exe == claude
    }

    static func scan() -> Scan {
        var result = Scan()
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated && isClaude(app) {
            if let snap = snapshot(of: app.processIdentifier), let path = userDataPath(from: snap.arguments) {
                result.instances.append(Instance(app: app,
                                                 dataPath: path,
                                                 codeConfigDir: snap.environment["CLAUDE_CONFIG_DIR"]))
            } else {
                result.unreadable.append(app)
            }
        }
        result.instances.sort { $0.pid < $1.pid }
        return result
    }

    // MARK: - Aktivace a spuštění

    /// Přenese běžící instanci do popředí stejně jako klik na ikonu v Docku:
    /// aktivuje ji a pošle jí událost „reopen“, aby se ukázalo i zavřené nebo skryté okno.
    ///
    /// Instanci, která už běží, nikdy nespouštěj znovu: Claude dvě instance nad stejnou
    /// datovou složkou neblokuje a hrozilo by poškození dat.
    static func bringToFront(_ app: NSRunningApplication) {
        app.unhide()
        app.activate(options: [.activateAllWindows])
        let pid = app.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async { sendReopen(to: pid) }
    }

    static func sendReopen(to pid: pid_t) {
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass),
                                           eventID: AEEventID(kAEReopenApplication),
                                           targetDescriptor: target,
                                           returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        _ = try? event.sendEvent(options: [.noReply], timeout: 3)
    }

    struct LaunchError: LocalizedError {
        var errorDescription: String? { "Aplikace Claude nebyla nalezena (\(ClaudeControl.bundleID))." }
    }

    /// Spustí novou instanci Clauda. `dataPath == nil` znamená výchozí profil (bez parametru).
    /// Volající musí předem ověřit, že instance pro danou složku neběží.
    static func launch(dataPath: String?, codeConfigDir: String?,
                       completion: @escaping (NSRunningApplication?, Error?) -> Void) {
        guard let url = appURL else { completion(nil, LaunchError()); return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        cfg.activates = true
        cfg.addsToRecentItems = false
        if let dataPath, !sameFolder(dataPath, defaultDataPath) {
            cfg.arguments = ["--user-data-dir=\(normalize(dataPath))"]
        }
        if let codeConfigDir {
            cfg.environment = ["CLAUDE_CONFIG_DIR": codeConfigDir]
        }
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { app, error in
            DispatchQueue.main.async { completion(app, error) }
        }
    }
}
