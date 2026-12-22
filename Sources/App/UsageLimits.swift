import Foundation

/// How the menu shows what is left of the Claude plan limits.
enum LimitDisplay: String, CaseIterable {
    case weekly, both, off

    var menuTitle: String {
        switch self {
        case .weekly: return String(localized: "Weekly Limit")
        case .both: return String(localized: "Weekly and 5-Hour Limit")
        case .off: return String(localized: "Off")
        }
    }

    private static let key = "limitDisplay"

    static var current: LimitDisplay {
        get { UserDefaults.standard.string(forKey: key).flatMap(LimitDisplay.init) ?? .weekly }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}

/// What is left of a profile's plan limits, in percent.
///
/// Claude keeps the percentages it last showed in `plan-usage-history.json` in each data folder (`fh` = used of the 5-hour
/// limit, `sd` = used of the 7-day limit, `t` = time). Claude++ only reads that file: it doesn't sign in, doesn't ask
/// Claude's servers and doesn't read the account in it. Claude writes it irregularly, so a value has an age. If Claude
/// changes the file, the menu simply shows no limits.
struct UsageLimits: Equatable {
    /// nil = not known (a 5-hour window has certainly ended since the sample).
    let fiveHourLeft: Int?
    let weekLeft: Int
    let at: Date

    /// Older than this, the value is shown in gray with its age.
    static let freshFor: TimeInterval = 3600
    /// So long a low value is still worth a warning: what is left can only go down until the limit resets.
    static let warnFor: TimeInterval = 5 * 3600
    static let lowLimit = 15

    func isStale(now: Date = Date()) -> Bool { now.timeIntervalSince(at) > Self.freshFor }

    static func file(dataPath: String) -> URL {
        URL(fileURLWithPath: dataPath, isDirectory: true).appendingPathComponent("plan-usage-history.json")
    }

    static func read(dataPath: String, now: Date = Date()) -> UsageLimits? {
        guard let data = SafeFile.read(file(dataPath: dataPath), max: 2 << 20) else { return nil }
        return parse(data, now: now)
    }

    /// The numbers of the newest sample: used percent and time.
    struct Sample { let week: Double; let fiveHour: Double?; let at: Date }

    static func parse(_ data: Data, now: Date) -> UsageLimits? { sample(in: data).flatMap { UsageLimits($0, now: now) } }

    static func sample(in data: Data) -> Sample? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let samples = root["samples"] as? [[String: Any]] else { return nil }
        func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
        guard let last = samples.max(by: { (number($0["t"]) ?? 0) < (number($1["t"]) ?? 0) }),
              let t = number(last["t"]), t > 1e12, let used = last["u"] as? [String: Any],
              let week = number(used["sd"]) else { return nil }
        return Sample(week: week, fiveHour: number(used["fh"]), at: Date(timeIntervalSince1970: t / 1000))
    }

    init(fiveHourLeft: Int?, weekLeft: Int, at: Date) {
        self.fiveHourLeft = fiveHourLeft
        self.weekLeft = weekLeft
        self.at = at
    }

    init?(_ s: Sample, now: Date) {
        func left(_ used: Double?) -> Int? {
            guard let used, used.isFinite, used >= 0 else { return nil }
            return max(0, 100 - Int(min(used, 100).rounded()))
        }
        let age = now.timeIntervalSince(s.at)
        guard age > -600, age < 7 * 86400, let week = left(s.week) else { return nil }     // after a week the limit has certainly reset
        self.init(fiveHourLeft: age < 5 * 3600 ? left(s.fiveHour) : nil, weekLeft: week, at: s.at)
    }

    /// “5 min”, “3 h”, “2 days”: the age of a value.
    static func age(_ at: Date, now: Date = Date()) -> String {
        let f = DateComponentsFormatter()
        f.unitsStyle = .abbreviated
        f.maximumUnitCount = 1
        f.allowedUnits = [.day, .hour, .minute]
        var calendar = Calendar.current
        calendar.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        f.calendar = calendar
        return f.string(from: max(60, now.timeIntervalSince(at))) ?? ""
    }
}

/// The limits of all profiles, re-read only when Claude changes the file.
@MainActor
enum UsageLimitsCache {
    private static var cache: [String: (stamp: String, sample: UsageLimits.Sample?)] = [:]

    static func limits(dataPath: String) -> UsageLimits? {
        let url = UsageLimits.file(dataPath: dataPath)
        guard let stamp = SafeFile.stamp(url) else { return nil }
        if cache[dataPath]?.stamp != stamp {
            guard let data = SafeFile.read(url, max: 2 << 20) else { return nil }
            cache[dataPath] = (stamp, UsageLimits.sample(in: data))
        }
        return cache[dataPath]?.sample.flatMap { UsageLimits($0, now: Date()) }
    }
}
