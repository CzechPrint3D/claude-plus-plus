import AppKit

/// Which Claude Code chats are working and which wait for the user, from the lines Claude adds to its log.
///
/// A question or a permission request is logged as `Emitted tool permission request <id> … in session local_…` and its
/// answer as `Received permission response for <id>`; a request also ends when the chat gets another message or stops. Work
/// starts with `Sending message to session` and ends with the end of the cycle. Claude++ keeps only the session ids and
/// times, never what a chat says. If Claude changes the texts, the menu simply doesn't show this.
struct ChatActivityParser {
    struct Waiting: Equatable { let sessionID: String; let since: Date }
    private(set) var waiting: [String: Waiting] = [:]        // by request id
    private(set) var working: [String: Date] = [:]           // by session id

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    /// Whether the line can be about a chat's turn: a plain byte search, so that a 10 MB log is read in a moment.
    private static func isInteresting(_ line: Substring) -> Bool {
        let markers: [StaticString] = ["permission re", "respondToToolPermission", "Sending message to s", "ycle", "Query completed",
                                       "Stopping session", "iterator completed"]
        return line.utf8.withContiguousStorageIfAvailable { bytes in
            markers.contains { memmem(bytes.baseAddress, bytes.count, $0.utf8Start, $0.utf8CodeUnitCount) != nil }
        } ?? true
    }

    /// `2026-12-21 21:00:00 [info] message` → the time and the message. Only the start of Claude's own message counts, never a
    /// text quoted somewhere in a line.
    private static func parts(_ line: Substring) -> (at: Date, message: Substring)? {
        let head = line.prefix(30)
        guard let end = head.range(of: "] "), let at = formatter.date(from: String(line.prefix(19))) else { return nil }
        return (at, line[end.upperBound...])
    }

    /// The session id right after `prefix`, and the rest of the message.
    private static func session(after prefix: String, in message: Substring) -> String? {
        guard message.hasPrefix(prefix) else { return nil }
        let id = String(message.dropFirst(prefix.count).prefix(42))
        return NotificationClicks.isSessionID(id) ? id : nil
    }

    private static func uuid(after prefix: String, in message: Substring) -> String? {
        guard message.hasPrefix(prefix) else { return nil }
        let id = String(message.dropFirst(prefix.count).prefix(36))
        return UUID(uuidString: id) == nil ? nil : id
    }

    /// Returns true when the line changed anything.
    mutating func feed(_ line: Substring) -> Bool {
        guard Self.isInteresting(line), let (at, message) = Self.parts(line) else { return false }
        let request = "Emitted tool permission request "
        if let id = Self.uuid(after: request, in: message) {
            guard let r = message.range(of: " in session ", options: .backwards),
                  let s = Self.session(after: " in session ", in: message[r.lowerBound...]) else { return false }
            waiting[id] = Waiting(sessionID: s, since: at)
            return true
        }
        if let id = Self.uuid(after: "Received permission response for ", in: message)
            ?? Self.uuid(after: "LocalSessions.respondToToolPermission: requestId=", in: message) {
            return waiting.removeValue(forKey: id) != nil
        }
        if let s = Self.session(after: "Sending message to session ", in: message) {
            waiting = waiting.filter { $0.value.sessionID != s }
            working[s] = at
            return true
        }
        guard let s = Self.endedSession(message) else { return false }
        let before = (waiting.count, working.count)
        waiting = waiting.filter { $0.value.sessionID != s }
        working[s] = nil
        return before != (waiting.count, working.count)
    }

    /// The chat whose turn or process ended.
    private static func endedSession(_ message: Substring) -> String? {
        if message.hasPrefix("[CCD CycleHealth] ") {
            guard let r = message.range(of: "local_") else { return nil }
            return session(after: "", in: message[r.lowerBound...])
        }
        if message.hasSuffix("query iterator completed") { return session(after: "Session ", in: message) }
        return session(after: "[Stop hook] Query completed for session ", in: message) ?? session(after: "Stopping session ", in: message)
    }
}

