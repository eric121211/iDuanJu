import Foundation

struct ESPNFootballScoreboardDTO: Decodable {
    var leagues: [League]
    var events: [Event]

    struct League: Decodable {
        var id: String?
        var name: String?
        var abbreviation: String?
        var slug: String?
        var season: Season?
        var logos: [Logo]?
    }

    struct Season: Decodable {
        var year: Int?
        var slug: String?
    }

    struct Logo: Decodable {
        var href: String?
    }

    struct Event: Decodable {
        var id: String
        var date: String?
        var competitions: [Competition]?

        private enum CodingKeys: String, CodingKey { case id, date, competitions }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            date = Self.decodeDate(from: container, forKey: .date)
            competitions = try container.decodeIfPresent([Competition].self, forKey: .competitions)
        }

        private static func decodeDate(from container: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) -> String? {
            if let value = try? container.decode(String.self, forKey: key), !value.isEmpty { return value }
            if let seconds = try? container.decode(Double.self, forKey: key), seconds > 0 {
                return ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: seconds))
            }
            return nil
        }
    }

    struct Competition: Decodable {
        var date: String?
        var status: Status?
        var competitors: [Competitor]?
        var details: [Detail]?
        var venue: Venue?
    }

    struct Status: Decodable {
        var clock: Double?
        var displayClock: String?
        var period: Int?
        var type: StatusType?
    }

    struct StatusType: Decodable {
        var name: String?
        var state: String?
        var completed: Bool?
        var description: String?
        var detail: String?
        var shortDetail: String?
    }

    struct Competitor: Decodable {
        var id: String?
        var homeAway: String?
        var score: FlexibleInt?
        /// 点球大战比分；仅点球决胜比赛返回。
        var shootoutScore: FlexibleInt?
        var team: Team?
        var statistics: [Statistic]?
    }

    struct Team: Decodable {
        var id: String?
        var displayName: String?
        var shortDisplayName: String?
        var abbreviation: String?
        var logo: String?
    }

    struct Statistic: Decodable {
        var name: String?
        var abbreviation: String?
        var displayValue: String?
    }

    struct Detail: Decodable {
        var type: DetailType?
        var clock: DetailClock?
        var team: DetailTeam?
        var redCard: Bool?
        var yellowCard: Bool?
        var penaltyKick: Bool?
        var ownGoal: Bool?
        var scoringPlay: Bool?
        /// ESPN 明确标记该事件属于点球大战；部分赛事不返回 period。
        var shootout: Bool?
        var athletesInvolved: [Athlete]?
        var period: DetailPeriod?
    }
    struct DetailPeriod: Decodable { var number: Int?; var displayValue: String? }

    struct DetailType: Decodable {
        var text: String?
    }

    struct DetailClock: Decodable {
        var value: Double?
        var displayValue: String?
    }

    struct DetailTeam: Decodable {
        var id: String?
    }

    struct Athlete: Decodable {
        var displayName: String?
    }

    struct Venue: Decodable {
        var fullName: String?
        var address: Address?
    }

    struct Address: Decodable {
        var city: String?
    }
}

/// ESPN commonly encodes scores as strings; tolerate numeric JSON without inventing zero.
struct FlexibleInt: Decodable, Equatable {
    let value: Int?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Int.self) {
            value = number
        } else if let string = try? container.decode(String.self) {
            value = Int(string)
        } else {
            value = nil
        }
    }
}

