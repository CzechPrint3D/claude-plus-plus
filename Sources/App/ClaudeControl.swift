import AppKit
import CoreServices

/// Finding, activating and launching Claude Desktop instances.
///
/// Claude.app is never modified: each instance is the original Claude launched via
/// LaunchServices with the `--user-data-dir` argument (the default profile without it).
enum ClaudeControl {
    static let bundleID = "com.anthropic.claudefordesktop"

    static var home: String { FileManager.default.homeDirectoryForCurrentUser.path }

    /// The default Claude's data folder. Claude++ never modifies it.
    static var defaultDataPath: String { normalize(home + "/Library/Application Support/Claude") }

    static var appURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    private static var claudeExecutable: String? {
        guard let url = appURL, let exe = Bundle(url: url)?.executableURL else { return nil }
        return exe.resolvingSymlinksInPath().path
    }

    // MARK: - Paths and folder identity

    /// Normalized absolute path (no "..", no trailing slash). Doesn't expand "~".
    static func normalize(_ path: String) -> String {
        var p = URL(fileURLWithPath: path).standardizedFileURL.path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    /// For comparing paths that don't exist yet: ignoring case and Unicode normalization form (APFS).
    static func folded(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping.lowercased()
    }

    struct FolderID: Hashable {
        let device: UInt64
        let inode: UInt64
    }

    /// Folder identity (device + inode) after resolving symbolic links; `nil` when it doesn't exist.
    static func identity(of path: String) -> FolderID? {
        var st = stat()
        guard stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
        return FolderID(device: UInt64(st.st_dev), inode: UInt64(UInt(bitPattern: Int(st.st_ino))))
    }

    static func isSymlink(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
    }

    /// Is it the same folder? By identity; when one of them doesn't exist yet, by path.
    static func sameFolder(_ a: String, _ b: String) -> Bool {
        if let ia = identity(of: a), let ib = identity(of: b) { return ia == ib }
        return folded(normalize(a)) == folded(normalize(b))
    }

    // MARK: - Arguments and environment of a running process

    struct ProcessSnapshot {
        let arguments: [String]
        /// `CLAUDE_CONFIG_DIR` of the process.
        let codeConfigDir: String?
    }

    /// Reads argv and `CLAUDE_CONFIG_DIR` of a process owned by the same user (sysctl KERN_PROCARGS2). The system returns the
    /// whole environment, which can hold secrets: the other variables are skipped without being copied anywhere.
    static func snapshot(of pid: pid_t) -> ProcessSnapshot? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }

