import AppKit

@MainActor
enum Alerts {
    @discardableResult
    static func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        NSApp.activate()
        return alert.runModal()
    }

    static func info(_ title: String, _ text: String, style: NSAlert.Style = .informational) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.alertStyle = style
        alert.addButton(withTitle: "OK")
        run(alert)
    }

    static func error(_ error: Error) {
        info("Nepovedlo se", error.localizedDescription, style: .warning)
    }

    static func addCancel(_ alert: NSAlert) {
        let cancel = alert.addButton(withTitle: "Zrušit")
        cancel.keyEquivalent = "\u{1b}"
    }
}

/// „Přihlásit profil“: upozorní na přihlášení e-mailem a volitelně dočasně ukončí ostatní instance.
@MainActor
enum LoginFlow {
    static func start(_ p: Profile) {
        let store = ProfileStore.shared
        store.refresh()
        let others = store.instances.filter { !ClaudeControl.sameFolder($0.dataPath, p.dataPath) }
        let names = others.map { "„\(store.label(forDataPath: $0.dataPath))“" }.joined(separator: ", ")
        let canQuitOthers = !others.isEmpty && store.unreadableCount == 0

        var text: String
        if others.isEmpty && store.unreadableCount == 0 {
            text = "Profil se otevře ve vlastním okně Clauda. Jiná instance Clauda neběží, takže můžeš použít "
                + "jakékoli přihlášení, i přes Google."
        } else {
            text = """
            Profil se otevře ve vlastním okně Clauda. Přihlas se v něm e-mailem (Continue with email) \
            a ověřovací kód z e-mailu zadej přímo do tohoto okna.

            Přihlášení přes Google se vrací do aplikace odkazem claude://, který macOS předá jen jedné \
            z běžících instancí Clauda, takže by se přihlásil jiný profil.
            """
            if store.unreadableCount > 0 {
                text += "\n\nOstatní instance teď nejde bezpečně ukončit, protože některou z nich nejde rozpoznat."
            }
        }
        if canQuitOthers {
            text += """


            Pro přihlášení přes Google můžu ostatní instance (\(names)) dočasně ukončit \
            a po přihlášení je znovu spustit. Rozdělaná práce v nich (běžící úlohy v Code nebo Coworku) se přeruší.
            """
        }

        let alert = NSAlert()
        alert.messageText = "Přihlášení profilu „\(p.name)“"
        alert.informativeText = text
        alert.addButton(withTitle: store.isRunning(p) ? "Přepnout na profil" : "Otevřít profil")
        if canQuitOthers { alert.addButton(withTitle: "Ukončit ostatní a otevřít") }
        Alerts.addCancel(alert)

        let response = Alerts.run(alert)
        if response == .alertFirstButtonReturn {
            store.open(p)
        } else if canQuitOthers, response == .alertSecondButtonReturn {
            Task { await quitOthersAndOpen(p, others: others) }
        }
    }

