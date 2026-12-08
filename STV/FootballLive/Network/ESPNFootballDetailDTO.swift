import Foundation

struct ESPNFootballDetailDTO: Decodable {
    var header: Header?
    var boxscore: Boxscore?
    var plays: [Play]?
    var keyEvents: [Play]?
    var rosters: [Roster]?
    var commentary: Commentary?
    var gameInfo: GameInfo?
    var standings: Standings?
    /// 点球大战逐队逐脚结果；summary 的 keyEvents/plays 通常不包含点球大战。
    var shootout: [ShootoutTeam]?

    private enum CodingKeys: String, CodingKey { case header, boxscore, plays, keyEvents, rosters, commentary, gameInfo, standings, shootout }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        header = try? container.decode(Header.self, forKey: .header)
        boxscore = try? container.decode(Boxscore.self, forKey: .boxscore)
        plays = try? container.decode([Play].self, forKey: .plays)
        keyEvents = try? container.decode([Play].self, forKey: .keyEvents)
        rosters = try? container.decode([Roster].self, forKey: .rosters)
        commentary = try? container.decode(Commentary.self, forKey: .commentary)
        gameInfo = try? container.decode(GameInfo.self, forKey: .gameInfo)
        standings = try? container.decode(Standings.self, forKey: .standings)
        shootout = try? container.decode([ShootoutTeam].self, forKey: .shootout)
    }

    struct ShootoutTeam: Decodable {
        var id: String?
        var team: String?
        var shots: [ShootoutShot]?
    }

    struct ShootoutShot: Decodable {
        var id: String?
        var playerId: String?
        var player: String?
        var shotNumber: Int?
        var didScore: Bool?
    }

    /// summary 自带的积分榜快照：只需从中取两队的当前名次。
    struct Standings: Decodable { var groups: [Group]? }
    struct Group: Decodable { var standings: Entries? }
    struct Entries: Decodable { var entries: [Entry]? }
    struct Entry: Decodable {
        var id: String?
        var team: String?
    }

    struct Header: Decodable { var id: String?; var competitions: [Competition]? }
    struct Competition: Decodable {
        var date: String?
        var venue: Venue?
        var attendance: FlexibleInt?
        var status: ESPNFootballScoreboardDTO.Status?
        var competitors: [ESPNFootballScoreboardDTO.Competitor]?
    }
    struct Venue: Decodable { var fullName: String? }
    struct Boxscore: Decodable { var teams: [TeamStatistics]?; var players: [PlayerGroup]? }
    struct TeamStatistics: Decodable { var team: Team?; var statistics: [Statistic]? }
    struct PlayerGroup: Decodable { var team: Team?; var statistics: [PlayerCategory]? }
    struct PlayerCategory: Decodable { var name: String?; var labels: [String]?; var athletes: [AthleteStatistics]? }
    struct AthleteStatistics: Decodable { var athlete: Athlete?; var stats: [String]? }
    struct Roster: Decodable {
        var team: Team?
        var formation: String?
        // ESPN Soccer Summary uses "roster" (singular). Keep legacy aliases
        // to tolerate older mirrors/fixtures without losing the official field.
        var roster: [RosterPlayer]?
        var players: [RosterPlayer]?
        var athletes: [RosterPlayer]?
    }
    struct RosterPlayer: Decodable {
        var athlete: Athlete?
        var starter: Bool?
        var position: Position?
        var jersey: String?
        var formationPlace: Int?
        var subbedIn: Bool?
        var subbedOut: Bool?

        private enum CodingKeys: String, CodingKey {
            case athlete, starter, position, jersey, formationPlace, subbedIn, subbedOut
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            athlete = try? container.decode(Athlete.self, forKey: .athlete)
            starter = try? container.decode(Bool.self, forKey: .starter)
            position = try? container.decode(Position.self, forKey: .position)
            jersey = Self.decodeString(from: container, forKey: .jersey)
            if let number = try? container.decode(Int.self, forKey: .formationPlace) {
                formationPlace = number
            } else if let string = try? container.decode(String.self, forKey: .formationPlace) {
                formationPlace = Int(string)
            } else {
                formationPlace = nil
            }
            subbedIn = Self.decodeSubstitutionFlag(from: container, forKey: .subbedIn)
            subbedOut = Self.decodeSubstitutionFlag(from: container, forKey: .subbedOut)
        }

        private static func decodeString(
            from container: KeyedDecodingContainer<CodingKeys>,
            forKey key: CodingKeys
        ) -> String? {
            if let value = try? container.decode(String.self, forKey: key) { return value }
            if let value = try? container.decode(Int.self, forKey: key) { return String(value) }
            return nil
        }

        private static func decodeSubstitutionFlag(
            from container: KeyedDecodingContainer<CodingKeys>,
            forKey key: CodingKeys
        ) -> Bool? {
            if let value = try? container.decode(Bool.self, forKey: key) { return value }
            if let value = try? container.decode(SubstitutionState.self, forKey: key) {
                return value.didSub
            }
            return nil
        }
    }

    struct SubstitutionState: Decodable {
        var didSub: Bool?
    }
    struct Athlete: Decodable {
        var id: String?
        var displayName: String?
        var fullName: String?
        var position: Position?
        var jersey: String?

        private enum CodingKeys: String, CodingKey { case id, displayName, fullName, position, jersey }
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try? container.decode(String.self, forKey: .id)
            displayName = try? container.decode(String.self, forKey: .displayName)
            fullName = try? container.decode(String.self, forKey: .fullName)
            position = try? container.decode(Position.self, forKey: .position)
            if let value = try? container.decode(String.self, forKey: .jersey) {
                jersey = value
            } else if let value = try? container.decode(Int.self, forKey: .jersey) {
                jersey = String(value)
            } else {
                jersey = nil
            }
        }
    }
    struct Position: Decodable { var displayName: String?; var name: String?; var abbreviation: String? }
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
        var athletesInvolved: [Athlete]?
        var scoringPlay: Bool?
        var redCard: Bool?
        var yellowCard: Bool?
        var penaltyKick: Bool?
        var ownGoal: Bool?
        var shootout: Bool?
        var period: PlayPeriod?
    }
    struct PlayPeriod: Decodable { var number: Int?; var displayValue: String? }
    struct PlayType: Decodable { var text: String?; var name: String? }
    struct PlayClock: Decodable { var value: Double?; var displayValue: String? }
    struct Participant: Decodable { var athlete: Athlete? }
    struct Commentary: Decodable {
        var items: [CommentaryItem]?
        private enum CodingKeys: String, CodingKey { case items }
        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(),
               let array = try? single.decode([CommentaryItem].self) {
                items = array
                return
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            items = try? container.decode([CommentaryItem].self, forKey: .items)
        }
    }
    struct CommentaryItem: Decodable {
        var id: String?
        var text: String?
        var time: String?
        private enum CodingKeys: String, CodingKey { case id, text, time, clock }
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try? container.decode(String.self, forKey: .id)
            text = try? container.decode(String.self, forKey: .text)
            time = try? container.decode(String.self, forKey: .time)
            if time == nil, let clock = try? container.decode(PlayClock.self, forKey: .clock) {
                time = clock.displayValue
            }
        }
    }
    struct GameInfo: Decodable {
        var venue: Venue?
        var attendance: FlexibleInt?
        var officials: [Official]?
    }
    struct Official: Decodable {
        var fullName: String?
        var displayName: String?
    }
}

