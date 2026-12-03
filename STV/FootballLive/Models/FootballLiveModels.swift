import Foundation

enum FootballLiveMatchState: String, Codable, CaseIterable, Sendable {
    case scheduled
    case live
    case halftime
    case extraTime
    case penalties
    case suspended
    case postponed
    case cancelled
    case finished
    case unknown
}

enum FootballLivePeriod: String, Codable, Sendable {
    case firstHalf
    case halftime
    case secondHalf
    case extraTimeFirstHalf
    case extraTimeHalftime
    case extraTimeSecondHalf
    case penalties
    case fullTime
    case unknown
}

enum FootballLiveEventKind: String, Codable, Sendable {
    case goal
    case yellowCard
    case redCard
    case substitution
    case penalty
    case ownGoal
    case stoppageTime
    case other
}

struct FootballLiveCompetition: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var abbreviation: String?
    var logoURL: URL?
    var seasonYear: Int?
}

struct FootballLiveTeam: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var shortName: String?
    var abbreviation: String?
    var logoURL: URL?
}

struct FootballLiveStatistic: Codable, Hashable, Identifiable, Sendable {
    var id: String { name }
    var name: String
    var abbreviation: String?
    var displayValue: String
}

struct FootballLiveEvent: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var kind: FootballLiveEventKind
    var description: String?
    var elapsedSeconds: Int?
    var displayClock: String?
    var teamID: String?
    var playerNames: [String]
    var isPenalty: Bool
    var isOwnGoal: Bool
}

struct FootballLiveMatch: Codable, Hashable, Identifiable, Sendable {
    /// Provider-qualified identity; never use a bare event ID across providers.
    var id: String
    var providerID: String
    var providerEventID: String
    var leagueSlug: String? = nil
    var competition: FootballLiveCompetition
    var kickoffAt: Date?
    var homeTeam: FootballLiveTeam
    var awayTeam: FootballLiveTeam
    var homeScore: Int?
    var awayScore: Int?
    var state: FootballLiveMatchState
    var periodNumber: Int?
    var period: FootballLivePeriod
    var elapsedSeconds: Int?
    var displayClock: String?
    var events: [FootballLiveEvent]
    var homeStatistics: [FootballLiveStatistic]
    var awayStatistics: [FootballLiveStatistic]
    var venueName: String?
    var venueCity: String?
    var rawStatus: String?
    var sourceUpdatedAt: Date?
    var receivedAt: Date
    /// 首次从赛事接口确认完场的时间；用于完场后 1 小时停止直播线路请求。
    var finishedAt: Date? = nil
    /// 赛季标签（如 "2026-27"），取自 scoreboard 的 season.slug；首页比分卡展示用。
    var seasonLabel: String? = nil
}

extension FootballLiveMatch {
    /// 展示态：ESPN 的状态推进有延迟，开球时间已过但接口仍返回“未开始”时按进行中展示，
    /// 避免出现「23:00 开球、23:32 仍显示未开始」。分组、计时、卡片徽章统一用这个判定，
    /// 保证同一屏内计数与卡片永远不会互相矛盾。
    /// 开球超过 4 小时仍无状态推进的不改写（多为延期/取消等数据异常，应显示原始状态）。
    func displayState(now: Date = Date()) -> FootballLiveMatchState {
        guard state == .scheduled, let kickoff = kickoffAt else { return state }
        let elapsed = now.timeIntervalSince(kickoff)
        guard elapsed >= 120, elapsed <= 4 * 3600 else { return state }
        return .live
    }

    /// 比分卡身份：带上展示态与比分，状态/比分一变就换身份，强制重建卡片视图。
    /// 卡片会随状态在「即将开始 / 正在直播 / 已结束」分组间移动，跨分组复用旧视图时
    /// 会继续显示移动前的比分与徽章，身份带上这些字段即可避免。
    var cardIdentity: String {
        "\(id)|\(displayState().rawValue)|\(homeScore.map(String.init) ?? "-")|\(awayScore.map(String.init) ?? "-")"
    }
}

enum FootballLiveDateParser {
    /// DateFormatter / ISO8601DateFormatter 创建成本高且非线程安全，
    /// 这里复用实例并加锁，避免每场比赛刷新都重新构造。
    private static let lock = NSLock()
    private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let standardFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
    private static let fallbackFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.isLenient = false
        return formatter
    }()
    private static let fallbackFormats = [
        "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
        "yyyy-MM-dd'T'HH:mm:ssXXXXX",
        "yyyy-MM-dd'T'HH:mmXXXXX",
        "yyyy-MM-dd HH:mm:ssXXXXX",
        "yyyy-MM-dd HH:mmXXXXX"
    ]

    static func parse(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let date = fractionalFormatter.date(from: value) { return date }
        if let date = standardFormatter.date(from: value) { return date }
        for format in fallbackFormats {
            fallbackFormatter.dateFormat = format
            if let date = fallbackFormatter.date(from: value) { return date }
        }
        return nil
    }
}

/// User-facing kickoff formatting follows the device's current timezone.
/// The stored Date remains an absolute instant; only its presentation changes.
enum FootballLiveDateFormatter {
    private static let lock = NSLock()
    private static let maxCachedPatterns = 16
    private static var patternFormatters: [String: DateFormatter] = [:]

    static func string(
        from date: Date?,
        dateStyle: DateFormatter.Style = .medium,
        timeStyle: DateFormatter.Style = .short,
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String? {
        guard let date else { return nil }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = dateStyle
        formatter.timeStyle = timeStyle
        return formatter.string(from: date)
    }

    /// Stable pattern formatter for tests and machine-facing date values.
    static func string(from date: Date?, pattern: String, timeZone: TimeZone) -> String? {
        guard let date else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let key = pattern + "|" + timeZone.identifier
        let formatter: DateFormatter
        if let cached = patternFormatters[key] {
            formatter = cached
        } else {
            let created = DateFormatter()
            created.locale = Locale(identifier: "en_US_POSIX")
            created.timeZone = timeZone
            created.dateFormat = pattern
            if patternFormatters.count >= maxCachedPatterns { patternFormatters.removeAll() }
            patternFormatters[key] = created
            formatter = created
        }
        return formatter.string(from: date)
    }
}
