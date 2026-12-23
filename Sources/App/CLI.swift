import AppKit
import ServiceManagement

/// Setup commands for Terminal and AI agents (`ClaudePlusPlus --help`).
///
/// They apply the same checks as the Manage Profiles window. A running Claude++ picks up the changes by itself
/// (it watches profiles.json). A command never deletes a profile's data: that is only possible in the app,
/// after two confirmations, and only to the Trash.
@MainActor
enum CLI {
    static let help = """
    Claude++ – commands for setup (for people and AI agents). Output is always English; the app's own
    language is set with --language.

      --list [--json]                          profiles, running state, account domain, settings
      --add-profile NAME [--color C] [--shared-code-settings]
                                               new profile; by default it gets its own Claude Code settings
      --rename PROFILE NEW_NAME
      --set-color PROFILE C                    C = #RRGGBB or a palette name (see below)
      --remove-profile PROFILE                 removes it from Claude++ and KEEPS its data
      --open PROFILE                           bring its window to front, or start it (e.g. to sign in)
      --account-color LABEL C DOMAIN[,DOMAIN]  profiles signed in with these e-mail domains get color C
      --remove-account-color LABEL
      --launch-at-login on|off|status
      --offer-updates on|off|status            offer new Claude++ versions from GitHub
      --language auto|en|cs|status             language of the app (auto = like macOS)
      --appearance auto|light|dark|status      appearance of the app's windows
      --update [--no-launch]                   install the latest Claude++ from GitHub now (verified), restart it
      --diagnose                               Claude version, waiting Claude update, running instances (read only)
      --check-self-update [VERSION]            latest Claude++ on GitHub, and whether it is newer (read only)
      --claude-changelog [YYYY-MM-DD]          Claude Desktop news from claude.com since a date (read only)
      --notification-clicks [LOGFILE]          notification clicks that reached a profile without that session, and
                                               the running profile that has it (read only; the app forwards them itself)

    PROFILE = profile name or id ("default" is your existing Claude). Quote names with spaces.
    A color rule for an account domain takes precedence over the profile's own color.
    Palette: orange, claude, blue, green, purple, pink, yellow, teal, red, brown, gray.
    A running Claude++ picks up changes by itself. Deleting a profile's data is possible only in the app.
    """

    private static let paletteNames: [String: String] = [
        "orange": Palette.brandOrange, "claude": Palette.claudeOrange, "blue": "#3B82F6", "green": "#22A06B",
        "purple": "#8B5CF6", "pink": "#E5487D", "yellow": "#E5A50A", "teal": "#14B8A6", "red": "#E5484D",
        "brown": "#A16207", "gray": "#6B7280", "grey": "#6B7280",
    ]

    static let commands: Set<String> = ["--help", "-h", "--list", "--add-profile", "--rename", "--set-color", "--remove-profile",
                                        "--open", "--account-color", "--remove-account-color", "--launch-at-login", "--offer-updates", "--update",
                                        "--language", "--appearance", "--notification-clicks"]

    /// Every option Claude++ understands; anything else starting with "--" is an error (exit code 2).
    static let knownOptions: Set<String> = commands.union([
        "--json", "--color", "--shared-code-settings", "--no-launch", "--diagnose", "--check-self-update", "--download",
        "--claude-changelog", "--follow", "--forward", "--front", "--render-update-preview", "--render-ui-preview", "--render-app-icon", "--render-previews",
    ])
    /// Options followed by a value (the value isn't a positional argument).
    private static let optionsWithValue: Set<String> = ["--color", "--download", "--follow"]

