import AppKit

/// A downloaded Claude update waiting to be installed.
struct PendingUpdate: Equatable {
    /// The version that will be installed.
    let version: String
    /// The version currently in /Applications.
    let installed: String
    /// The downloaded package is on disk. Claude deletes it at its next update check even while ShipIt keeps waiting;
    /// the update then doesn't install and Claude downloads it again only after it restarts.
    let ready: Bool
}

/// Claude updates (Squirrel.Mac / ShipIt), read-only.
///
/// After downloading an update, Claude starts ShipIt, which waits until ALL Claude.app processes have quit
/// and only then replaces the app. "Relaunch to update", however, quits only one instance, so with several
/// profiles the update isn't applied and the quit profile just starts again. After installing, ShipIt
/// starts Claude without arguments, i.e. only the default profile.
/// Reading files that anyone with the user's rights could forge: regular files only (no links, pipes,
/// devices), the size is checked before reading and at most `max` bytes are read (for `tail`, from the end of the file).
enum SafeFile {
    static func read(_ url: URL, max: Int, tail: Bool = false) -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        let size = Int(st.st_size)
        if !tail, size > max { return nil }
        if tail, size > max { try? handle.seek(toOffset: UInt64(size - max)) }
        return try? handle.read(upToCount: max)
    }

    /// Modification time and size (for caching), without following links.
    static func stamp(_ url: URL) -> String? {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        return "\(st.st_size)-\(st.st_mtimespec.tv_sec)-\(st.st_mtimespec.tv_nsec)"
    }
}

enum ClaudeUpdate {
    static let cacheFolder = Paths.home.appendingPathComponent("Library/Caches/\(ClaudeControl.bundleID).ShipIt", isDirectory: true)
    static let stateFile = Paths.home
        .appendingPathComponent("Library/Caches/\(ClaudeControl.bundleID).ShipIt/ShipItState.plist")
    /// The actual path is …/Claude.app/Contents/Frameworks/Squirrel.framework/Versions/A/Resources/ShipIt.
    private static func isClaudeShipIt(_ path: String) -> Bool {
        path.contains("Claude.app/Contents/Frameworks/Squirrel.framework/") && path.hasSuffix("/Resources/ShipIt")
    }

    /// App version read directly from Info.plist (Bundle caches values and would be wrong after an update).
    static func version(of app: URL) -> String? {
        guard let data = SafeFile.read(app.appendingPathComponent("Contents/Info.plist"), max: 1_000_000),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return plist["CFBundleShortVersionString"] as? String
    }

    static func installedVersion() -> String? {
        ClaudeControl.appURL.flatMap(version(of:))
    }

