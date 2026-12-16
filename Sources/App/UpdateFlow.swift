import AppKit

/// Stažená aktualizace Clauda, která čeká na instalaci.
struct PendingUpdate: Equatable {
    /// Verze, která se nainstaluje.
    let version: String
    /// Verze, která je teď v /Applications.
    let installed: String
    /// Stažený balíček je na disku. Claude ho při další kontrole aktualizací maže, i když ShipIt dál čeká;
    /// pak se aktualizace nenainstaluje a Claude ji stáhne znovu až po svém restartu.
    let ready: Bool
}

/// Aktualizace Clauda (Squirrel.Mac / ShipIt), jen čtení.
///
/// Claude po stažení aktualizace spustí ShipIt, který čeká, až skončí VŠECHNY procesy Claude.app,
/// a teprve pak vymění aplikaci. „Relaunch to update“ ale ukončí jen jednu instanci, takže při více
/// profilech se aktualizace nepoužije a ukončený profil se jen znovu spustí. Po instalaci ShipIt
/// spustí Clauda bez parametrů, tedy jen výchozí profil.
/// Čtení souborů, které může kdokoli s právy uživatele podvrhnout: jen běžný soubor (ne odkaz, roura,
/// zařízení), velikost se kontroluje před čtením a čte se nejvýš `max` bajtů (u `tail` z konce souboru).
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

    /// Čas změny a velikost (pro mezipaměť), bez následování odkazů.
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
    /// Skutečná cesta je …/Claude.app/Contents/Frameworks/Squirrel.framework/Versions/A/Resources/ShipIt.
    private static func isClaudeShipIt(_ path: String) -> Bool {
        path.contains("Claude.app/Contents/Frameworks/Squirrel.framework/") && path.hasSuffix("/Resources/ShipIt")
    }

    /// Verze aplikace přečtená přímo z Info.plist (Bundle si hodnoty pamatuje a po aktualizaci by lhal).
    static func version(of app: URL) -> String? {
        guard let data = SafeFile.read(app.appendingPathComponent("Contents/Info.plist"), max: 1_000_000),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return plist["CFBundleShortVersionString"] as? String
    }

    static func installedVersion() -> String? {
        ClaudeControl.appURL.flatMap(version(of:))
    }

    /// Běžící procesy ShipIt z balíčku Clauda (během instalace může být balíček dočasně přesunutý).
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

    /// ShipIt opravdu skončil: nenalezen ani při druhé kontrole o 3 s později (launchd ho může restartovat).
    static func shipItFinished() async -> Bool {
        guard shipItPIDs().isEmpty else { return false }
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        return shipItPIDs().isEmpty
    }

    /// Čekající aktualizace: ShipIt Clauda běží a čeká na ukončení všech instancí.
    static func pending() -> PendingUpdate? {
        guard !shipItPIDs().isEmpty,
              let state = readState(),
              state["bundleIdentifier"] as? String == ClaudeControl.bundleID,
              let current = installedVersion() else { return nil }
        // balíček se čte jen ze složky ShipItu (stavový soubor může kdokoli přepsat)
        let cache = cacheFolder.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        let bundle = (state["updateBundleURL"] as? String).flatMap(URL.init(string:))
            .flatMap { $0.isFileURL && !$0.path.contains("/../")
                && $0.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(cache) ? $0 : nil }
        let bundleVersion = bundle.flatMap(version(of:))
        let new = bundleVersion ?? lastDownloadedVersion() ?? "novou verzi"
        guard new != current else { return nil }
        return PendingUpdate(version: new, installed: current, ready: bundleVersion != nil)
    }

    /// Stavový soubor ShipItu je JSON (navzdory příponě .plist); pro jistotu se přečte i jako plist.
    static func readState() -> [String: Any]? {
        guard let data = SafeFile.read(stateFile, max: 1_000_000) else { return nil }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return json }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    /// Časy, kdy se nějaká instance ukončovala kvůli aktualizaci („beforeQuitForUpdate“ v logu Clauda).
    /// Log je společný pro všechny instance, proto se páruje s časem ukončení procesu.
    static func quitForUpdateTimes() -> [Date] {
        let log = Paths.home.appendingPathComponent("Library/Logs/Claude/main.log")
        guard let data = SafeFile.read(log, max: 1_000_000, tail: true) else { return [] }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return String(decoding: data, as: UTF8.self).split(separator: "\n")
            .filter { $0.contains("beforeQuitForUpdate handler fired") }
            .compactMap { formatter.date(from: String($0.prefix(19))) }
    }

    /// Ukončila se instance právě kvůli aktualizaci? (záznam v logu nejvýš 60 s před ukončením – Claude se může
    /// ještě zeptat, jestli přerušit běžící práci; počítá se jen, když čeká instalátor aktualizace)
    static func quitForUpdate(at end: Date) -> Bool {
        quitForUpdateTimes().contains { $0 <= end.addingTimeInterval(2) && $0 >= end.addingTimeInterval(-60) }
    }

    /// Poslední stažená verze podle logu Clauda (jen čtení konce souboru), když už balíček na disku není.
    private static var downloadedCache: (key: String, version: String?)?

    static func lastDownloadedVersion() -> String? {
        // log se při 10 MB přejmenuje na main1.log (a starší dál), proto i předchozí soubor
        let logs = ["main.log", "main1.log"].map { Paths.home.appendingPathComponent("Library/Logs/Claude/\($0)") }
        let key = logs.map { SafeFile.stamp($0) ?? "-" }.joined(separator: "|")
        if let cached = downloadedCache, cached.key == key { return cached.version }
        let version = logs.lazy.compactMap { lastDownloadedVersion(in: $0) }.first
        downloadedCache = (key, version)
        return version
    }

    private static func lastDownloadedVersion(in log: URL) -> String? {
        guard let data = SafeFile.read(log, max: 4_000_000, tail: true) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        let pattern = #"Update downloaded and ready to install \{ releaseName: 'Claude ([0-9][0-9.]*)' \}"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}

/// „Aktualizovat Clauda“: ukončí všechny instance, počká na instalaci a spustí znovu profily, které běžely.
@MainActor
enum UpdateFlow {
    static func start() {
        let store = ProfileStore.shared
        store.refresh()
        store.refreshUpdate()
        guard !store.isUpdating else { return }
        guard let shown = store.pendingUpdate else {
            Alerts.info("Žádná aktualizace nečeká", "Claude teď nemá staženou aktualizaci, která by čekala na instalaci.")
            return
        }
        guard store.unreadableCount == 0 else {
            Alerts.info("Aktualizaci teď nespustím",
                        "Některou běžící instanci Clauda nejde rozpoznat, takže bych ji po aktualizaci nemusel správně spustit. Zkus to za chvíli znovu.",
                        style: .warning)
            return
        }
        var running = store.profiles.filter { store.isRunning($0) }
        let othersShown = store.otherInstances
        let shownPaths = Set(store.instances.map { ClaudeControl.folded($0.dataPath) })
        let nothingRuns = running.isEmpty && othersShown.isEmpty
        let names = (running.map { "„\($0.name)“" } + othersShown.map { Paths.tilde($0.dataPath) }).joined(separator: ", ")

        let alert = NSAlert()
        alert.messageText = "Aktualizovat Clauda na \(shown.version)?"
        let refetch = shown.ready ? "" : "\n\nStažená aktualizace už na disku není (Claude ji při kontrole aktualizací smazal). "
            + "Po restartu ji Claude stáhne znovu a Claude++ pak nabídne dokončení."
        alert.informativeText = nothingRuns
            ? "Žádný profil neběží. Aktualizace se nainstaluje hned a pak se spustí výchozí profil."
            : """
            Aktualizace se nainstaluje, až budou ukončené všechny instance Clauda. Claude++ teď ukončí \
            \(names) stejně jako ⌘Q, počká na instalaci (obvykle do minuty) a pak je znovu spustí, \
            každý se svými daty.

            Rozdělaná práce v nich se přeruší (běžící úlohy v Code nebo Coworku). Pokud se Claude při \
            ukončení na něco zeptá, odpověz mu.
            """ + refetch
        alert.addButton(withTitle: "Aktualizovat")
        Alerts.addCancel(alert)
        guard Alerts.run(alert) == .alertFirstButtonReturn else { return }

        // stav se během dialogu mohl změnit: vše znovu z jednoho čerstvého snímku
        store.refresh()
        store.refreshUpdate()
        let sameInstances = Set(store.instances.map { ClaudeControl.folded($0.dataPath) }) == shownPaths
        guard sameInstances, !store.isUpdating, !store.isRelaunchingAfterUpdate, let update = store.pendingUpdate, update.version == shown.version,
              store.unreadableCount == 0 else {
            Alerts.info("Aktualizaci teď nespustím",
                        "Během dialogu se stav změnil (spustil nebo ukončil se profil, aktualizace už nečeká, nebo některou instanci nejde rozpoznat). "
                        + "Zkus to znovu.", style: .warning)
            return
        }
        running = store.profiles.filter { store.isRunning($0) }
        let others = store.otherInstances
        let front = store.frontProfile
        let instances = store.instances
        // když nic neběží, ShipIt po instalaci Clauda sám nespustí; spustí se aspoň výchozí profil
        if running.isEmpty && others.isEmpty, let def = store.profiles.first(where: \.isDefault) { running = [def] }
        // instance, které se kvůli téže aktualizaci ukončily dřív (noční instalace, Relaunch to update),
        // zůstávají v seznamu odložených spuštění a spustí se, až instalátor skončí
        store.isUpdating = true
        log.notice("Update flow: quitting \(instances.count) instance(s) for Claude \(update.version, privacy: .public)")
        Task {
            await perform(update: update, instances: instances, running: running, others: others, front: front)
            store.isUpdating = false
            store.refresh()
            store.refreshUpdate()                        // odložená spuštění, až ShipIt skončí
        }
    }

    private static func sleep(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private static func perform(update: PendingUpdate, instances: [ClaudeControl.Instance], running: [Profile],
                                others: [ClaudeControl.Instance], front: Profile?) async {
        let store = ProfileStore.shared

        // 1) běžné ukončení všech instancí (jako ⌘Q). Když v instanci ještě něco běží (relace v Code,
        //    terminál), Claude ukončení odmítne a v okně se zeptá, jestli práci přerušit. To okno proto
        //    Claude++ přenese dopředu, ať je otázka vidět, a čeká, dokud uživatel neodpoví.
        for inst in instances { inst.app.terminate() }
        let start = Date()
        var surfaced: pid_t?
        var lastAsk = Date()
        while instances.contains(where: { !$0.app.isTerminated }) {
            let stuck = instances.filter { !$0.app.isTerminated }
            if Date().timeIntervalSince(start) > 4, let first = stuck.first, surfaced != first.pid {
                surfaced = first.pid
                log.notice("Update flow: instance \(first.pid) still running, bringing its window forward")
                ClaudeControl.bringToFront(first.app)
            }
            if Date().timeIntervalSince(lastAsk) > 240 {
                let names = stuck.map { "„\(store.label(forDataPath: $0.dataPath))“" }.joined(separator: ", ")
                let alert = NSAlert()
                alert.messageText = "Čekám na ukončení Clauda"
                alert.informativeText = "Profily \(names) se zatím neukončily. Claude se v jejich okně nejspíš ptá, jestli přerušit "
                    + "běžící práci – odpověz mu tam (nebo ho ukonči ⌘Q). Aktualizace pak pokračuje sama."
                alert.addButton(withTitle: "Čekat dál")
                alert.addButton(withTitle: "Zrušit aktualizaci")
                if Alerts.run(alert) == .alertSecondButtonReturn {
                    log.notice("Update flow: cancelled while waiting for quit")
                    await relaunch(running: running, others: others, front: front)
                    return
                }
                lastAsk = Date()
                surfaced = nil                                // znovu ukázat okno s otázkou
            }
            await sleep(0.5)
        }

        // 2) ShipIt teď vymění aplikaci (a případně sám spustí výchozí profil); do jeho konce nic nespouštět
        let installStart = Date()
        let installLimit: Double = update.ready ? 180 : 60    // bez balíčku nemá co instalovat
        var shipItDone = false
        while Date().timeIntervalSince(installStart) < installLimit {
            if await ClaudeUpdate.shipItFinished() { shipItDone = true; break }
            await sleep(0.5)
        }
        let installed = ClaudeUpdate.installedVersion()
        log.notice("Update flow: ShipIt done=\(shipItDone), installed \(installed ?? "?", privacy: .public)")

        // ShipIt ještě běží: teď nic nespouštět, jinak by po jeho dokončení mohl vzniknout druhý výchozí profil.
        // Profily se spustí, až ShipIt skončí (stejná cesta jako po noční aktualizaci).
        guard shipItDone else {
            store.deferRelaunch(running.map { ($0.dataPath, $0.codeConfigPath) } + others.map { ($0.dataPath, $0.codeConfigDir) })
            Alerts.info("Instalátor Clauda ještě pracuje",
                        "Aktualizace se ještě instaluje. Profily (\(running.map(\.name).joined(separator: ", "))) spustím znovu, "
                        + "až instalátor skončí. Kdyby se nespustily, otevři je z nabídky Claude++.", style: .warning)
            return
        }

        // 3) znovu spustit profily, které běžely, a dát dopředu ten, který byl vepředu
        await relaunch(running: running, others: others, front: front, waitForShipItDefault: true)

        // 4) výsledek
        store.refresh()
        let missing = running.filter { !store.isRunning($0) }.map(\.name)
        let missingNote = missing.isEmpty ? "" : "\n\nNepodařilo se znovu spustit: \(missing.joined(separator: ", ")). Otevři je z nabídky Claude++."
        if !update.ready, installed != update.version, let installed {
            store.isUpdating = false                     // během čekání na nové stažení jdou profily otevírat
            let retry = await offerRetry(installed: installed)
            store.refresh()
            guard let again = retry, store.unreadableCount == 0, !store.isRelaunchingAfterUpdate else {
                if retry != nil {
                    Alerts.info("Aktualizaci teď nedokončím", "Některou instanci nejde rozpoznat nebo právě probíhá spouštění. "
                                + "Zvol Aktualizovat Clauda v nabídce za chvíli znovu.", style: .warning)
                }
                return
            }
            // druhé kolo s čerstvě staženým balíčkem (profily, které teď běží, a ten vepředu)
            store.isUpdating = true
            let runningNow = store.profiles.filter { store.isRunning($0) }
            await perform(update: again, instances: store.instances, running: runningNow,
                          others: store.otherInstances, front: store.frontProfile ?? front)
            return
        }
        if installed == update.version {
            Alerts.info("Claude je aktualizovaný na \(update.version)",
                        "Znovu spuštěné profily: \(running.map(\.name).joined(separator: ", "))." + missingNote)
        } else {
            Alerts.info("Aktualizace se nenainstalovala",
                        "Claude je pořád ve verzi \(installed ?? "?")\(shipItDone ? "" : " a instalátor ještě nedoběhl"). "
                        + "Profily jsou znovu spuštěné. Claude aktualizaci zkusí znovu sám." + missingNote, style: .warning)
        }
    }

    /// Když se aktualizace nenainstalovala, protože balíček na disku chyběl, Claude ji po startu stáhne znovu.
    /// Počká na to (nejvýš 5 minut) a nabídne dokončení. Vrací novou aktualizaci, když ji uživatel potvrdil.
    private static func offerRetry(installed: String) async -> PendingUpdate? {
        let start = Date()
        while Date().timeIntervalSince(start) < 300 {
            await sleep(5)
            if let again = ClaudeUpdate.pending(), again.ready {
                let alert = NSAlert()
                alert.messageText = "Claude aktualizaci stáhl znovu"
                alert.informativeText = "Napoprvé se nenainstalovala (Claude je pořád ve verzi \(installed)), protože stažený balíček "
                    + "Claude mezitím smazal. Teď je \(again.version) připravená. Dokončit aktualizaci? Profily se znovu restartují."
                alert.addButton(withTitle: "Dokončit aktualizaci")
                Alerts.addCancel(alert)
                return Alerts.run(alert) == .alertFirstButtonReturn ? again : nil
            }
        }
        return nil
    }

    /// Spustí profily (výchozí první) a ostatní instance, které běžely před aktualizací; nic, co už běží.
    private static func relaunch(running: [Profile], others: [ClaudeControl.Instance], front: Profile?,
                                 waitForShipItDefault: Bool = false) async {
        let store = ProfileStore.shared
        // proces, který právě končí, chvíli nejde přečíst; do té doby by se nic nespustilo
        let readableBy = Date().addingTimeInterval(30)
        store.refresh()
        while store.unreadableCount > 0, Date() < readableBy {
            await sleep(0.5)
            store.refresh()
        }
        for p in running.sorted(by: { $0.isDefault && !$1.isDefault }) {
            store.refresh()
            if p.isDefault, waitForShipItDefault {
                // výchozí profil spouští po instalaci ShipIt sám; počkat (nejvýš 30 s), ať nevzniknou dva
                let until = Date().addingTimeInterval(30)
                while !store.isRunning(p), Date() < until {
                    await sleep(0.5)
                    store.refresh()
                }
            }
            if store.isRunning(p) { continue }
            store.open(p, interactive: false, fromUpdate: true)
            let deadline = Date().addingTimeInterval(20)
            while !store.isRunning(p), Date() < deadline {
                await sleep(0.5)
                store.refresh()
            }
        }
        for inst in others {
            store.launchFolder(inst.dataPath, codeConfigDir: inst.codeConfigDir, fromUpdate: true)
        }
        if let front {
            await sleep(2)                               // okno se po startu teprve vytváří
            store.refresh()
            if let inst = store.instance(for: front) { ClaudeControl.bringToFront(inst.app) }
        }
    }
}