    /// Runs a command and returns the exit code; `nil` = no command, start the app.
    static func run(_ args: [String]) -> Int32? {
        guard let cmdIndex = args.firstIndex(where: { commands.contains($0) }) else { return nil }
        let cmd = args[cmdIndex]
        let rest = Array(args[(cmdIndex + 1)...])
        var positional: [String] = []
        var skipValue = false
        for arg in rest {
            if skipValue { skipValue = false; continue }
            if arg.hasPrefix("--") { skipValue = optionsWithValue.contains(arg); continue }
            positional.append(arg)
        }
        func option(_ name: String) -> String? {
            guard let i = rest.firstIndex(of: name), i + 1 < rest.count else { return nil }
            return rest[i + 1]
        }
        do {
            switch cmd {
            case "--help", "-h":
                print(help)
            case "--list":
                list(json: rest.contains("--json"))
            case "--add-profile":
                guard let name = positional.first else { throw AppError("Usage: --add-profile NAME [--color C] [--shared-code-settings]") }
                let store = ProfileStore.shared
                let color = try option("--color").map(color) ?? Palette.firstUnused(in: store.profiles)
                let p = try store.addProfile(name: name, color: color, separateCode: !rest.contains("--shared-code-settings"))
                print("Added profile \"\(p.name)\" (id \(p.id)), data \(Paths.tilde(p.dataPath))"
                      + (p.codeConfigPath.map { ", Claude Code settings \(Paths.tilde($0))" } ?? "") + ".")
                print("Next: sign in to it with --open \"\(p.name)\" (the user signs in in the Claude window).")
            case "--rename":
                guard positional.count >= 2 else { throw AppError("Usage: --rename PROFILE NEW_NAME") }
                let p = try profile(positional[0])
                try ProfileStore.shared.rename(p.id, to: positional[1])
                print("Renamed \"\(p.name)\" to \"\(positional[1].trimmingCharacters(in: .whitespaces))\".")
            case "--set-color":
                guard positional.count >= 2 else { throw AppError("Usage: --set-color PROFILE COLOR") }
                let p = try profile(positional[0])
                let hex = try color(positional[1])
                try ProfileStore.shared.setColor(p.id, hex)
                print("Color of \"\(p.name)\" is \(hex).")
            case "--remove-profile":
                guard let ref = positional.first else { throw AppError("Usage: --remove-profile PROFILE") }
                let p = try profile(ref)
                guard !p.isDefault else { throw AppError("The default profile cannot be removed.") }
                try ProfileStore.shared.remove(p.id, deleteData: false, confirmed: [])
                print("Removed \"\(p.name)\" from Claude++. Its data was kept in \(Paths.tilde(p.dataPath))"
                      + (p.codeConfigPath.map { " and \(Paths.tilde($0))" } ?? "")
                      + "; a new profile with the same name uses it again.")
            case "--open":
                guard let ref = positional.first else { throw AppError("Usage: --open PROFILE") }
                return try open(profile(ref))
            case "--account-color":
                guard positional.count >= 3 else { throw AppError("Usage: --account-color LABEL COLOR DOMAIN[,DOMAIN]") }
                let hex = try color(positional[1])
                let domains = positional[2].split(separator: ",").map { String($0).replacingOccurrences(of: "@", with: "") }
                try ProfileStore.shared.setAccountRule(label: positional[0], domains: domains, color: hex)
                print("Accounts @\(domains.joined(separator: ", @")) now color their profile \(hex) (\"\(positional[0])\").")
            case "--remove-account-color":
                guard let label = positional.first else { throw AppError("Usage: --remove-account-color LABEL") }
                try ProfileStore.shared.removeAccountRule(label: label)
                print("Removed the color rule \"\(label)\".")
            case "--launch-at-login":
                switch positional.first {
                case "on", "off":
                    let store = ProfileStore.shared
                    store.setLaunchAtLogin(positional.first == "on")
                    if SMAppService.mainApp.status != (positional.first == "on" ? .enabled : .notRegistered),
                       let error = store.lastError { throw AppError(error) }
                    fallthrough
                case "status", nil:
                    print("Launch at login: \(SMAppService.mainApp.status == .enabled ? "on" : "off")")
                default:
                    throw AppError("Usage: --launch-at-login on|off|status")
                }
            case "--offer-updates":
                switch positional.first {
                case "on": SelfUpdate.enabled = true
                case "off": SelfUpdate.enabled = false
                case "status", nil: break
                default: throw AppError("Usage: --offer-updates on|off|status")
                }
                print("Offer new Claude++ versions from GitHub: \(SelfUpdate.enabled ? "on" : "off") (installed \(SelfUpdate.currentVersion))")
            case "--language":
                switch positional.first {
                case "auto": AppSettings.setLanguage(.automatic, restart: false)
                case "en": AppSettings.setLanguage(.english, restart: false)
                case "cs": AppSettings.setLanguage(.czech, restart: false)
                case "status", nil: break
                default: throw AppError("Usage: --language auto|en|cs|status")
                }
                let names: [AppLanguage: String] = [.automatic: "auto (like macOS)", .english: "English", .czech: "Czech"]
                let changed = positional.first.map { $0 != "status" } ?? false
                print("Language: \(names[AppSettings.language] ?? "auto")" + (changed ? " (applies when Claude++ starts again)" : ""))
            case "--appearance":
                switch positional.first {
                case "auto": AppSettings.setAppearance(.automatic)
                case "light": AppSettings.setAppearance(.light)
                case "dark": AppSettings.setAppearance(.dark)
                case "status", nil: break
                default: throw AppError("Usage: --appearance auto|light|dark|status")
                }
                let changed = positional.first.map { $0 != "status" } ?? false
                print("Appearance: \(AppSettings.appearance.rawValue)" + (changed ? " (applies when Claude++ starts again)" : ""))
            case "--notification-clicks":
                notificationClicks(file: positional.first, follow: option("--follow").flatMap(Double.init),
                                   forward: rest.contains("--forward"), front: rest.contains("--front"))
            case "--update":
                guard !ProfileStore.updateRunningElsewhere else {
                    throw AppError("Claude++ is updating Claude right now. Run --update again when that finishes.")
                }
                return try update(launch: !rest.contains("--no-launch"))
            default:
                return nil
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    /// The same path as the Install and Restart button: download, verify, prepare, replace, start.
    /// A Claude++ running from the same place is quit first (Claude and its profiles keep running).
    /// Lists misrouted notification clicks (or follows the log for a while); `--forward` sends the last one
    /// (or, when following, each one) to the profile that has the session, as the app does.
    private static func notificationClicks(file: String?, follow: Double?, forward: Bool, front: Bool) {
        if let seconds = follow, forward || front {
            // what the app does, for a while (test): prints each click and each correction
            let guardian = NotificationFrontGuard.shared
            if front { guardian.report = { print($0) }; guardian.start() }
            if forward {
                NotificationClickRouter.shared.report = { print($0) }
                NotificationClickRouter.shared.start(testLog: file.map { URL(fileURLWithPath: $0) })
            }
            print("Watching notification clicks for \(Int(seconds)) s...")
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
            guardian.stop()
            return
        }
        let store = ProfileStore.shared
        store.refresh()
        let files = file.map { [URL(fileURLWithPath: $0)] } ?? NotificationClicks.allLogFiles()
        func report(_ d: NotificationClicks.Detection, send: Bool) {
            let owners = NotificationClicks.owners(of: d.sessionID, among: store.instances)
            let who = owners.count == 1 ? "\"\(store.label(forDataPath: owners[0].dataPath))\""
                : owners.isEmpty ? "no running profile has it" : "\(owners.count) running profiles have it"
            print("\(d.time)  \(d.sessionID.prefix(14))…  belongs to \(who)")
            if send, owners.count == 1 {
                ClaudeControl.open(link: NotificationClicks.link(for: d.sessionID), in: owners[0].app)
                RunLoop.main.run(until: Date().addingTimeInterval(1.5))
                print("  sent the session link to \"\(store.label(forDataPath: owners[0].dataPath))\" (pid \(owners[0].pid))")
            }
        }
        if let follow {
            var follower = LogFollower(urls: file == nil ? NotificationClicks.logFiles : files)
            var parsers: [UInt64: NotificationClicks.Parser] = [:]
            print("Following \(file == nil ? "Claude's log" : Paths.tilde(files[0].path)) for \(Int(follow)) s...")
            let until = Date().addingTimeInterval(follow)
            while Date() < until {
                RunLoop.main.run(until: Date().addingTimeInterval(0.5))
                for chunk in follower.newLines() {
                    for line in chunk.lines {
                        if let d = parsers[chunk.file, default: .init()].feed(line) { store.refresh(); report(d, send: forward) }
                    }
                }
            }
            return
        }
        let found = NotificationClicks.scan(files: files)
        for (i, d) in found.enumerated() { report(d, send: forward && i == found.count - 1) }
        print("\(found.count) notification click(s) reached a profile that doesn't have the session.")
    }

    /// Brings the profile to front or starts it, and reports what really happened.
    /// When the Claude++ app is running, the app does it (so that only one process ever starts profiles).
    private static func open(_ p: Profile) throws -> Int32 {
        guard !ProfileStore.updateRunningElsewhere else {
            throw AppError("Claude++ is updating Claude right now; profiles reopen on their own afterward.")
        }
        let store = ProfileStore.shared
        store.refresh()
        let wasRunning = store.isRunning(p)
        let me = ProcessInfo.processInfo.processIdentifier
        let gui = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? SelfUpdate.bundleID)
            .first { $0.processIdentifier != me && $0.bundleURL != nil }
        if let gui, let appURL = gui.bundleURL,
           let url = URL(string: "claudeplusplus://open?id=\(p.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")") {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration)
        } else {
            store.open(p, interactive: false)
            if let error = store.lastError, error.contains(p.name), !store.isRunning(p) { throw AppError(error) }
        }
        // the launch is asynchronous: wait until the instance is there (and in front)
        let until = Date().addingTimeInterval(wasRunning ? 5 : 30)
        while Date() < until {
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            store.refresh()
            if let inst = store.instance(for: p),
               wasRunning ? NSWorkspace.shared.frontmostApplication?.processIdentifier == inst.pid : true {
                print(wasRunning ? "Brought \"\(p.name)\" to front." : "Started \"\(p.name)\" (pid \(inst.pid)).")
                return 0
            }
        }
        if wasRunning {
            print("\"\(p.name)\" is running, but its window did not come to front. Click its window or use the Claude++ menu.")
            return 1
        }
        let reason = gui == nil ? store.lastError : nil
        throw AppError(reason ?? "\"\(p.name)\" did not start within 30 seconds. "
                       + (gui != nil ? "If Claude++ shows a message, the person closes it first; if it refused, it shows why."
                                     : "Run --diagnose for running instances."))
    }

    private static func update(launch: Bool) throws -> Int32 {
        let current = SelfUpdate.currentVersion
        let target = Bundle.main.bundleURL.standardizedFileURL
        // the same checks as the Install and Restart button, before anything is downloaded
        let folder = target.deletingLastPathComponent()
        guard target.pathExtension == "app", Bundle.main.bundleIdentifier?.hasPrefix(SelfUpdate.bundleID) == true else {
            throw AppError("--update works only from the Claude++ app (\(target.path) is not it).")
        }
        guard !target.path.hasPrefix("/Volumes/"), !target.path.contains("/AppTranslocation/"),
              FileManager.default.isWritableFile(atPath: folder.path) else {
            throw AppError("Claude++ runs from a place that can't be written to (\(folder.path)). Move it to Applications first.")
        }
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var outcome: Result<(SelfRelease, URL)?, Error> = .success(nil)
        Task.detached {
            do {
                let release = try await SelfUpdate.fetchLatest(userAgentVersion: current)
                guard SelfUpdate.isNewer(release.version, than: current) else { outcome = .success(nil); done.signal(); return }
                print("Claude++ \(current) → \(release.version): downloading and checking SHA-256...")
                let dmg = try await SelfUpdate.downloadVerified(release, to: Paths.ownSupport.appendingPathComponent("Updates"),
                                                                userAgentVersion: current)
                print("SHA-256 matches GitHub. Checking the app and preparing it...")
                defer { try? FileManager.default.removeItem(at: dmg) }        // also when the installation fails
                let staged = try SelfUpdate.stage(dmg: dmg, version: release.version, next: target)
                outcome = .success((release, staged))
            } catch { outcome = .failure(error) }
            done.signal()
        }
        done.wait()
        switch outcome {
        case .failure(let error):
            FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
            return 1
        case .success(nil):
            print("Claude++ \(current) is up to date.")
            return 0
        case .success(let ready?):
            let (release, staged) = ready
            guard FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
                try? FileManager.default.removeItem(at: staged)
                FileHandle.standardError.write(Data("Error: cannot write to \(target.deletingLastPathComponent().path).\n".utf8))
                return 1
            }
            let me = ProcessInfo.processInfo.processIdentifier
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? SelfUpdate.bundleID)
                .filter { $0.processIdentifier != me && $0.bundleURL?.standardizedFileURL == target }
            if !running.isEmpty { print("Quitting the running Claude++ (Claude keeps running)...") }
            let processes = running.map { (pid: $0.processIdentifier, startedAt: ClaudeControl.startTime(of: $0.processIdentifier)) }
            func quit() -> Bool { processes.allSatisfy { ClaudeControl.hasExited($0.pid, startedAt: $0.startedAt) } }
            running.forEach { $0.terminate() }
            let until = Date().addingTimeInterval(10)
            while !quit(), Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
            guard quit() else {
                try? FileManager.default.removeItem(at: staged)
                FileHandle.standardError.write(Data("Error: Claude++ did not quit. Quit it from its menu and try again.\n".utf8))
                return 1
            }
            do {
                try SelfUpdate.scheduleSwap(staged: staged, target: target, after: me, launch: launch)
            } catch {
                FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
                return 1
            }
            print("Claude++ \(release.version) is verified and replaces \(target.path) as soon as this command ends"
                  + (launch ? ", then it starts." : "."))
            return 0
        }
    }

