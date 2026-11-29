import Foundation

struct ESPNFootballDetailDTO: Decodable {
    var header: Header?
    var boxscore: Boxscore?
    var plays: [Play]?
    var commentary: Commentary?

    private enum CodingKeys: String, CodingKey { case header, boxscore, plays, commentary }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        header = try? container.decode(Header.self, forKey: .header)
        boxscore = try? container.decode(Boxscore.self, forKey: .boxscore)
        plays = try? container.decode([Play].self, forKey: .plays)
        commentary = try? container.decode(Commentary.self, forKey: .commentary)
    }

    struct Header: Decodable { var id: String?; var competitions: [Competition]? }
    struct Competition: Decodable { var venue: Venue?; var attendance: Int? }
    struct Venue: Decodable { var fullName: String? }
    struct Boxscore: Decodable { var teams: [TeamStatistics]?; var players: [PlayerGroup]? }
    struct TeamStatistics: Decodable { var team: Team?; var statistics: [Statistic]? }
    struct PlayerGroup: Decodable { var team: Team?; var statistics: [PlayerCategory]? }
    struct PlayerCategory: Decodable { var name: String?; var labels: [String]?; var athletes: [AthleteStatistics]? }
    struct AthleteStatistics: Decodable { var athlete: Athlete?; var stats: [String]? }
    struct Athlete: Decodable {
        var id: String?
        var displayName: String?
        var fullName: String?
        var position: Position?
        var jersey: String?
    }
    struct Position: Decodable { var displayName: String?; var abbreviation: String? }
    struct Team: Decodable { var id: String? }
    struct Statistic: Decodable {
        var name: String?
        var abbreviation: String?
        var displayValue: String?
        var displayName: String?
        var label: String?
    }
    struct Play: Decodable {
        var id: String?
        var text: String?
        var type: PlayType?
        var clock: PlayClock?
        var team: Team?
        var participants: [Participant]?
        var scoringPlay: Bool?
        var redCard: Bool?
        var yellowCard: Bool?
        var penaltyKick: Bool?
        var ownGoal: Bool?
    }
    struct PlayType: Decodable { var text: String?; var name: String? }
    struct PlayClock: Decodable { var value: Double?; var displayValue: String? }
    struct Participant: Decodable { var athlete: Athlete? }
    struct Commentary: Decodable { var items: [CommentaryItem]? }
    struct CommentaryItem: Decodable { var id: String?; var text: String?; var time: String? }
}

enum ESPNFootballDetailMapper {
    static func map(_ dto: ESPNFootballDetailDTO, eventID: String, receivedAt: Date = Date()) -> FootballLiveMatchDetail {
        let competition = dto.header?.competitions?.first
        let teamStatistics = (dto.boxscore?.teams ?? []).compactMap { item -> FootballLiveTeamDetail? in
            guard let teamID = item.team?.id else { return nil }
            let stats = (item.statistics ?? []).compactMap { stat -> FootballLiveStatistic? in
                guard let name = stat.displayName ?? stat.name ?? stat.label,
                      let value = stat.displayValue else { return nil }
                return FootballLiveStatistic(name: name, abbreviation: stat.abbreviation, displayValue: value)
            }
            return FootballLiveTeamDetail(teamID: teamID, statistics: stats)
        }

        var players: [FootballLivePlayerDetail] = []
        for group in dto.boxscore?.players ?? [] {
            for category in group.statistics ?? [] {
                for row in category.athletes ?? [] {
                    guard let athlete = row.athlete,
                          let name = athlete.displayName ?? athlete.fullName else { continue }
                    let values = zip(category.labels ?? [], row.stats ?? []).map { pair in
                        "\(pair.0): \(pair.1)"
                    }
                    players.append(FootballLivePlayerDetail(
                        id: athlete.id ?? "\(group.team?.id ?? "team")-\(name)",
                        name: name, teamID: group.team?.id,
                        position: athlete.position?.displayName ?? athlete.position?.abbreviation,
                        jersey: athlete.jersey, statistics: values
                    ))
                }
            }
        }

        let events = (dto.plays ?? []).enumerated().compactMap { index, play -> FootballLiveEvent? in
            let description = play.text ?? play.type?.text ?? play.type?.name
            guard let description, !description.isEmpty else { return nil }
            let normalized = description.lowercased()
            let kind: FootballLiveEventKind
            if play.ownGoal == true || normalized.contains("own goal") { kind = .ownGoal }
            else if play.penaltyKick == true || normalized.contains("penalty") { kind = .penalty }
            else if play.redCard == true || normalized.contains("red card") { kind = .redCard }
            else if play.yellowCard == true || normalized.contains("yellow card") { kind = .yellowCard }
            else if normalized.contains("substitution") || normalized.contains("substituted") { kind = .substitution }
            else if play.scoringPlay == true || normalized.contains("goal") { kind = .goal }
            else { kind = .other }
            return FootballLiveEvent(
                id: play.id ?? "\(eventID)-play-\(index)", kind: kind, description: description,
                elapsedSeconds: play.clock?.value.map { Int($0) }, displayClock: play.clock?.displayValue,
                teamID: play.team?.id,
                playerNames: (play.participants ?? []).compactMap { $0.athlete?.displayName ?? $0.athlete?.fullName },
                isPenalty: play.penaltyKick ?? false, isOwnGoal: play.ownGoal ?? false
            )
        }

        return FootballLiveMatchDetail(
            id: "espn:\(eventID)", providerID: ESPNFootballProvider.providerID, providerEventID: eventID,
            summary: dto.commentary?.items?.compactMap(\.text).first,
            venueName: competition?.venue?.fullName, attendance: competition?.attendance,
            teamStatistics: teamStatistics, players: players, events: events, receivedAt: receivedAt
        )
    }
}
