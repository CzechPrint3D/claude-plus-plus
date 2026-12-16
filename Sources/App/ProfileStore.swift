import AppKit
import ServiceManagement
import SwiftUI
import os

let log = Logger(subsystem: "local.ClaudePlusPlus", category: "app")

/// Ostatní instance ukončené kvůli přihlášení, které se mají potom znovu spustit.
/// Ukládá se na disk, aby se neztratila ani po ukončení Claude++.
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
    /// Počet instancí Clauda, které nejde rozpoznat (dokud nějaká je, nic se nespouští).
    @Published private(set) var unreadableCount = 0
    /// Proces Clauda, jehož okno je v popředí.
    @Published private(set) var frontPID: pid_t?
    @Published private(set) var pendingLogin: PendingLogin?
    @Published private(set) var launchAtLogin = false
    @Published var lastError: String?
    /// Pravidla barvy podle domény účtu (z profiles.json).
    @Published private(set) var accountRules: [AccountColorRule] = []
    /// Doména přihlášeného účtu podle id profilu (jen doména, nikdy celá adresa).
    @Published private(set) var accountDomains: [String: String] = [:]
    /// Stažená aktualizace Clauda, která čeká, až skončí všechny instance.
    @Published private(set) var pendingUpdate: PendingUpdate?
    /// Probíhá „Aktualizovat Clauda“ (profily se mezitím z nabídky nespouští).
    @Published var isUpdating = false

    /// Poškozený profiles.json se nepřepisuje a změny se odmítají, dokud ho uživatel neopraví.
    private(set) var configBroken = false
    /// Konfigurace při tomto spuštění vznikla poprvé (nový uživatel).
    private(set) var isFirstRun = false
    private var launchingSince: [String: Date] = [:]
    /// Čas změny profiles.json při posledním načtení/uložení (ochrana ručních úprav).
    private var configStamp: Date?
    private var accountSignatures: [String: String] = [:]
    private var accountWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var updateTimer: Timer?
    /// Instance Clauda, které byly nedávno v popředí (PID, klíč složky, do kdy platí).
    private var recentFronts: [(pid: pid_t, key: String, until: Date)] = []
    /// Instance, která se ukončila, když byla v popředí (pro vrácení dopředu po jejím restartu).
    private var frontExit: (key: String, at: Date)?
    /// Instance, které Claude sám ukončil kvůli aktualizaci (noční „idle install“, „Relaunch to update“).
    /// Po instalaci ShipIt spustí jen výchozí profil, ostatní spustí znovu Claude++.
    private var updateQuits: [(dataPath: String, codeConfigDir: String?, at: Date)] = []
    private var relaunchingAfterUpdate = false
    var isRelaunchingAfterUpdate: Bool { relaunchingAfterUpdate }
    private var lastUpdateCheck = Date.distantPast


    /// Profily, které se mají spustit, až ShipIt skončí (když „Aktualizovat Clauda“ nedočkal instalace).
    func deferRelaunch(_ items: [(String, String?)]) {
        for (path, code) in items where !updateQuits.contains(where: { ClaudeControl.sameFolder($0.dataPath, path) }) {
            updateQuits.append((path, code, Date()))
        }
    }

    /// Jediná cesta, jak spustit instanci mimo profily (Dokončit přihlášení, po aktualizaci): stejné kontroly
    /// jako u profilu – nic, co běží nebo se právě spouští, žádný odkaz, nic při nerozpoznané instanci
    /// a nic během aktualizace (pokud nespouští sama aktualizace).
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
        // ShipIt (aktualizace) se spouští bez události v NSWorkspace, proto i pravidelná kontrola
        updateTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in ProfileStore.shared.refreshUpdate() }
        }
    }

    /// Spuštění, ukončení a aktivace aplikací. Když se Claude, který byl vepředu, sám restartuje
    /// (např. „Relaunch to update“), vrátí ho po startu dopředu – jinak by vepředu zůstal jiný profil.
    private func handleWorkspace(_ name: Notification.Name, _ app: NSRunningApplication?) {
        let pid = app?.processIdentifier
        if name == NSWorkspace.didTerminateApplicationNotification, let pid, !isUpdating,
           let inst = instances.first(where: { $0.pid == pid }), pendingUpdate != nil || !ClaudeUpdate.shipItPIDs().isEmpty,
           ClaudeUpdate.quitForUpdate(at: Date()),
           !updateQuits.contains(where: { ClaudeControl.sameFolder($0.dataPath, inst.dataPath) }) {
            updateQuits.append((inst.dataPath, inst.codeConfigDir, Date()))
            log.notice("Instance quit for a Claude update: \(self.label(forDataPath: inst.dataPath), privacy: .public)")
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
            let started = inst.app
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if !started.isTerminated { ClaudeControl.bringToFront(started) }
            }
        }
    }

    func refreshUpdate() {
        lastUpdateCheck = Date()
        let update = ClaudeUpdate.pending()
        if update != pendingUpdate { pendingUpdate = update }
        relaunchAfterClaudeUpdateIfDone()
    }

    /// Když ShipIt doběhl (aktualizace nainstalovaná, nebo se nepovedla), spustí znovu instance,
    /// které se kvůli ní ukončily a samy se nevrátily. Spouští se přes stejné kontroly jako z nabídky.
    private func relaunchAfterClaudeUpdateIfDone() {
        updateQuits.removeAll { Date().timeIntervalSince($0.at) > 24 * 3600 }
        guard !updateQuits.isEmpty, !relaunchingAfterUpdate, !isUpdating, ClaudeUpdate.shipItPIDs().isEmpty else { return }
        relaunchingAfterUpdate = true
        let items = updateQuits
        updateQuits = []
        Task { @MainActor in
            defer { self.relaunchingAfterUpdate = false }
            // ShipIt musí opravdu skončit (ne jen chvilková mezera při restartu přes launchd)
            guard await ClaudeUpdate.shipItFinished() else { self.deferRelaunch(items.map { ($0.dataPath, $0.codeConfigDir) }); return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)      // výchozí profil spuštěný ShipItem se zaregistruje
            for item in items {
                guard !self.isUpdating else { return }             // uživatel mezitím spustil Aktualizovat Clauda
                for _ in 0..<60 where self.unreadableCount > 0 {    // končící procesy chvíli nejde přečíst
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    self.refresh()
                }
                self.refresh()
                guard !self.instances.contains(where: { ClaudeControl.sameFolder($0.dataPath, item.dataPath) }) else { continue }
                if ClaudeControl.sameFolder(item.dataPath, ClaudeControl.defaultDataPath) {
                    // výchozí profil spouští po instalaci ShipIt sám; dát mu čas, ať nevzniknou dva
                    try? await Task.sleep(nanoseconds: 25_000_000_000)
                    self.refresh()
                    if self.instances.contains(where: { ClaudeControl.sameFolder($0.dataPath, item.dataPath) }) { continue }
                }
                log.notice("Relaunching after Claude update: \(self.label(forDataPath: item.dataPath), privacy: .public)")
                self.launchFolder(item.dataPath, codeConfigDir: item.codeConfigDir)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    // MARK: - Konfigurace (JSON)

    func load() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Paths.configFile.path) else {
            isFirstRun = true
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
            breakConfig("Soubor nejde přečíst (\(error.localizedDescription)).")
        }
    }

    private func breakConfig(_ reason: String) {
        configBroken = true
        if !profiles.contains(where: \.isDefault) { profiles = [.makeDefault()] }
        lastError = "Oprav profiles.json a ve Správě profilů zvol Další → Znovu načíst. Do té doby nejdou profily měnit. Chyba: \(reason)"
        log.error("Config broken: \(reason, privacy: .public)")
    }

    func reload() {
        accountSignatures = [:]
        load()
        refresh()
    }

    private static func configModified() -> Date? {
        (try? Paths.configFile.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private func ensureWritable() throws {
        if let stamp = configStamp, let now = Self.configModified(), now > stamp {
            throw AppError("profiles.json se mezitím změnil ručně. Aby se úprava nepřepsala, zvol ve Správě profilů Další → Znovu načíst a pak to zkus znovu.")
        }
        if configBroken { throw AppError("Konfigurace je chybná, proto změny neukládám. Oprav \(Paths.tilde(Paths.configFile.path)) a zvol Znovu načíst.") }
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
            report("Konfiguraci nejde uložit: \(error.localizedDescription)")
        }
    }

    // MARK: - Stav instancí

    func refresh() {
        let scan = ClaudeControl.scan()
        instances = scan.instances
        unreadableCount = scan.unreadable.count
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
    func isFront(_ p: Profile) -> Bool { frontPID != nil && instance(for: p)?.pid == frontPID }
    var frontProfile: Profile? { profiles.first { isFront($0) } }

    func profile(id: String?) -> Profile? { profiles.first { $0.id == id } }

    func label(forDataPath path: String) -> String {
        profiles.first { ClaudeControl.sameFolder($0.dataPath, path) }?.name ?? Paths.tilde(path)
    }

    /// Běžící instance, které nepatří žádnému profilu (např. spuštěné ručně s jinou složkou).
    var otherInstances: [ClaudeControl.Instance] {
        instances.filter { inst in !profiles.contains { ClaudeControl.sameFolder($0.dataPath, inst.dataPath) } }
    }

    // MARK: - Účty a barvy

    /// Zjištění domén účtů na pozadí (čte soubory Clauda), jen u profilů, kde se data změnila.
    private func scheduleAccountUpdate() {
        accountWork?.cancel()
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

    /// Barva profilu: pravidlo podle domény účtu má přednost před barvou zvolenou u profilu.
    func effectiveColorHex(_ p: Profile) -> String { accountRule(for: p)?.color ?? p.color }
    func effectiveColor(_ p: Profile) -> NSColor { NSColor(hex: effectiveColorHex(p)) ?? p.nsColor }

    // MARK: - Otevření profilu

    /// Běží-li profil, přenese jeho okno do popředí; jinak ho spustí.
    /// Nespouští nic, dokud nejde bezpečně ověřit, že profil neběží.
    func open(_ p: Profile, interactive: Bool = true, fromUpdate: Bool = false) {
        if isUpdating && !fromUpdate {
            refuse("Probíhá aktualizace Clauda. Profily se po ní spustí samy.", interactive)
            return
        }
        refresh()
        if let inst = instance(for: p) {
            log.notice("Activating profile \(p.name, privacy: .public) (pid \(inst.pid))")
            ClaudeControl.bringToFront(inst.app)
            return
        }
        if unreadableCount > 0 {
            refuse("Některou běžící instanci Clauda nejde rozpoznat, proto profil „\(p.name)“ pro jistotu nespouštím. Zkus to za chvíli znovu.", interactive)
            return
        }
        if !p.isDefault {
            if ClaudeControl.isSymlink(p.dataPath) {
                refuse("Datová složka profilu „\(p.name)“ je symbolický odkaz. Z bezpečnostních důvodů ji nepoužiju.", interactive)
                return
            }
            if ClaudeControl.sameFolder(p.dataPath, ClaudeControl.defaultDataPath)
                || profiles.contains(where: { $0.id != p.id && ClaudeControl.sameFolder($0.dataPath, p.dataPath) }) {
                refuse("Datová složka profilu „\(p.name)“ je stejná jako u jiného profilu. Nespouštím.", interactive)
                return
            }
        }
        let key = ClaudeControl.folded(p.dataPath)
        if let since = launchingSince[key], Date().timeIntervalSince(since) < 20 {
            refuse("Profil „\(p.name)“ se právě spouští, chvíli počkej.", interactive)
            return
        }
        launchingSince[key] = Date()
        if let code = p.codeConfigPath {
            // poprvé (složka ještě neexistuje) ji založí i s odkazem na globální CLAUDE.md
            prepareCodeConfig(p, linkClaudeMd: !FileManager.default.fileExists(atPath: code))
        }
        log.notice("Launching profile \(p.name, privacy: .public)")
        clearError()
        ClaudeControl.launch(dataPath: p.isDefault ? nil : p.dataPath, codeConfigDir: p.codeConfigPath) { [weak self] app, error in
            Task { @MainActor in
                if error != nil || app?.isTerminated == true { self?.launchingSince[key] = nil }
                if let error {
                    self?.refuse("Profil „\(p.name)“ se nepodařilo spustit: \(error.localizedDescription)", interactive)
                }
                self?.refresh()
            }
        }
    }

    func activate(_ inst: ClaudeControl.Instance) {
        ClaudeControl.bringToFront(inst.app)
    }

    // MARK: - Správa profilů

    func validateName(_ raw: String, excluding id: String?) throws -> String {
        if let e = Validation.nameError(raw) { throw AppError(e) }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !profiles.contains(where: {
            $0.id != id && ClaudeControl.folded($0.name) == ClaudeControl.folded(name)
        }) else { throw AppError("Profil „\(name)“ už existuje.") }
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
            // ~/.claude-<x> existuje, ale ~/Library/Application Support/Claude-<x> ne: patří jinému nástroji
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
            throw AppError("~/Library/Application Support/\(folder) je symbolický odkaz nebo výchozí složka Clauda. Zvol jiný název.")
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

    /// Zapne/vypne vlastní CLAUDE_CONFIG_DIR. Projeví se při příštím spuštění profilu.
    func setSeparateCode(_ id: String, _ on: Bool) throws {
        try ensureWritable()
        guard let i = profiles.firstIndex(where: { $0.id == id }), !profiles[i].isDefault,
              let folder = profiles[i].dataFolder else { return }
        profiles[i].codeConfigFolder = on ? Self.codeFolder(forDataFolder: folder) : nil
        save()
        if on { prepareCodeConfig(profiles[i], linkClaudeMd: true) }
    }

    /// Složky, které „Odebrat a smazat data“ přesune do Koše. Ověří, že jde jen o vlastní složky profilu.
    func trashTargets(for p: Profile) throws -> [URL] {
        guard !p.isDefault, let folder = p.dataFolder, Validation.isValidDataFolder(folder) else {
            throw AppError("Neplatná datová složka profilu, nic nemažu.")
        }
        var targets: [URL] = []
        let data = Paths.appSupport.appendingPathComponent(folder, isDirectory: true)
        guard data.deletingLastPathComponent().standardizedFileURL == Paths.appSupport.standardizedFileURL,
              !ClaudeControl.sameFolder(data.path, ClaudeControl.defaultDataPath) else {
            throw AppError("Datová složka profilu je mimo očekávané místo, nic nemažu.")
        }
        targets.append(data)
        if let code = p.codeConfigFolder {
            let url = Paths.home.appendingPathComponent(code, isDirectory: true)
            guard Validation.isValidCodeFolder(code),
                  !ClaudeControl.sameFolder(url.path, Paths.defaultCodeConfig.path) else {
                throw AppError("Složka konfigurace Code je mimo očekávané místo, nic nemažu.")
            }
            targets.append(url)
        }
        return targets.filter { FileManager.default.fileExists(atPath: $0.path) || ClaudeControl.isSymlink($0.path) }
    }

    /// Odebere profil. Data přesune do Koše jen při `deleteData` a jen ty složky, které uživatel potvrdil.
    func remove(_ id: String, deleteData: Bool, confirmed: [URL]) throws {
        try ensureWritable()
        guard let p = profile(id: id), !p.isDefault else { return }
        refresh()
        if isRunning(p) { throw AppError("Profil „\(p.name)“ běží. Nejdřív ho ukonči (⌘Q v jeho okně).") }
        if deleteData, unreadableCount > 0 {
            throw AppError("Některou běžící instanci Clauda nejde rozpoznat (mohla by používat tato data), proto nic nemažu.")
        }
        var failures: [String] = []
        if deleteData {
            let targets = try trashTargets(for: p)
            guard targets.map(\.path) == confirmed.map(\.path) else {
                throw AppError("Profil se mezitím změnil, nic jsem nesmazal. Zkus to znovu.")
            }
            for url in targets {
                do {
                    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                    log.notice("Moved to Trash: \(url.path, privacy: .public)")
                } catch {
                    failures.append("\(Paths.tilde(url.path)): \(error.localizedDescription)")
                }
            }
        }
        profiles.removeAll { $0.id == id }
        save()
        refresh()
        if !failures.isEmpty {
            throw AppError("Profil je odebraný, ale tyto složky se nepodařilo přesunout do Koše:\n" + failures.joined(separator: "\n"))
        }
    }

    /// Založí složku pro CLAUDE_CONFIG_DIR. Při zakládání profilu do ní nasměruje odkaz
    /// na ~/.claude/CLAUDE.md, projects a skills (stejné instrukce, paměť projektů a skilly).
    func prepareCodeConfig(_ p: Profile, linkClaudeMd: Bool) {
        guard let path = p.codeConfigPath, !ClaudeControl.isSymlink(path) else { return }
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard linkClaudeMd else { return }
        // sdílené s výchozím ~/.claude: osobní instrukce, paměť a historie projektů, skilly
        for name in ["CLAUDE.md", "projects", "skills"] {
            let source = Paths.defaultCodeConfig.appendingPathComponent(name)
            let link = dir.appendingPathComponent(name)
            let linkExists = ClaudeControl.isSymlink(link.path) || fm.fileExists(atPath: link.path)
            if fm.fileExists(atPath: source.path), !linkExists {
                try? fm.createSymbolicLink(at: link, withDestinationURL: source)
            }
        }
    }

    // MARK: - Přihlášení s dočasným ukončením ostatních instancí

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

    // MARK: - Spouštění po přihlášení

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            clearError()
        } catch {
            report("Spouštění po přihlášení nejde \(on ? "zapnout" : "vypnout"): \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: - Úklid po starší verzi

    /// Starší verze vytvářela spouštěče „Claude <Název>.app“ v ~/Applications. Přesune je do Koše
    /// (jen ty se značkou Claude++ a identifikátorem spouštěče, nic jiného).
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

    // MARK: - Adresa claudeplusplus://open?id=…

    /// Jediná podporovaná adresa: přenese do popředí nebo spustí profil podle přesného id.
    /// Nic jiného (nastavení, mazání, přihlašování) zvenku spustit nejde.
    func handle(url: URL) {
        guard url.scheme == "claudeplusplus", url.host == "open", NSApp.modalWindow == nil,
              let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value,
              let p = profile(id: id) else {
            // macOS aplikaci kvůli adrese aktivoval; neplatnou adresu ignorujeme a vrátíme zaměření
            if NSApp.modalWindow == nil, !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeKey }) { NSApp.hide(nil) }
            log.notice("Ignored URL \(url.absoluteString, privacy: .private)")
            return
        }
        open(p)
    }

    /// Chybu z akce, kterou uživatel právě spustil, ukáže i v dialogu (nabídka už je zavřená).
    private func refuse(_ message: String, _ interactive: Bool) {
        report(message)
        if interactive { Alerts.info("Profil nejde otevřít", message, style: .warning) }
    }

    /// Smaže hlášku po úspěšné akci; chybu konfigurace nechá, dokud není opravená.
    func clearError() {
        if !configBroken { lastError = nil }
    }

    func report(_ message: String) {
        lastError = message
        log.error("\(message, privacy: .public)")
    }
}