enum ESPNFootballDetailMapper {
    /// 详情 summary header 的兼容解析结果；首页比分主数据源仍是 scoreboard，
    /// FootballLiveStore 不会将此快照回写首页，避免详情请求与首页轮询互相覆盖。
    static func snapshot(from dto: ESPNFootballDetailDTO, receivedAt: Date = Date()) -> FootballLiveMatchSnapshot? {
        guard let header = dto.header,
              let eventID = header.id,
              let competition = header.competitions?.first,
              let competitors = competition.competitors,
              let home = competitors.first(where: { $0.homeAway == "home" }),
              let away = competitors.first(where: { $0.homeAway == "away" }) else { return nil }
        let statusType = competition.status?.type
        let periodNumber = competition.status?.period
        let state = ESPNFootballMapper.matchState(
            rawState: statusType?.state,
            name: statusType?.name,
            description: statusType?.description,
            period: periodNumber,
            completed: statusType?.completed
        )
        return FootballLiveMatchSnapshot(
            providerEventID: eventID,
            kickoffAt: FootballLiveDateParser.parse(competition.date),
            homeScore: home.score?.value,
            awayScore: away.score?.value,
            state: state,
            periodNumber: periodNumber,
            period: ESPNFootballMapper.matchPeriod(state: state, number: periodNumber),
            elapsedSeconds: competition.status?.clock.map { Int($0) },
            displayClock: competition.status?.displayClock,
            venueName: competition.venue?.fullName,
            venueCity: nil,
            rawStatus: statusType?.name ?? statusType?.state,
            receivedAt: receivedAt,
            homeShootoutScore: home.shootoutScore?.value,
            awayShootoutScore: away.shootoutScore?.value
        )
    }


