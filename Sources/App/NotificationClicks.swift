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
    /// The files Claude's instances write to, the oldest first (Claude keeps four older ones).
    static let logFiles = ["main4.log", "main3.log", "main2.log", "main1.log", "main.log"].map { logFolder.appendingPathComponent($0) }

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

/// Reads the lines Claude adds to its log, without following links.
///
/// All profiles write to the same log. When it reaches 10 MB, the instance that notices it renames it (main.log → main1.log,
/// main1.log → main2.log…) and starts a new main.log. The other instances keep writing to the file they have open, now under
/// its new name, for hours or days (21 Dec 2026: a click was missed because only main.log was read). So all the files are
/// followed, and a file is recognized by its inode, whatever its name is at the moment.
struct LogFollower {
    /// New lines of one file. Lines of one instance are always in one file, in order.
    struct Chunk {
        let file: UInt64
        let lines: [Substring]
    }

    private struct Position {
        var offset: UInt64
        var partial = Data()
    }

    /// The oldest first, the file Claude starts new last.
    let urls: [URL]
    private let fromEnd: Bool
    /// By inode. Kept also for files that are gone: it is a few numbers, and a file must never be read twice.
    private var positions: [UInt64: Position] = [:]

    /// - Parameters:
    ///   - fromEnd: only lines from now on count.
    ///   - since: with `fromEnd: false`, files nobody has written to since then are skipped.
    init(urls: [URL], fromEnd: Bool = true, since: Date? = nil) {
        self.urls = urls
        self.fromEnd = fromEnd
        for url in urls {
            guard let file = Self.identity(url) else { continue }
            if fromEnd || since.map({ file.changed < $0 }) ?? false { positions[file.inode] = Position(offset: file.size) }
        }
    }

    private static func identity(_ url: URL) -> (inode: UInt64, size: UInt64, changed: Date)? {
        var st = stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        return (UInt64(st.st_ino), UInt64(st.st_size), Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)))
    }

    mutating func newLines() -> [Chunk] {
        var chunks: [Chunk] = []
        for url in urls {
            // the usual case: nothing new, the file isn't even opened
            guard let file = Self.identity(url), positions[file.inode]?.offset != file.size else { continue }
            let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { continue }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var st = stat()
            guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            let inode = UInt64(st.st_ino), size = UInt64(st.st_size)          // the file may have been renamed in between
            // an unknown file (or one that got shorter) is a new main.log and is read whole; under another name it is old
            let start = url == urls.last || !fromEnd ? 0 : size
            var position = positions[inode].flatMap { $0.offset <= size ? $0 : nil } ?? Position(offset: start)
            defer { positions[inode] = position }
            guard size > position.offset else { continue }
            try? handle.seek(toOffset: position.offset)
            guard let data = try? handle.read(upToCount: 1 << 20), !data.isEmpty else { continue }
            position.offset += UInt64(data.count)
            position.partial.append(data)
            guard let lastNewline = position.partial.lastIndex(of: 0x0A) else {
                if position.partial.count > 1 << 20 { position.partial = Data() }       // no line end in a megabyte: not a log line
                continue
            }
            let complete = position.partial[position.partial.startIndex...lastNewline]
            position.partial = Data(position.partial[position.partial.index(after: lastNewline)...])
            chunks.append(Chunk(file: inode, lines: String(decoding: complete, as: UTF8.self).split(separator: "\n")))
        }
        return chunks
    }
}

/// The sessions Claude showed, from the `setFocusedSession` lines of its log, and what they were before the last click.
struct FocusHistory: Equatable {
    /// Each once, the last shown at the end.
    private(set) var sessions: [String] = []
    private(set) var beforeClick: [String] = []

    mutating func feed(_ line: Substring) {
        if line.contains("focusAppAndNavigate called { hasTarget: true") { beforeClick = sessions }
        guard let id = Self.focused(in: line) else { return }
        sessions.removeAll { $0 == id }
        sessions.append(id)
        if sessions.count > 300 { sessions.removeFirst() }
    }

    static func focused(in line: Substring) -> String? {
        guard let r = line.range(of: "setFocusedSession: sessionId=local_") else { return nil }
        let id = String(line[line.index(r.lowerBound, offsetBy: 29)...].prefix(42))
        return NotificationClicks.isSessionID(id) ? id : nil
    }