    private static func quitOthersAndOpen(_ p: Profile, others: [ClaudeControl.Instance]) async {
        let store = ProfileStore.shared
        log.notice("Login flow: quitting \(others.count) other instance(s)")
        for inst in others { inst.app.terminate() }

        let deadline = Date().addingTimeInterval(30)
        while others.contains(where: { !$0.app.isTerminated }), Date() < deadline {
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        let quit = others.filter { $0.app.isTerminated }
        let stuck = others.filter { !$0.app.isTerminated }
        // zapamatovat (i na disk) až ty, které se opravdu ukončily; další přihlášení se přidá k nim
        store.addPendingLogin(profile: p, relaunch: quit.map {
            PendingLogin.Relaunch(dataPath: $0.dataPath, codeConfigDir: $0.codeConfigDir,
                                  label: store.label(forDataPath: $0.dataPath))
        })
        store.refresh()

        if stuck.isEmpty {
            Alerts.info("Přihlas se v okně profilu „\(p.name)“",
                        "Teď běží jen tento profil, takže se k němu vrátí i přihlášení přes Google. "
                        + "Až budeš přihlášený, otevři nabídku Claude++ v liště a zvol „Dokončit přihlášení“ – "
                        + "ostatní profily se znovu spustí.")
        } else {
            let names = stuck.map { "„\(store.label(forDataPath: $0.dataPath))“" }.joined(separator: ", ")
            Alerts.info("Některé instance se neukončily",
                        "Instance \(names) stále běží (možná se ptá na potvrzení). Zavři je ručně (⌘Q), "
                        + "jinak se přihlášení přes Google může vrátit do nich.", style: .warning)
        }
        store.open(p)
    }

    /// Znovu spustí instance ukončené kvůli přihlášení (jen ty, které mezitím samy neběží).
    static func finish() {
        let store = ProfileStore.shared
        guard store.pendingLogin != nil else { return }
        store.refresh()
        guard store.unreadableCount == 0 else {
            Alerts.info("Zatím nic nespouštím",
                        "Některou běžící instanci Clauda nejde rozpoznat. Zkus „Dokončit přihlášení“ za chvíli znovu.", style: .warning)
            return
        }
        guard !store.isUpdating, !store.isRelaunchingAfterUpdate else {
            Alerts.info("Zatím nic nespouštím", "Probíhá aktualizace Clauda nebo spouštění profilů po ní. Zkus „Dokončit přihlášení“ za chvíli znovu.", style: .warning)
            return
        }
        guard let pending = store.takePendingLogin() else { return }
        var started: [String] = []
        for r in pending.relaunch {
            // jen absolutní cesta, žádný symbolický odkaz, nic, co už běží nebo se právě spouští
            guard r.dataPath.hasPrefix("/"), !ClaudeControl.isSymlink(r.dataPath),
                  !started.contains(where: { ClaudeControl.sameFolder($0, r.dataPath) }),
                  !store.instances.contains(where: { ClaudeControl.sameFolder($0.dataPath, r.dataPath) }) else { continue }
            started.append(r.dataPath)
            store.launchFolder(r.dataPath, codeConfigDir: r.codeConfigDir)
        }
    }
}

/// Odebrání profilu: data se mažou (přesunem do Koše) jen po dvojím výslovném potvrzení
/// a jen přesně ty složky, které dialog ukázal.
@MainActor
enum RemoveFlow {
    static func run(_ p: Profile) {
        let store = ProfileStore.shared
        guard !p.isDefault else { return }
        store.refresh()
        if store.isRunning(p) {
            Alerts.info("Profil „\(p.name)“ běží", "Nejdřív ho ukonči (⌘Q v jeho okně), pak ho můžeš odebrat.", style: .warning)
            return
        }
        let targets: [URL]
        do { targets = try store.trashTargets(for: p) } catch { Alerts.error(error); return }
        let list = targets.isEmpty ? "• (žádné složky zatím neexistují)" : targets.map { "• " + Paths.tilde($0.path) }.joined(separator: "\n")

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Odebrat profil „\(p.name)“?"
        alert.informativeText = """
        Data profilu (přihlášení, historie, nastavení):
        \(list)

        Data můžeš ponechat – nový profil s názvem „\(p.dataFolder.map { String($0.dropFirst("Claude-".count)) } ?? p.name)“ je později použije znovu.
        """
        alert.addButton(withTitle: "Odebrat, data ponechat")
        Alerts.addCancel(alert)
        let delete = alert.addButton(withTitle: "Odebrat a smazat data…")
        delete.hasDestructiveAction = true

        switch Alerts.run(alert) {
        case .alertFirstButtonReturn:
            do { try store.remove(p.id, deleteData: false, confirmed: []) } catch { Alerts.error(error) }
        case .alertThirdButtonReturn:
            let confirm = NSAlert()
            confirm.alertStyle = .critical
            confirm.messageText = "Opravdu smazat data profilu „\(p.name)“?"
            confirm.informativeText = """
            Tyto složky se přesunou do Koše:
            \(list)

            Profil se tím odhlásí a přijde o svou historii. Dokud Koš nevysypeš, jdou složky vrátit.
            """
            Alerts.addCancel(confirm)                       // výchozí tlačítko (Return) je Zrušit
            let ok = confirm.addButton(withTitle: "Přesunout do Koše")
            ok.hasDestructiveAction = true
            if Alerts.run(confirm) == .alertSecondButtonReturn {
                do { try store.remove(p.id, deleteData: true, confirmed: targets) } catch { Alerts.error(error) }
            }
        default:
            break
        }
    }
}

/// Přejmenování profilu (datová složka zůstává stejná).
@MainActor
enum RenameFlow {
    static func run(_ p: Profile) {
        let alert = NSAlert()
        alert.messageText = "Přejmenovat profil „\(p.name)“"
        alert.informativeText = "Mění se jen název v Claude++. Datová složka i přihlášení zůstanou."
        let field = NSTextField(string: p.name)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Přejmenovat")
        Alerts.addCancel(alert)
        alert.window.initialFirstResponder = field
        guard Alerts.run(alert) == .alertFirstButtonReturn else { return }
        do {
            try ProfileStore.shared.rename(p.id, to: field.stringValue)
        } catch {
            Alerts.error(error)
        }
    }
}