    static func map(_ dto: ESPNFootballDetailDTO, eventID: String, receivedAt: Date = Date()) -> FootballLiveMatchDetail {
        let competition = dto.header?.competitions?.first
        let venue = dto.gameInfo?.venue?.fullName ?? competition?.venue?.fullName
        let attendance = dto.gameInfo?.attendance?.value ?? competition?.attendance?.value

        var teamMap: [String: FootballLiveTeamDetail] = [:]
        for item in dto.boxscore?.teams ?? [] {
            guard let teamID = item.team?.id else { continue }
            var stats = (item.statistics ?? []).compactMap { stat -> FootballLiveStatistic? in
                guard let name = stat.displayName ?? stat.name ?? stat.label,
                      let value = stat.displayValue else { return nil }
                return FootballLiveStatistic(name: name, abbreviation: stat.abbreviation, displayValue: value)
            }
            // ESPN 无射偏字段：由总射门 − 射正合成（未射正口径），供统计页「射偏」白名单展示。
            // displayValue 是非可选 String：flatMap 必须挂在 first(where:) 的 Optional 上，
            // 不能用 `?.displayValue.flatMap`（可选链内会解析成 String.flatMap 按字符迭代）。
            let total = stats.first {
                FootballTeamNameMap.normalize($0.name) == "totalshots"
            }.flatMap {
                Int($0.displayValue)
            }
            let onTarget = stats.first {
                FootballTeamNameMap.normalize($0.name) == "shotsontarget"
            }.flatMap {
                Int($0.displayValue)
            }
            if let total, let onTarget, total >= onTarget {
                stats.append(FootballLiveStatistic(name: "shotsOffTarget", abbreviation: nil, displayValue: String(total - onTarget)))
            }
            teamMap[teamID] = FootballLiveTeamDetail(teamID: teamID, statistics: stats)
        }

        var playerMap: [String: FootballLivePlayerDetail] = [:]
        var playerOrder: [String] = []
        for group in dto.boxscore?.players ?? [] {
            for category in group.statistics ?? [] {
                for row in category.athletes ?? [] {
                    guard let athlete = row.athlete,
                          let name = athlete.displayName ?? athlete.fullName else { continue }
                    let playerID = athlete.id ?? "\(group.team?.id ?? "team")-\(name)"
                    let labels = category.labels ?? []
                    let values = (row.stats ?? []).enumerated().map { index, value in
                        index < labels.count ? "\(labels[index]): \(value)" : value
                    }
                    if playerMap[playerID] == nil { playerOrder.append(playerID) }
                    playerMap[playerID] = FootballLivePlayerDetail(
                        id: playerID, name: name, teamID: group.team?.id,
                        position: Self.positionName(athlete.position),
                        jersey: athlete.jersey, statistics: values
                    )
                }
            }
        }

        for roster in dto.rosters ?? [] {
            guard let teamID = roster.team?.id else { continue }
            if teamMap[teamID] == nil {
                teamMap[teamID] = FootballLiveTeamDetail(teamID: teamID, formation: roster.formation, statistics: [])
            } else {
                teamMap[teamID]?.formation = roster.formation
            }
            let rosterPlayers = [roster.roster, roster.players, roster.athletes]
                .compactMap { $0 }
                .first(where: { !$0.isEmpty }) ?? []
            for row in rosterPlayers {
                guard let athlete = row.athlete,
                      let name = athlete.displayName ?? athlete.fullName else { continue }
                let playerID = athlete.id ?? "\(teamID)-\(name)"
                if var existing = playerMap[playerID] {
                    existing.teamID = existing.teamID ?? teamID
                    if let starter = row.starter { existing.isStarter = starter }
                    if existing.position == nil {
                        existing.position = Self.positionName(row.position) ?? Self.positionName(athlete.position)
                    }
                    if existing.jersey == nil { existing.jersey = row.jersey ?? athlete.jersey }
                    existing.formationPlace = row.formationPlace ?? existing.formationPlace
                    existing.subbedIn = row.subbedIn ?? existing.subbedIn
                    existing.subbedOut = row.subbedOut ?? existing.subbedOut
                    playerMap[playerID] = existing
                } else {
                    playerOrder.append(playerID)
                    playerMap[playerID] = FootballLivePlayerDetail(
                        id: playerID, name: name, teamID: teamID,
                        position: Self.positionName(row.position) ?? Self.positionName(athlete.position),
                        jersey: row.jersey ?? athlete.jersey, statistics: [], isStarter: row.starter,
                        formationPlace: row.formationPlace, subbedIn: row.subbedIn, subbedOut: row.subbedOut
                    )
                }
            }
        }

        // keyEvents 与 plays 覆盖范围不同：合并后按事件 ID 去重，避免遗漏换人等事件。
        let sourceEvents = (dto.keyEvents ?? []) + (dto.plays ?? [])
        var seenEventKeys = Set<String>()
        var events = sourceEvents.enumerated().compactMap { index, play -> FootballLiveEvent? in
            let description = play.text ?? play.type?.text ?? play.type?.name
            guard let description, !description.isEmpty else { return nil }
            let normalized = description.lowercased()
            let eventKey = play.id ?? [
                normalized,
                play.clock?.displayValue ?? "",
                play.team?.id ?? ""
            ].joined(separator: "|")
            guard seenEventKeys.insert(eventKey).inserted else { return nil }

            let eventTypeText = [
                play.text, play.type?.text, play.type?.name
            ].compactMap { $0 }.joined(separator: " ").lowercased()
            let isExplicitSecondYellow = eventTypeText.contains("second yellow") ||
                eventTypeText.contains("second booking") || eventTypeText.contains("second caution")

            let kind: FootballLiveEventKind
            if play.ownGoal == true || normalized.contains("own goal") { kind = .ownGoal }
            else if isExplicitSecondYellow { kind = .redCard }
            else if play.redCard == true || normalized.contains("red card") { kind = .redCard }
            else if play.yellowCard == true || normalized.contains("yellow card") { kind = .yellowCard }
            else if normalized.contains("substitution") || normalized.contains("substituted") ||
                        normalized.contains("replaces ") || normalized.contains(" replaced ") {
                kind = .substitution
            } else if normalized.contains("added time") || normalized.contains("stoppage time") ||
                        normalized.contains("time added") {
                kind = .stoppageTime
            } else if play.penaltyKick == true || normalized.contains("penalty") {
                // 命中与未命中的点球都属于比赛事件，不能只记录点球进球。
                kind = .penalty
            } else if play.scoringPlay == true ||
                        play.type?.name?.lowercased() == "goal" ||
                        normalized == "goal" ||
                        normalized.hasPrefix("goal -") ||
                        normalized.hasPrefix("goal:") ||
                        (normalized.hasPrefix("goal ") && !normalized.hasPrefix("goal kick")) {
                // Do not classify set pieces such as "Goal Kick" as a scored goal.
                kind = .goal
            } else {
                // 犯规、角球、越位等非目标事件不进入详情页时间轴。
                return nil
            }

            return FootballLiveEvent(
                id: play.id ?? "\(eventID)-event-\(index)", kind: kind,
                description: isExplicitSecondYellow ? "Second Yellow Card — " + description : description,
                elapsedSeconds: play.clock?.value.map { Int($0) } ?? elapsedSeconds(from: play.clock?.displayValue), displayClock: play.clock?.displayValue,
                teamID: play.team?.id,
                playerNames: {
                    let participantNames = (play.participants ?? []).compactMap {
                        $0.athlete?.displayName ?? $0.athlete?.fullName
                    }
                    return participantNames.isEmpty
                        ? (play.athletesInvolved ?? []).compactMap { $0.displayName ?? $0.fullName }
                        : participantNames
                }(),
                isPenalty: play.penaltyKick ?? false, isOwnGoal: play.ownGoal ?? false,
                periodNumber: play.period?.number,
                isShootoutAttempt: kind == .penalty &&
                    (Self.isShootoutPeriod(play.period) || play.shootout == true || eventTypeText.contains("shootout")),
                shootoutScored: Self.shootoutOutcome(description: eventTypeText, scoringPlay: play.scoringPlay, period: play.period)
            )
        }
        // summary 的 keyEvents/plays 通常不含点球大战；官方另有 shootout 列表。
        events.append(contentsOf: Self.shootoutEvents(from: dto.shootout, existing: events))

        let commentary = (dto.commentary?.items ?? []).enumerated().compactMap { index, item -> FootballLiveCommentary? in
            guard let text = item.text, !text.isEmpty else { return nil }
            return FootballLiveCommentary(id: item.id ?? "\(eventID)-commentary-\(index)", clock: item.time, text: text)
        }
        let officials = (dto.gameInfo?.officials ?? []).compactMap { $0.fullName ?? $0.displayName }

        var orderedEvents = events.enumerated().sorted { lhs, rhs in
            let left = lhs.element.elapsedSeconds
            let right = rhs.element.elapsedSeconds
            if let left, let right, left != right { return left < right }
            if left != nil, right == nil { return true }
            if left == nil, right != nil { return false }
            return lhs.offset < rhs.offset
        }.map(\.element)

        var shootoutAttemptsByTeam: [String: Int] = [:]
        for index in orderedEvents.indices where orderedEvents[index].isShootoutAttempt {
            guard let teamID = orderedEvents[index].teamID else { continue }
            shootoutAttemptsByTeam[teamID, default: 0] += 1
            orderedEvents[index].shootoutRound = shootoutAttemptsByTeam[teamID]
        }

        // ESPN 有时只返回同一球员的两条 Yellow Card，不提供独立 redCard 标记。
        // 按比赛时间排序后，同队同一球员再次领黄牌即按两黄罚下显示红牌。
        var bookedPlayers = Set<String>()
        for index in orderedEvents.indices where orderedEvents[index].kind == .yellowCard {
            let event = orderedEvents[index]
            guard let playerName = event.playerNames.first?
                .trimmingCharacters(in: .whitespacesAndNewlines), !playerName.isEmpty else { continue }
            let playerKey = "\(event.teamID ?? "")|\(playerName.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current))"
            if bookedPlayers.contains(playerKey) {
                orderedEvents[index].kind = .redCard
                orderedEvents[index].description = "Second Yellow Card — " + (event.description ?? "Yellow Card")
            } else {
                bookedPlayers.insert(playerKey)
            }
        }

        return FootballLiveMatchDetail(
            id: "espn:\(eventID)", providerID: ESPNFootballProvider.providerID, providerEventID: eventID,
            summary: commentary.first?.text, venueName: venue, attendance: attendance, officials: officials,
            teamStatistics: teamMap.values.sorted { $0.teamID < $1.teamID },
            players: playerOrder.compactMap { playerMap[$0] }, events: orderedEvents,
            commentary: commentary, receivedAt: receivedAt,
            teamRanks: Self.teamRanks(from: dto.standings)
        )
    }

