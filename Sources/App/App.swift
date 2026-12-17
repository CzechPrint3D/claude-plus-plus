import AppKit
import CoreServices
import SwiftUI

@main
enum Entry {
    private static var signalSources: [DispatchSourceSignal] = []

    /// `install.sh`, `build.sh` and `kill` end Claude++ with a signal, which skips the normal quit; stop the helper
    /// process (`log stream`) first so that nothing is left running.
    private static func stopCleanlyOnSignals() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated { NotificationFrontGuard.shared.stop() }
                exit(0)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    static func main() {
        sanitizeEnvironment()
        stopCleanlyOnSignals()
        let args = CommandLine.arguments
        // commands and checks always answer in English (for agents and scripts), whatever the app's language
        if args.dropFirst().contains(where: { $0.hasPrefix("--") && $0 != "--render-update-preview" && $0 != "--render-ui-preview" }) {
            UserDefaults.standard.setVolatileDomain(["AppleLanguages": ["en"]], forName: UserDefaults.argumentDomain)
        }
        // an unknown option is an error, never a reason to start the app
        let known = MainActor.assumeIsolated { CLI.knownOptions }
        if let unknown = args.dropFirst().first(where: { $0.hasPrefix("--") && !known.contains($0) }) {
            FileHandle.standardError.write(Data("Error: unknown option \(unknown). See --help.\n".utf8))
            exit(2)
        }
        // build.sh: draws the app icon and exits
        if let i = args.firstIndex(of: "--render-app-icon"), i + 1 < args.count {
            let ok = MainActor.assumeIsolated { Icons.writeAppIcon(to: URL(fileURLWithPath: args[i + 1])) }
            exit(ok ? 0 : 1)
        }
        // design check: icon previews into the given folder
        if let i = args.firstIndex(of: "--render-previews"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
            guard (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else {
                FileHandle.standardError.write(Data("Error: can't create the folder \(dir.path).\n".utf8))
                exit(1)
            }
            MainActor.assumeIsolated {
                Icons.writePreviews(to: dir, profiles: [("Work", Palette.brandOrange), ("Personal", "#3B82F6")])
            }
            print("Previews written to \(dir.path)")
            exit(0)
        }
        // check from Terminal: waiting Claude update and running instances (changes nothing)
        if args.contains("--diagnose") {
            MainActor.assumeIsolated {
                let scan = ClaudeControl.scan()
                print("Claude installed: \(ClaudeUpdate.installedVersion() ?? "?")")
                print("ShipIt: \(ClaudeUpdate.shipItPIDs())")
                print("Waiting update: \(ClaudeUpdate.pending().map { "\($0.installed) → \($0.version)\($0.ready ? "" : " (package missing, Claude downloads it again)")" } ?? "none")")
                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
                print("Quit for an update (Claude log): \(ClaudeUpdate.quitForUpdateTimes().suffix(4).map { f.string(from: $0) })")
                for inst in scan.instances { print("instance pid \(inst.pid): \(Paths.tilde(inst.dataPath))") }
                print("unrecognized: \(scan.unreadable.count)")
            }
            exit(0)
        }
        // check from Terminal: latest Claude++ on GitHub (optionally against a given version)
        if let i = args.firstIndex(of: "--check-self-update") {
            let current = i + 1 < args.count && !args[i + 1].hasPrefix("--") ? args[i + 1] : MainActor.assumeIsolated { SelfUpdate.currentVersion }
            let done = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var failed = false
            Task.detached {
                do {
                    let r = try await SelfUpdate.fetchLatest(userAgentVersion: current)
                    print("GitHub: \(r.version) (\(r.dmg.lastPathComponent), \(r.size) B, sha256 \(r.sha256.prefix(12))…)")
                    print("offer against \(current): \(SelfUpdate.isNewer(r.version, than: current) ? "yes" : "no")")
                    if let j = args.firstIndex(of: "--download"), j + 1 < args.count {
                        let f = try await SelfUpdate.downloadVerified(r, to: URL(fileURLWithPath: args[j + 1]), userAgentVersion: current)
                        print("downloaded and verified: \(f.path)")
                    }
                } catch { print("error: \(error.localizedDescription)"); failed = true }
                done.signal()
            }
            done.wait()
            exit(failed ? 1 : 0)
        }
        // check from Terminal: Claude Desktop news from claude.com (optionally since YYYY-MM-DD)
        if let i = args.firstIndex(of: "--claude-changelog") {
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC")
            let since = i + 1 < args.count ? f.date(from: args[i + 1]) : nil
            let done = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var failed = false
            Task.detached {
                do {
                    let all = try await ClaudeChangelog.fetch(userAgentVersion: "cli")
                    print("Desktop entries: \(all.count)")
                    for e in ClaudeChangelog.since(since, in: all) { print("\(f.string(from: e.date))  \(e.title)  \(e.url.absoluteString)") }
                } catch { print("error: \(error.localizedDescription)"); failed = true }
                done.signal()
            }
            done.wait()
            exit(failed ? 1 : 0)
        }
        if let i = args.firstIndex(of: "--render-update-preview"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
            guard (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else {
                FileHandle.standardError.write(Data("Error: can't create the folder \(dir.path).\n".utf8))
                exit(1)
            }
            MainActor.assumeIsolated { UpdatePreview.render(to: dir) }
            exit(0)
        }
        // setup commands (for agents and Terminal): ClaudePlusPlus --help
        if let code = MainActor.assumeIsolated({ CLI.run(args) }) { exit(code) }
        if let i = args.firstIndex(of: "--render-ui-preview"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
            guard (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else {
                FileHandle.standardError.write(Data("Error: can't create the folder \(dir.path).\n".utf8))
                exit(1)
            }
            MainActor.assumeIsolated { UIPreview.render(to: dir) }
            print("Previews written to \(dir.path)")
            exit(0)
        }
        ClaudePlusPlusApp.main()
    }

    /// Claude++ must not pass on variables it inherited from the process that started it
    /// (for example from a Claude Code session: account, session id, connection to it). Started
    /// instances inherit Claude++'s environment, so these variables are removed right at start.
    static func sanitizeEnvironment() {
        let exact: Set<String> = ["CLAUDECODE", "AI_AGENT", "BAGGAGE", "__CFBundleIdentifier", "PWD", "OLDPWD"]
        for key in ProcessInfo.processInfo.environment.keys
        where key.hasPrefix("CLAUDE") || key.hasPrefix("ANTHROPIC") || exact.contains(key) {
            unsetenv(key)
        }
    }
}

struct ClaudePlusPlusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = ProfileStore.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent()
                .environmentObject(store)
        } label: {
            // the Claude++ icon in the color of the profile in front, with its name next to it
            if let front = store.frontProfile {
                Label {
                    Text(front.name)
                } icon: {
                    Image(nsImage: Icons.menuBar(color: store.effectiveColor(front)))
                }
                .labelStyle(.titleAndIcon)
            } else {
                Image(nsImage: Icons.menuBar(color: nil))
            }
        }
        .menuBarExtraStyle(.menu)

        Settings {
            ManageView()
                .environmentObject(store)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // claudeplusplus:// URLs (from the command line and Shortcuts)
        NSAppleEventManager.shared().setEventHandler(self,
                                                     andSelector: #selector(handleGetURL(_:withReplyEvent:)),
                                                     forEventClass: AEEventClass(kInternetEventClass),
                                                     andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        LSRegisterURL(Bundle.main.bundleURL as CFURL, true)
        AppSettings.refreshIconAfterUpdate()
        MainActor.assumeIsolated {
            ProfileStore.shared.removeLegacyLaunchers()
            AppSettings.applyAppearance()
            SelfUpdate.showInstalledNotesIfNeeded()
            ProfileStore.shared.startConfigWatcher()
            NotificationClickRouter.shared.start()
            NotificationFrontGuard.shared.start()
            if UserDefaults.standard.bool(forKey: ProfileStore.welcomePendingKey) {
                UserDefaults.standard.removeObject(forKey: ProfileStore.welcomePendingKey)
                Alerts.info(String(localized: "Claude++ is in the menu bar"),
                            String(localized: """
                            Click the Claude++ icon in the menu bar (top right). That is where you switch between Claude profiles; \
                            add a profile for another account in Manage Profiles (⌘,). The default profile is your existing Claude.

                            Turn on Open at Login in the same menu.
                            """))
            }
        }
    }

    @objc func handleGetURL(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: text) else { return }
        MainActor.assumeIsolated {
            ProfileStore.shared.handle(url: url)
        }
    }
}