        let argc = Int(buffer.withUnsafeBytes { $0.load(as: Int32.self) })
        guard argc > 0 else { return nil }
        var i = MemoryLayout<Int32>.size
        while i < size && buffer[i] != 0 { i += 1 }   // path to the executable
        while i < size && buffer[i] == 0 { i += 1 }   // padding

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
        var codeConfigDir: String?
        let wanted = Array("CLAUDE_CONFIG_DIR=".utf8)
        while i < size && buffer[i] != 0 {
            if i + wanted.count <= size, buffer[i..<(i + wanted.count)].elementsEqual(wanted) {
                codeConfigDir = String(nextString().dropFirst(wanted.count))
            } else {
                while i < size && buffer[i] != 0 { i += 1 }
                i += 1
            }
        }
        return ProcessSnapshot(arguments: args, codeConfigDir: codeConfigDir)
    }

    /// Data folder from the arguments, the same way Chromium does it: both `--user-data-dir=` and `-user-data-dir=`,
    /// the last occurrence wins, nothing after `--`. Chromium doesn't accept the form with a space. No argument = default profile.
    /// `nil` = the path can't be determined safely (relative or with "."/".."); such an instance is treated as unidentified.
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

    // MARK: - Is the process still there?

    /// Start time of a process in microseconds; `nil` when it doesn't exist (any more) or can't be read.
    static func startTime(of pid: pid_t) -> UInt64? {
        guard case .running(let start) = life(of: pid) else { return nil }
        return start
    }

    private enum Life { case running(UInt64), gone, unknown }

    private static func life(of pid: pid_t) -> Life {
        guard pid > 1 else { return .unknown }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        errno = 0
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return errno == ESRCH ? .gone : .unknown }
        return info.pbi_status == UInt32(SZOMB) ? .gone : .running(info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec)
    }

    /// Has the process ended? Asks about the process itself: macOS 27 reports an app as running (`isTerminated` is false and
    /// no termination notification comes) as long as anything started from it still runs, e.g. a server started in a Claude
    /// chat. With `startedAt`, a new process that got the same number counts as ended. When in doubt, false.
    static func hasExited(_ pid: pid_t, startedAt: UInt64? = nil) -> Bool {
        switch life(of: pid) {
        case .gone: return true
        case .unknown: return false
        case .running(let start): return startedAt != nil && start != startedAt
        }
    }

    // MARK: - Running instances

    struct Instance {
        let app: NSRunningApplication
        let dataPath: String
        let codeConfigDir: String?
        let pid: pid_t
        let startedAt: UInt64?

        init(app: NSRunningApplication, dataPath: String, codeConfigDir: String?) {
            self.app = app
            self.dataPath = dataPath
            self.codeConfigDir = codeConfigDir
            pid = app.processIdentifier
            startedAt = ClaudeControl.startTime(of: pid)
        }

        var hasExited: Bool { ClaudeControl.hasExited(pid, startedAt: startedAt) }

        /// Ends the process at once, whatever it is doing. `forceTerminate()` isn't enough: on macOS 27 it only sends SIGTERM,
        /// which a stuck app can ignore. Only for this very process (same number and start time), never after it ended.
        func kill() {
            guard pid > 1, let startedAt, ClaudeControl.startTime(of: pid) == startedAt else { return }
            Darwin.kill(pid, SIGKILL)
        }
    }

    struct Scan {
        var instances: [Instance] = []
        /// Claude instances whose arguments can't be read. While any exist, nothing is launched.
        var unreadable: [NSRunningApplication] = []
    }

    static func isClaude(_ app: NSRunningApplication) -> Bool {
        if app.bundleIdentifier == bundleID { return true }
        guard let exe = app.executableURL?.resolvingSymlinksInPath().path, let claude = claudeExecutable else { return false }
        return exe == claude
    }

    static func scan() -> Scan {
        var result = Scan()
        for app in NSWorkspace.shared.runningApplications
        where !app.isTerminated && isClaude(app) && !hasExited(app.processIdentifier) {
            if let snap = snapshot(of: app.processIdentifier), let path = userDataPath(from: snap.arguments) {
                result.instances.append(Instance(app: app,
                                                 dataPath: path,
                                                 codeConfigDir: snap.codeConfigDir))
            } else {
                result.unreadable.append(app)
            }
        }
        result.instances.sort { $0.pid < $1.pid }
        return result
    }

    // MARK: - Activation and launch

    /// Brings a running instance to the front just like clicking its Dock icon:
    /// activates it and sends it a "reopen" event so that even a closed or hidden window appears.
    ///
    /// Never launch an instance that's already running again: Claude doesn't prevent two instances on the same
    /// data folder, and data could get corrupted.
    static func bringToFront(_ app: NSRunningApplication) {
        app.unhide()
        app.activate(options: [.activateAllWindows])
        let pid = app.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async { sendReopen(to: pid) }
    }

    /// Sends a claude:// link to this one process only (an Apple event to its pid, not through macOS's link handling,
    /// which would pick any of the running instances) and brings it to front.
    static func open(link: String, in app: NSRunningApplication) {
        guard link.hasPrefix("claude://"), isClaude(app), !app.isTerminated, !hasExited(app.processIdentifier) else { return }
        let pid = app.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async {
            let event = NSAppleEventDescriptor(eventClass: AEEventClass(kInternetEventClass), eventID: AEEventID(kAEGetURL),
                                               targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                                               returnID: AEReturnID(kAutoGenerateReturnID),
                                               transactionID: AETransactionID(kAnyTransactionID))
            event.setParam(NSAppleEventDescriptor(string: link), forKeyword: AEKeyword(keyDirectObject))
            _ = try? event.sendEvent(options: [.noReply], timeout: 3)
            DispatchQueue.main.async { app.activate() }
        }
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
        var errorDescription: String? { String(localized: "The Claude app wasn't found (\(ClaudeControl.bundleID)).") }
    }

    /// Launches a new Claude instance. `dataPath == nil` means the default profile (no argument).
    /// The caller must check beforehand that no instance is running for that folder.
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