    /// 将 summary 顶层的点球大战逐脚结果转换为时间轴事件；已有同队同轮事件时跳过，避免重复。
    private static func shootoutEvents(
        from teams: [ESPNFootballDetailDTO.ShootoutTeam]?,
        existing: [FootballLiveEvent]
    ) -> [FootballLiveEvent] {
        var existingKeys = Set(existing.filter(\.isShootoutAttempt).map {
            "\($0.teamID ?? "")#\($0.shootoutRound ?? 0)"
        })
        var result: [FootballLiveEvent] = []
        for (teamOrder, team) in (teams ?? []).enumerated() {
            guard let teamID = team.id else { continue }
            for shot in team.shots ?? [] {
                guard let didScore = shot.didScore else { continue }
                let round = shot.shotNumber ?? 1
                guard existingKeys.insert("\(teamID)#\(round)").inserted else { continue }
                let id = shot.id.map { "shootout-\($0)" } ?? "shootout-\(teamID)-\(round)-\(teamOrder)"
                result.append(FootballLiveEvent(
                    id: id, kind: .penalty,
                    description: didScore ? "Penalty - Scored" : "Penalty - Missed",
                    elapsedSeconds: nil, displayClock: nil, teamID: teamID,
                    playerNames: shot.player.map { [$0] } ?? [],
                    isPenalty: true, isOwnGoal: false, periodNumber: 5,
                    isShootoutAttempt: true, shootoutScored: didScore, shootoutRound: round
                ))
            }
        }
        return result
    }