    /// Running ShipIt processes from Claude's bundle (the bundle may be temporarily moved during installation).
    static func shipItPIDs() -> [pid_t] {
        let needed = proc_listallpids(nil, 0)
        guard needed > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(needed) + 64)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { return [] }
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var result: [pid_t] = []
        for pid in pids.prefix(Int(count)) where pid > 0 {
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
            if isClaudeShipIt(String(cString: path)) { result.append(pid) }
        }
        return result
    }

    /// Will ShipIt start Claude (default profile) itself after installing? Based on its state; unknown = yes (then we wait).
    static func launchesAfterInstall() -> Bool {
        readState()?["launchAfterInstallation"] as? Bool ?? true
    }

    /// ShipIt has really finished: not found even on a second check 3 s later (launchd may restart it).
    static func shipItFinished() async -> Bool {
        guard shipItPIDs().isEmpty else { return false }
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        return shipItPIDs().isEmpty
    }

    /// Pending update: Claude's ShipIt is running and waiting for all instances to quit.
    static func pending() -> PendingUpdate? {
        guard !shipItPIDs().isEmpty,
              let state = readState(),
              state["bundleIdentifier"] as? String == ClaudeControl.bundleID,
              let current = installedVersion() else { return nil }
        // the package is read only from ShipIt's folder (anyone could overwrite the state file)
        let cache = cacheFolder.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        let bundle = (state["updateBundleURL"] as? String).flatMap(URL.init(string:))
            .flatMap { $0.isFileURL && !$0.path.contains("/../")
                && $0.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(cache) ? $0 : nil }
        let bundleVersion = bundle.flatMap(version(of:))
        let new = bundleVersion ?? lastDownloadedVersion() ?? String(localized: "the new version")
        guard new != current else { return nil }
        return PendingUpdate(version: new, installed: current, ready: bundleVersion != nil)
    }

    /// ShipIt's state file is JSON (despite the .plist extension); it's also read as a plist just in case.
    static func readState() -> [String: Any]? {
        guard let data = SafeFile.read(stateFile, max: 1_000_000) else { return nil }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return json }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    /// Times when some instance was quitting for an update ("beforeQuitForUpdate" in Claude's log).
    /// The log is shared by all instances, so it's matched against the process's quit time.
    static func quitForUpdateTimes() -> [Date] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        // an instance can still be writing to a log that was renamed meanwhile (see LogFollower)
        return NotificationClicks.logFiles.suffix(3)
            .compactMap { SafeFile.read($0, max: 1_000_000, tail: true) }
            .flatMap { String(decoding: $0, as: UTF8.self).split(separator: "\n") }
            .filter { $0.contains("beforeQuitForUpdate handler fired") }
            .compactMap { formatter.date(from: String($0.prefix(19))) }
            .sorted()
    }

    /// Did the instance quit because of an update? (log entry at most 60 s before quitting – Claude may still
    /// ask whether to interrupt running work; counts only while the update installer is waiting)
    static func quitForUpdate(at end: Date) -> Bool {
        quitForUpdateTimes().contains { $0 <= end.addingTimeInterval(2) && $0 >= end.addingTimeInterval(-60) }
    }

    /// The last downloaded version according to Claude's log (reads only the end of the file), once the package is gone from disk.
    private static var downloadedCache: (key: String, version: String?)?

    static func lastDownloadedVersion() -> String? {
        // at 10 MB the log is renamed to main1.log (and older ones onward), so the previous file is read too
        let logs = ["main.log", "main1.log"].map { Paths.home.appendingPathComponent("Library/Logs/Claude/\($0)") }
        let key = logs.map { SafeFile.stamp($0) ?? "-" }.joined(separator: "|")
        if let cached = downloadedCache, cached.key == key { return cached.version }
        let version = logs.compactMap { lastDownloadedVersion(in: $0) }.max { $0.time < $1.time }?.version
        downloadedCache = (key, version)
        return version
    }

    private static func lastDownloadedVersion(in log: URL) -> (time: String, version: String)? {
        guard let data = SafeFile.read(log, max: 4_000_000, tail: true) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        let pattern = #"Update downloaded and ready to install \{ releaseName: 'Claude ([0-9][0-9.]*)' \}"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        let line = text[..<range.lowerBound].lastIndex(of: "\n").map { text.index(after: $0) } ?? text.startIndex
        return (String(text[line...].prefix(19)), String(text[range]))
    }
}