enum ESPNFootballMapper {
    static func map(_ payload: ESPNFootballScoreboardDTO, receivedAt: Date = Date(), leagueSlug: String? = nil) -> [FootballLiveMatch] {
        return payload.events.compactMap { event in
            guard let competition = event.competitions?.first,
                  let competitors = competition.competitors,
                  let home = competitors.first(where: { $0.homeAway == "home" }),
                  let away = competitors.first(where: { $0.homeAway == "away" }),
                  let homeDTO = home.team, let awayDTO = away.team,
                  let homeID = homeDTO.id, let awayID = awayDTO.id,
                  let homeName = homeDTO.displayName, let awayName = awayDTO.displayName else { return nil }

            let league = payload.leagues.first
            let competitionID = league?.id ?? "unknown"
            let rawState = competition.status?.type?.state
            let periodNumber = competition.status?.period
            let statusType = competition.status?.type
            let state = matchState(
                rawState: rawState,
                name: statusType?.name,
                description: statusType?.description,
                period: periodNumber,
                completed: statusType?.completed
            )
            let period = matchPeriod(state: state, number: periodNumber)
            var eventModels = (competition.details ?? []).enumerated().map { index, detail in
                mapEvent(detail, fallbackID: "\(event.id)-\(index)")
            }
            var shootoutAttemptsByTeam: [String: Int] = [:]
            for index in eventModels.indices where eventModels[index].isShootoutAttempt {
                guard let teamID = eventModels[index].teamID else { continue }
                shootoutAttemptsByTeam[teamID, default: 0] += 1
                eventModels[index].shootoutRound = shootoutAttemptsByTeam[teamID]
            }
            let homeTeam = FootballLiveTeam(id: homeID, name: homeName,
                shortName: homeDTO.shortDisplayName, abbreviation: homeDTO.abbreviation,
                logoURL: homeDTO.logo.flatMap { URL(string: $0) })
            let awayTeam = FootballLiveTeam(id: awayID, name: awayName,
                shortName: awayDTO.shortDisplayName, abbreviation: awayDTO.abbreviation,
                logoURL: awayDTO.logo.flatMap { URL(string: $0) })
            let leagueLogo = league?.logos?.first?.href.flatMap { URL(string: $0) }
            let comp = FootballLiveCompetition(id: competitionID, name: league?.name ?? "Unknown competition",
                abbreviation: league?.abbreviation, logoURL: leagueLogo, seasonYear: league?.season?.year)
            let venue = competition.venue
            return FootballLiveMatch(
                id: "espn:\(event.id)", providerID: "espn", providerEventID: event.id,
                leagueSlug: leagueSlug ?? league?.slug,
                competition: comp, kickoffAt: FootballLiveDateParser.parse(event.date ?? competition.date),
                homeTeam: homeTeam, awayTeam: awayTeam, homeScore: home.score?.value, awayScore: away.score?.value,
                state: state, periodNumber: periodNumber, period: period,
                elapsedSeconds: competition.status?.clock.map { Int($0) },
                displayClock: competition.status?.displayClock,
                events: eventModels,
                homeStatistics: mapStatistics(home.statistics), awayStatistics: mapStatistics(away.statistics),
                venueName: venue?.fullName, venueCity: venue?.address?.city,
                rawStatus: statusType?.name ?? rawState, sourceUpdatedAt: nil, receivedAt: receivedAt,
                seasonLabel: seasonLabel(from: league?.season?.slug),
                homeShootoutScore: home.shootoutScore?.value,
                awayShootoutScore: away.shootoutScore?.value
            )
        }
    }

    /// 单场快照：`/scoreboard/{eventID}` 返回的就是一个 Event 对象，字段与整批 scoreboard 一致。
    static func snapshot(from event: ESPNFootballScoreboardDTO.Event, receivedAt: Date = Date()) -> FootballLiveMatchSnapshot? {
        guard let competition = event.competitions?.first,
              let competitors = competition.competitors,
              let home = competitors.first(where: { $0.homeAway == "home" }),
              let away = competitors.first(where: { $0.homeAway == "away" }) else { return nil }
        let statusType = competition.status?.type
        let periodNumber = competition.status?.period
        let state = matchState(
            rawState: statusType?.state,
            name: statusType?.name,
            description: statusType?.description,
            period: periodNumber,
            completed: statusType?.completed
        )
        return FootballLiveMatchSnapshot(
            providerEventID: event.id,
            kickoffAt: FootballLiveDateParser.parse(event.date ?? competition.date),
            homeScore: home.score?.value,
            awayScore: away.score?.value,
            state: state,
            periodNumber: periodNumber,
            period: matchPeriod(state: state, number: periodNumber),
            elapsedSeconds: competition.status?.clock.map { Int($0) },
            displayClock: competition.status?.displayClock,
            venueName: competition.venue?.fullName,
            venueCity: competition.venue?.address?.city,
            rawStatus: statusType?.name ?? statusType?.state,
            receivedAt: receivedAt,
            homeShootoutScore: home.shootoutScore?.value,
            awayShootoutScore: away.shootoutScore?.value
        )
    }

