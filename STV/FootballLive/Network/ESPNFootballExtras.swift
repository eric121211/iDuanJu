import Foundation

/// 赛事模块扩展数据：联赛积分榜、球队赛程与轮次推导。
/// 均为用户主动进入页面时的一次性请求；带内存 TTL 缓存，不给 ESPN 轮询增压。
enum ESPNFootballExtras {
    // MARK: - 模型

    struct FootballStandingRow: Identifiable, Hashable, Sendable {
        var rank: Int
        var teamID: String
        var name: String          // 展示名：插件中文名优先，无映射时回退 ESPN 原名
        var englishName: String?
        var shortName: String?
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
    private nonisolated(unsafe) static var teamLeagueCache: [String: (info: TeamLeagueInfo, savedAt: Date)] = [:]
    private static let standingsTTL: TimeInterval = 6 * 3600
    private static let scheduleTTL: TimeInterval = 6 * 3600
    private static let teamLeagueTTL: TimeInterval = 24 * 3600

    struct TeamLeagueInfo: Sendable {
        var slug: String   // ESPN midsizeName 小写（eng.1 / afc.cup），用于命中中文名映射
        var name: String   // ESPN 原名兜底
    }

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
            // 同时清除全赛事赛程与该队在各联赛下的轮次专用赛程。
            let keys = scheduleCache.keys.filter { $0.hasSuffix("|\(team)") }
            keys.forEach { scheduleCache.removeValue(forKey: $0) }
            teamLeagueCache.removeValue(forKey: team)
        } else if let slug = leagueSlug {
            let prefix = "league|\(slug)|"
            let keys = scheduleCache.keys.filter { $0.hasPrefix(prefix) }
            keys.forEach { scheduleCache.removeValue(forKey: $0) }
        } else {
            scheduleCache.removeAll()
            teamLeagueCache.removeAll()
        }
    }

    /// 球队归属联赛：ESPN 通用球队端点（无联赛作用域）的 defaultLeague。
    /// 大俱乐部返回其国内联赛（Arsenal → eng.1 英超）；小球队 ESPN 仅挂当前参赛杯赛。
    /// 失败返回 nil 不抛错：球队页副标题回退为入口联赛名；失败不缓存，下次进入自动重试。
    static func teamDefaultLeague(teamID: String, forceRefresh: Bool = false) async -> TeamLeagueInfo? {
        cacheLock.lock()
        let hit = teamLeagueCache[teamID]
        cacheLock.unlock()
        if !forceRefresh, let hit, Date().timeIntervalSince(hit.savedAt) < teamLeagueTTL { return hit.info }
        guard let url = URL(string: "\(siteAPIBase)/apis/site/v2/sports/soccer/teams/\(teamID)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let payload = try JSONDecoder().decode(GenericTeam.self, from: data)
            guard let league = payload.team?.defaultLeague,
                  let name = league.name ?? league.midsizeName, !name.isEmpty else { return nil }
            let info = TeamLeagueInfo(slug: (league.midsizeName ?? "").lowercased(), name: name)
            cacheLock.lock(); teamLeagueCache[teamID] = (info, Date()); cacheLock.unlock()
            return info
        } catch {
            return nil
        }
    }

    private struct GenericTeam: Decodable {
        var team: TeamBox?
        struct TeamBox: Decodable {
            var defaultLeague: League?
            struct League: Decodable { var name: String?; var midsizeName: String? }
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
        components.queryItems = [URLQueryItem(name: "lang", value: "en")]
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

    /// 球队全赛事赛程：优先合并 ESPN soccer/all 的历史结果与未来 fixtures。
    /// 任一请求失败、响应结构异常或无法映射有效比赛时，回退入口联赛赛程，避免球队页空白。
    static func teamSchedule(leagueSlug: String, teamID: String, forceRefresh: Bool = false) async throws -> [FootballLiveMatch] {
        let key = "all|\(teamID)"
        if forceRefresh {
            // 球队赛程手动刷新后，轮次计算也必须重新取同联赛赛程。
            cacheLock.lock()
            scheduleCache.removeValue(forKey: leagueScheduleCacheKey(leagueSlug: leagueSlug, teamID: teamID))
            cacheLock.unlock()
        }
        if !forceRefresh, let cached = cachedSchedule(key) { return cached }
        guard ESPNFootballProvider.isValidLeagueSlug(leagueSlug), ESPNFootballProvider.isValidEventID(teamID) else {
            throw ESPNFootballProviderError.invalidEventID
        }

        do {
            guard let baseURL = URL(string: "\(siteAPIBase)/apis/site/v2/sports/soccer/all/teams/\(teamID)/schedule") else {
                throw ESPNFootballProviderError.invalidEventID
            }
            var fixtureComponents = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
            fixtureComponents?.queryItems = [URLQueryItem(name: "fixture", value: "true")]
            guard let fixtureURL = fixtureComponents?.url else {
                throw ESPNFootballProviderError.invalidEventID
            }

            async let pastRequest = fetchTeamSchedulePayload(baseURL, label: "all/past")
            async let futureRequest = fetchTeamSchedulePayload(fixtureURL, label: "all/fixtures")
            let (pastPayload, futurePayload) = try await (pastRequest, futureRequest)

            let combined = mergeScheduleEvents(pastPayload, futurePayload)
            let allMatches = ESPNFootballExtrasMapper.mapSchedule(combined, leagueSlug: leagueSlug)
                .sorted { ($0.kickoffAt ?? .distantPast) < ($1.kickoffAt ?? .distantPast) }
            guard !allMatches.isEmpty else {
                throw ESPNFootballProviderError.invalidResponse
            }
            print("⚽ ESPN 全赛事赛程成功：球队 \(teamID)，历史 \(pastPayload.events?.count ?? 0) 场，未来 \(futurePayload.events?.count ?? 0) 场，合并映射 \(allMatches.count) 场")
            storeSchedule(key, allMatches)
            return allMatches
        } catch {
            print("⚠️ ESPN 全赛事赛程不可用，回退入口联赛 \(leagueSlug)：球队 \(teamID)，原因：\(error.localizedDescription)")
            let fallback = try await legacyTeamSchedule(leagueSlug: leagueSlug, teamID: teamID)
            storeSchedule(key, fallback)
            return fallback
        }
    }

    /// 旧版单联赛接口仅作为全赛事接口失败时的兜底。
    private static func legacyTeamSchedule(leagueSlug: String, teamID: String) async throws -> [FootballLiveMatch] {
        guard let url = URL(string: "\(siteAPIBase)/apis/site/v2/sports/soccer/\(leagueSlug)/teams/\(teamID)/schedule") else {
            throw ESPNFootballProviderError.invalidEventID
        }
        let payload = try await fetchTeamSchedulePayload(url, label: "fallback/\(leagueSlug)")
        let matches = ESPNFootballExtrasMapper.mapSchedule(payload, leagueSlug: leagueSlug)
        guard !matches.isEmpty else { throw ESPNFootballProviderError.invalidResponse }
        return matches.sorted { ($0.kickoffAt ?? .distantPast) < ($1.kickoffAt ?? .distantPast) }
    }

    /// 校验 HTTP 状态与 events 字段；空数组是合法响应（例如当前没有未来赛程）。
    private static func fetchTeamSchedulePayload(_ url: URL, label: String) async throws -> TeamSchedule {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            print("⚠️ ESPN 赛程请求 HTTP \(http.statusCode)：\(label)")
            throw ESPNFootballProviderError.invalidResponse
        }
        let payload = try JSONDecoder().decode(TeamSchedule.self, from: data)
        guard payload.events != nil else {
            print("⚠️ ESPN 赛程响应缺少 events：\(label)")
            throw ESPNFootballProviderError.invalidResponse
        }
        print("📝 ESPN 赛程响应：\(label)，events=\(payload.events?.count ?? 0)")
        return payload
    }

    /// 历史与未来结果按 event ID 合并去重，保留先出现的完整事件对象。
    private static func mergeScheduleEvents(_ past: TeamSchedule, _ future: TeamSchedule) -> TeamSchedule {
        var merged = past
        var seen = Set<String>()
        var events: [TeamSchedule.Event] = []
        for event in (past.events ?? []) + (future.events ?? []) {
            if let id = event.id, !id.isEmpty {
                guard seen.insert(id).inserted else { continue }
            }
            events.append(event)
        }
        merged.events = events
        return merged
    }

    /// 轮次专用缓存键：与 all|teamID 分开，避免把欧冠/杯赛混入联赛轮次。
    private static func leagueScheduleCacheKey(leagueSlug: String, teamID: String) -> String {
        "league|\(leagueSlug)|\(teamID)"
    }

    /// 方案A轮次：该队同联赛赛程按开球时间排序后，本场所在位置即轮次（每轮一队一场）。
    static func roundLabel(leagueSlug: String, teamID: String, eventID: String) async -> String? {
        // 轮次只按入口联赛计算，不能把欧冠/杯赛场次混入联赛轮次序号。
        let key = leagueScheduleCacheKey(leagueSlug: leagueSlug, teamID: teamID)
        let matches: [FootballLiveMatch]
        if let cached = cachedSchedule(key) {
            matches = cached
        } else {
            guard let fetched = try? await legacyTeamSchedule(leagueSlug: leagueSlug, teamID: teamID) else { return nil }
            storeSchedule(key, fetched)
            matches = fetched
        }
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
            var season: Season?
            var competitions: [Competition]?
            struct Season: Decodable {
                var id: String?
                var name: String?
                var slug: String?
                var year: Int?
            }
            struct Competition: Decodable {
                var id: String?
                var name: String?
                var competitors: [Competitor]?
                var status: Status?
                struct Competitor: Decodable {
                    var homeAway: String?
                    var score: FlexibleScore?
                    var team: Team?
                    struct Team: Decodable {
                        var id: String?
                        var displayName: String?
                        var shortDisplayName: String?
                        var logo: String?
                        var logos: [LogoRef]?
                        struct LogoRef: Decodable { var href: String? }
                    }
                }

                /// schedule 接口的比分字段类型不稳定：完场场次是对象
                /// `{value, displayValue, ...}`，其余场合是字符串或数字。
                /// 容错解码统一取 displayValue，避免一处类型不符导致整份赛程解码失败。
                struct FlexibleScore: Decodable {
                    var displayValue: String?
                    init(from decoder: Decoder) throws {
                        let c = try decoder.singleValueContainer()
                        if let s = try? c.decode(String.self) { displayValue = s; return }
                        if let dict = try? c.decode([String: AnyCodableValue].self) {
                            if let s = dict["displayValue"]?.stringValue { displayValue = s; return }
                            if let v = dict["value"]?.doubleValue {
                                displayValue = v == v.rounded() ? String(Int(v)) : String(v)
                            }
                            return
                        }
                        if let i = try? c.decode(Int.self) { displayValue = String(i); return }
                        if let d = try? c.decode(Double.self) { displayValue = String(d); return }
                        displayValue = nil
                    }
                }

                /// 轻量 any 值容器：仅覆盖比分对象里用到的标量类型。
                struct AnyCodableValue: Decodable {
                    var stringValue: String?
                    var doubleValue: Double?
                    init(from decoder: Decoder) throws {
                        let c = try decoder.singleValueContainer()
                        if let s = try? c.decode(String.self) { stringValue = s; return }
                        if let i = try? c.decode(Int.self) { doubleValue = Double(i); return }
                        if let d = try? c.decode(Double.self) { doubleValue = d; return }
                        if let b = try? c.decode(Bool.self) { doubleValue = b ? 1 : 0; return }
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
        return entries.enumerated().compactMap { offset, entry -> ESPNFootballExtras.FootballStandingRow? in
            guard let id = entry.team?.id, !id.isEmpty else { return nil }
            let english = entry.team?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let shortName = entry.team?.shortDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let stat: (String) -> Int? = { name in
                entry.stats?.first { $0.name == name }?.displayValue.flatMap { Int($0) }
            }
            return ESPNFootballExtras.FootballStandingRow(
                rank: offset + 1,
                teamID: id,
                name: english ?? "",
                englishName: english,
                shortName: shortName,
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
                    logoURL: (dto.logo ?? dto.logos?.first?.href).flatMap { URL(string: $0) }
                )
            }
            let state = ESPNFootballExtrasMapper.state(from: competition.status)
            let homeScore = home.score?.displayValue.flatMap { Int($0) }
            let awayScore = away.score?.displayValue.flatMap { Int($0) }
            let fallbackLeagueName = FootballLeagueOption.localizedName(for: leagueSlug, fallback: leagueSlug)
            let eventCompetitionName = [event.season?.name, competition.name]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            let competitionName = FootballLeagueOption.localizedName(
                for: event.season?.slug,
                fallback: eventCompetitionName ?? fallbackLeagueName
            )
            let competitionID = event.season?.id ?? event.season?.slug ?? competition.id ?? leagueSlug
            return FootballLiveMatch(
                id: "espn:\(eventID)", providerID: "espn", providerEventID: eventID,
                leagueSlug: leagueSlug,
                competition: FootballLiveCompetition(
                    id: competitionID, name: competitionName,
                    abbreviation: nil, logoURL: nil, seasonYear: event.season?.year
                ),
                competitionDisplayName: eventCompetitionName == nil ? nil : competitionName,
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