/// "Update Claude": quits all instances, waits for the installation and restarts the profiles that were running.
@MainActor
enum UpdateFlow {
    static func start() {
        let store = ProfileStore.shared
        store.refresh()
        store.refreshUpdate()
        guard !store.isUpdating else { return }
        guard let shown = store.pendingUpdate else {
            Alerts.info(String(localized: "No Update Pending"),
                        String(localized: "Claude has no downloaded update waiting to be installed."))
            return
        }
        guard store.unreadableCount == 0 else {
            Alerts.info(String(localized: "Can't Start the Update Now"),
                        String(localized: """
                        A running Claude instance can't be identified, so it might not restart correctly after \
                        the update. Try again in a moment.
                        """),
                        style: .warning)
            return
        }
        var running = store.profiles.filter { store.isRunning($0) }
        let othersShown = store.otherInstances
        let shownPaths = Set(store.instances.map { ClaudeControl.folded($0.dataPath) })
        let nothingRuns = running.isEmpty && othersShown.isEmpty
        let names = (running.map { String(localized: "“\($0.name)”") } + othersShown.map { Paths.tilde($0.dataPath) }).joined(separator: ", ")

        let alert = NSAlert()
        alert.messageText = String(localized: "Update Claude to \(shown.version)?")
        let refetch = shown.ready ? "" : "\n\n" + String(localized: """
            The downloaded update is no longer on disk (Claude deleted it while checking for updates). \
            After the restart, Claude will download it again and Claude++ will offer to finish the update.
            """)
        alert.informativeText = nothingRuns
            ? String(localized: "No profile is running. The update will install right away, then the default profile will start.")
            : String(localized: """
            The update installs once all Claude instances have quit. Claude++ will now quit \
            \(names) just like ⌘Q, wait for the installation (usually under a minute), and then restart them, \
            each with its own data.

            Work in progress in them will be interrupted (running tasks in Code or Cowork). If Claude asks \
            something while quitting, answer it.
            """) + refetch
        alert.addButton(withTitle: String(localized: "Update"))
        Alerts.addCancel(alert)
        guard Alerts.run(alert) == .alertFirstButtonReturn else { return }

        // the state may have changed during the dialog: re-read everything from one fresh snapshot
        store.refresh()
        store.refreshUpdate()
        let sameInstances = Set(store.instances.map { ClaudeControl.folded($0.dataPath) }) == shownPaths
        guard sameInstances, !store.isUpdating, !store.isRelaunchingAfterUpdate, let update = store.pendingUpdate, update.version == shown.version,
              store.unreadableCount == 0 else {
            Alerts.info(String(localized: "Can't Start the Update Now"),
                        String(localized: """
                        Something changed while the dialog was open (a profile started or quit, the update is no \
                        longer pending, or an instance can't be identified). Try again.
                        """), style: .warning)
            return
        }
        running = store.profiles.filter { store.isRunning($0) }
        let others = store.otherInstances
        let front = store.frontProfile
        let instances = store.instances
        // when nothing is running, ShipIt doesn't start Claude after installing; start at least the default profile
        if running.isEmpty && others.isEmpty, let def = store.profiles.first(where: \.isDefault) { running = [def] }
        // instances that quit earlier for the same update (overnight install, Relaunch to update)
        // stay in the list of deferred launches and start once the installer finishes
        store.isUpdating = true
        log.notice("Update flow: quitting \(instances.count) instance(s) for Claude \(update.version, privacy: .public)")
        let progress = makeProgress(update: update, running: running, others: others, instances: instances)
        UpdateProgressWindow.show(progress)
        Task {
            await perform(update: update, instances: instances, running: running, others: others, front: front, progress: progress)
            store.isUpdating = false
            store.refresh()
            store.refreshUpdate()                        // deferred launches, once ShipIt finishes
        }
    }

    /// Rows of the progress window: profiles that will run again, and other instances.
    private static func makeProgress(update: PendingUpdate, running: [Profile], others: [ClaudeControl.Instance],
                                     instances: [ClaudeControl.Instance]) -> UpdateProgress {
        let store = ProfileStore.shared
        let progress = UpdateProgress(from: update.installed, to: update.version)
        for p in running.sorted(by: { $0.isDefault && !$1.isDefault }) {
            progress.add(id: ClaudeControl.folded(p.dataPath), name: p.name, colorHex: store.effectiveColorHex(p),
                         pid: store.instance(for: p)?.pid)
        }
        for inst in others {
            progress.add(id: ClaudeControl.folded(inst.dataPath), name: Paths.tilde(inst.dataPath), colorHex: "#6B7280", pid: inst.pid)
        }
        return progress
    }

    static func itemID(_ inst: ClaudeControl.Instance) -> String { ClaudeControl.folded(inst.dataPath) }

