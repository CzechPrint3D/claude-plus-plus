import AppKit
import ServiceManagement
import SwiftUI
import os

let log = Logger(subsystem: "local.ClaudePlusPlus", category: "app")

/// A finished Claude update, for the menu.
struct FinishedUpdate: Equatable {
    let from: String
    let to: String
    /// What's new is counted from here (when the previous version was installed).
    let since: Date?
    let at = Date()
}

/// Other instances quit for a sign-in that should be reopened afterward.
/// Saved to disk so it isn't lost even if Claude++ quits.
struct PendingLogin: Codable, Equatable {
    struct Relaunch: Codable, Equatable {
        let dataPath: String
        let codeConfigDir: String?
        let label: String
    }
    var profileID: String
    var profileName: String
    var relaunch: [Relaunch]
}

@MainActor
final class ProfileStore: ObservableObject {
    static let shared = ProfileStore()

    @Published private(set) var profiles: [Profile] = []
    @Published private(set) var instances: [ClaudeControl.Instance] = []
    /// Number of Claude instances that can't be identified (while there are any, nothing is opened).
    @Published private(set) var unreadableCount = 0
    /// The Claude process whose window is in front.
    @Published private(set) var frontPID: pid_t?
    @Published private(set) var pendingLogin: PendingLogin?
    @Published private(set) var launchAtLogin = false
    @Published var lastError: String?
    /// Color rules based on the account domain (from profiles.json).
    @Published private(set) var accountRules: [AccountColorRule] = []
    /// Signed-in account domain by profile id (only the domain, never the full address).
    @Published private(set) var accountDomains: [String: String] = [:]
    /// Downloaded Claude update waiting for all instances to quit.
    @Published private(set) var pendingUpdate: PendingUpdate?
    /// “Update Claude” is in progress (profiles aren't opened from the menu meanwhile).
    @Published var isUpdating = false { didSet { writeUpdatingMarker() } }
    /// A Claude update that has just finished (shown in the menu until the user looks at it, at most an hour).
    @Published var finishedUpdate: FinishedUpdate? {
        didSet {
            guard let at = finishedUpdate?.at else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3600) { [weak self] in
                if self?.finishedUpdate?.at == at { self?.finishedUpdate = nil }
            }
        }
    }
    /// Newer Claude++ version on GitHub (offered, never installed automatically).
    @Published var selfUpdate: SelfRelease?
    private var selfUpdateTimer: Timer?

    /// A damaged profiles.json isn't overwritten, and changes are refused until the user fixes it.
    private(set) var configBroken = false
    /// The configuration was created for the first time on this launch (new user).
    private(set) var isFirstRun = false
    static let welcomePendingKey = "welcomePending"
    private var launchingSince: [String: Date] = [:]
    /// Modification time of profiles.json at the last load/save (protects manual edits).
    private var configStamp: Date?
    private var accountSignatures: [String: String] = [:]
    private var accountWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var updateTimer: Timer?
    /// Claude instances recently in front (PID, folder key, valid until).
    private var recentFronts: [(pid: pid_t, key: String, until: Date)] = []
    /// Instance that quit while in front (to bring it back to front after it restarts).
    private var frontExit: (key: String, at: Date)?
    /// Instances Claude quit on its own for an update (overnight “idle install”, “Relaunch to update”).
    /// After installing, ShipIt opens only the default profile; Claude++ reopens the others.
    private var updateQuits: [(dataPath: String, codeConfigDir: String?, at: Date)] = []
    private var relaunchingAfterUpdate = false { didSet { writeUpdatingMarker() } }
    var isRelaunchingAfterUpdate: Bool { relaunchingAfterUpdate }

    /// Marker for other Claude++ processes (commands from Terminal): this one is updating Claude right now.
    private static let updatingMarker = Paths.ownSupport.appendingPathComponent(".updating")

    private func writeUpdatingMarker() {
        if isUpdating || relaunchingAfterUpdate {
            try? Data(String(getpid()).utf8).write(to: Self.updatingMarker, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: Self.updatingMarker)
        }
    }

    /// Another running Claude++ is updating Claude (or reopening profiles after the update).
    static var updateRunningElsewhere: Bool {
        guard let data = SafeFile.read(updatingMarker, max: 32),
              let pid = Int32(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)),
              pid != getpid(), let app = NSRunningApplication(processIdentifier: pid) else { return false }
        return app.bundleIdentifier == Bundle.main.bundleIdentifier
    }
    private var lastUpdateCheck = Date.distantPast


    /// Profiles to open once ShipIt finishes (when “Update Claude” didn't wait for the installation).
    func deferRelaunch(_ items: [(String, String?)]) {
        for (path, code) in items where !updateQuits.contains(where: { ClaudeControl.sameFolder($0.dataPath, path) }) {
            updateQuits.append((path, code, Date()))
        }
    }

    /// The only way to open an instance outside of profiles (Finish Sign-In, after an update): the same checks
    /// as for a profile – nothing that's running or being opened, no symlink, nothing while an instance
    /// can't be identified, and nothing during an update (unless the update itself is opening it).
    func launchFolder(_ dataPath: String, codeConfigDir: String?, fromUpdate: Bool = false) {
        if let p = profiles.first(where: { ClaudeControl.sameFolder($0.dataPath, dataPath) }) {
            open(p, interactive: false, fromUpdate: fromUpdate)
            return
        }
        refresh()
        let key = ClaudeControl.folded(dataPath)
        guard !isUpdating || fromUpdate, unreadableCount == 0, dataPath.hasPrefix("/"), !ClaudeControl.isSymlink(dataPath),
              !instances.contains(where: { ClaudeControl.sameFolder($0.dataPath, dataPath) }),
              launchingSince[key].map({ Date().timeIntervalSince($0) >= 20 }) ?? true else { return }
        launchingSince[key] = Date()
        let isDefault = ClaudeControl.sameFolder(dataPath, ClaudeControl.defaultDataPath)
        ClaudeControl.launch(dataPath: isDefault ? nil : dataPath, codeConfigDir: codeConfigDir) { [weak self] app, error in
            Task { @MainActor in
                if error != nil || app?.isTerminated == true { self?.launchingSince[key] = nil }
                self?.refresh()
            }
        }
    }

    private init() {
        load()
        pendingLogin = Self.readPendingLogin()
        refresh()
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                Task { @MainActor in self?.handleWorkspace(note.name, app) }
            })
        }
        // ShipIt (the updater) starts without an NSWorkspace event, hence the periodic check too
        updateTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in ProfileStore.shared.refreshUpdate() }
        }
        // new Claude++ versions: first check a minute after launch, then hourly check whether a day has passed
        selfUpdateTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in SelfUpdate.checkIfDue() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
            MainActor.assumeIsolated { SelfUpdate.checkIfDue() }
        }
    }

    /// App launch, quit, and activation. When the Claude that was in front restarts on its own
    /// (e.g. “Relaunch to update”), brings it back to front after launch – otherwise another profile would stay in front.
    private func handleWorkspace(_ name: Notification.Name, _ app: NSRunningApplication?) {
        handleWorkspace(name, pid: app?.processIdentifier)
    }

    private var exitWatchers: [pid_t: DispatchSourceProcess] = [:]

    /// Watches the Claude processes themselves: macOS 27 announces a quit only after everything started from Claude has ended
    /// too. The same quit can then be announced twice; the second time the instance is no longer known.
    private func watchExits() {
        let pids = Set(instances.map(\.pid))
        for (pid, source) in exitWatchers where !pids.contains(pid) {
            source.cancel()
            exitWatchers[pid] = nil
        }
        for pid in pids where pid > 1 && exitWatchers[pid] == nil {
            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated {
                    let store = ProfileStore.shared
                    guard store.instances.contains(where: { $0.pid == pid }) else { return }
                    store.handleWorkspace(NSWorkspace.didTerminateApplicationNotification, pid: pid)
                    // the process can still be finishing its exit when it's announced
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { store.refresh() } }
                }
            }
            source.resume()
            exitWatchers[pid] = source
        }
    }

    private func handleWorkspace(_ name: Notification.Name, pid: pid_t?) {
        if name == NSWorkspace.didTerminateApplicationNotification, let pid, !isUpdating,
           let inst = instances.first(where: { $0.pid == pid }), pendingUpdate != nil || !ClaudeUpdate.shipItPIDs().isEmpty,
           ClaudeUpdate.quitForUpdate(at: Date()),
           !updateQuits.contains(where: { ClaudeControl.sameFolder($0.dataPath, inst.dataPath) }) {
            updateQuits.append((inst.dataPath, inst.codeConfigDir, Date()))
            log.notice("Instance quit for a Claude update: \(self.label(forDataPath: inst.dataPath), privacy: .private(mask: .hash))")
        }
        if name == NSWorkspace.didTerminateApplicationNotification, let pid, !isUpdating,
           let inst = instances.first(where: { $0.pid == pid }),
           frontPID == pid || recentFronts.contains(where: { $0.pid == pid && $0.until > Date() }) {
            frontExit = (ClaudeControl.folded(inst.dataPath), Date())
        }
        refresh()
        if name == NSWorkspace.didLaunchApplicationNotification, let pid, let exit = frontExit,
           Date().timeIntervalSince(exit.at) < 180, !isUpdating,
           let inst = instances.first(where: { $0.pid == pid && ClaudeControl.folded($0.dataPath) == exit.key }) {
            frontExit = nil
            log.notice("Relaunched front instance (pid \(pid)), bringing it to front")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if !inst.hasExited { ClaudeControl.bringToFront(inst.app) }
            }
        }
    }

    func refreshUpdate() {
        lastUpdateCheck = Date()
        // only after initialization finishes (refresh also runs from init, and the window accesses ProfileStore.shared)
        if !isUpdating { DispatchQueue.main.async { MainActor.assumeIsolated { ClaudeNewsWindow.checkForSilentUpdate() } } }
        let update = ClaudeUpdate.pending()
        if update != pendingUpdate { pendingUpdate = update }
        relaunchAfterClaudeUpdateIfDone()
    }

    /// When ShipIt has finished (update installed or failed), reopens the instances that quit
    /// because of it and didn't come back on their own. Uses the same checks as opening from the menu.
    private func relaunchAfterClaudeUpdateIfDone() {
        updateQuits.removeAll { Date().timeIntervalSince($0.at) > 24 * 3600 }
        guard !updateQuits.isEmpty, !relaunchingAfterUpdate, !isUpdating, ClaudeUpdate.shipItPIDs().isEmpty else { return }
        relaunchingAfterUpdate = true
        let items = updateQuits
        updateQuits = []
        Task { @MainActor in
            defer { self.relaunchingAfterUpdate = false }
            // ShipIt must really be finished (not just a brief gap while launchd restarts it)
            guard await ClaudeUpdate.shipItFinished() else { self.deferRelaunch(items.map { ($0.dataPath, $0.codeConfigDir) }); return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)      // let the default profile opened by ShipIt register
            for item in items {
                guard !self.isUpdating else { return }             // the user started Update Claude meanwhile
                for _ in 0..<60 where self.unreadableCount > 0 {    // quitting processes are briefly unreadable
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    self.refresh()
                }
                self.refresh()
                guard !self.instances.contains(where: { ClaudeControl.sameFolder($0.dataPath, item.dataPath) }) else { continue }
                if ClaudeControl.sameFolder(item.dataPath, ClaudeControl.defaultDataPath) {
                    // ShipIt opens the default profile itself after installing; give it time to avoid two instances
                    try? await Task.sleep(nanoseconds: 25_000_000_000)
                    self.refresh()
                    if self.instances.contains(where: { ClaudeControl.sameFolder($0.dataPath, item.dataPath) }) { continue }
                }
                log.notice("Relaunching after Claude update: \(self.label(forDataPath: item.dataPath), privacy: .private(mask: .hash))")
                self.launchFolder(item.dataPath, codeConfigDir: item.codeConfigDir)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    // MARK: - Configuration (JSON)

    func load() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Paths.configFile.path) else {
            isFirstRun = true
            // also when a Terminal command creates the file: the app welcomes the user when it first starts
            UserDefaults.standard.set(true, forKey: Self.welcomePendingKey)
            profiles = [.makeDefault()]
            accountRules = []
            configBroken = false
            save()
            return
        }
        do {
            let data = try Data(contentsOf: Paths.configFile)
            var file = try JSONDecoder().decode(ProfilesFile.self, from: data)
            let problems = Validation.problems(in: file)
            guard problems.isEmpty else {
                breakConfig(problems.joined(separator: " "))
                return
            }
            var changed = false
            if !file.profiles.contains(where: \.isDefault) {
                file.profiles.insert(.makeDefault(), at: 0)
                changed = true
            }
            profiles = file.profiles
            accountRules = file.accountColors ?? []
            configStamp = Self.configModified()
            configBroken = false
            lastError = nil
            if changed { save() }
        } catch {
            breakConfig(String(localized: "The file can’t be read (\(error.localizedDescription))."))
        }
    }

    private func breakConfig(_ reason: String) {
        configBroken = true
        if !profiles.contains(where: \.isDefault) { profiles = [.makeDefault()] }
        lastError = String(localized: "Fix profiles.json, then choose More → Reload Configuration in Manage Profiles. Until then, profiles can’t be changed. Error: \(reason)")
        log.error("Config broken: \(reason, privacy: .private)")
    }

    func reload() {
        accountSignatures = [:]
        load()
        refresh()
    }

    private var configWatcher: DispatchSourceFileSystemObject?

    /// Watches the configuration folder: when someone else changes profiles.json (`ClaudePlusPlus --add-profile` …
    /// commands, an agent, a manual edit), the running Claude++ reloads it right away. As always, an invalid file
    /// isn't overwritten and is reported.
    func startConfigWatcher() {
        guard configWatcher == nil else { return }
        try? FileManager.default.createDirectory(at: Paths.ownSupport, withIntermediateDirectories: true)
        let fd = Darwin.open(Paths.ownSupport.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated {
                let store = ProfileStore.shared
                guard let now = Self.configModified(), now != store.configStamp else { return }
                log.notice("profiles.json changed outside Claude++, reloading")
                store.reload()
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        configWatcher = source
    }

    /// Domain-based color rule (adds it or replaces the rule with the same name).
    func setAccountRule(label: String, domains: [String], color: String) throws {
        try ensureWritable()
        let rule = AccountColorRule(label: label.trimmingCharacters(in: .whitespaces),
                                    domains: domains.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty },
                                    color: color.uppercased())
        guard !rule.label.isEmpty else { throw AppError(String(localized: "The rule must have a name.")) }
        var rules = accountRules.filter { ClaudeControl.folded($0.label) != ClaudeControl.folded(rule.label) }
        rules.append(rule)
        let problems = Validation.problems(in: ProfilesFile(profiles: profiles, accountColors: rules))
        guard problems.isEmpty else { throw AppError(problems.joined(separator: " ")) }
        accountRules = rules
        save()
        accountSignatures = [:]
        refresh()
    }

    func removeAccountRule(label: String) throws {
        try ensureWritable()
        let rules = accountRules.filter { ClaudeControl.folded($0.label) != ClaudeControl.folded(label) }
        guard rules.count != accountRules.count else { throw AppError(String(localized: "Rule “\(label)” doesn’t exist.")) }
        accountRules = rules
        save()
    }

    private static func configModified() -> Date? {
        (try? Paths.configFile.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private func ensureWritable() throws {
        if let stamp = configStamp, let now = Self.configModified(), now > stamp {
            throw AppError(String(localized: "profiles.json was changed manually in the meantime. To avoid overwriting those changes, choose More → Reload Configuration in Manage Profiles, then try again."))
        }
        if configBroken { throw AppError(String(localized: "The configuration is invalid, so changes aren’t saved. Fix \(Paths.tilde(Paths.configFile.path)) and choose Reload Configuration.")) }
    }

    private func save() {
        guard !configBroken else { return }
        do {
            try FileManager.default.createDirectory(at: Paths.ownSupport, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try enc.encode(ProfilesFile(profiles: profiles, accountColors: accountRules))
                .write(to: Paths.configFile, options: .atomic)
            configStamp = Self.configModified()
        } catch {
            report(String(localized: "The configuration can’t be saved: \(error.localizedDescription)"))
        }
    }

    // MARK: - Instance state

    func refresh() {
        let scan = ClaudeControl.scan()
        instances = scan.instances
        unreadableCount = scan.unreadable.count
        watchExits()
        for key in launchingSince.keys where instances.contains(where: { ClaudeControl.folded($0.dataPath) == key }) {
            launchingSince[key] = nil
        }
        let newFront: pid_t?
        if let front = NSWorkspace.shared.frontmostApplication, ClaudeControl.isClaude(front) {
            newFront = front.processIdentifier
        } else {
            newFront = nil
        }
        if let old = frontPID, old != newFront, let inst = instances.first(where: { $0.pid == old }) {
            recentFronts.append((old, ClaudeControl.folded(inst.dataPath), Date().addingTimeInterval(10)))
        }
        recentFronts.removeAll { $0.until < Date() }
        frontPID = newFront
        if Date().timeIntervalSince(lastUpdateCheck) > 10 { refreshUpdate() }
        launchAtLogin = SMAppService.mainApp.status == .enabled
        scheduleAccountUpdate()
    }

    func instance(for p: Profile) -> ClaudeControl.Instance? {
        instances.first { ClaudeControl.sameFolder($0.dataPath, p.dataPath) }
    }

    func isRunning(_ p: Profile) -> Bool { instance(for: p) != nil }
    /// The profile was started and its process hasn't appeared yet.
    func isLaunching(_ p: Profile) -> Bool {
        launchingSince[ClaudeControl.folded(p.dataPath)].map { Date().timeIntervalSince($0) < 20 } ?? false && !isRunning(p)
    }
    func isFront(_ p: Profile) -> Bool { frontPID != nil && instance(for: p)?.pid == frontPID }
    var frontProfile: Profile? { profiles.first { isFront($0) } }

    func profile(id: String?) -> Profile? { profiles.first { $0.id == id } }

    func label(forDataPath path: String) -> String {
        profiles.first { ClaudeControl.sameFolder($0.dataPath, path) }?.name ?? Paths.tilde(path)
    }

    /// Running instances that don't belong to any profile (e.g. opened manually with another folder).
    var otherInstances: [ClaudeControl.Instance] {
        instances.filter { inst in !profiles.contains { ClaudeControl.sameFolder($0.dataPath, inst.dataPath) } }
    }

    // MARK: - Accounts and colors

    /// The Manage Profiles window or a command shows the account domains.
    var showsAccounts = false
    /// The account domains asked for by the last `refresh()` are known.
    private(set) var accountsLoaded = false

    /// Detects account domains in the background (reads Claude's files), only for profiles whose data changed, and only when
    /// there is a color rule or something shows the accounts.
    private func scheduleAccountUpdate() {
        accountWork?.cancel()
        guard showsAccounts || !accountRules.isEmpty else { return }
        accountsLoaded = false
        let items = profiles.map { (id: $0.id, data: $0.dataPath, code: $0.codeConfigPath, isDefault: $0.isDefault) }
        let known = accountSignatures
        let work = DispatchWorkItem {
            var signatures: [String: String] = [:]
            var found: [String: String] = [:]
            var cleared: Set<String> = []
            for item in items {
                let sig = AccountDetector.signature(dataPath: item.data, codeConfigPath: item.code, isDefault: item.isDefault) ?? ""
                signatures[item.id] = sig
                guard known[item.id] != sig else { continue }
                if !sig.isEmpty, let d = AccountDetector.domain(dataPath: item.data, codeConfigPath: item.code, isDefault: item.isDefault) {
                    found[item.id] = d
                } else {
                    cleared.insert(item.id)
                }
            }
            Task { @MainActor in
                ProfileStore.shared.applyAccounts(signatures: signatures, found: found, cleared: cleared)
            }
        }
        accountWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func applyAccounts(signatures: [String: String], found: [String: String], cleared: Set<String>) {
        accountsLoaded = true
        accountSignatures.merge(signatures) { _, new in new }
        for (id, domain) in found where accountDomains[id] != domain {
            accountDomains[id] = domain
            log.notice("Account domain updated for a profile: \(domain, privacy: .private)")
        }
        for id in cleared where accountDomains[id] != nil { accountDomains[id] = nil }
    }

    func accountRule(for p: Profile) -> AccountColorRule? {
        guard let d = accountDomains[p.id] else { return nil }
        return accountRules.first { $0.matches(d) }
    }

    /// Profile color: a rule based on the account domain takes precedence over the color chosen for the profile.
    func effectiveColorHex(_ p: Profile) -> String { accountRule(for: p)?.color ?? p.color }
    func effectiveColor(_ p: Profile) -> NSColor { NSColor(hex: effectiveColorHex(p)) ?? p.nsColor }

    // MARK: - Opening a profile

    /// If the profile is running, brings its window to front; otherwise opens it.
    /// Opens nothing until it can safely verify that the profile isn't running.
    func open(_ p: Profile, interactive: Bool = true, fromUpdate: Bool = false) {
        if isUpdating && !fromUpdate {
            refuse(String(localized: "Claude is being updated. Profiles will reopen on their own afterward."), interactive)
            return
        }
        refresh()
        if let inst = instance(for: p) {
            log.notice("Activating profile \(p.name, privacy: .private(mask: .hash)) (pid \(inst.pid))")
            ClaudeControl.bringToFront(inst.app)
            return
        }
        if unreadableCount > 0 {
            refuse(String(localized: "A running Claude instance can’t be identified, so to be safe, profile “\(p.name)” won’t be opened. Try again in a moment."), interactive)
            return
        }
        if !p.isDefault {
            if ClaudeControl.isSymlink(p.dataPath) {
                refuse(String(localized: "The data folder of profile “\(p.name)” is a symbolic link. For security reasons, it won’t be used."), interactive)
                return
            }
            if ClaudeControl.sameFolder(p.dataPath, ClaudeControl.defaultDataPath)
                || profiles.contains(where: { $0.id != p.id && ClaudeControl.sameFolder($0.dataPath, p.dataPath) }) {
                refuse(String(localized: "Profile “\(p.name)” has the same data folder as another profile. Not opening it."), interactive)
                return
            }
        }
        let key = ClaudeControl.folded(p.dataPath)
        if let since = launchingSince[key], Date().timeIntervalSince(since) < 20 {
            refuse(String(localized: "Profile “\(p.name)” is already opening. Wait a moment."), interactive)
            return
        }
        launchingSince[key] = Date()
        if let code = p.codeConfigPath {
            // the first time (folder doesn't exist yet), creates it with a link to the global CLAUDE.md
            prepareCodeConfig(p, linkClaudeMd: !FileManager.default.fileExists(atPath: code))
        }
        log.notice("Launching profile \(p.name, privacy: .private(mask: .hash))")
        clearError()
        objectWillChange.send()                    // “starting…” in the menu
        ClaudeControl.launch(dataPath: p.isDefault ? nil : p.dataPath, codeConfigDir: p.codeConfigPath) { [weak self] app, error in
            Task { @MainActor in
                if error != nil || app?.isTerminated == true { self?.launchingSince[key] = nil }
                if let error {
                    self?.refuse(String(localized: "Profile “\(p.name)” couldn’t be opened: \(error.localizedDescription)"), interactive)
                }
                self?.refresh()
            }
        }
    }

    func activate(_ inst: ClaudeControl.Instance) {
        ClaudeControl.bringToFront(inst.app)
    }

    // MARK: - Managing profiles

    func validateName(_ raw: String, excluding id: String?) throws -> String {
        if let e = Validation.nameError(raw) { throw AppError(e) }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !profiles.contains(where: {
            $0.id != id && ClaudeControl.folded($0.name) == ClaudeControl.folded(name)
        }) else { throw AppError(String(localized: "Profile “\(name)” already exists.")) }
        return name
    }

    struct NewProfilePlan {
        let name: String
        let dataFolder: String
        let codeConfigFolder: String
        let dataFolderExists: Bool
    }

    func plan(name: String) throws -> NewProfilePlan {
        let n = try validateName(name, excluding: nil)
        let slug = Slug.make(n)
        let reserved: Set<String> = ["claude-3p"]
        var folder = "Claude-\(slug)"
        var k = 2
        func foreignCodeFolder(_ f: String) -> Bool {
            // ~/.claude-<x> exists but ~/Library/Application Support/Claude-<x> doesn't: it belongs to another tool
            let code = Paths.home.appendingPathComponent(Self.codeFolder(forDataFolder: f)).path
            let data = Paths.appSupport.appendingPathComponent(f).path
            return ClaudeControl.isSymlink(code)
                || (FileManager.default.fileExists(atPath: code) && !FileManager.default.fileExists(atPath: data))
        }
        while reserved.contains(ClaudeControl.folded(folder))
                || profiles.contains(where: { $0.dataFolder.map(ClaudeControl.folded) == ClaudeControl.folded(folder) })
                || foreignCodeFolder(folder) {
            folder = "Claude-\(slug)-\(k)"
            k += 1
        }
        let path = Paths.appSupport.appendingPathComponent(folder).path
        if ClaudeControl.isSymlink(path) || ClaudeControl.sameFolder(path, ClaudeControl.defaultDataPath) {
            throw AppError(String(localized: "~/Library/Application Support/\(folder) is a symbolic link or Claude’s default folder. Choose a different name."))
        }
        return NewProfilePlan(name: n, dataFolder: folder, codeConfigFolder: Self.codeFolder(forDataFolder: folder),
                              dataFolderExists: FileManager.default.fileExists(atPath: path))
    }

    static func codeFolder(forDataFolder folder: String) -> String {
        ".claude-" + folder.dropFirst("Claude-".count).lowercased()
    }

    @discardableResult
    func addProfile(name: String, color: String, separateCode: Bool) throws -> Profile {
        try ensureWritable()
        let plan = try plan(name: name)
        let p = Profile(id: UUID().uuidString, name: plan.name, color: Validation.isValidColor(color) ? color : Palette.firstUnused(in: profiles),
                        dataFolder: plan.dataFolder, codeConfigFolder: separateCode ? plan.codeConfigFolder : nil)
        profiles.append(p)
        save()
        if separateCode { prepareCodeConfig(p, linkClaudeMd: true) }
        clearError()
        refresh()
        return p
    }

    func rename(_ id: String, to newName: String) throws {
        try ensureWritable()
        guard let i = profiles.firstIndex(where: { $0.id == id }) else { return }
        let name = try validateName(newName, excluding: id)
        guard name != profiles[i].name else { return }
        profiles[i].name = name
        save()
    }

    func setColor(_ id: String, _ hex: String) throws {
        try ensureWritable()
        guard Validation.isValidColor(hex), let i = profiles.firstIndex(where: { $0.id == id }), profiles[i].color != hex else { return }
        profiles[i].color = hex
        save()
    }

    /// Turns the profile's own CLAUDE_CONFIG_DIR on/off. Takes effect the next time the profile opens.
    func setSeparateCode(_ id: String, _ on: Bool) throws {
        try ensureWritable()
        guard let i = profiles.firstIndex(where: { $0.id == id }), !profiles[i].isDefault,
              let folder = profiles[i].dataFolder else { return }
        profiles[i].codeConfigFolder = on ? Self.codeFolder(forDataFolder: folder) : nil
        save()
        if on { prepareCodeConfig(profiles[i], linkClaudeMd: true) }
    }

    /// Folders that “Remove and Delete Data” moves to the Trash. Verifies they're only the profile's own folders.
    func trashTargets(for p: Profile) throws -> [URL] {
        guard !p.isDefault, let folder = p.dataFolder, Validation.isValidDataFolder(folder) else {
            throw AppError(String(localized: "Invalid profile data folder; nothing was deleted."))
        }
        var targets: [URL] = []
        let data = Paths.appSupport.appendingPathComponent(folder, isDirectory: true)
        guard data.deletingLastPathComponent().standardizedFileURL == Paths.appSupport.standardizedFileURL,
              !ClaudeControl.sameFolder(data.path, ClaudeControl.defaultDataPath) else {
            throw AppError(String(localized: "The profile data folder is outside the expected location; nothing was deleted."))
        }
        targets.append(data)
        if let code = p.codeConfigFolder {
            let url = Paths.home.appendingPathComponent(code, isDirectory: true)
            guard Validation.isValidCodeFolder(code),
                  !ClaudeControl.sameFolder(url.path, Paths.defaultCodeConfig.path) else {
                throw AppError(String(localized: "The Claude Code settings folder is outside the expected location; nothing was deleted."))
            }
            targets.append(url)
        }
        return targets.filter { FileManager.default.fileExists(atPath: $0.path) || ClaudeControl.isSymlink($0.path) }
    }

    /// Removes a profile. Moves data to the Trash only with `deleteData`, and only the folders the user confirmed.
    func remove(_ id: String, deleteData: Bool, confirmed: [URL]) throws {
        try ensureWritable()
        guard let p = profile(id: id), !p.isDefault else { return }
        refresh()
        if isRunning(p) { throw AppError(String(localized: "Profile “\(p.name)” is running. Quit it first (⌘Q in its window).")) }
        if deleteData, unreadableCount > 0 {
            throw AppError(String(localized: "A running Claude instance can’t be identified (it might be using this data), so nothing was deleted."))
        }
        var failures: [String] = []
        if deleteData {
            let targets = try trashTargets(for: p)
            guard targets.map(\.path) == confirmed.map(\.path) else {
                throw AppError(String(localized: "The profile changed in the meantime; nothing was deleted. Try again."))
            }
            for url in targets {
                do {
                    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                    log.notice("Moved to Trash: \(url.path, privacy: .private)")
                } catch {
                    failures.append("\(Paths.tilde(url.path)): \(error.localizedDescription)")
                }
            }
        }
        profiles.removeAll { $0.id == id }
        save()
        refresh()
        if !failures.isEmpty {
            let list = failures.joined(separator: "\n")
            throw AppError(String(localized: "The profile was removed, but these folders couldn’t be moved to the Trash:\n\(list)"))
        }
    }

    /// Creates the folder for CLAUDE_CONFIG_DIR. When creating a profile, adds links in it
    /// to ~/.claude/CLAUDE.md, projects, and skills (same instructions, project memory, and skills).
    func prepareCodeConfig(_ p: Profile, linkClaudeMd: Bool) {
        guard let path = p.codeConfigPath, !ClaudeControl.isSymlink(path) else { return }
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard linkClaudeMd else { return }
        // shared with the default ~/.claude: personal instructions, project memory and history, skills
        for name in ["CLAUDE.md", "projects", "skills"] {
            let source = Paths.defaultCodeConfig.appendingPathComponent(name)
            let link = dir.appendingPathComponent(name)
            let linkExists = ClaudeControl.isSymlink(link.path) || fm.fileExists(atPath: link.path)
            if fm.fileExists(atPath: source.path), !linkExists {
                try? fm.createSymbolicLink(at: link, withDestinationURL: source)
            }
        }
    }

    // MARK: - Sign-in with other instances temporarily quit

    func addPendingLogin(profile p: Profile, relaunch: [PendingLogin.Relaunch]) {
        var pending = pendingLogin ?? PendingLogin(profileID: p.id, profileName: p.name, relaunch: [])
        pending.profileID = p.id
        pending.profileName = p.name
        for r in relaunch where !pending.relaunch.contains(where: { ClaudeControl.sameFolder($0.dataPath, r.dataPath) }) {
            pending.relaunch.append(r)
        }
        pendingLogin = pending
        Self.writePendingLogin(pending)
    }

    func takePendingLogin() -> PendingLogin? {
        let pending = pendingLogin
        pendingLogin = nil
        Self.writePendingLogin(nil)
        return pending
    }

    private static func readPendingLogin() -> PendingLogin? {
        guard let data = try? Data(contentsOf: Paths.pendingLoginFile) else { return nil }
        return try? JSONDecoder().decode(PendingLogin.self, from: data)
    }

    private static func writePendingLogin(_ pending: PendingLogin?) {
        if let pending, let data = try? JSONEncoder().encode(pending) {
            try? FileManager.default.createDirectory(at: Paths.ownSupport, withIntermediateDirectories: true)
            try? data.write(to: Paths.pendingLoginFile, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: Paths.pendingLoginFile)
        }
    }

    // MARK: - Open at Login

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            clearError()
        } catch {
            report(on ? String(localized: "Open at Login can’t be turned on: \(error.localizedDescription)")
                      : String(localized: "Open at Login can’t be turned off: \(error.localizedDescription)"))
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: - Cleanup after an older version

    /// Older versions created “Claude <Name>.app” launchers in ~/Applications. Moves them to the Trash
    /// (only those with the Claude++ marker and launcher identifier, nothing else).
    func removeLegacyLaunchers() {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: Paths.userApplications, includingPropertiesForKeys: nil)) ?? []
        for url in items where url.pathExtension == "app" && !ClaudeControl.isSymlink(url.path) {
            guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
                  info["ClaudePlusPlusProfileID"] is String,
                  (info["CFBundleIdentifier"] as? String)?.hasPrefix("local.ClaudePlusPlus.launcher.") == true else { continue }
            do {
                try fm.trashItem(at: url, resultingItemURL: nil)
                log.notice("Legacy launcher moved to Trash: \(url.lastPathComponent, privacy: .public)")
            } catch {
                log.error("Legacy launcher not removed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: - claudeplusplus://open?id=… URL

    /// The only supported URL: brings to front or opens a profile by its exact id.
    /// Nothing else (settings, deleting, signing in) can be triggered from outside.
    func handle(url: URL, received: Date = Date()) {
        // a message is open (e.g. the welcome after installing): open the profile once it is closed, if that is soon
        if NSApp.modalWindow != nil, url.scheme == "claudeplusplus", Date().timeIntervalSince(received) < 25 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.handle(url: url, received: received) }
            return
        }
        guard url.scheme == "claudeplusplus", url.host == "open", NSApp.modalWindow == nil,
              let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value,
              let p = profile(id: id) else {
            // macOS activated the app for the URL; ignore an invalid URL and give focus back
            if NSApp.modalWindow == nil, !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeKey }) { NSApp.hide(nil) }
            log.notice("Ignored URL \(url.absoluteString, privacy: .private)")
            return
        }
        open(p)
    }

    /// Also shows the error from an action the user just started in a dialog (the menu is already closed).
    private func refuse(_ message: String, _ interactive: Bool) {
        report(message)
        if interactive { Alerts.info(String(localized: "The profile can’t be opened"), message, style: .warning) }
    }

    /// Clears the message after a successful action; keeps a configuration error until it's fixed.
    func clearError() {
        if !configBroken { lastError = nil }
    }

    func report(_ message: String) {
        lastError = message
        log.error("\(message, privacy: .private)")
    }
}
