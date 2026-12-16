import AppKit

/// Jeden profil = jedna datová složka Clauda (a volitelně vlastní konfigurace záložky Code).
struct Profile: Codable, Identifiable, Equatable, Hashable {
    static let defaultID = "default"

    var id: String
    var name: String
    /// Barva jako "#RRGGBB".
    var color: String
    /// Název složky v ~/Library/Application Support (např. "Claude-Prace").
    /// `nil` = výchozí Claude bez parametru; jeho data se nikdy nemění.
    var dataFolder: String?
    /// Název složky v domovské složce (např. ".claude-prace") předávané jako CLAUDE_CONFIG_DIR.
    /// `nil` = sdílené ~/.claude.
    var codeConfigFolder: String?

    var isDefault: Bool { id == Profile.defaultID }

    var dataPath: String {
        guard let dataFolder else { return ClaudeControl.defaultDataPath }
        return ClaudeControl.normalize(Paths.appSupport.appendingPathComponent(dataFolder).path)
    }

    var codeConfigPath: String? {
        codeConfigFolder.map { ClaudeControl.normalize(Paths.home.appendingPathComponent($0).path) }
    }

    var nsColor: NSColor { NSColor(hex: color) ?? .systemOrange }

    static func makeDefault() -> Profile {
        Profile(id: defaultID, name: "Výchozí", color: Palette.claudeOrange, dataFolder: nil, codeConfigFolder: nil)
    }
}

/// Pravidlo barvy podle domény přihlášeného účtu (má přednost před barvou profilu).
struct AccountColorRule: Codable, Equatable, Hashable {
    var label: String
    var domains: [String]
    var color: String


    func matches(_ domain: String) -> Bool {
        let d = domain.lowercased()
        return domains.contains { d == $0.lowercased() }
    }
}

struct ProfilesFile: Codable {
    var version: Int
    var profiles: [Profile]
    /// `nil` (chybí v souboru) nebo `[]` = žádná pravidla. Pravidla zapsaná staršími verzemi zůstávají.
    var accountColors: [AccountColorRule]?

    init(version: Int = 1, profiles: [Profile], accountColors: [AccountColorRule]?) {
        self.version = version
        self.profiles = profiles
        self.accountColors = accountColors
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        profiles = try c.decode([Profile].self, forKey: .profiles)
        accountColors = try c.decodeIfPresent([AccountColorRule].self, forKey: .accountColors)
    }
}

/// Kontrola konfigurace (při načtení souboru i při změnách z aplikace).
enum Validation {
    static let maxNameLength = 40