    /// Adds what was shown before this history began.
    mutating func prepend(_ older: FocusHistory) {
        sessions = older.sessions.filter { !sessions.contains($0) } + sessions
        beforeClick = older.sessions.filter { !beforeClick.contains($0) } + beforeClick
    }

    /// What Claude's logs say since `start` (when the oldest running Claude started).
    static func read(files: [URL], since start: Date) -> FocusHistory {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let first = formatter.string(from: start)
        var history = FocusHistory()
        for url in files {
            var st = stat()
            guard lstat(url.path, &st) == 0, Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)) >= start,
                  let data = SafeFile.read(url, max: 24 << 20, tail: true) else { continue }
            let marker: StaticString = "setFocusedSession: sessionId=local_"
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                let interesting = line.utf8.withContiguousStorageIfAvailable {
                    memmem($0.baseAddress, $0.count, marker.utf8Start, marker.utf8CodeUnitCount) != nil } ?? true
                if interesting, line.prefix(19) >= first { history.feed(line) }
            }
        }
        return history
    }
}

/// In the running app: checks Claude's log every second and sends a misrouted click to the profile that has the session.
@MainActor
final class NotificationClickRouter {
    static let shared = NotificationClickRouter()
    /// Called with a message for each step (the command line prints them).
    var report: ((String) -> Void)?
    private var follower = LogFollower(urls: NotificationClicks.logFiles)
    /// One for each file: a click and what follows it are written by the same instance.
    private var parsers: [UInt64: NotificationClicks.Parser] = [:]
    /// A click is acted on only while it is fresh.
    private var maxAge: TimeInterval = 60
    private var timer: Timer?
    private var recent: [String: Date] = [:]
    /// The last profile a session link went to (the front guard leaves that one in front).
    private(set) var lastSent: (pid: pid_t, at: Date)?
    private var history = FocusHistory()
    /// The profile that got a click for a session it doesn't have shows "This session couldn't be found". The next time
    /// that profile comes to front, whenever it is, Claude++ opens the session it showed before the click.
    private var pendingRestore: [pid_t: (sessionID: String, since: Date)] = [:]
    private var activationObserver: NSObjectProtocol?

