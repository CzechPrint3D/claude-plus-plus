import AppKit
import CoreServices
import SwiftUI

@main
enum Entry {
    static func main() {
        sanitizeEnvironment()
        let args = CommandLine.arguments
        // build.sh: vykreslí ikonu aplikace a skončí
        if let i = args.firstIndex(of: "--render-app-icon"), i + 1 < args.count {
            let ok = MainActor.assumeIsolated { Icons.writeAppIcon(to: URL(fileURLWithPath: args[i + 1])) }
            exit(ok ? 0 : 1)
        }
        // kontrola vzhledu: náhledy ikon do zadané složky
        if let i = args.firstIndex(of: "--render-previews"), i + 1 < args.count {
            MainActor.assumeIsolated {
                Icons.writePreviews(to: URL(fileURLWithPath: args[i + 1]),
                                    profiles: [("oranzova", Palette.brandOrange), ("modra", "#3B82F6")])
            }
            exit(0)
        }
        // kontrola z Terminálu: čekající aktualizace Clauda a běžící instance (bez úprav čehokoli)
        if args.contains("--diagnose") {
            MainActor.assumeIsolated {
                let scan = ClaudeControl.scan()
                print("Claude nainstalovaný: \(ClaudeUpdate.installedVersion() ?? "?")")
                print("ShipIt: \(ClaudeUpdate.shipItPIDs())")
                print("Čekající aktualizace: \(ClaudeUpdate.pending().map { "\($0.installed) → \($0.version)\($0.ready ? "" : " (balíček chybí, Claude ho stáhne znovu)")" } ?? "žádná")")
                let f = DateFormatter(); f.dateFormat = "d. M. HH:mm:ss"
                print("Ukončení kvůli aktualizaci (log Clauda): \(ClaudeUpdate.quitForUpdateTimes().suffix(4).map { f.string(from: $0) })")
                for inst in scan.instances { print("instance pid \(inst.pid): \(Paths.tilde(inst.dataPath))") }
                print("nerozpoznané: \(scan.unreadable.count)")
            }
            exit(0)
        }
        if let i = args.firstIndex(of: "--render-ui-preview"), i + 1 < args.count {
            MainActor.assumeIsolated { UIPreview.render(to: URL(fileURLWithPath: args[i + 1])) }
            exit(0)
        }
        ClaudePlusPlusApp.main()
    }

    /// Claude++ nesmí profilům předat proměnné, které zdědil od procesu, který ho spustil
    /// (např. z relace Claude Code: účet, id relace, spojení na ni). Spuštěné instance dědí
    /// prostředí Claude++, proto se tyto proměnné hned po startu smažou.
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
            // ikona Claude++ v barvě profilu v popředí a vedle ní jeho název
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
        // adresy claudeplusplus:// (ze spouštěčů a z příkazové řádky)
        NSAppleEventManager.shared().setEventHandler(self,
                                                     andSelector: #selector(handleGetURL(_:withReplyEvent:)),
                                                     forEventClass: AEEventClass(kInternetEventClass),
                                                     andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        LSRegisterURL(Bundle.main.bundleURL as CFURL, true)
        MainActor.assumeIsolated {
            ProfileStore.shared.removeLegacyLaunchers()
            if ProfileStore.shared.isFirstRun {
                Alerts.info("Claude++ běží v liště nahoře",
                            "Klikni na ikonu Claude++ v liště nabídek (vpravo nahoře). Tam přepínáš mezi profily Clauda; "
                            + "nový profil pro další účet přidáš ve Správě profilů (⌘,). Výchozí profil je tvůj dosavadní Claude.\n\n"
                            + "Spouštění po přihlášení do macOS zapneš v téže nabídce.")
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