    static func nameError(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Název nesmí být prázdný." }
        if name.count > maxNameLength { return "Název může mít nejvýš \(maxNameLength) znaků." }
        if name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:").union(.controlCharacters)) != nil {
            return "Název nesmí obsahovat / ani :."
        }
        return nil
    }

    /// Jedna složka „Claude-…“ přímo v Application Support (nikdy výchozí „Claude“).
    static func isValidDataFolder(_ folder: String?) -> Bool {
        guard let folder else { return false }
        return folder.hasPrefix("Claude-") && folder.count > 7 && folder.count <= 80 && isSingleComponent(folder)
    }

    /// Jedna složka „.claude-…“ přímo v domovské složce (nikdy výchozí „.claude“).
    static func isValidCodeFolder(_ folder: String) -> Bool {
        folder.hasPrefix(".claude-") && folder.count > 8 && folder.count <= 80 && isSingleComponent(folder)
    }

    private static func isSingleComponent(_ s: String) -> Bool {
        !s.contains("/") && !s.contains(":") && s != "." && s != ".."
            && s.rangeOfCharacter(from: .controlCharacters) == nil
    }

    static func isValidColor(_ hex: String) -> Bool { NSColor(hex: hex) != nil }

    /// Chyby v souboru s profily (prázdné = v pořádku).
    static func problems(in file: ProfilesFile) -> [String] {
        var errors: [String] = []
        var ids = Set<String>(), names = Set<String>(), data = Set<String>(), code = Set<String>()
        for p in file.profiles {
            let label = "„\(p.name)“"
            if p.id.isEmpty || !ids.insert(p.id).inserted { errors.append("Profil \(label) má prázdné nebo opakované id.") }
            if let e = nameError(p.name) { errors.append("Profil \(label): \(e)") }
            if !names.insert(ClaudeControl.folded(p.name.trimmingCharacters(in: .whitespaces))).inserted {
                errors.append("Název \(label) je použitý dvakrát.")
            }
            if !isValidColor(p.color) { errors.append("Profil \(label) má neplatnou barvu (čekám #RRGGBB).") }
            if p.isDefault {
                if p.dataFolder != nil || p.codeConfigFolder != nil {
                    errors.append("Výchozí profil nesmí mít dataFolder ani codeConfigFolder.")
                }
                continue
            }
            if !isValidDataFolder(p.dataFolder) {
                errors.append("Profil \(label) má neplatnou datovou složku (jedna složka začínající „Claude-“).")
            } else if !data.insert(ClaudeControl.folded(p.dataFolder!)).inserted {
                errors.append("Datovou složku \(p.dataFolder!) používají dva profily.")
            }
            if let c = p.codeConfigFolder {
                if !isValidCodeFolder(c) {
                    errors.append("Profil \(label) má neplatnou složku Code (jedna složka začínající „.claude-“).")
                } else if !code.insert(ClaudeControl.folded(c)).inserted {
                    errors.append("Složku Code \(c) používají dva profily.")
                }
            }
        }
        for rule in file.accountColors ?? [] where !isValidColor(rule.color) || rule.domains.isEmpty {
            errors.append("Pravidlo barvy „\(rule.label)“ musí mít domény a barvu #RRGGBB.")
        }
        return errors
    }
}

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let appSupport = home.appendingPathComponent("Library/Application Support", isDirectory: true)
    static let ownSupport = appSupport.appendingPathComponent("Claude++", isDirectory: true)
    static let configFile = ownSupport.appendingPathComponent("profiles.json")
    static let pendingLoginFile = ownSupport.appendingPathComponent("pending-login.json")
    static let userApplications = home.appendingPathComponent("Applications", isDirectory: true)
    static let defaultCodeConfig = home.appendingPathComponent(".claude", isDirectory: true)

    /// Zkrátí domovskou složku na ~ pro zobrazení.
    static func tilde(_ path: String) -> String {
        let h = home.path
        return path.hasPrefix(h) ? "~" + path.dropFirst(h.count) : path
    }
}

enum Palette {
    static let claudeOrange = "#D97757"
    static let brandOrange = "#FA6831"
    static let colors: [(name: String, hex: String)] = [
        ("Oranžová", brandOrange),
        ("Claude oranžová", claudeOrange),
        ("Modrá", "#3B82F6"),
        ("Zelená", "#22A06B"),
        ("Fialová", "#8B5CF6"),
        ("Růžová", "#E5487D"),
        ("Žlutá", "#E5A50A"),
        ("Tyrkysová", "#14B8A6"),
        ("Červená", "#E5484D"),
        ("Hnědá", "#A16207"),
        ("Šedá", "#6B7280"),
    ]

    /// Barva pro nový profil: první nepoužitá, mimo oranžové (Claude a typická barva pravidla účtu).
    static func firstUnused(in profiles: [Profile]) -> String {
        let used = Set(profiles.map { $0.color.uppercased() })
        let reserved: Set<String> = [brandOrange.uppercased(), claudeOrange.uppercased()]
        let candidates = colors.filter { !reserved.contains($0.hex.uppercased()) }
        return candidates.first { !used.contains($0.hex.uppercased()) }?.hex ?? candidates[0].hex
    }
}

enum Slug {
    /// "Práce – Klient" → "Prace-Klient"
    static func make(_ name: String) -> String {
        let latin = name.applyingTransform(.toLatin, reverse: false) ?? name
        let folded = latin.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
        var out = ""
        var lastDash = false
        for scalar in folded.unicodeScalars {
            if scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
                lastDash = false
            } else if !lastDash, !out.isEmpty {
                out.append("-")
                lastDash = true
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "Profil" : String(out.prefix(40))
    }
}

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, s.allSatisfy(\.isHexDigit), let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
                  green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255,
                  alpha: 1)
    }
}

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
