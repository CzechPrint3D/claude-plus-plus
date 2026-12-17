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
        info(String(localized: "Something went wrong"), error.localizedDescription, style: .warning)
    }

    static func addCancel(_ alert: NSAlert) {
        let cancel = alert.addButton(withTitle: String(localized: "Cancel"))
        cancel.keyEquivalent = "\u{1b}"
    }
}

/// “Sign In to a Profile”: points out email sign-in and optionally quits the other instances temporarily.
@MainActor
enum LoginFlow {
    static func start(_ p: Profile) {
        let store = ProfileStore.shared
        store.refresh()
        let others = store.instances.filter { !ClaudeControl.sameFolder($0.dataPath, p.dataPath) }
        let names = others.map { String(localized: "“\(store.label(forDataPath: $0.dataPath))”") }.joined(separator: ", ")
        let canQuitOthers = !others.isEmpty && store.unreadableCount == 0

        var text: String
        if others.isEmpty && store.unreadableCount == 0 {
            text = String(localized: """
            The profile opens in its own Claude window. No other Claude instance is running, so you can use \
            any sign-in method, including Google.
            """)
        } else {
            text = String(localized: """
            The profile opens in its own Claude window. Sign in there with email (Continue with email) \
            and enter the verification code from the email directly in that window.

            Google sign-in returns to the app through a claude:// link, which macOS passes to only one \
            of the running Claude instances, so a different profile would get signed in.
            """)
            if store.unreadableCount > 0 {
                text += "\n\n" + String(localized: "The other instances can’t be quit safely right now because one of them can’t be identified.")
            }
        }
        if canQuitOthers {
            text += "\n\n" + String(localized: """
            To sign in with Google, Claude++ can temporarily quit the other instances (\(names)) \
            and reopen them after you sign in. Work in progress in them (running tasks in Code or Cowork) will be interrupted.
            """)
        }

        let alert = NSAlert()
        alert.messageText = String(localized: "Sign in to profile “\(p.name)”")
        alert.informativeText = text
        alert.addButton(withTitle: store.isRunning(p) ? String(localized: "Switch to Profile") : String(localized: "Open Profile"))
        if canQuitOthers { alert.addButton(withTitle: String(localized: "Quit Others and Open")) }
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
        // remember (on disk too) only those that really quit; another sign-in is added to them
        store.addPendingLogin(profile: p, relaunch: quit.map {
            PendingLogin.Relaunch(dataPath: $0.dataPath, codeConfigDir: $0.codeConfigDir,
                                  label: store.label(forDataPath: $0.dataPath))
        })
        store.refresh()

        if stuck.isEmpty {
            Alerts.info(String(localized: "Sign in using the window of profile “\(p.name)”"),
                        String(localized: """
                        Only this profile is running now, so Google sign-in will return to it too. \
                        Once you’re signed in, open the Claude++ menu in the menu bar and choose “Finish Sign-In” — \
                        the other profiles will reopen.
                        """))
        } else {
            let names = stuck.map { String(localized: "“\(store.label(forDataPath: $0.dataPath))”") }.joined(separator: ", ")
            Alerts.info(String(localized: "Some instances didn’t quit"),
                        String(localized: """
                        The instances \(names) are still running (one may be asking for confirmation). Quit them manually (⌘Q); \
                        otherwise Google sign-in might return to them.
                        """), style: .warning)
        }
        store.open(p)
    }

    /// Reopens the instances quit for the sign-in (only those that aren't already running again).
    static func finish() {
        let store = ProfileStore.shared
        guard store.pendingLogin != nil else { return }
        store.refresh()
        guard store.unreadableCount == 0 else {
            Alerts.info(String(localized: "Not reopening anything yet"),
                        String(localized: "A running Claude instance can’t be identified. Try “Finish Sign-In” again in a moment."), style: .warning)
            return
        }
        guard !store.isUpdating, !store.isRelaunchingAfterUpdate else {
            Alerts.info(String(localized: "Not reopening anything yet"),
                        String(localized: "Claude is being updated or profiles are reopening after an update. Try “Finish Sign-In” again in a moment."), style: .warning)
            return
        }
        guard let pending = store.takePendingLogin() else { return }
        var started: [String] = []
        for r in pending.relaunch {
            // only an absolute path, no symbolic link, nothing already running or being opened
            guard r.dataPath.hasPrefix("/"), !ClaudeControl.isSymlink(r.dataPath),
                  !started.contains(where: { ClaudeControl.sameFolder($0, r.dataPath) }),
                  !store.instances.contains(where: { ClaudeControl.sameFolder($0.dataPath, r.dataPath) }) else { continue }
            started.append(r.dataPath)
            store.launchFolder(r.dataPath, codeConfigDir: r.codeConfigDir)
        }
    }
}

/// Removing a profile: data is deleted (moved to the Trash) only after two explicit confirmations,
/// and only exactly the folders the dialog showed.
@MainActor
enum RemoveFlow {
    static func run(_ p: Profile) {
        let store = ProfileStore.shared
        guard !p.isDefault else { return }
        store.refresh()
        if store.isRunning(p) {
            Alerts.info(String(localized: "Profile “\(p.name)” is running"),
                        String(localized: "Quit it first (⌘Q in its window), then you can remove it."), style: .warning)
            return
        }
        let targets: [URL]
        do { targets = try store.trashTargets(for: p) } catch { Alerts.error(error); return }
        let list = targets.isEmpty ? "• " + String(localized: "(no folders exist yet)") : targets.map { "• " + Paths.tilde($0.path) }.joined(separator: "\n")

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Remove profile “\(p.name)”?")
        let reuseName = p.dataFolder.map { String($0.dropFirst("Claude-".count)) } ?? p.name
        alert.informativeText = String(localized: """
        Profile data (sign-in, history, settings):
        \(list)

        You can keep the data — a new profile named “\(reuseName)” will reuse it later.
        """)
        alert.addButton(withTitle: String(localized: "Remove, Keep Data"))
        Alerts.addCancel(alert)
        let delete = alert.addButton(withTitle: String(localized: "Remove and Delete Data…"))
        delete.hasDestructiveAction = true

        switch Alerts.run(alert) {
        case .alertFirstButtonReturn:
            do { try store.remove(p.id, deleteData: false, confirmed: []) } catch { Alerts.error(error) }
        case .alertThirdButtonReturn:
            let confirm = NSAlert()
            confirm.alertStyle = .critical
            confirm.messageText = String(localized: "Are you sure you want to delete the data of profile “\(p.name)”?")
            confirm.informativeText = String(localized: """
            These folders will be moved to the Trash:
            \(list)

            The profile will be signed out and lose its history. You can restore the folders until you empty the Trash.
            """)
            Alerts.addCancel(confirm)                       // the default button (Return) is Cancel
            let ok = confirm.addButton(withTitle: String(localized: "Move to Trash"))
            ok.hasDestructiveAction = true
            if Alerts.run(confirm) == .alertSecondButtonReturn {
                do { try store.remove(p.id, deleteData: true, confirmed: targets) } catch { Alerts.error(error) }
            }
        default:
            break
        }
    }
}

/// Renaming a profile (the data folder stays the same).
@MainActor
enum RenameFlow {
    static func run(_ p: Profile) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Rename profile “\(p.name)”")
        alert.informativeText = String(localized: "Only the name in Claude++ changes. The data folder and sign-in stay the same.")
        let field = NSTextField(string: p.name)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "Rename"))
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
