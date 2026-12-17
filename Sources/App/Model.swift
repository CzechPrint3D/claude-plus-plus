import AppKit

/// One profile = one Claude data folder (and optionally its own Claude Code settings).
struct Profile: Codable, Identifiable, Equatable, Hashable {
    static let defaultID = "default"

    var id: String
    var name: String
    /// Color as "#RRGGBB".
    var color: String
    /// Folder name in ~/Library/Application Support (e.g. "Claude-Work").
    /// `nil` = the default Claude without arguments; its data is never changed.
    var dataFolder: String?
    /// Folder name in the home folder (e.g. ".claude-work") passed as CLAUDE_CONFIG_DIR.
    /// `nil` = the shared ~/.claude.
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
        Profile(id: defaultID, name: AppSettings.interfaceString("Default"), color: Palette.claudeOrange, dataFolder: nil, codeConfigFolder: nil)
    }
}

/// Color rule based on the signed-in account's domain (takes precedence over the profile color).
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
    /// `nil` (missing from the file) or `[]` = no rules. Rules written by older versions are kept.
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

/// Configuration checks (when loading the file and when making changes from the app).
enum Validation {
    static let maxNameLength = 40

    static func nameError(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return String(localized: "The name can’t be empty.") }
        if name.count > maxNameLength { return String(localized: "The name can be at most \(String(maxNameLength)) characters long.") }
        if name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:").union(.controlCharacters)) != nil {
            return String(localized: "The name can’t contain / or :.")
        }
        return nil
    }

    /// A single “Claude-…” folder directly in Application Support (never the default “Claude”).
    static func isValidDataFolder(_ folder: String?) -> Bool {
        guard let folder else { return false }
        return folder.hasPrefix("Claude-") && folder.count > 7 && folder.count <= 80 && isSingleComponent(folder)
    }

    /// A single “.claude-…” folder directly in the home folder (never the default “.claude”).
    static func isValidCodeFolder(_ folder: String) -> Bool {
        folder.hasPrefix(".claude-") && folder.count > 8 && folder.count <= 80 && isSingleComponent(folder)
    }

    private static func isSingleComponent(_ s: String) -> Bool {
        !s.contains("/") && !s.contains(":") && s != "." && s != ".."
            && s.rangeOfCharacter(from: .controlCharacters) == nil
    }

    static func isValidColor(_ hex: String) -> Bool { NSColor(hex: hex) != nil }

    /// Errors in the profiles file (empty = OK).
    static func problems(in file: ProfilesFile) -> [String] {
        var errors: [String] = []
        var ids = Set<String>(), names = Set<String>(), data = Set<String>(), code = Set<String>()
        for p in file.profiles {
            let label = p.name
            if p.id.isEmpty || !ids.insert(p.id).inserted { errors.append(String(localized: "Profile “\(label)” has an empty or duplicate id.")) }
            if let e = nameError(p.name) { errors.append(String(localized: "Profile “\(label)”: \(e)")) }
            if !names.insert(ClaudeControl.folded(p.name.trimmingCharacters(in: .whitespaces))).inserted {
                errors.append(String(localized: "The name “\(label)” is used twice."))
            }
            if !isValidColor(p.color) { errors.append(String(localized: "Profile “\(label)” has an invalid color (expected #RRGGBB).")) }
            if p.isDefault {
                if p.dataFolder != nil || p.codeConfigFolder != nil {
                    errors.append(String(localized: "The default profile can’t have a dataFolder or codeConfigFolder."))
                }
                continue
            }
            if !isValidDataFolder(p.dataFolder) {
                errors.append(String(localized: "Profile “\(label)” has an invalid data folder (expected a single folder starting with “Claude-”)."))
            } else if !data.insert(ClaudeControl.folded(p.dataFolder!)).inserted {
                errors.append(String(localized: "Two profiles use the data folder \(p.dataFolder!)."))
            }
            if let c = p.codeConfigFolder {
                if !isValidCodeFolder(c) {
                    errors.append(String(localized: "Profile “\(label)” has an invalid Code folder (expected a single folder starting with “.claude-”)."))
                } else if !code.insert(ClaudeControl.folded(c)).inserted {
                    errors.append(String(localized: "Two profiles use the Code folder \(c)."))
                }
            }
        }
        for rule in file.accountColors ?? [] where !isValidColor(rule.color) || rule.domains.isEmpty {
            errors.append(String(localized: "Color rule “\(rule.label)” must have domains and a #RRGGBB color."))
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

    /// Shortens the home folder to ~ for display.
    static func tilde(_ path: String) -> String {
        let h = home.path
        return path.hasPrefix(h) ? "~" + path.dropFirst(h.count) : path
    }
}

enum Palette {
    static let claudeOrange = "#D97757"
    static let brandOrange = "#FA6831"
    static let colors: [(name: String, hex: String)] = [
        (String(localized: "Orange"), brandOrange),
        (String(localized: "Claude Orange"), claudeOrange),
        (String(localized: "Blue"), "#3B82F6"),
        (String(localized: "Green"), "#22A06B"),
        (String(localized: "Purple"), "#8B5CF6"),
        (String(localized: "Pink"), "#E5487D"),
        (String(localized: "Yellow"), "#E5A50A"),
        (String(localized: "Teal"), "#14B8A6"),
        (String(localized: "Red"), "#E5484D"),
        (String(localized: "Brown"), "#A16207"),
        (String(localized: "Gray"), "#6B7280"),
    ]

    /// Color for a new profile: the first unused one, skipping the oranges (Claude's and the typical account rule color).
    static func firstUnused(in profiles: [Profile]) -> String {
        let used = Set(profiles.map { $0.color.uppercased() })
        let reserved: Set<String> = [brandOrange.uppercased(), claudeOrange.uppercased()]
        let candidates = colors.filter { !reserved.contains($0.hex.uppercased()) }
        return candidates.first { !used.contains($0.hex.uppercased()) }?.hex ?? candidates[0].hex
    }
}

enum Slug {
    /// "Work – Client" → "Work-Client"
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
        return out.isEmpty ? "Profile" : String(out.prefix(40))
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
