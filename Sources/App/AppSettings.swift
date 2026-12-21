import AppKit
import CoreServices

/// Language of the app: follows macOS unless the user picks one.
enum AppLanguage: String, CaseIterable {
    case automatic, english = "en", czech = "cs"

    /// Names in their own language, as macOS shows them.
    var menuTitle: String {
        switch self {
        case .automatic: return String(localized: "Automatic (System)")
        case .english: return "English"
        case .czech: return "Čeština"
        }
    }
}

/// Appearance of the app's windows: follows macOS unless the user picks one.
enum AppAppearance: String, CaseIterable {
    case automatic, light, dark

    var menuTitle: String {
        switch self {
        case .automatic: return String(localized: "Automatic (System)")
        case .light: return String(localized: "Light")
        case .dark: return String(localized: "Dark")
        }
    }
}

@MainActor
enum AppSettings {
    private static let appearanceKey = "appAppearance"
    private static let languageKey = "AppleLanguages"

    /// The language chosen for this app only (stored in its own preferences, as macOS does for per-app languages).
    static var language: AppLanguage {
        guard let id = Bundle.main.bundleIdentifier,
              let codes = UserDefaults.standard.persistentDomain(forName: id)?[languageKey] as? [String],
              let first = codes.first else { return .automatic }
        if first.hasPrefix("cs") { return .czech }
        if first.hasPrefix("en") { return .english }
        return .automatic
    }

    /// A new language applies after a restart of Claude++ (Claude and its profiles keep running).
    static func setLanguage(_ language: AppLanguage, restart: Bool) {
        if language == .automatic {
            UserDefaults.standard.removeObject(forKey: languageKey)
        } else {
            UserDefaults.standard.set([language.rawValue], forKey: languageKey)
        }
        UserDefaults.standard.synchronize()
        guard restart else { return }
        let store = ProfileStore.shared
        guard !store.isUpdating, !store.isRelaunchingAfterUpdate else {
            // quitting now would leave the Claude update half done; the language applies at the next start
            Alerts.info(String(localized: "The language changes after the Claude update"),
                        String(localized: "Claude++ is updating Claude right now. The new language applies the next time Claude++ starts."))
            return
        }
        relaunch()
    }

    /// Localization the app's windows use (also from a Terminal command, whose output is always English):
    /// the language picked for Claude++, otherwise the first macOS language Claude++ has.
    nonisolated static func interfaceLocalization() -> String {
        let bundle = Bundle.main
        var preferences = (UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String]) ?? []
        if let id = bundle.bundleIdentifier,
           let own = UserDefaults.standard.persistentDomain(forName: id)?["AppleLanguages"] as? [String] { preferences = own + preferences }
        return Bundle.preferredLocalizations(from: bundle.localizations, forPreferences: preferences).first ?? "en"
    }

    /// A text in the language of the app's windows (for names saved to profiles.json).
    nonisolated static func interfaceString(_ key: String) -> String {
        guard let path = Bundle.main.path(forResource: interfaceLocalization(), ofType: "lproj"),
              let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    static var appearance: AppAppearance {
        AppAppearance(rawValue: UserDefaults.standard.string(forKey: appearanceKey) ?? "") ?? .automatic
    }

    static func setAppearance(_ appearance: AppAppearance) {
        UserDefaults.standard.set(appearance.rawValue, forKey: appearanceKey)
        applyAppearance()
    }

    static func applyAppearance() {
        guard let app = NSApp else { return }        // commands from the command line have no app object
        switch appearance {
        case .automatic: app.appearance = nil
        case .light: app.appearance = NSAppearance(named: .aqua)
        case .dark: app.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// After a new version starts for the first time: a new modification date for the app and a note to the system, so that
    /// the Dock and Finder show its current icon (they cache icons of apps kept in the Dock; updates by older versions
    /// replaced the app without telling them).
    static func refreshIconAfterUpdate() {
        let key = "iconRefreshedForVersion"
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        guard UserDefaults.standard.string(forKey: key) != version else { return }
        let url = Bundle.main.bundleURL
        guard url.pathExtension == "app", !url.path.hasPrefix("/Volumes/"), !url.path.contains("/AppTranslocation/"),
              FileManager.default.isWritableFile(atPath: url.deletingLastPathComponent().path) else { return }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        NSWorkspace.shared.noteFileSystemChanged(url.path)
        LSRegisterURL(url as CFURL, true)
        UserDefaults.standard.set(version, forKey: key)
    }

    /// Quits Claude++ and starts it again from the same place.
    static func relaunch() {
        let script = "while kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.1; done; /usr/bin/open \"$2\""
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundleURL.path]
        try? p.run()
        NSApp.terminate(nil)
    }
}
