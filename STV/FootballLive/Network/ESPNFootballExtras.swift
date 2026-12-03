import Foundation

/// 赛事模块扩展数据：联赛积分榜、球队赛程与轮次推导。
/// 均为用户主动进入页面时的一次性请求；带内存 TTL 缓存，不给 ESPN 轮询增压。
enum ESPNFootballExtras {
    // MARK: - 模型

    struct FootballStandingRow: Identifiable, Hashable, Sendable {
        var rank: Int
        var teamID: String
        var name: String          // 已本地化为中文（无映射时回退 ESPN 原名）
        var englishName: String?
        var logoURL: URL?
        var played: Int?
        var wins: Int?
        var draws: Int?
        var losses: Int?
        var goalsFor: Int?
        var goalsAgainst: Int?
        var points: Int?
        var id: String { "\(rank)-\(teamID)" }
    }

    // MARK: - 内存缓存（TTL）

    private nonisolated(unsafe) static var cacheLock = NSLock()
    private nonisolated(unsafe) static var standingsCache: [String: (rows: [FootballStandingRow], savedAt: Date)] = [:]
    private nonisolated(unsafe) static var scheduleCache: [String: (matches: [FootballLiveMatch], savedAt: Date)] = [:]
    private static let standingsTTL: TimeInterval = 6 * 3600
    private static let scheduleTTL: TimeInterval = 6 * 3600

