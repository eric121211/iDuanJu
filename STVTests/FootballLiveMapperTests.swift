import XCTest
@testable import STV

final class FootballLiveMapperTests: XCTestCase {
    private func decode(_ json: String) throws -> ESPNFootballScoreboardDTO {
        try JSONDecoder().decode(ESPNFootballScoreboardDTO.self, from: Data(json.utf8))
    }

    func testMapsScoreClockTeamsCompetitionAndEvents() throws {
        let payload = try decode(#"""
        {
          "leagues":[{"id":"700","name":"English Premier League","abbreviation":"Premier League","season":{"year":2026},"logos":[{"href":"https://cdn.example/league.png"}]}],
          "events":[{
            "id":"401879227","date":"2026-11-28T15:00Z",
            "competitions":[{
              "status":{"clock":5400.0,"displayClock":"90'+3'","period":2,"type":{"name":"STATUS_FULL_TIME","state":"post","completed":true,"description":"Full Time","detail":"FT"}},
              "competitors":[
                {"id":"357","homeAway":"home","score":"3","team":{"id":"357","displayName":"Leeds United","shortDisplayName":"Leeds","abbreviation":"LEE","logo":"https://cdn.example/home.png"},"statistics":[{"name":"possessionPct","abbreviation":"PP","displayValue":"53.7"}]},
                {"id":"388","homeAway":"away","score":"0","team":{"id":"388","displayName":"Coventry City","shortDisplayName":"Coventry","abbreviation":"COV","logo":"https://cdn.example/away.png"},"statistics":[]}
              ],
              "details":[{"type":{"text":"Goal - Header"},"clock":{"value":2398.0,"displayValue":"40'"},"team":{"id":"357"},"scoringPlay":true,"athletesInvolved":[{"displayName":"Player One"}]}],
              "venue":{"fullName":"Elland Road","address":{"city":"Leeds"}}
            }]
          }]
        }
        """#)
        let receivedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let matches = ESPNFootballMapper.map(payload, receivedAt: receivedAt, leagueSlug: "eng.1")
        XCTAssertEqual(matches.count, 1)
        let match = try XCTUnwrap(matches.first)
        XCTAssertEqual(match.id, "espn:401879227")
        XCTAssertEqual(match.competition.name, "English Premier League")
        XCTAssertEqual(match.leagueSlug, "eng.1")
        XCTAssertEqual(match.homeTeam.name, "Leeds United")
        XCTAssertEqual(match.awayTeam.name, "Coventry City")
        XCTAssertEqual(match.homeScore, 3)
        XCTAssertEqual(match.awayScore, 0)
        XCTAssertEqual(match.state, .finished)
        XCTAssertEqual(match.displayClock, "90'+3'")
        XCTAssertEqual(match.elapsedSeconds, 5400)
        XCTAssertEqual(match.events.first?.kind, .goal)
        XCTAssertEqual(match.events.first?.playerNames, ["Player One"])
        XCTAssertEqual(match.homeStatistics.first?.displayValue, "53.7")
        XCTAssertEqual(match.venueCity, "Leeds")
        XCTAssertEqual(match.sourceUpdatedAt, nil, "client receive time must not masquerade as provider update time")
        XCTAssertEqual(match.receivedAt, receivedAt)
    }


    func testCompletedStatusFlagMapsToFinished() throws {
        let payload = try decode(#"""
        {"leagues":[{"id":"x","name":"League"}],"events":[{"id":"e1","competitions":[{"status":{"type":{"state":"in","name":"STATUS_FINAL","completed":true}},"competitors":[{"homeAway":"home","team":{"id":"h","displayName":"Home"}},{"homeAway":"away","team":{"id":"a","displayName":"Away"}}]}]}]}
        """#)
        XCTAssertEqual(ESPNFootballMapper.map(payload).first?.state, .finished)
    }

    func testISO8601KickoffParsingPreservesAbsoluteInstantAcrossUTCAndOffsets() throws {
        let utc = try XCTUnwrap(FootballLiveDateParser.parse("2026-11-29T17:30:00Z"))
        let chinaOffset = try XCTUnwrap(FootballLiveDateParser.parse("2026-11-30T01:30:00+08:00"))
        let fractional = try XCTUnwrap(FootballLiveDateParser.parse("2026-11-29T17:30:00.250Z"))
        XCTAssertEqual(utc, chinaOffset)
        XCTAssertEqual(fractional.timeIntervalSince(utc), 0.25, accuracy: 0.001)
    }

    func testKickoffParserAcceptsESPNTimestampWithoutSecondsAndOffsets() throws {
        let utc = try XCTUnwrap(FootballLiveDateParser.parse("2026-11-29T23:00Z"))
        let offset = try XCTUnwrap(FootballLiveDateParser.parse("2026-11-30T07:00+08:00"))
        XCTAssertEqual(utc, offset)
    }

    func testScoreboardDateCanBeReadFromCompetitionOrEpochValue() throws {
        let nested = try decode(#"""
        {"leagues":[{"id":"x","name":"League"}],"events":[{"id":"e1","competitions":[{"date":"2026-11-29T23:00Z","status":{"type":{"state":"pre"}},"competitors":[{"homeAway":"home","team":{"id":"h","displayName":"Home"}},{"homeAway":"away","team":{"id":"a","displayName":"Away"}}]}]}]}
        """#)
        let nestedMatch = try XCTUnwrap(ESPNFootballMapper.map(nested).first)
        XCTAssertNotNil(nestedMatch.kickoffAt)

        let epoch = try decode(#"""
        {"leagues":[{"id":"x","name":"League"}],"events":[{"id":"e2","date":1795993200,"competitions":[{"status":{"type":{"state":"pre"}},"competitors":[{"homeAway":"home","team":{"id":"h","displayName":"Home"}},{"homeAway":"away","team":{"id":"a","displayName":"Away"}}]}]}]}
        """#)
        let epochMatch = try XCTUnwrap(ESPNFootballMapper.map(epoch).first)
        XCTAssertNotNil(epochMatch.kickoffAt)
    }

    func testKickoffDisplayUsesTheSelectedCurrentDeviceTimezone() throws {
        let kickoff = try XCTUnwrap(FootballLiveDateParser.parse("2026-11-29T17:30:00Z"))
        let china = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let london = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        XCTAssertEqual(
            FootballLiveDateFormatter.string(from: kickoff, pattern: "yyyy-MM-dd HH:mm", timeZone: china),
            "2026-11-30 01:30"
        )
        XCTAssertEqual(
            FootballLiveDateFormatter.string(from: kickoff, pattern: "yyyy-MM-dd HH:mm", timeZone: london),
            "2026-11-29 17:30"
        )
    }

    func testKickoffDisplayRespectsUKDaylightSavingTime() throws {
        let kickoff = try XCTUnwrap(FootballLiveDateParser.parse("2026-06-01T17:30:00Z"))
        let london = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        XCTAssertEqual(
            FootballLiveDateFormatter.string(from: kickoff, pattern: "yyyy-MM-dd HH:mm", timeZone: london),
            "2026-06-01 18:30"
        )
    }

    func testMissingOrMalformedScoreStaysNilRatherThanZero() throws {
        let payload = try decode(#"""
        {"leagues":[{"id":"x","name":"League"}],"events":[{"id":"e1","competitions":[{"status":{"type":{"state":"pre"}},"competitors":[
          {"homeAway":"home","score":"N/A","team":{"id":"h","displayName":"Home"}},
          {"homeAway":"away","team":{"id":"a","displayName":"Away"}}
        ]}]}]}
        """#)
        let match = try XCTUnwrap(ESPNFootballMapper.map(payload).first)
        XCTAssertNil(match.homeScore)
        XCTAssertNil(match.awayScore)
        XCTAssertEqual(match.state, .scheduled)
    }

    func testUnknownProviderStateRemainsUnknown() throws {
        let payload = try decode(#"""
        {"leagues":[{"id":"x","name":"League"}],"events":[{"id":"e2","competitions":[{"status":{"type":{"state":"mystery","name":"STATUS_NEW"}},"competitors":[
          {"homeAway":"home","team":{"id":"h","displayName":"Home"}},
          {"homeAway":"away","team":{"id":"a","displayName":"Away"}}
        ]}]}]}
        """#)
        let match = try XCTUnwrap(ESPNFootballMapper.map(payload).first)
        XCTAssertEqual(match.state, .unknown)
        XCTAssertNil(match.homeScore)
        XCTAssertNil(match.displayClock)
    }

    func testProviderBuildsDateScopedScoreboardURLAndRejectsUnsafeSlug() throws {
        let host = try XCTUnwrap(URL(string: "https://site.api.espn.com"))
        let date = try XCTUnwrap(FootballLiveDateParser.parse("2026-11-29T00:00:00Z"))
        let request = try ESPNFootballProvider.makeRequest(host: host, leagueSlug: "eng.1", date: date)
        XCTAssertEqual(request.url?.absoluteString, "https://site.api.espn.com/apis/site/v2/sports/soccer/eng.1/scoreboard?dates=20261129")
        XCTAssertThrowsError(try ESPNFootballProvider.makeRequest(host: host, leagueSlug: "../football", date: nil))
        let insecureHost = try XCTUnwrap(URL(string: "http://site.api.espn.com"))
        XCTAssertThrowsError(try ESPNFootballProvider.makeRequest(host: insecureHost, leagueSlug: "eng.1", date: nil))
    }

    func testPostponedAndCancelledPreMatchesAreNotMappedAsScheduled() throws {
        let payload = try decode(#"""
        {"leagues":[{"id":"x","name":"League"}],"events":[{"id":"e3","competitions":[{"status":{"type":{"state":"pre","name":"STATUS_POSTPONED","description":"Postponed"}},"competitors":[
          {"homeAway":"home","team":{"id":"h","displayName":"Home"}},
          {"homeAway":"away","team":{"id":"a","displayName":"Away"}}
        ]}]}]}
        """#)
        XCTAssertEqual(ESPNFootballMapper.map(payload).first?.state, .postponed)
    }

    func testDelayedStatusMapsToPostponedBeforeKickoffAndSuspendedMidMatch() throws {
        let preMatch = try decode(#"""
        {"leagues":[{"id":"x","name":"League"}],"events":[{"id":"e4","competitions":[{"status":{"period":0,"type":{"state":"in","name":"STATUS_DELAYED","description":"Delayed"}},"competitors":[
          {"homeAway":"home","team":{"id":"h","displayName":"Home"}},
          {"homeAway":"away","team":{"id":"a","displayName":"Away"}}
        ]}]}]}
        """#)
        XCTAssertEqual(ESPNFootballMapper.map(preMatch).first?.state, .postponed)

        let midMatch = try decode(#"""
        {"leagues":[{"id":"x","name":"League"}],"events":[{"id":"e5","competitions":[{"status":{"period":2,"type":{"state":"in","name":"STATUS_DELAYED","description":"Delayed"}},"competitors":[
          {"homeAway":"home","team":{"id":"h","displayName":"Home"}},
          {"homeAway":"away","team":{"id":"a","displayName":"Away"}}
        ]}]}]}
        """#)
        XCTAssertEqual(ESPNFootballMapper.map(midMatch).first?.state, .suspended)
    }


    func testServiceAggregatesConfiguredLeaguesInStableOrderAndDeduplicates() async throws {
        struct Stub: FootballLiveScoreboardProviding {
            let data: [String: [FootballLiveMatch]]
            func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] {
                if leagueSlug == "bad.1" { throw NSError(domain: "test", code: 503) }
                return data[leagueSlug] ?? []
            }
        }
        func match(_ id: String) -> FootballLiveMatch {
            FootballLiveMatch(
                id: id, providerID: "espn", providerEventID: id,
                competition: FootballLiveCompetition(id: "league", name: "League", abbreviation: nil, logoURL: nil, seasonYear: nil),
                kickoffAt: nil,
                homeTeam: FootballLiveTeam(id: "h", name: "Home", shortName: nil, abbreviation: nil, logoURL: nil),
                awayTeam: FootballLiveTeam(id: "a", name: "Away", shortName: nil, abbreviation: nil, logoURL: nil),
                homeScore: nil, awayScore: nil, state: .scheduled, periodNumber: nil, period: .unknown,
                elapsedSeconds: nil, displayClock: nil, events: [], homeStatistics: [], awayStatistics: [],
                venueName: nil, venueCity: nil, rawStatus: nil, sourceUpdatedAt: nil, receivedAt: Date(timeIntervalSince1970: 0)
            )
        }
        let service = ESPNFootballService(provider: Stub(data: [
            "eng.1": [match("shared"), match("eng-only")],
            "esp.1": [match("shared"), match("esp-only")]
        ]))
        let result = try await service.fetchScoreboards(leagueSlugs: ["eng.1", "eng.1", "../bad", "bad.1", "esp.1"])
        XCTAssertEqual(result.map(\.id), ["shared", "eng-only", "esp-only"])
    }

    func testFlexibleIntAcceptsStringAndNumber() throws {
        struct Value: Decodable { var score: FlexibleInt }
        XCTAssertEqual(try JSONDecoder().decode(Value.self, from: Data(#"{"score":"2"}"#.utf8)).score.value, 2)
        XCTAssertEqual(try JSONDecoder().decode(Value.self, from: Data(#"{"score":1}"#.utf8)).score.value, 1)
        XCTAssertNil(try JSONDecoder().decode(Value.self, from: Data(#"{"score":"-"}"#.utf8)).score.value)
    }

    func testBuildsMatchDetailRequestAndRejectsInvalidEventID() throws {
        let host = try XCTUnwrap(URL(string: "https://site.api.espn.com"))
        let request = try ESPNFootballProvider.makeDetailRequest(host: host, leagueSlug: "eng.1", eventID: "401879227")
        XCTAssertEqual(request.url?.absoluteString, "https://site.api.espn.com/apis/site/v2/sports/soccer/eng.1/summary?event=401879227")
        XCTAssertThrowsError(try ESPNFootballProvider.makeDetailRequest(host: host, leagueSlug: "eng.1", eventID: "../bad"))
    }

    func testMapsAvailableMatchDetailStatsPlayersAndPlaysWithoutInventingMissingFields() throws {
        let json = #"""
        {
          "header":{"id":"401879227","competitions":[{"attendance":52000,"venue":{"fullName":"Elland Road"}}]},
          "boxscore":{"teams":[
            {"team":{"id":"357"},"statistics":[{"name":"possessionPct","displayName":"Possession","displayValue":"54%"}]},
            {"team":{"id":"388"},"statistics":[]}
          ],"players":[
            {"team":{"id":"357"},"statistics":[{"name":"general","labels":["MIN","G"],"athletes":[
              {"athlete":{"id":"p1","displayName":"Player One","position":{"displayName":"Forward"},"jersey":"9"},"stats":["90","1"]}
            ]}]}
          ]},
          "plays":[
            {"id":"play1","text":"Goal - Header","clock":{"value":2400,"displayValue":"40'"},"team":{"id":"357"},"scoringPlay":true,"participants":[{"athlete":{"displayName":"Player One"}}]},
            {"id":"play2","text":"Yellow Card","clock":{"displayValue":"55'"},"team":{"id":"388"},"yellowCard":true}
          ],
          "rosters":[{"team":{"id":"357"},"formation":"4-3-3","players":[
            {"athlete":{"id":"p1","displayName":"Player One","position":{"displayName":"Forward"},"jersey":"9"},"starter":true}
          ]}],
          "commentary":[{"id":"c1","text":"Goal for the home side","time":"40'"}],
          "gameInfo":{"officials":[{"fullName":"Referee One"}]}
        }
        """#
        let dto = try JSONDecoder().decode(ESPNFootballDetailDTO.self, from: Data(json.utf8))
        let detail = ESPNFootballDetailMapper.map(dto, eventID: "401879227", receivedAt: Date(timeIntervalSince1970: 10))
        XCTAssertEqual(detail.id, "espn:401879227")
        XCTAssertEqual(detail.venueName, "Elland Road")
        XCTAssertEqual(detail.attendance, 52000)
        XCTAssertEqual(detail.teamStatistics.first?.statistics.first?.displayValue, "54%")
        XCTAssertEqual(detail.players.first?.name, "Player One")
        XCTAssertEqual(detail.players.first?.statistics, ["MIN: 90", "G: 1"])
        XCTAssertEqual(detail.players.first?.isStarter, true)
        XCTAssertEqual(detail.teamStatistics.first?.formation, "4-3-3")
        XCTAssertEqual(detail.events.map(\.kind), [.goal, .yellowCard])
        XCTAssertEqual(detail.commentary.first?.text, "Goal for the home side")
        XCTAssertEqual(detail.officials, ["Referee One"])
        XCTAssertEqual(detail.summary, "Goal for the home side")
    }

    func testMapsOfficialESPNSoccerRosterArrayAndSubstitutionMetadata() throws {
        let json = #"""
        {
          "rosters": [
            {
              "team": {"id": "home"},
              "formation": "4-3-3",
              "roster": [
                {
                  "athlete": {"id": "h1", "displayName": "Home Starter", "position": {"name": "Forward", "abbreviation": "F"}},
                  "starter": true,
                  "jersey": "9",
                  "position": {"name": "Forward", "abbreviation": "F"},
                  "formationPlace": 11,
                  "subbedIn": false,
                  "subbedOut": {"didSub": true}
                },
                {
                  "athlete": {"id": "h2", "displayName": "Home Substitute"},
                  "starter": false,
                  "jersey": "18",
                  "position": {"abbreviation": "M"},
                  "formationPlace": "7",
                  "subbedIn": {"didSub": true},
                  "subbedOut": false
                }
              ]
            },
            {
              "team": {"id": "away"},
              "formation": "4-2-3-1",
              "roster": [
                {
                  "athlete": {"id": "a1", "displayName": "Away Keeper"},
                  "starter": true,
                  "jersey": "1",
                  "position": {"abbreviation": "G"},
                  "formationPlace": 1
                }
              ]
            }
          ]
        }
        """#
        let dto = try JSONDecoder().decode(ESPNFootballDetailDTO.self, from: Data(json.utf8))
        let detail = ESPNFootballDetailMapper.map(dto, eventID: "roster-test")

        XCTAssertEqual(detail.players.count, 3)
        let homeStarter = try XCTUnwrap(detail.players.first { $0.id == "h1" })
        XCTAssertEqual(homeStarter.teamID, "home")
        XCTAssertEqual(homeStarter.isStarter, true)
        XCTAssertEqual(homeStarter.position, "Forward")
        XCTAssertEqual(homeStarter.jersey, "9")
        XCTAssertEqual(homeStarter.formationPlace, 11)
        XCTAssertEqual(homeStarter.subbedIn, false)
        XCTAssertEqual(homeStarter.subbedOut, true)

        let homeSubstitute = try XCTUnwrap(detail.players.first { $0.id == "h2" })
        XCTAssertEqual(homeSubstitute.isStarter, false)
        XCTAssertEqual(homeSubstitute.formationPlace, 7)
        XCTAssertEqual(homeSubstitute.subbedIn, true)

        let awayKeeper = try XCTUnwrap(detail.players.first { $0.id == "a1" })
        XCTAssertEqual(awayKeeper.teamID, "away")
        XCTAssertEqual(awayKeeper.isStarter, true)
        XCTAssertEqual(awayKeeper.formationPlace, 1)

        XCTAssertEqual(detail.teamStatistics.first { $0.teamID == "home" }?.formation, "4-3-3")
        XCTAssertEqual(detail.teamStatistics.first { $0.teamID == "away" }?.formation, "4-2-3-1")
    }

    func testDetailAttendanceAcceptsESPNStringOrNumericValue() throws {
        let json = #"""
        {
          "gameInfo": {
            "attendance": "48750",
            "venue": {"fullName": "Example Ground"},
            "officials": [{"displayName": "Referee"}]
          }
        }
        """#
        let dto = try JSONDecoder().decode(ESPNFootballDetailDTO.self, from: Data(json.utf8))
        let detail = ESPNFootballDetailMapper.map(dto, eventID: "attendance-test")
        XCTAssertEqual(detail.attendance, 48750)
        XCTAssertEqual(detail.venueName, "Example Ground")
        XCTAssertEqual(detail.officials, ["Referee"])
    }

    func testFootballStatisticValueParsesZeroPercentAndThousandsWithoutInventingMissingValues() {
        XCTAssertEqual(FootballLiveStatisticValue.number("0"), 0)
        XCTAssertEqual(FootballLiveStatisticValue.number("53.7%"), 53.7)
        XCTAssertEqual(FootballLiveStatisticValue.number("1,234"), 1234)
        XCTAssertNil(FootballLiveStatisticValue.number("—"))
        XCTAssertNil(FootballLiveStatisticValue.number("-"))
        XCTAssertNil(FootballLiveStatisticValue.number("-1"))
        XCTAssertNil(FootballLiveStatisticValue.number("NaN"))
    }

    func testFootballFormationParserRejectsMalformedOrIncompleteFormations() {
        XCTAssertEqual(FootballLiveFormation.lineCounts("4-3-3"), [4, 3, 3])
        XCTAssertEqual(FootballLiveFormation.lineCounts(" 4-2-3-1 "), [4, 2, 3, 1])
        XCTAssertNil(FootballLiveFormation.lineCounts(nil))
        XCTAssertNil(FootballLiveFormation.lineCounts(""))
        XCTAssertNil(FootballLiveFormation.lineCounts("4-x-3-3"))
        XCTAssertNil(FootballLiveFormation.lineCounts("4--3-3"))
        XCTAssertNil(FootballLiveFormation.lineCounts("4-3-2"))
        XCTAssertNil(FootballLiveFormation.lineCounts("0-4-3-3"))
    }

    func testDetailEventOrderingPreservesProviderOrderForSameMinute() throws {
        let json = #"""
        {
          "plays": [
            {"id":"first","text":"Goal - Header","clock":{"value":2400,"displayValue":"40'"},"scoringPlay":true},
            {"id":"second","text":"Yellow Card","clock":{"value":2400,"displayValue":"40'"},"yellowCard":true},
            {"id":"third","text":"Substitution","clock":{"value":2700,"displayValue":"45'"}}
          ]
        }
        """#
        let dto = try JSONDecoder().decode(ESPNFootballDetailDTO.self, from: Data(json.utf8))
        let detail = ESPNFootballDetailMapper.map(dto, eventID: "same-minute-order")
        XCTAssertEqual(detail.events.map(\.id), ["first", "second", "third"])
    }

    func testEventTimelineFallsBackToDisplayClockIncludingStoppageTime() throws {
        let json = #"""
        {
          "plays":[
            {"id":"regular","text":"Goal","clock":{"displayValue":"45'"},"scoringPlay":true},
            {"id":"added","text":"Yellow Card","clock":{"displayValue":"90'+3'"},"yellowCard":true}
          ]
        }
        """#
        let dto = try JSONDecoder().decode(ESPNFootballDetailDTO.self, from: Data(json.utf8))
        let detail = ESPNFootballDetailMapper.map(dto, eventID: "clock-test")
        XCTAssertEqual(detail.events.map(\.elapsedSeconds), [2700, 5580])
        XCTAssertEqual(detail.events.map(\.displayClock), ["45'", "90'+3'"])
    }

    func testDetailEventMapsESPNAthletesInvolvedWhenParticipantsIsAbsent() throws {
        let json = #"""
        {
          "keyEvents": [
            {
              "id": "goal-athlete",
              "type": {"text": "Goal"},
              "clock": {"displayValue": "23'"},
              "team": {"id": "home"},
              "scoringPlay": true,
              "athletesInvolved": [
                {"id": "player-1", "displayName": "Scorer One"}
              ]
            }
          ]
        }
        """#
        let dto = try JSONDecoder().decode(ESPNFootballDetailDTO.self, from: Data(json.utf8))
        let detail = ESPNFootballDetailMapper.map(dto, eventID: "athlete-event")
        XCTAssertEqual(detail.events.first?.playerNames, ["Scorer One"])
    }

    func testDetailEventsKeepOnlyGoalsCardsSubstitutionsAndStoppageTime() throws {
        let json = #"""
        {
          "keyEvents":[
            {"id":"goal-1","text":"Goal - Header","clock":{"displayValue":"40'"},"scoringPlay":true}
          ],
          "plays":[
            {"id":"goal-1","text":"Goal - Header","clock":{"displayValue":"40'"},"scoringPlay":true},
            {"id":"red-1","text":"Red Card","clock":{"displayValue":"52'"},"redCard":true},
            {"id":"yellow-1","text":"Yellow Card","clock":{"displayValue":"61'"},"yellowCard":true},
            {"id":"sub-1","text":"Substitution","clock":{"displayValue":"70'"}},
            {"id":"added-1","text":"Added Time","clock":{"displayValue":"90'+4'"}},
            {"id":"foul-1","text":"Foul","clock":{"displayValue":"33'"}},
            {"id":"corner-1","text":"Corner Kick","clock":{"displayValue":"35'"}},
            {"id":"missed-penalty","text":"Penalty Missed","clock":{"displayValue":"80'"},"penaltyKick":true}
          ]
        }
        """#
        let dto = try JSONDecoder().decode(ESPNFootballDetailDTO.self, from: Data(json.utf8))
        let detail = ESPNFootballDetailMapper.map(dto, eventID: "event-filter")
        XCTAssertEqual(
            detail.events.map(\.kind),
            [.goal, .redCard, .yellowCard, .substitution, .penalty, .stoppageTime]
        )
        XCTAssertEqual(detail.events.first?.id, "goal-1", "keyEvents and plays must be deduplicated")
        XCTAssertEqual(detail.events.last?.displayClock, "90'+4'")
    }

    func testSecondYellowForSamePlayerIsMappedAsRedCardButOtherPlayerStaysYellow() throws {
        let json = #"""
        {
          "plays": [
            {
              "id": "yellow-first",
              "text": "Yellow Card",
              "clock": {"displayValue": "52'"},
              "team": {"id": "away"},
              "yellowCard": true,
              "participants": [{"athlete": {"id": "player-1", "displayName": "Player One"}}]
            },
            {
              "id": "yellow-other",
              "text": "Yellow Card",
              "clock": {"displayValue": "57'"},
              "team": {"id": "away"},
              "yellowCard": true,
              "participants": [{"athlete": {"id": "player-2", "displayName": "Player Two"}}]
            },
            {
              "id": "yellow-second",
              "text": "Yellow Card",
              "clock": {"displayValue": "60'"},
              "team": {"id": "away"},
              "yellowCard": true,
              "participants": [{"athlete": {"id": "player-1", "displayName": "Player One"}}]
            }
          ]
        }
        """#
        let dto = try JSONDecoder().decode(ESPNFootballDetailDTO.self, from: Data(json.utf8))
        let detail = ESPNFootballDetailMapper.map(dto, eventID: "second-yellow-test")

        XCTAssertEqual(detail.events.map(\.kind), [.yellowCard, .yellowCard, .redCard])
        XCTAssertTrue(detail.events[2].description?.contains("Second Yellow Card") == true)
        XCTAssertEqual(detail.events[2].playerNames, ["Player One"])
    }

    func testExplicitSecondYellowTextIsMappedAsRedCard() throws {
        let json = #"""
        {
          "plays": [
            {
              "id": "second-yellow",
              "text": "Yellow Card",
              "type": {"name": "Second Yellow Card"},
              "clock": {"displayValue": "60'"},
              "team": {"id": "away"},
              "yellowCard": true,
              "participants": [{"athlete": {"id": "player-1", "displayName": "Player One"}}]
            }
          ]
        }
        """#
        let dto = try JSONDecoder().decode(ESPNFootballDetailDTO.self, from: Data(json.utf8))
        let detail = ESPNFootballDetailMapper.map(dto, eventID: "explicit-second-yellow")
        XCTAssertEqual(detail.events.first?.kind, .redCard)
        XCTAssertTrue(detail.events.first?.description?.contains("Second Yellow Card") == true)
    }

    func testEmptyDetailPayloadMapsToEmptyOptionalSections() throws {
        let dto = try JSONDecoder().decode(ESPNFootballDetailDTO.self, from: Data("{}".utf8))
        let detail = ESPNFootballDetailMapper.map(dto, eventID: "123")
        XCTAssertTrue(detail.events.isEmpty)
        XCTAssertTrue(detail.players.isEmpty)
        XCTAssertTrue(detail.teamStatistics.isEmpty)
        XCTAssertNil(detail.venueName)
        XCTAssertNil(detail.attendance)
    }
    func testStreamRequestPolicyBlocksMatchesMoreThanTwoHoursBeforeKickoff() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let upcoming = makePolicyMatch(state: .scheduled, kickoff: now.addingTimeInterval(3 * 60 * 60))
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: upcoming, now: now),
            .notStarted
        )
    }

    func testStreamRequestPolicyAllowsMatchesWithinTwoHoursOfKickoff() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let upcoming = makePolicyMatch(state: .scheduled, kickoff: now.addingTimeInterval(90 * 60))
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: upcoming, now: now),
            .allowed
        )
    }

    func testStreamRequestPolicyAllowsFinishedMatchWithinOneHourOfApiCompletion() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // 加时/点球杯赛开球已超过 4 小时，但只要接口刚确认完场仍应允许赛后线路。
        let finished = makePolicyMatch(
            state: .finished,
            kickoff: now.addingTimeInterval(-4 * 60 * 60),
            finishedAt: now.addingTimeInterval(-30 * 60)
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: finished, now: now),
            .allowed
        )
    }

    func testStreamRequestPolicyBlocksFinishedMatchMoreThanOneHourAfterApiCompletion() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let finished = makePolicyMatch(
            state: .finished,
            kickoff: now.addingTimeInterval(-3 * 60 * 60),
            finishedAt: now.addingTimeInterval(-61 * 60)
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: finished, now: now),
            .postMatchExpired
        )
    }

    func testStreamRequestPolicyFallsBackToReceivedAtWhenCompletionTimeIsMissing() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let recent = makePolicyMatch(
            state: .finished,
            kickoff: nil,
            receivedAt: now.addingTimeInterval(-20 * 60)
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: recent, now: now),
            .allowed
        )
        let stale = makePolicyMatch(
            state: .finished,
            kickoff: nil,
            receivedAt: now.addingTimeInterval(-2 * 60 * 60)
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: stale, now: now),
            .postMatchExpired
        )
    }

    func testStreamRequestPolicyDoesNotGuessWhenKickoffIsUnknown() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let unknownKickoff = makePolicyMatch(state: .scheduled, kickoff: nil)
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: unknownKickoff, now: now),
            .kickoffUnknown
        )
    }

    func testStreamRequestPolicyDoesNotFetchLinesForCancelledOrPostponedMatches() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let cancelled = makePolicyMatch(state: .cancelled, kickoff: now.addingTimeInterval(-60 * 60))
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: cancelled, now: now),
            .notPlayable
        )
        let postponed = makePolicyMatch(state: .postponed, kickoff: now.addingTimeInterval(-60 * 60))
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: postponed, now: now),
            .notPlayable
        )
    }

    private func makePolicyMatch(
        state: FootballLiveMatchState,
        kickoff: Date?,
        finishedAt: Date? = nil,
        receivedAt: Date = Date(timeIntervalSince1970: 0)
    ) -> FootballLiveMatch {
        FootballLiveMatch(
            id: "espn:policy-test",
            providerID: "espn",
            providerEventID: "policy-test",
            competition: FootballLiveCompetition(
                id: "league", name: "League", abbreviation: nil, logoURL: nil, seasonYear: nil
            ),
            kickoffAt: kickoff,
            homeTeam: FootballLiveTeam(
                id: "home", name: "Home", shortName: nil, abbreviation: nil, logoURL: nil
            ),
            awayTeam: FootballLiveTeam(
                id: "away", name: "Away", shortName: nil, abbreviation: nil, logoURL: nil
            ),
            homeScore: nil,
            awayScore: nil,
            state: state,
            periodNumber: nil,
            period: .unknown,
            elapsedSeconds: nil,
            displayClock: nil,
            events: [],
            homeStatistics: [],
            awayStatistics: [],
            venueName: nil,
            venueCity: nil,
            rawStatus: nil,
            sourceUpdatedAt: nil,
            receivedAt: receivedAt,
            finishedAt: finishedAt
        )
    }


    func testGoalKickIsNotMappedAsAScoredGoal() throws {
        let json = #"""
        {
          "plays": [
            {"id":"goal-kick","text":"Goal Kick","type":{"name":"goal kick"},"clock":{"displayValue":"12'"}},
            {"id":"scored-goal","text":"Goal! Header","scoringPlay":true,"clock":{"displayValue":"31'"}},
            {"id":"plain-goal","text":"Goal","clock":{"displayValue":"45'"}}
          ]
        }
        """#
        let dto = try JSONDecoder().decode(ESPNFootballDetailDTO.self, from: Data(json.utf8))
        let detail = ESPNFootballDetailMapper.map(dto, eventID: "401879227")

        XCTAssertEqual(detail.events.map(\.id), ["scored-goal", "plain-goal"])
        XCTAssertEqual(detail.events.map(\.kind), [.goal, .goal])
    }

    func testScoreboardMapsExplicitShootoutFlagAndOfficialPenaltyScore() throws {
        let payload = try decode(#"""
        {"leagues":[],"events":[{
          "id":"401937011","date":"2026-12-07T16:00Z",
          "competitions":[{
            "status":{"clock":5820.0,"displayClock":"97'","period":5,"type":{"name":"STATUS_FINAL_PEN","state":"post","completed":true}},
            "competitors":[
              {"homeAway":"home","score":"2","shootoutScore":4,"team":{"id":"18767","displayName":"Spain U17"}},
              {"homeAway":"away","score":"2","shootoutScore":3,"team":{"id":"8412","displayName":"Argentina U17"}}
            ],
            "details":[
              {"type":{"text":"Penalty - Scored"},"team":{"id":"18767"},"scoringPlay":true,"penaltyKick":true,"shootout":true,"clock":{"displayValue":"91'"}},
              {"type":{"text":"Penalty - Scored"},"team":{"id":"8412"},"scoringPlay":true,"penaltyKick":true,"shootout":true,"clock":{"displayValue":"92'"}}
            ]
          }]
        }]}
        """#)
        let match = try XCTUnwrap(
            ESPNFootballMapper.map(payload, receivedAt: Date(), leagueSlug: "fifa.world.u17").first
        )

        XCTAssertEqual(match.homeShootoutScore, 4)
        XCTAssertEqual(match.awayShootoutScore, 3)
        XCTAssertEqual(match.shootoutScore?.displayText, "4:3", "官方 shootoutScore 应直接展示")
        XCTAssertEqual(match.events.filter(\.isShootoutAttempt).count, 2,
                       "没有 period 时也必须识别 ESPN 的 shootout 标记")
    }

    func testDetailSummaryMapsTopLevelShootoutShots() throws {
        let json = #"""
        {"shootout":[
          {"id":"8412","team":"Argentina U17","shots":[
            {"id":"s1","player":"A","shotNumber":1,"didScore":true},
            {"id":"s2","player":"B","shotNumber":2,"didScore":false}
          ]},
          {"id":"18767","team":"Spain U17","shots":[
            {"id":"s3","player":"C","shotNumber":1,"didScore":true},
            {"id":"s4","player":"D","shotNumber":2,"didScore":true}
          ]}
        ]}
        """#
        let dto = try JSONDecoder().decode(ESPNFootballDetailDTO.self, from: Data(json.utf8))
        let detail = ESPNFootballDetailMapper.map(dto, eventID: "401937011")
        let attempts = detail.events.filter(\.isShootoutAttempt)

        XCTAssertEqual(attempts.count, 4, "summary 的顶层 shootout 应映射为事件")
        XCTAssertEqual(attempts.first?.periodNumber, 5)
        XCTAssertEqual(detail.events.first(where: { $0.id == "shootout-s2" })?.shootoutScored, false)
        XCTAssertEqual(
            FootballLiveShootoutScore.make(events: detail.events, homeTeamID: "18767", awayTeamID: "8412")?.displayText,
            "2:1"
        )
    }

}
