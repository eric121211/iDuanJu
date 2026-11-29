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

    // jrs33 公开页面额外提供的字段（ESPN 数据源不填）。
    var homeHalfScore: Int? = nil
    var awayHalfScore: Int? = nil
    var homeCorners: Int? = nil
    var awayCorners: Int? = nil
    /// jrs33 播放页 `steam<id>` 中的数字 id，留作备用线路解析。
    var steamID: String? = nil
}

enum FootballLiveDateParser {
    static func parse(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let date = standard.date(from: value) { return date }

        let formats = [
            "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
            "yyyy-MM-dd'T'HH:mm:ssXXXXX",
            "yyyy-MM-dd'T'HH:mmXXXXX",
            "yyyy-MM-dd HH:mm:ssXXXXX",
            "yyyy-MM-dd HH:mmXXXXX"
        ]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.isLenient = false
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }
}

/// User-facing kickoff formatting follows the device's current timezone.
/// The stored Date remains an absolute instant; only its presentation changes.
enum FootballLiveDateFormatter {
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
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