    /// - Parameter testLog: follow this file instead of Claude's logs, whatever the times in it are.
    func start(testLog: URL? = nil) {
        guard timer == nil else { return }
        follower = LogFollower(urls: testLog.map { [$0] } ?? NotificationClicks.logFiles)
        if testLog != nil {
            maxAge = .infinity
        } else {
            // what the profiles show now was opened before Claude++ started (after an update of Claude++, for example)
            let start = ProfileStore.shared.instances.compactMap(\.app.launchDate).min() ?? Date()
            DispatchQueue.global(qos: .utility).async {
                let older = FocusHistory.read(files: NotificationClicks.logFiles, since: start)
                DispatchQueue.main.async { MainActor.assumeIsolated { NotificationClickRouter.shared.history.prepend(older) } }
            }
        }
        log.notice("Watching Claude's log for notification clicks that reach the wrong profile")
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor in NotificationClickRouter.shared.activated(app) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in NotificationClickRouter.shared.poll() }
        }
    }

    private func poll() {
        for chunk in follower.newLines() {
            var parser = parsers[chunk.file] ?? NotificationClicks.Parser()
            for line in chunk.lines { read(line, &parser) }
            parsers[chunk.file] = parser
        }
    }

    private func read(_ line: Substring, _ parser: inout NotificationClicks.Parser) {
        history.feed(line)
        if let d = parser.feed(line) { route(d) }
    }

    private static let logTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private func route(_ d: NotificationClicks.Detection) {
        let store = ProfileStore.shared
        guard !store.isUpdating, !store.isRelaunchingAfterUpdate else { return }
        guard let at = Self.logTime.date(from: d.time), Date().timeIntervalSince(at) < maxAge else { return }
        recent = recent.filter { Date().timeIntervalSince($0.value) < 30 }
        guard recent[d.sessionID] == nil else { return }      // the same click is logged more than once
        store.refresh()
        let owners = NotificationClicks.owners(of: d.sessionID, among: store.instances)
        guard owners.count == 1, let owner = owners.first else {
            log.notice("Notification click for a session no single running profile has (\(owners.count) found); leaving it")
            report?("\(d.sessionID.prefix(14))…: \(owners.count) running profiles have it, leaving it")
            return
        }
        recent[d.sessionID] = Date()
        lastSent = (owner.pid, Date())
        pendingRestore[owner.pid] = nil                       // this click decides what that profile shows
        let ownerName = store.label(forDataPath: owner.dataPath)
        log.notice("Notification click reached another profile; opening the session in \(ownerName, privacy: .private(mask: .hash)) (pid \(owner.pid))")
        report?("\(d.sessionID.prefix(14))… belongs to \"\(ownerName)\": sent the session link to pid \(owner.pid)")
        ClaudeControl.open(link: NotificationClicks.link(for: d.sessionID), in: owner.app)
        rememberRestore(clicked: d.sessionID, owner: owner, among: store.instances)
    }

    /// Remembers what the profile that got the click showed before it. macOS says which one that is; where its log can't be
    /// read, it is the other one whose session was focused last before the click.
    private func rememberRestore(clicked: String, owner: ClaudeControl.Instance, among instances: [ClaudeControl.Instance]) {
        var others = instances.filter { $0.pid != owner.pid }
        if let click = NotificationFrontGuard.shared.lastClick, Date().timeIntervalSince(click.at) < 5,
           let receiver = others.first(where: { $0.pid == click.pid }) { others = [receiver] }
        guard let (receiver, id) = Self.shownBefore(clicked: clicked, history: history, among: others) else {
            log.notice("Not known what the profile that got the click showed before it")
            return
        }
        pendingRestore[receiver.pid] = (id, Date())
        report?("will reopen \(id.prefix(14))… in pid \(receiver.pid) when it comes to front")
    }

    static func shownBefore(clicked: String, history: FocusHistory,
                            among others: [ClaudeControl.Instance]) -> (receiver: ClaudeControl.Instance, sessionID: String)? {
        for id in history.beforeClick.reversed() where id != clicked {
            let holders = NotificationClicks.owners(of: id, among: others)
            if holders.count == 1 { return (holders[0], id) }
        }
        return nil
    }

    private func activated(_ app: NSRunningApplication?) {
        pendingRestore = pendingRestore.filter { !ClaudeControl.hasExited($0.key) }
        guard let app, pendingRestore[app.processIdentifier] != nil else { return }
        // a new notification click brings the profile to front too, and macOS reports it a moment later
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { MainActor.assumeIsolated { self.restore(app) } }
    }

    private func restore(_ app: NSRunningApplication) {
        guard let pending = pendingRestore[app.processIdentifier], !ClaudeControl.hasExited(app.processIdentifier),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return }
        pendingRestore[app.processIdentifier] = nil
        // a click newer than the misrouted one decides what the profile shows
        if let click = NotificationFrontGuard.shared.lastClick, click.pid == app.processIdentifier, click.at > pending.since { return }
        let store = ProfileStore.shared
        let name = store.instances.first { $0.pid == app.processIdentifier }.map { store.label(forDataPath: $0.dataPath) } ?? "pid \(app.processIdentifier)"
        log.notice("Reopening the session \(name, privacy: .private(mask: .hash)) showed before a misrouted notification click")
        report?("pid \(app.processIdentifier) came to front: reopened \(pending.sessionID.prefix(14))…")
        ClaudeControl.open(link: NotificationClicks.link(for: pending.sessionID), in: app)
    }
}

/// The other half of a notification click: macOS delivers the click to one Claude process, then brings "Claude" to front
/// by its path (`usernoted`: "Bringing app … front for response with URL: file:///Applications/Claude.app/"), and that can
/// pick another instance, whose window then covers the right one. Claude++ reads `usernoted`'s line naming the process that
/// got the click ("Notifying UserNotifications client com.anthropic.claudefordesktop:<pid> about response") and, if another
/// Claude instance comes to front within two seconds, brings the right one back – once per click.
///
/// It reads only those lines (`log stream` with a predicate). Without an administrator account `log stream` doesn't run and
/// this simply does nothing.
@MainActor
final class NotificationFrontGuard {
    static let shared = NotificationFrontGuard()
    static let predicate = "process == \"usernoted\" AND eventMessage BEGINSWITH \"Notifying UserNotifications client \(ClaudeControl.bundleID):\""
    /// Called with a message for each step (the command line prints them).
    var report: ((String) -> Void)?
    private var stream: Process?
    private var aliveSignal: Pipe?
    private var buffer = Data()
    private var click: (pid: pid_t, until: Date, handled: Bool)?
    /// The process the last notification click was delivered to.
    private(set) var lastClick: (pid: pid_t, at: Date)?
    private var observer: NSObjectProtocol?
    private var restarts = 0
    private var stopping = false
    private var startedAt = Date()