    private static func cachedStandings(_ slug: String, now: Date = Date()) -> [FootballStandingRow]? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        guard let hit = standingsCache[slug], now.timeIntervalSince(hit.savedAt) < standingsTTL else { return nil }
        return hit.rows
    }

    private static func storeStandings(_ slug: String, _ rows: [FootballStandingRow]) {
        cacheLock.lock(); defer { cacheLock.unlock() }
        standingsCache[slug] = (rows, Date())
    }

    private static func cachedSchedule(_ key: String, now: Date = Date()) -> [FootballLiveMatch]? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        guard let hit = scheduleCache[key], now.timeIntervalSince(hit.savedAt) < scheduleTTL else { return nil }
        return hit.matches
    }

    private static func storeSchedule(_ key: String, _ matches: [FootballLiveMatch]) {
        cacheLock.lock(); defer { cacheLock.unlock() }
        scheduleCache[key] = (matches, Date())
    }

    /// 使缓存失效（下拉刷新/手动重试时）。
    static func invalidate(leagueSlug: String? = nil, teamID: String? = nil) {
        cacheLock.lock(); defer { cacheLock.unlock() }
        if let slug = leagueSlug { standingsCache.removeValue(forKey: slug) }
        if let team = teamID {
            let keys = scheduleCache.keys.filter { $0.hasSuffix("|\(team)") }
            keys.forEach { scheduleCache.removeValue(forKey: $0) }
        } else if leagueSlug == nil {
            scheduleCache.removeAll()
        }
    }

    // MARK: - 请求

    private static let webAPIBase = "https://site.web.api.espn.com"
    private static let siteAPIBase = "https://site.api.espn.com"

    /// 联赛积分榜。注意：足球积分榜在 site.web.api 域，site.api 的同名路径返回错误。
    static func standings(leagueSlug: String, forceRefresh: Bool = false) async throws -> [FootballStandingRow] {
        if !forceRefresh, let cached = cachedStandings(leagueSlug) { return cached }
        guard ESPNFootballProvider.isValidLeagueSlug(leagueSlug) else { throw ESPNFootballProviderError.invalidLeagueSlug }
        guard var components = URLComponents(string: "\(webAPIBase)/apis/v2/sports/soccer/\(leagueSlug)/standings") else {
            throw ESPNFootballProviderError.invalidLeagueSlug
        }
        components.queryItems = [URLQueryItem(name: "lang", value: "zh")]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, _) = try await URLSession.shared.data(for: request)
        let payload = try JSONDecoder().decode(WebStandings.self, from: data)
        let rows = ESPNFootballExtrasMapper.mapStandings(payload)
        guard !rows.isEmpty else { throw ESPNFootballProviderError.invalidResponse }
        storeStandings(leagueSlug, rows)
        return rows
    }

    /// 球队赛程（同联赛整季事件，按日期升序返回）。
    static func teamSchedule(leagueSlug: String, teamID: String, forceRefresh: Bool = false) async throws -> [FootballLiveMatch] {
        let key = "\(leagueSlug)|\(teamID)"
        if !forceRefresh, let cached = cachedSchedule(key) { return cached }
        guard ESPNFootballProvider.isValidLeagueSlug(leagueSlug), ESPNFootballProvider.isValidEventID(teamID) else {
            throw ESPNFootballProviderError.invalidEventID
        }
        guard let url = URL(string: "\(siteAPIBase)/apis/site/v2/sports/soccer/\(leagueSlug)/teams/\(teamID)/schedule") else {
            throw ESPNFootballProviderError.invalidEventID
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, _) = try await URLSession.shared.data(for: request)
        let payload = try JSONDecoder().decode(TeamSchedule.self, from: data)
        let matches = ESPNFootballExtrasMapper.mapSchedule(payload, leagueSlug: leagueSlug)
        guard !matches.isEmpty else { throw ESPNFootballProviderError.invalidResponse }
        storeSchedule(key, matches)
        return matches
    }

    /// 方案A轮次：该队同联赛赛程按开球时间排序后，本场所在位置即轮次（每轮一队一场）。
    static func roundLabel(leagueSlug: String, teamID: String, eventID: String) async -> String? {
        guard let matches = try? await teamSchedule(leagueSlug: leagueSlug, teamID: teamID) else { return nil }
        return roundLabel(from: matches, eventID: eventID)
    }

    static func roundLabel(from matches: [FootballLiveMatch], eventID: String) -> String? {
        let dated = matches
            .filter { $0.kickoffAt != nil }
            .sorted { ($0.kickoffAt ?? .distantPast) < ($1.kickoffAt ?? .distantPast) }
        guard let index = dated.firstIndex(where: { $0.providerEventID == eventID }) else { return nil }
        return "第\(index + 1)轮"
    }

    // MARK: - DTO

    // fileprivate 而非 private：private 限定在 enum 作用域内，同文件的
    // ESPNFootballExtrasMapper 无法访问，会引发整条 children/events 链的类型丢失。
    fileprivate struct WebStandings: Decodable {
        var children: [Child]?
        struct Child: Decodable { var standings: Entries? }
        struct Entries: Decodable { var entries: [Entry]? }
        struct Entry: Decodable {
            var team: Team?
            var stats: [Stat]?
            struct Team: Decodable {
                var id: String?
                var displayName: String?
                var shortDisplayName: String?
                var logos: [Logo]?
                struct Logo: Decodable { var href: String? }
            }
            struct Stat: Decodable { var name: String?; var displayValue: String? }
        }
    }

    fileprivate struct TeamSchedule: Decodable {
        var team: Team?
        var events: [Event]?
        struct Team: Decodable { var id: String?; var displayName: String? }
        struct Event: Decodable {
            var id: String?
            var date: String?
            var competitions: [Competition]?
            struct Competition: Decodable {
                var competitors: [Competitor]?
                var status: Status?
                struct Competitor: Decodable {
                    var homeAway: String?
                    var score: String?
                    var team: Team?
                    struct Team: Decodable {
                        var id: String?
                        var displayName: String?
                        var shortDisplayName: String?
                        var logo: String?
                    }
                }
                struct Status: Decodable { var type: TypeBox? }
                struct TypeBox: Decodable {
                    var state: String?
                    var name: String?
                    var completed: Bool?
                }
            }
        }
    }
}

// MARK: - Mapper

