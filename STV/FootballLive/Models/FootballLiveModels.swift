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
    /// 插件确认的中文标准名，仅用于展示；ESPN name/id 始终保留为赛事身份依据。
    var pluginChineseName: String? = nil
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
    /// ESPN period 5+ identifies penalty-shootout events; nil keeps older cached events compatible.
    var periodNumber: Int? = nil
    var isShootoutAttempt: Bool = false
    /// true = scored, false = missed/saved, nil = ESPN did not provide a reliable outcome.
    var shootoutScored: Bool? = nil
    /// Per-team kick number, used as the shootout round label.
    var shootoutRound: Int? = nil
}

struct FootballLiveShootoutScore: Hashable, Sendable {
    let home: Int
    let away: Int
    var displayText: String { "\(home):\(away)" }

    static func make(events: [FootballLiveEvent], homeTeamID: String, awayTeamID: String) -> FootballLiveShootoutScore? {
        let attempts = events.filter(\.isShootoutAttempt)
        guard !attempts.isEmpty, attempts.allSatisfy({ $0.shootoutScored != nil }) else { return nil }
        return FootballLiveShootoutScore(
            home: attempts.filter { $0.teamID == homeTeamID && $0.shootoutScored == true }.count,
            away: attempts.filter { $0.teamID == awayTeamID && $0.shootoutScored == true }.count
        )
    }
}

struct FootballLiveMatch: Codable, Hashable, Identifiable, Sendable {
    /// Provider-qualified identity; never use a bare event ID across providers.
    var id: String
    var providerID: String
    var providerEventID: String
    var leagueSlug: String? = nil
    var competition: FootballLiveCompetition
    /// 赛程接口提供的赛事专属展示名；nil 时沿用联赛 slug 本地化逻辑。
    var competitionDisplayName: String? = nil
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
    /// ESPN 直接给出的点球大战比分（仅点球决胜比赛存在）；比从事件统计更可靠。
    var homeShootoutScore: Int? = nil
    var awayShootoutScore: Int? = nil
}

extension FootballLiveMatch {
    /// Display exactly what ESPN reports. The single-match refresh channel is responsible
    /// for correcting a stale scheduled state after kickoff; the UI no longer flips a
    /// scheduled match to live just because its kickoff time has passed.
    func displayState(now: Date = Date()) -> FootballLiveMatchState {
        state
    }

    /// ESPN STATUS_DELAYED before kickoff: the fixture has not started, so it belongs
    /// with upcoming matches rather than the live section.
    var isKickoffDelayed: Bool {
        state == .postponed
            && (rawStatus?.uppercased().contains("DELAY") ?? false)
            && (periodNumber ?? 0) == 0
    }

    /// A match that belongs in the live window. A mid-match delay/suspension stays live;
    /// a pre-kickoff delay does not.
    func isLiveWindow(now: Date = Date()) -> Bool {
        let current = displayState(now: now)
        if [.live, .halftime, .extraTime, .penalties].contains(current) { return true }
        guard current == .suspended, let kickoff = kickoffAt else { return false }
        let elapsed = now.timeIntervalSince(kickoff)
        return elapsed >= 0 && elapsed <= 4 * 3600
    }

    /// Scheduled fixtures plus a delayed kickoff that has not started yet.
    func isUpcomingWindow(now: Date = Date()) -> Bool {
        let current = displayState(now: now)
        return current == .scheduled || (current == .postponed && isKickoffDelayed)
    }

    /// Locally interpolate the match clock between ESPN polls so it advances smoothly
    /// instead of jumping from 1' to 3'. Only confirmed live states are interpolated;
    /// stoppage-time strings and halftime are returned as-is.
    func interpolatedClock(now: Date = Date()) -> String? {
        guard state == .live || state == .extraTime || state == .penalties else {
            return displayClock
        }
        guard let elapsed = elapsedSeconds else { return displayClock }
        if displayClock?.contains("+") == true { return displayClock }
        guard let periodNumber else { return displayClock }
        let advanced = elapsed + Int(max(0, now.timeIntervalSince(receivedAt)))
        let minutes = advanced / 60
        let cap: Int
        switch periodNumber {
        case 1: cap = 45
        case 2: cap = 90
        case 3, 4: cap = 120
        default: cap = 120
        }
        return "\(min(minutes, cap))′"
    }

    /// 事实口径的“已开始未结束”（含中场、加时、点球）。展示判定请用 `displayState()`。
    var isLiveLike: Bool {
        [.live, .halftime, .extraTime, .penalties].contains(state)
    }