    private static func isShootoutPeriod(_ period: ESPNFootballDetailDTO.PlayPeriod?) -> Bool {
        (period?.number ?? 0) >= 5 ||
            (period?.displayValue?.lowercased().contains("shootout") ?? false) ||
            (period?.displayValue?.lowercased().contains("penalt") ?? false)
    }

    private static func shootoutOutcome(description: String, scoringPlay: Bool?, period: ESPNFootballDetailDTO.PlayPeriod?) -> Bool? {
        guard isShootoutPeriod(period) || description.contains("shootout") else { return nil }
        if ["miss", "saved", "wide", "off target", "not scored"].contains(where: description.contains) { return false }
        if ["scored", "converted", "made", "penalty goal"].contains(where: description.contains) { return true }
        if let scoringPlay { return scoringPlay }
        return nil
    }

    /// 积分榜快照条目有序，条目下标即名次；只需本场的两支球队。
    private static func teamRanks(from standings: ESPNFootballDetailDTO.Standings?) -> [String: Int] {
        let entries = (standings?.groups ?? []).compactMap { $0.standings?.entries }.flatMap { $0 }
        guard !entries.isEmpty else { return [:] }
        var ranks: [String: Int] = [:]
        for (offset, entry) in entries.enumerated() where ranks[entry.id ?? ""] == nil {
            ranks[entry.id ?? ""] = offset + 1
        }
        return ranks
    }
    private static func positionName(_ position: ESPNFootballDetailDTO.Position?) -> String? {
        guard let position else { return nil }
        if let displayName = position.displayName, !displayName.isEmpty { return displayName }
        if let name = position.name, !name.isEmpty { return name }
        guard let abbreviation = position.abbreviation, !abbreviation.isEmpty else { return nil }
        switch abbreviation.uppercased() {
        case "G", "GK": return "Goalkeeper"
        case "D", "DF": return "Defender"
        case "M", "MF": return "Midfielder"
        case "F", "FW": return "Forward"
        default: return abbreviation
        }
    }

    /// ESPN may provide only a display clock; parse it so stoppage-time events remain ordered.
    private static func elapsedSeconds(from displayClock: String?) -> Int? {
        guard let displayClock, displayClock.contains("'") || displayClock.contains("+") else { return nil }
        let numbers = displayClock.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard let baseMinute = numbers.first else { return nil }
        let addedMinutes = displayClock.contains("+") && numbers.count > 1 ? numbers[1] : 0
        return (baseMinute + addedMinutes) * 60
    }
}