/// In the running app: follows Claude's log in the background and tells which profile a chat belongs to.
@MainActor
final class ChatActivity: ObservableObject {
    static let shared = ChatActivity()

    struct State: Equatable {
        var waiting: [String] = []            // session ids, the longest waiting first
        var isWorking = false
    }

    /// By the PID of the Claude instance.
    @Published private(set) var states: [pid_t: State] = [:]
    private var timer: Timer?
    private let queue = DispatchQueue(label: "local.ClaudePlusPlus.chat-activity", qos: .utility)
    private var owners: [String: pid_t] = [:]
    /// Sessions no running profile has (looked up again after a while: Claude saves a new session with a delay).
    private var unowned: [String: Date] = [:]
    private var ownersFor: Set<pid_t> = []
    private var latest = ChatActivityParser()

    /// The parser and the follower live only on `queue`.
    private final class Reader: @unchecked Sendable {
        var parser = ChatActivityParser()
        var follower: LogFollower
        /// - Parameter since: when the oldest running Claude started; files nobody wrote to since then are of no interest.
        init(since: Date) { follower = LogFollower(urls: NotificationClicks.logFiles, fromEnd: false, since: since) }
        /// Reads everything new; nil = nothing changed.
        func read() -> ChatActivityParser? {
            var changed = false
            while true {
                let chunks = follower.newLines()
                if chunks.isEmpty { break }
                for l in chunks.lazy.flatMap(\.lines) where parser.feed(l) { changed = true }
            }
            return changed ? parser : nil
        }
    }
    private var reader: Reader?

    func start() {
        guard timer == nil else { return }
        reader = Reader(since: ProfileStore.shared.instances.compactMap(\.app.launchDate).min() ?? Date())
        let t = Timer(timeInterval: 2, repeats: true) { _ in Task { @MainActor in ChatActivity.shared.poll() } }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)           // also while the menu is open
        timer = t
        poll()
    }

    private func poll() {
        queue.async { [reader] in
            let new = reader?.read()
            Task { @MainActor in
                if let new { ChatActivity.shared.latest = new }
                ChatActivity.shared.update()
            }
        }
    }

    /// Waiting counts from the fifth second (a question answered right away isn't worth showing), work at most half a day
    /// without an end in the log, and nothing from before the instance started.
    private func update(now: Date = Date()) {
        let instances = ProfileStore.shared.instances
        let pids = Set(instances.map(\.pid))
        if pids != ownersFor { owners = [:]; unowned = [:]; ownersFor = pids }
        var next: [pid_t: State] = [:]
        func owner(_ session: String) -> pid_t? {
            if let known = owners[session] { return known }
            if let tried = unowned[session], now.timeIntervalSince(tried) < 20 { return nil }
            let found = NotificationClicks.owners(of: session, among: instances)
            guard found.count == 1, let inst = found.first else { unowned[session] = now; return nil }
            unowned[session] = nil
            owners[session] = inst.pid
            return inst.pid
        }
        func startedBefore(_ pid: pid_t, _ date: Date) -> Bool {
            guard let start = instances.first(where: { $0.pid == pid })?.app.launchDate else { return true }
            return start.addingTimeInterval(-2) <= date
        }
        for w in latest.waiting.values.sorted(by: { $0.since < $1.since }) where now.timeIntervalSince(w.since) >= 5 {
            guard let pid = owner(w.sessionID), startedBefore(pid, w.since) else { continue }
            if next[pid]?.waiting.contains(w.sessionID) != true { next[pid, default: State()].waiting.append(w.sessionID) }
        }
        for (s, since) in latest.working where now.timeIntervalSince(since) < 12 * 3600 {
            guard let pid = owner(s), startedBefore(pid, since) else { continue }
            next[pid, default: State()].isWorking = true
        }
        if next != states { states = next }
    }
}