    /// 点球大战比分优先使用 ESPN 的官方 shootoutScore；缺失时才从明确结果的射门事件统计。
    var shootoutScore: FootballLiveShootoutScore? {
        if let home = homeShootoutScore, let away = awayShootoutScore {
            return FootballLiveShootoutScore(home: home, away: away)
        }
        return FootballLiveShootoutScore.make(events: events, homeTeamID: homeTeam.id, awayTeamID: awayTeam.id)
    }

    /// 单场 scoreboard 快照只覆盖实际返回的字段；缺失字段不清空已有有效比分/时钟。
    /// 未知状态视为上游暂缺状态信息，不得把已知比赛状态降级为 unknown。
    func applying(_ snapshot: FootballLiveMatchSnapshot) -> FootballLiveMatch {
        var updated = self
        if let kickoff = snapshot.kickoffAt { updated.kickoffAt = kickoff }
        if let score = snapshot.homeScore { updated.homeScore = score }
        if let score = snapshot.awayScore { updated.awayScore = score }
        if snapshot.state != .unknown {
            updated.state = snapshot.state
            if let number = snapshot.periodNumber { updated.periodNumber = number }
            if snapshot.period != .unknown { updated.period = snapshot.period }
            if let elapsed = snapshot.elapsedSeconds { updated.elapsedSeconds = elapsed }
            if let clock = snapshot.displayClock { updated.displayClock = clock }
            if let status = snapshot.rawStatus { updated.rawStatus = status }
        }
        updated.venueName = snapshot.venueName ?? updated.venueName
        updated.venueCity = snapshot.venueCity ?? updated.venueCity
        if let home = snapshot.homeShootoutScore { updated.homeShootoutScore = home }
        if let away = snapshot.awayShootoutScore { updated.awayShootoutScore = away }
        updated.receivedAt = max(updated.receivedAt, snapshot.receivedAt)
        return updated
    }

    /// 整批 scoreboard 仍是主数据源，但 ESPN 偶发缺字段时沿用上一份有效值。
    func mergingScoreboardUpdate(_ incoming: FootballLiveMatch) -> FootballLiveMatch {
        var merged = incoming
        if incoming.kickoffAt == nil { merged.kickoffAt = kickoffAt }
        if incoming.homeScore == nil { merged.homeScore = homeScore }
        if incoming.awayScore == nil { merged.awayScore = awayScore }
        if incoming.homeShootoutScore == nil { merged.homeShootoutScore = homeShootoutScore }
        if incoming.awayShootoutScore == nil { merged.awayShootoutScore = awayShootoutScore }
        if incoming.state == .unknown {
            merged.state = state
            merged.periodNumber = incoming.periodNumber ?? periodNumber
            merged.period = incoming.period == .unknown ? period : incoming.period
            merged.elapsedSeconds = incoming.elapsedSeconds ?? elapsedSeconds
            merged.displayClock = incoming.displayClock ?? displayClock
            merged.rawStatus = incoming.rawStatus ?? rawStatus
        } else {
            if incoming.periodNumber == nil { merged.periodNumber = periodNumber }
            if incoming.period == .unknown { merged.period = period }
            if incoming.elapsedSeconds == nil { merged.elapsedSeconds = elapsedSeconds }
            if incoming.displayClock == nil { merged.displayClock = displayClock }
            if incoming.rawStatus == nil { merged.rawStatus = rawStatus }
        }
        merged.venueName = incoming.venueName ?? venueName
        merged.venueCity = incoming.venueCity ?? venueCity
        merged.sourceUpdatedAt = incoming.sourceUpdatedAt ?? sourceUpdatedAt
        if incoming.events.isEmpty { merged.events = events }
        if incoming.homeStatistics.isEmpty { merged.homeStatistics = homeStatistics }
        if incoming.awayStatistics.isEmpty { merged.awayStatistics = awayStatistics }
        return merged
    }
}

/// 单场快照：来自 `/scoreboard/{eventID}`（实测约 7KB）。
/// 详情 summary 不再写入首页比分；首页比分与状态统一由 scoreboard 数据通道维护。
struct FootballLiveMatchSnapshot: Sendable {
    var providerEventID: String
    var kickoffAt: Date?
    var homeScore: Int?
    var awayScore: Int?
    var state: FootballLiveMatchState
    var periodNumber: Int?
    var period: FootballLivePeriod
    var elapsedSeconds: Int?
    var displayClock: String?
    var venueName: String?
    var venueCity: String?
    var rawStatus: String?
    var receivedAt: Date
    var homeShootoutScore: Int? = nil
    var awayShootoutScore: Int? = nil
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