    func start() {
        guard stream == nil else { return }
        // `log stream` would otherwise outlive Claude++ until its next line
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NotificationFrontGuard.shared.stop() }
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor in NotificationFrontGuard.shared.activated(app) }
        }
        launch()
    }

    /// `log stream` runs under a small shell that ends it as soon as Claude++ is gone, also after a crash or `kill -9`,
    /// when Claude++ itself can't stop it.
    ///
    /// Claude++ holds the other end of the shell's standard input and never writes to it. When Claude++ is gone, however it
    /// ended, the system closes that end, `read` returns and the shell ends `log stream`. Nothing runs or wakes up in between.
    static let watchdog = """
        exec 3<&0
        /usr/bin/log stream --style compact --predicate "$1" </dev/null 3<&- & c=$!
        ( read -r _ <&3; kill "$c" ) >/dev/null 2>&1 & r=$!
        trap 'kill "$c" "$r" 2>/dev/null; exit 0' TERM INT HUP
        wait "$c"
        kill "$r" 2>/dev/null
        exit 0
        """

    private func launch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", Self.watchdog, "sh", Self.predicate]
        let alive = Pipe()
        p.standardInput = alive
        p.qualityOfService = .utility
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            Task { @MainActor in NotificationFrontGuard.shared.consume(data) }
        }
        p.terminationHandler = { _ in
            Task { @MainActor in NotificationFrontGuard.shared.streamEnded() }
        }
        do {
            try p.run()
            stream = p
            aliveSignal = alive               // must stay open as long as the shell should run
            startedAt = Date()
            log.notice("Watching notification clicks so the profile that gets one stays in front")
        } catch {
            log.error("Can't read notification clicks: \(error.localizedDescription, privacy: .public)")
        }
    }

    func stop() {
        stopping = true
        stream?.terminate()
        stream = nil
        aliveSignal = nil
    }

    private func streamEnded() {
        stream = nil
        guard !stopping else { return }
        if Date().timeIntervalSince(startedAt) > 600 { restarts = 0 }   // count only endings in quick succession
        restarts += 1
        guard restarts <= 5 else {
            log.error("Stopped watching notification clicks (log stream keeps ending; an account without administrator rights?)")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { MainActor.assumeIsolated { NotificationFrontGuard.shared.launch() } }
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        if buffer.count > 1 << 20 { buffer = Data() }
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer = Data(buffer[buffer.index(after: newline)...])
            if let pid = Self.clickedPID(in: line) { clicked(pid) }
        }
    }

    /// The process `usernoted` delivered a click to, from its log line.
    nonisolated static func clickedPID(in line: String) -> pid_t? {
        let marker = "Notifying UserNotifications client \(ClaudeControl.bundleID):"
        guard let r = line.range(of: marker), line.contains("about response") else { return nil }
        let digits = line[r.upperBound...].prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count < 8 else { return nil }
        return pid_t(digits)
    }

    private func clicked(_ pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid), ClaudeControl.isClaude(app) else { return }
        click = (pid, Date().addingTimeInterval(2), false)
        lastClick = (pid, Date())
        report?("notification click delivered to pid \(pid)")
        // macOS brings an instance to front a few milliseconds later; check after it, and again on each activation
        for delay in [0.3, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated { NotificationFrontGuard.shared.activated(NSWorkspace.shared.frontmostApplication) }
            }
        }
    }

    private func activated(_ front: NSRunningApplication?) {
        guard let c = click, !c.handled, Date() < c.until, let front, ClaudeControl.isClaude(front),
              front.processIdentifier != c.pid else { return }
        // a session link Claude++ just sent (a click that reached a profile without the session) decides the front itself
        if let sent = NotificationClickRouter.shared.lastSent, sent.pid == front.processIdentifier,
           Date().timeIntervalSince(sent.at) < 3 { return }
        guard let right = NSRunningApplication(processIdentifier: c.pid), !ClaudeControl.hasExited(c.pid) else { return }
        click?.handled = true
        let store = ProfileStore.shared
        store.refresh()
        let name = store.instances.first { $0.pid == c.pid }.map { store.label(forDataPath: $0.dataPath) } ?? "pid \(c.pid)"
        log.notice("macOS brought another Claude instance to front after a notification click; bringing back \(name, privacy: .private(mask: .hash))")
        report?("pid \(front.processIdentifier) came to front instead; bringing back \(name)")
        ClaudeControl.bringToFront(right)
    }
}