    private static func profile(_ ref: String) throws -> Profile {
        let store = ProfileStore.shared
        if let p = store.profiles.first(where: { $0.id == ref }) { return p }
        let key = ClaudeControl.folded(ref.trimmingCharacters(in: .whitespaces))
        if let p = store.profiles.first(where: { ClaudeControl.folded($0.name) == key }) { return p }
        throw AppError("No profile \"\(ref)\". Profiles: \(store.profiles.map { "\"\($0.name)\"" }.joined(separator: ", ")).")
    }

    private static func color(_ value: String) throws -> String {
        if Validation.isValidColor(value) { return value.uppercased() }
        let key = value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        if let hex = paletteNames[key] { return hex }
        throw AppError("Unknown color \"\(value)\". Use #RRGGBB or one of: orange, claude, blue, green, purple, pink, yellow, teal, red, brown, gray.")
    }

    private static func list(json: Bool) {
        let store = ProfileStore.shared
        store.showsAccounts = true
        store.refresh()
        // account detection runs in the background; wait for it so the listing has the domain (at most 5 s)
        let limit = Date().addingTimeInterval(5)
        while !store.accountsLoaded, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let rows: [[String: Any]] = store.profiles.map { p in
            var row: [String: Any] = ["id": p.id, "name": p.name, "color": p.color, "effectiveColor": store.effectiveColorHex(p),
                                      "default": p.isDefault, "running": store.isRunning(p), "dataFolder": Paths.tilde(p.dataPath)]
            if let code = p.codeConfigPath { row["claudeCodeSettings"] = Paths.tilde(code) }
            if let d = store.accountDomains[p.id] { row["accountDomain"] = d }
            return row
        }
        let rules = store.accountRules.map { ["label": $0.label, "domains": $0.domains, "color": $0.color] as [String: Any] }
        let settings: [String: Any] = ["launchAtLogin": SMAppService.mainApp.status == .enabled, "offerUpdates": SelfUpdate.enabled,
                                       "language": AppSettings.language.rawValue, "appearance": AppSettings.appearance.rawValue,
                                       "version": SelfUpdate.currentVersion, "configFile": Paths.tilde(Paths.configFile.path),
                                       "configValid": !store.configBroken]
        if json {
            let all: [String: Any] = ["profiles": rows, "accountColors": rules, "settings": settings]
            if let data = try? JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
                print(String(decoding: data, as: UTF8.self))
            }
            return
        }
        for (p, row) in zip(store.profiles, rows) {
            var line = "\(p.isDefault ? "*" : "-") \(p.name)  [\(p.id)]  \(row["effectiveColor"] ?? p.color)  \(Paths.tilde(p.dataPath))"
            if store.isRunning(p) { line += "  running" }
            if let d = row["accountDomain"] { line += "  @\(d)" }
            print(line)
        }
        for r in store.accountRules { print("color rule \"\(r.label)\": @\(r.domains.joined(separator: ", @")) → \(r.color)") }
        print("launch at login: \(settings["launchAtLogin"] as? Bool == true ? "on" : "off"), offer updates: \(SelfUpdate.enabled ? "on" : "off"), language \(AppSettings.language.rawValue), appearance \(AppSettings.appearance.rawValue), version \(SelfUpdate.currentVersion)")
        if store.configBroken, let e = store.lastError { print("CONFIG ERROR: \(e)") }
    }
}
