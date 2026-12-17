import AppKit

/// Notification clicks that reach the wrong profile.
///
/// Every profile is the same app for macOS, so a click on a notification goes to any one of the running Claude
/// instances, not necessarily the one that sent it. An instance that gets a click for a Code or Cowork session it
/// doesn't have writes `Session "local_…" not found after session load` to Claude's log right after
/// `focusAppAndNavigate called { hasTarget: true … }`. Claude++ reads the new lines of that log, finds the running
/// profile whose signed-in account has the session and sends only that process the link
/// `claude://code/continue?session=local_…`, which opens the session there.
///
/// Nothing is started, nothing is written: it reads Claude's log and the file names of each profile's session list.
/// If Claude changes the log text or the link, this simply does nothing.
enum NotificationClicks {
    struct Detection: Equatable {
        let time: String          // timestamp of the click in Claude's log
        let sessionID: String     // local_<uuid>
    }

    static let logFolder = Paths.home.appendingPathComponent("Library/Logs/Claude", isDirectory: true)
    static let logFile = logFolder.appendingPathComponent("main.log")

    /// Validates a session id from the log before it goes into a link: `local_` and a UUID in lowercase.
    static func isSessionID(_ id: String) -> Bool {
        guard id.hasPrefix("local_"), id.count == 42 else { return false }
        let uuid = String(id.dropFirst(6))
        return UUID(uuidString: uuid) != nil && uuid == uuid.lowercased()
    }

    /// Finds misrouted clicks in log lines fed one by one.
    struct Parser {
        private var linesSinceClick = Int.max
        private var clickTime = ""
        private var reported: Set<String> = []

        mutating func feed(_ line: Substring) -> Detection? {
            if line.contains("focusAppAndNavigate called { hasTarget: true") {
                linesSinceClick = 0
                clickTime = String(line.prefix(19))
                reported = []
                return nil
            }
            guard linesSinceClick < 15 else { return nil }
            linesSinceClick += 1
            guard line.contains("not found after session load"), let r = line.range(of: "Session \"local_") else { return nil }
            let rest = line[line.index(r.lowerBound, offsetBy: 9)...]
            guard let end = rest.firstIndex(of: "\"") else { return nil }
            let id = String(rest[..<end])
            guard isSessionID(id), !reported.contains(id) else { return nil }
            reported.insert(id)
            return Detection(time: clickTime, sessionID: id)
        }
    }

    /// Running instances whose signed-in account has the session. Only the account folder that changed last counts
    /// (`claude-code-sessions/<account>/<organization>`), so an old copy from another account doesn't.
    static func owners(of sessionID: String, among instances: [ClaudeControl.Instance]) -> [ClaudeControl.Instance] {
        guard isSessionID(sessionID) else { return [] }
        return instances.filter { inst in
            guard let folder = activeAccountFolder(dataPath: inst.dataPath) else { return false }
            return isRegularFile(folder.appendingPathComponent(sessionID + ".json"))
        }
    }

    static func activeAccountFolder(dataPath: String) -> URL? {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: dataPath, isDirectory: true).appendingPathComponent("claude-code-sessions", isDirectory: true)
        var best: (folder: URL, changed: Date)?
        for account in subfolders(root, fm) {
            for org in subfolders(account, fm) {
                let files = (try? fm.contentsOfDirectory(at: org, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
                let newest = files.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
                if let newest, newest > (best?.changed ?? .distantPast) { best = (org, newest) }
            }
        }
        return best?.folder
    }

    private static func subfolders(_ url: URL, _ fm: FileManager) -> [URL] {
        ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []).filter { u in
            var st = stat()
            return lstat(u.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
        }
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG
    }

    static func link(for sessionID: String) -> String { "claude://code/continue?session=\(sessionID)" }

    /// All misrouted clicks in the given log files (oldest file first).
    static func scan(files: [URL]) -> [Detection] {
        var parser = Parser()
        var found: [Detection] = []
        for file in files {
            guard let data = SafeFile.read(file, max: 64 << 20) else { continue }
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false) {
                if let d = parser.feed(line) { found.append(d) }
            }
        }
        return found
    }

    /// Claude's logs from the oldest (main4.log) to the current one (main.log).
    static func allLogFiles() -> [URL] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: logFolder.path)) ?? [])
            .filter { $0.hasPrefix("main") && $0.hasSuffix(".log") }
        func rank(_ n: String) -> Int { Int(n.dropFirst(4).dropLast(4)) ?? 0 }
        return names.sorted { rank($0) > rank($1) }.map { logFolder.appendingPathComponent($0) }
    }
}

/// Reads the lines Claude adds to its log (also across log rotation), without following links.
struct LogFollower {
    let url: URL
    private var offset: UInt64 = 0
    private var inode: UInt64 = 0
    private var partial = Data()

    /// Starts at the end of the current file: only clicks from now on count.
    init(url: URL, fromEnd: Bool = true) {
        self.url = url
        var st = stat()
        if fromEnd, lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG {
            inode = UInt64(st.st_ino)
            offset = UInt64(st.st_size)
        }
    }

    mutating func newLines() -> [Substring] {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return [] }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return [] }
        if UInt64(st.st_ino) != inode || UInt64(st.st_size) < offset {
            // Claude rotated the log (main.log → main1.log, a new main.log): read the new file from the start
            inode = UInt64(st.st_ino)
            offset = 0
            partial = Data()
        }
        guard UInt64(st.st_size) > offset else { return [] }
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.read(upToCount: 1 << 20), !data.isEmpty else { return [] }
        offset += UInt64(data.count)
        partial.append(data)
        guard let lastNewline = partial.lastIndex(of: 0x0A) else {
            if partial.count > 1 << 20 { partial = Data() }       // no line end in a megabyte: not a log line
            return []
        }
        let complete = partial[partial.startIndex...lastNewline]
        partial = Data(partial[partial.index(after: lastNewline)...])
        return String(decoding: complete, as: UTF8.self).split(separator: "\n")
    }
}

/// In the running app: checks Claude's log every second and sends a misrouted click to the profile that has the session.
@MainActor
final class NotificationClickRouter {
    static let shared = NotificationClickRouter()
    private var follower = LogFollower(url: NotificationClicks.logFile)
    private var parser = NotificationClicks.Parser()
    private var timer: Timer?
    private var recent: [String: Date] = [:]

    func start() {
        guard timer == nil else { return }
        follower = LogFollower(url: NotificationClicks.logFile)
        log.notice("Watching Claude's log for notification clicks that reach the wrong profile")
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in NotificationClickRouter.shared.poll() }
        }
    }

    private func poll() {
        for line in follower.newLines() {
            if let d = parser.feed(line) { route(d) }
        }
    }

    private func route(_ d: NotificationClicks.Detection) {
        let store = ProfileStore.shared
        guard !store.isUpdating, !store.isRelaunchingAfterUpdate else { return }
        recent = recent.filter { Date().timeIntervalSince($0.value) < 30 }
        guard recent[d.sessionID] == nil else { return }      // the same click is logged more than once
        store.refresh()
        let owners = NotificationClicks.owners(of: d.sessionID, among: store.instances)
        guard owners.count == 1, let owner = owners.first else {
            log.notice("Notification click for a session no single running profile has (\(owners.count) found); leaving it")
            return
        }
        recent[d.sessionID] = Date()
        log.notice("Notification click reached another profile; opening the session in \(store.label(forDataPath: owner.dataPath), privacy: .public) (pid \(owner.pid))")
        ClaudeControl.open(link: NotificationClicks.link(for: d.sessionID), in: owner.app)
    }
}
