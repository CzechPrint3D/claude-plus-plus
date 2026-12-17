import Foundation

/// Detects the domain of the account signed in to a Claude profile. Returns only the domain after "@";
/// the full address is never stored or printed. Claude's files are only read.
///
/// Sources (in this order):
/// - a profile with its own Code configuration: `<CLAUDE_CONFIG_DIR>/.claude.json` → `oauthAccount.emailAddress`
///   (Claude writes it right after sign-in; plain JSON that belongs to this profile only);
/// - Claude's web part: IndexedDB `https_claude.ai_0` → `email_address`. Larger records there are
///   compressed (Snappy), so only a domain written out in full and terminated by a quote is used;
/// - the default profile as a last resort: `~/.claude.json` (also shared by Claude Code in the terminal).
enum AccountDetector {
    private static let key = Data("email_address".utf8)
    private static let accountMarker = Data("tagged_id".utf8)
    /// Larger files aren't read (protection against large databases).
    private static let maxFileSize = 64 * 1024 * 1024

    static func indexedDBDir(dataPath: String) -> URL {
        URL(fileURLWithPath: dataPath, isDirectory: true)
            .appendingPathComponent("IndexedDB/https_claude.ai_0.indexeddb.leveldb", isDirectory: true)
    }

    static func claudeJSON(codeConfigPath: String?, isDefault: Bool) -> URL? {
        if let codeConfigPath { return URL(fileURLWithPath: codeConfigPath).appendingPathComponent(".claude.json") }
        return isDefault ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json") : nil
    }

    /// Signature of the sources' state (newest file + size + time), so they are re-read only after a change.
    static func signature(dataPath: String, codeConfigPath: String?, isDefault: Bool) -> String? {
        var urls = levelDBFiles(dataPath: dataPath).prefix(1).map { $0 }
        if let json = claudeJSON(codeConfigPath: codeConfigPath, isDefault: isDefault) { urls.append(json) }
        let parts = urls.compactMap { url -> String? in
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
            let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
            let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(url.lastPathComponent)|\(size)|\(mtime)"
        }
        return parts.isEmpty ? nil : parts.joined(separator: ";")
    }

    static func domain(dataPath: String, codeConfigPath: String?, isDefault: Bool) -> String? {
        let idb = indexedDBDomain(dataPath: dataPath)
        if codeConfigPath != nil, let json = claudeJSON(codeConfigPath: codeConfigPath, isDefault: isDefault),
           let d = jsonDomain(json) {
            // after switching accounts, the most recently changed source wins
            if let idb, idb.domain != d, idb.modified > modified(json) { return idb.domain }
            return d
        }
        if let idb { return idb.domain }
        if isDefault, let d = jsonDomain(claudeJSON(codeConfigPath: nil, isDefault: true)) { return d }
        return nil
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    // MARK: - .claude.json

    private static func jsonDomain(_ url: URL?) -> String? {
        guard let url, let data = readSmall(url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = root["oauthAccount"] as? [String: Any],
              let email = account["emailAddress"] as? String,
              let at = email.lastIndex(of: "@") else { return nil }
        return validDomain(String(email[email.index(after: at)...]))
    }

    // MARK: - IndexedDB (LevelDB)

    /// .log and .ldb files, most recently modified first (the file number doesn't guarantee order; compaction
    /// can create an .ldb with a higher number than the live .log).
    private static func levelDBFiles(dataPath: String) -> [URL] {
        let dir = indexedDBDir(dataPath: dataPath)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func mtime(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        return files
            .filter { ["log", "ldb"].contains($0.pathExtension) }
            .sorted { mtime($0) > mtime($1) }
    }

    /// First the account record (with `tagged_id`) in all files, only then any other occurrence.
    private static func indexedDBDomain(dataPath: String) -> (domain: String, modified: Date)? {
        var fallback: (domain: String, modified: Date)?
        for file in levelDBFiles(dataPath: dataPath) {
            guard let data = readSmall(file) else { continue }
            let found = lastDomain(in: data)
            if let d = found.anchored { return (d, modified(file)) }
            if fallback == nil, let d = found.any { fallback = (d, modified(file)) }
        }
        return fallback
    }

    /// The last occurrence of `email_address` in the account object (near `tagged_id`) with a complete, uncompressed domain.
    private static func lastDomain(in data: Data) -> (anchored: String?, any: String?) {
        var fallback: String?
        var searchEnd = data.endIndex
        while let r = data.range(of: key, options: .backwards, in: data.startIndex..<searchEnd) {
            searchEnd = r.lowerBound
            guard let domain = domainAfter(r.upperBound, in: data) else { continue }
            let windowStart = max(data.startIndex, r.lowerBound - 240)
            if data.range(of: accountMarker, in: windowStart..<r.lowerBound) != nil { return (domain, domain) }
            if fallback == nil { fallback = domain }
        }
        return (nil, fallback)
    }

    /// Domain of the value after the key: a V8 string `"` <length> <address>, immediately followed by the next key (`"`).
    private static func domainAfter(_ start: Data.Index, in data: Data) -> String? {
        let end = min(data.endIndex, start + 96)
        guard start < end, let at = data[start..<end].firstIndex(of: UInt8(ascii: "@")) else { return nil }
        var bytes: [UInt8] = []
        var i = at + 1
        while i < data.endIndex, bytes.count < 80 {
            let b = data[i]
            let ok = (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x2D || b == 0x2E
            guard ok else { break }
            bytes.append(b)
            i += 1
        }
        // the whole domain must end with the next key's quote; otherwise the record is compressed or truncated
        guard i < data.endIndex, data[i] == UInt8(ascii: "\"") else { return nil }
        return validDomain(String(decoding: bytes, as: UTF8.self))
    }

    // MARK: - Helpers

    private static func validDomain(_ raw: String) -> String? {
        let d = raw.lowercased()
        let labels = d.split(separator: ".", omittingEmptySubsequences: false)
        guard d.count <= 253, labels.count >= 2,
              labels.allSatisfy({ !$0.isEmpty && $0.count <= 63 && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }),
              labels.last!.count >= 2, labels.last!.allSatisfy(\.isLetter) else { return nil }
        return d
    }

    /// Reads only a regular file (not a link, pipe or device) and at most `maxFileSize` bytes.
    private static func readSmall(_ url: URL) -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size <= maxFileSize else { return nil }
        return try? handle.read(upToCount: maxFileSize)
    }
}