enum ESPNFootballExtrasMapper {
    // 参数为 fileprivate DTO，方法访问级别必须同步收紧为 fileprivate。
    fileprivate static func mapStandings(_ payload: ESPNFootballExtras.WebStandings) -> [ESPNFootballExtras.FootballStandingRow] {
        let entries = (payload.children ?? []).compactMap { $0.standings?.entries }.flatMap { $0 }
        return entries.enumerated().compactMap { offset, entry in
            guard let id = entry.team?.id, !id.isEmpty else { return nil }
            let english = entry.team?.displayName
            let stat: (String) -> Int? = { name in
                entry.stats?.first { $0.name == name }?.displayValue.flatMap { Int($0) }
            }
            return ESPNFootballExtras.FootballStandingRow(
                rank: offset + 1,
                teamID: id,
                name: FootballTeamNameMap.chineseName(for: english ?? "", shortName: entry.team?.shortDisplayName) ?? english ?? "",
                englishName: english,
                logoURL: entry.team?.logos?.first?.href.flatMap { URL(string: $0) },
                played: stat("gamesPlayed"),
                wins: stat("wins"),
                draws: stat("ties"),
                losses: stat("losses"),
                goalsFor: stat("pointsFor"),
                goalsAgainst: stat("pointsAgainst"),
                points: stat("points")
            )
        }
    }

    fileprivate static func mapSchedule(_ payload: ESPNFootballExtras.TeamSchedule, leagueSlug: String) -> [FootballLiveMatch] {
        let receivedAt = Date()
        return (payload.events ?? []).compactMap { event in
            guard let eventID = event.id,
                  let competition = event.competitions?.first,
                  let competitors = competition.competitors else { return nil }
            let home = competitors.first { $0.homeAway == "home" }
            let away = competitors.first { $0.homeAway == "away" }
            guard let home, let away, let homeTeamDTO = home.team, let awayTeamDTO = away.team,
                  let homeID = homeTeamDTO.id, let awayID = awayTeamDTO.id else { return nil }
            func makeTeam(_ dto: ESPNFootballExtras.TeamSchedule.Event.Competition.Competitor.Team) -> FootballLiveTeam {
                FootballLiveTeam(
                    id: dto.id ?? "", name: dto.displayName ?? "",
                    shortName: dto.shortDisplayName, abbreviation: nil,
                    logoURL: dto.logo.flatMap { URL(string: $0) }
                )
            }
            let state = ESPNFootballExtrasMapper.state(from: competition.status)
            let homeScore = home.score.flatMap { Int($0) }
            let awayScore = away.score.flatMap { Int($0) }
            let leagueName = FootballLeagueOption.localizedName(for: leagueSlug, fallback: leagueSlug)
            return FootballLiveMatch(
                id: "espn:\(eventID)", providerID: "espn", providerEventID: eventID,
                leagueSlug: leagueSlug,
                competition: FootballLiveCompetition(
                    id: leagueSlug, name: leagueName ?? leagueSlug,
                    abbreviation: nil, logoURL: nil, seasonYear: nil
                ),
                kickoffAt: FootballLiveDateParser.parse(event.date),
                homeTeam: makeTeam(homeTeamDTO), awayTeam: makeTeam(awayTeamDTO),
                homeScore: homeScore, awayScore: awayScore,
                state: state, periodNumber: nil, period: state == .scheduled ? .unknown : (state == .finished ? .fullTime : .unknown),
                elapsedSeconds: nil, displayClock: nil,
                events: [], homeStatistics: [], awayStatistics: [],
                venueName: nil, venueCity: nil,
                rawStatus: competition.status?.type?.name, sourceUpdatedAt: nil, receivedAt: receivedAt
            )
        }
    }

    private static func state(from status: ESPNFootballExtras.TeamSchedule.Event.Competition.Status?) -> FootballLiveMatchState {
        switch status?.type?.state {
        case "in": return .live
        case "post": return status?.type?.completed == true ? .finished : .finished
        case "postponed": return .postponed
        case "canceled": return .cancelled
        default: return .scheduled
        }
    }
}