    private static func sleep(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private static func perform(update: PendingUpdate, instances: [ClaudeControl.Instance], running: [Profile],
                                others: [ClaudeControl.Instance], front: Profile?, progress: UpdateProgress) async {
        let store = ProfileStore.shared

        // 1) normal quit of all instances (like ⌘Q). When something is still running in an instance (a Code session,
        //    a terminal), Claude refuses to quit and asks in a window whether to interrupt the work. Claude++ therefore
        //    brings that window forward so the question is visible. Sometimes, though, Claude accepts the quit and never
        //    finishes it; the window marks such a profile and offers to force quit it.
        //    Whether an instance quit is read from its process, not from macOS's list of apps (see ClaudeControl.hasExited).
        progress.set(.quitting, UpdateTexts.quitting())
        for inst in instances { progress.setState(itemID(inst), .quitting) }
        for inst in instances { inst.app.terminate() }
        let start = Date()
        var surfaced: pid_t?
        var forced: [pid_t: Date] = [:]
        while instances.contains(where: { !$0.hasExited }) {
            let waited = Date().timeIntervalSince(start)
            for inst in instances {
                let id = itemID(inst)
                if inst.hasExited {
                    progress.setState(id, .quit)
                } else if progress.forceRequested.contains(id) {
                    if let since = forced[inst.pid] {
                        if Date().timeIntervalSince(since) > 2 { inst.kill() }
                    } else {
                        forced[inst.pid] = Date()
                        log.notice("Update flow: force quitting instance \(inst.pid) on user request")
                        progress.setState(id, .quitting)
                        inst.app.forceTerminate()         // only asks firmly on macOS 27; two seconds later the process is ended
                    }
                } else if waited > 30 {
                    progress.setState(id, .stuck)
                }
            }
            let stuck = instances.filter { !$0.hasExited }
            if waited > 4, let first = stuck.first, surfaced != first.pid {
                surfaced = first.pid
                log.notice("Update flow: instance \(first.pid) still running, bringing its window forward")
                ClaudeControl.bringToFront(first.app)
            }
            if waited > 30 {
                let names = stuck.map { UpdateTexts.quoted(store.label(forDataPath: $0.dataPath)) }.joined(separator: ", ")
                progress.set(.quitting, UpdateTexts.stuck(names))
            }
            if progress.cancelRequested {
                log.notice("Update flow: cancelled while waiting for quit")
                progress.set(.cancelled, String(localized: "Restarting the profiles that already quit. Try the update later."))
                for inst in instances where !inst.hasExited { progress.setState(itemID(inst), .running) }
                await relaunch(running: running, others: others, front: front, progress: progress)
                progress.set(.cancelled, UpdateTexts.canceled())
                return
            }
            await sleep(0.5)
        }
        for inst in instances { progress.setState(itemID(inst), .quit) }

        // what's new in Claude Desktop since the previous update (loaded during the installation)
        if update.ready, progress.changelog == nil {
            let changelog = ChangelogModel(since: ClaudeNewsWindow.installDate())
            changelog.load()
            progress.changelog = changelog
        }

        // 2) ShipIt now replaces the app; launch nothing until it finishes. It starts the default profile itself only
        //    when its state says so (launchAfterInstallation); otherwise we don't wait for it.
        let shipItLaunches = ClaudeUpdate.launchesAfterInstall()
        progress.set(.installing, UpdateTexts.installing())
        let installStart = Date()
        let installLimit: Double = update.ready ? 180 : 60    // without the package there's nothing to install
        var shipItDone = false
        while Date().timeIntervalSince(installStart) < installLimit {
            if await ClaudeUpdate.shipItFinished() { shipItDone = true; break }
            await sleep(0.5)
        }
        let installed = ClaudeUpdate.installedVersion()
        progress.installedVersion = installed
        log.notice("Update flow: ShipIt done=\(shipItDone), launches=\(shipItLaunches), installed \(installed ?? "?", privacy: .public)")

        // ShipIt is still running: launch nothing now, otherwise a second default profile could appear once it finishes.
        // Profiles start once ShipIt finishes (same path as after an overnight update).
        guard shipItDone else {
            store.deferRelaunch(running.map { ($0.dataPath, $0.codeConfigPath) } + others.map { ($0.dataPath, $0.codeConfigDir) })
            for i in progress.items.indices { progress.items[i].state = .notRelaunched }
            progress.set(.deferred, UpdateTexts.deferred())
            return
        }

        // 3) restart the profiles that were running and bring forward the one that was in front
        progress.set(.launching, UpdateTexts.launching())
        await relaunch(running: running, others: others, front: front, progress: progress, waitForShipItDefault: shipItLaunches)

        // 4) result
        store.refresh()
        let missing = running.filter { !store.isRunning($0) }.map(\.name)
        let missingNote = missing.isEmpty ? ""
            : " " + String(localized: "Couldn't restart: \(missing.joined(separator: ", ")). Open them from the Claude++ menu.")
        if !update.ready, installed != update.version, let installed {
            store.isUpdating = false                     // profiles can be opened while waiting for the new download
            progress.set(.waitingForDownload, UpdateTexts.waitingForDownload())
            let retry = await offerRetry(installed: installed)
            store.refresh()
            guard let again = retry, store.unreadableCount == 0, !store.isRelaunchingAfterUpdate else {
                progress.set(.done(installed: false),
                             String(localized: "Claude is still on version \(installed). You can finish the update later from the Claude++ menu."))
                if retry != nil {
                    Alerts.info(String(localized: "Can't Finish the Update Now"), String(localized: """
                                An instance can't be identified, or profiles are starting right now. \
                                Choose Update Claude from the menu again in a moment.
                                """), style: .warning)
                }
                return
            }
            // second round with the freshly downloaded package (the profiles running now, and the one in front)
            store.isUpdating = true
            let runningNow = store.profiles.filter { store.isRunning($0) }
            let othersNow = store.otherInstances
            let next = makeProgress(update: again, running: runningNow, others: othersNow, instances: store.instances)
            next.startedAt = progress.startedAt
            UpdateProgressWindow.show(next)
            await perform(update: again, instances: store.instances, running: runningNow,
                          others: othersNow, front: store.frontProfile ?? front, progress: next)
            return
        }
        let took = UpdateProgressView.clock(Date().timeIntervalSince(progress.startedAt))
        ClaudeNewsWindow.remember(version: installed)      // this window already shows what's new, not the window after a silent update
        if installed == update.version {
            store.finishedUpdate = FinishedUpdate(from: update.installed, to: update.version, since: progress.changelog?.since)
            progress.set(.done(installed: true),
                         UpdateTexts.done(took: took, version: update.version) + missingNote)
        } else {
            progress.set(.done(installed: false), UpdateTexts.notInstalled(installed ?? "?") + missingNote)
        }
    }

    /// When the update didn't install because the package was missing from disk, Claude downloads it again after starting.
    /// Waits for that (up to 5 minutes) and offers to finish. Returns the new update if the user confirmed it.
    private static func offerRetry(installed: String) async -> PendingUpdate? {
        let start = Date()
        while Date().timeIntervalSince(start) < 300 {
            await sleep(5)
            if let again = ClaudeUpdate.pending(), again.ready {
                let alert = NSAlert()
                alert.messageText = String(localized: "Claude Downloaded the Update Again")
                alert.informativeText = String(localized: """
                    It didn't install the first time (Claude is still on version \(installed)) because Claude deleted \
                    the downloaded package in the meantime. Version \(again.version) is now ready. Finish the update? \
                    Profiles will restart again.
                    """)
                alert.addButton(withTitle: String(localized: "Finish Update"))
                Alerts.addCancel(alert)
                return Alerts.run(alert) == .alertFirstButtonReturn ? again : nil
            }
        }
        return nil
    }

    /// Starts the profiles (default first) and other instances that were running before the update; nothing that's already running.
    private static func relaunch(running: [Profile], others: [ClaudeControl.Instance], front: Profile?,
                                 progress: UpdateProgress, waitForShipItDefault: Bool = false) async {
        let store = ProfileStore.shared
        // a process that is just quitting can't be read for a while; until then nothing would be launched
        let readableBy = Date().addingTimeInterval(30)
        store.refresh()
        while store.unreadableCount > 0, Date() < readableBy {
            await sleep(0.5)
            store.refresh()
        }
        for p in running.sorted(by: { $0.isDefault && !$1.isDefault }) {
            let id = ClaudeControl.folded(p.dataPath)
            store.refresh()
            if store.isRunning(p) { progress.setState(id, .launched); continue }
            progress.setState(id, .launching)
            if p.isDefault, waitForShipItDefault {
                // ShipIt starts the default profile itself after installing; wait (up to 30 s) so there aren't two
                let until = Date().addingTimeInterval(30)
                while !store.isRunning(p), Date() < until {
                    await sleep(0.5)
                    store.refresh()
                }
            }
            if !store.isRunning(p) {
                store.open(p, interactive: false, fromUpdate: true)
                let deadline = Date().addingTimeInterval(20)
                while !store.isRunning(p), Date() < deadline {
                    await sleep(0.5)
                    store.refresh()
                }
            }
            progress.setState(id, store.isRunning(p) ? .launched : .failed)
        }
        for inst in others {
            let id = itemID(inst)
            progress.setState(id, .launching)
            store.launchFolder(inst.dataPath, codeConfigDir: inst.codeConfigDir, fromUpdate: true)
            let deadline = Date().addingTimeInterval(20)
            while !store.instances.contains(where: { ClaudeControl.sameFolder($0.dataPath, inst.dataPath) }), Date() < deadline {
                await sleep(0.5)
                store.refresh()
            }
            progress.setState(id, store.instances.contains(where: { ClaudeControl.sameFolder($0.dataPath, inst.dataPath) }) ? .launched : .failed)
        }
        if let front {
            await sleep(2)                               // the window is still being created after launch
            store.refresh()
            if let inst = store.instance(for: front) { ClaudeControl.bringToFront(inst.app) }
        }
    }
}

/// Texts of the progress window (shared with the previews, so both use the same translations).
enum UpdateTexts {
    static func quoted(_ name: String) -> String { String(localized: "“\(name)”") }
    static func quitting() -> String { String(localized: "Quitting profiles as with ⌘Q, letting Claude save its work ({t}).") }
    static func stuck(_ names: String) -> String {
        String(localized: """
            Still waiting for \(names) to quit ({t}). If Claude is asking something in its window, answer it. \
            Otherwise, use the Force Quit button next to the profile.
            """)
    }
    static func canceled() -> String { String(localized: "Update canceled; profiles are running. Try the update later from the Claude++ menu.") }
    static func installing() -> String { String(localized: "Claude's installer is replacing the app ({t}). This usually takes a few seconds.") }
    static func deferred() -> String {
        String(localized: """
            The update is still installing. Profiles will restart when the installer finishes. \
            If they don't start, open them from the Claude++ menu.
            """)
    }
    static func launching() -> String { String(localized: "Starting the profiles that were running before ({t}).") }
    static func waitingForDownload() -> String {
        String(localized: """
            The update didn't install the first time because Claude deleted the downloaded package in the meantime. \
            Profiles are running. Waiting for Claude to download the update again ({t}, up to 5 minutes).
            """)
    }
    static func done(took: String, version: String) -> String { String(localized: "Done in \(took). Claude is now on version \(version).") }
    static func notInstalled(_ installed: String) -> String {
        String(localized: """
            Claude is still on version \(installed). Profiles are running; Claude will retry the update on its own.
            """)
    }
}