    /// 从 season.slug（如 "2026-27-english-premier-league"）提取跨年赛季标签 "2026-27"。
    private static func seasonLabel(from slug: String?) -> String? {
        guard let slug, let match = slug.range(of: #"^\d{4}-\d{2}"#, options: .regularExpression) else { return nil }
        return String(slug[match])
    }

    private static func mapStatistics(_ values: [ESPNFootballScoreboardDTO.Statistic]?) -> [FootballLiveStatistic] {
        (values ?? []).compactMap { value in
            guard let name = value.name, let display = value.displayValue else { return nil }
            return FootballLiveStatistic(name: name, abbreviation: value.abbreviation, displayValue: display)
        }
    }

    static func mapEvent(_ value: ESPNFootballScoreboardDTO.Detail, fallbackID: String) -> FootballLiveEvent {
        let description = value.type?.text
        let normalized = (description ?? "").lowercased()
        let periodNumber = value.period?.number
        let periodText = value.period?.displayValue?.lowercased() ?? ""
        let isShootout = value.shootout == true ||
            (periodNumber ?? 0) >= 5 ||
            periodText.contains("shootout") || periodText.contains("penalt") ||
            normalized.contains("shootout")

        let kind: FootballLiveEventKind
        if value.ownGoal == true { kind = .ownGoal }
        else if isShootout || value.penaltyKick == true || normalized.contains("penalty") { kind = .penalty }
        else if value.redCard == true || normalized.contains("red card") { kind = .redCard }
        else if value.yellowCard == true || normalized.contains("yellow card") { kind = .yellowCard }
        else if normalized.contains("no goal") { kind = .other }
        else if value.scoringPlay == true || normalized.contains("goal") { kind = .goal }
        else if normalized.contains("substitution") { kind = .substitution }
        else { kind = .other }

        let shootoutScored: Bool? = {
            guard isShootout else { return nil }
            if ["miss", "saved", "wide", "off target", "not scored"].contains(where: normalized.contains) { return false }
            if ["scored", "converted", "made", "penalty goal"].contains(where: normalized.contains) { return true }
            // 文本未明确命中/未进时，再使用 ESPN 的 scoringPlay 标记。
            if let scoringPlay = value.scoringPlay { return scoringPlay }
            return nil
        }()
        return FootballLiveEvent(
            id: fallbackID, kind: kind, description: description,
            elapsedSeconds: value.clock?.value.map { Int($0) }, displayClock: value.clock?.displayValue,
            teamID: value.team?.id, playerNames: (value.athletesInvolved ?? []).compactMap(\.displayName),
            isPenalty: value.penaltyKick ?? false, isOwnGoal: value.ownGoal ?? false,
            periodNumber: periodNumber, isShootoutAttempt: isShootout, shootoutScored: shootoutScored
        )
    }

    static func matchState(rawState: String?, name: String?, description: String?, period: Int?, completed: Bool? = nil) -> FootballLiveMatchState {
        let text = "\(name ?? "") \(description ?? "")".lowercased()
        if text.contains("postpon") { return .postponed }
        if text.contains("cancel") { return .cancelled }
        if text.contains("suspend") || text.contains("abandon") { return .suspended }
        // ESPN reports a delayed fixture as STATUS_DELAYED (state "in", clock 0').
        // Before kickoff this is a postponement; mid-match it is a suspension.
        if text.contains("delay") {
            return (period ?? 0) > 0 ? .suspended : .postponed
        }
        // ESPN marks a completed fixture with status.type.completed; use it instead of guessing from kickoff time.
        if completed == true { return .finished }
        switch rawState?.lowercased() {
        case "pre": return .scheduled
        case "post": return .finished
        case "in":
            if text.contains("halftime") || text.contains("half time") { return .halftime }
            if text.contains("penalt") || (period ?? 0) >= 5 { return .penalties }
            if text.contains("extra time") || (period ?? 0) > 2 { return .extraTime }
            return .live
        default:
            return .unknown
        }
    }

    static func matchPeriod(state: FootballLiveMatchState, number: Int?) -> FootballLivePeriod {
        switch state {
        case .halftime: return .halftime
        case .penalties: return .penalties
        case .finished: return .fullTime
        case .extraTime:
            if number == 3 { return .extraTimeFirstHalf }
            if number == 4 { return .extraTimeSecondHalf }
            return .unknown
        case .live:
            if number == 1 { return .firstHalf }
            if number == 2 { return .secondHalf }
            return .unknown
        default: return .unknown
        }
    }
}
