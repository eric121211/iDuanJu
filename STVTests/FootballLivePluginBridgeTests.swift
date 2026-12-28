import XCTest
@testable import STV

@MainActor
final class FootballLivePluginBridgeTests: XCTestCase {
    private func makePlugin(
        id: String,
        type: PluginType = .live,
        capabilities: [String] = ["getMatches", "matchEvent", "getChannels", "resolve", "getStatus"]
    ) -> InstalledPlugin {
        let manifest = PluginManifest(
            schema: 1,
            id: id,
            name: "Test Provider",
            version: "1.0.0",
            author: .init(name: "Tests", contact: nil),
            description: nil,
            type: type,
            adult: false,
            language: ["zh"],
            minAppVersion: "1.0",
            entry: "main.js",
            icon: nil,
            permissions: .init(http: ["example.com"], media: nil, cloudflare: nil, storage: nil, login: nil),
            capabilities: capabilities,
            homeFeatures: nil,
            settings: nil,
            update: nil,
            integrity: nil
        )
        return InstalledPlugin(manifest: manifest, fileHashes: [:], origin: "unit-test")
    }

    func testPluginMessageUsesPluginValueAndFallsBackForLegacyPlugins() {
        XCTAssertEqual(
            FootballLiveJSProvider.message("no_match", status: ["messages": ["no_match": "暂无直播线路可用"]], fallback: "默认提示"),
            "暂无直播线路可用"
        )
        XCTAssertEqual(
            FootballLiveJSProvider.message("no_match", status: [:], fallback: "默认提示"),
            "默认提示"
        )
        XCTAssertEqual(
            FootballLiveJSProvider.message("no_match", status: ["messages": ["no_match": "  "]], fallback: "默认提示"),
            "默认提示"
        )
    }

    func testDisplayErrorMessageRemovesTechnicalUpstreamPrefix() {
        XCTAssertEqual(FootballLiveJSProvider.displayErrorMessage("上游错误：暂无直播线路可用"), "暂无直播线路可用")
        XCTAssertEqual(FootballLiveJSProvider.displayErrorMessage("上游错误: 暂无直播线路可用"), "暂无直播线路可用")
        XCTAssertEqual(FootballLiveJSProvider.displayErrorMessage("线路解析失败"), "线路解析失败")
    }

    func testOnlyExplicitOrKnownLegacyVideoPluginsAreEligible() {
        let explicit = makePlugin(id: "com.example.provider")
        let legacy = makePlugin(id: FootballLiveProviderCapability.legacyPluginID, type: .video, capabilities: ["detail", "play"])
        let ordinaryVideo = makePlugin(id: "com.example.video", type: .video, capabilities: ["detail", "play"])
        let liveType = makePlugin(id: "com.example.live", type: .live, capabilities: ["play"])

        XCTAssertTrue(FootballLiveProviderCapability.isCompatible(explicit))
        XCTAssertTrue(FootballLiveProviderCapability.isCompatible(legacy))
        XCTAssertFalse(FootballLiveProviderCapability.isCompatible(ordinaryVideo))
        XCTAssertFalse(FootballLiveProviderCapability.isCompatible(liveType))
    }

    private func makeMatch(
        state: FootballLiveMatchState,
        kickoff: Date? = nil,
        finishedAt: Date? = nil,
        homeScore: Int = 1,
        receivedAt: Date = Date(timeIntervalSince1970: 1_800_000_000)
    ) -> FootballLiveMatch {
        FootballLiveMatch(
            id: "espn:event-1", providerID: "espn", providerEventID: "event-1", leagueSlug: "eng.1",
            competition: FootballLiveCompetition(id: "league", name: "League", abbreviation: nil, logoURL: nil, seasonYear: nil),
            kickoffAt: kickoff,
            homeTeam: FootballLiveTeam(id: "home", name: "Home", shortName: nil, abbreviation: nil, logoURL: nil),
            awayTeam: FootballLiveTeam(id: "away", name: "Away", shortName: nil, abbreviation: nil, logoURL: nil),
            homeScore: homeScore, awayScore: 0, state: state, periodNumber: nil, period: .unknown,
            elapsedSeconds: nil, displayClock: nil, events: [], homeStatistics: [], awayStatistics: [],
            venueName: nil, venueCity: nil, rawStatus: nil, sourceUpdatedAt: nil,
            receivedAt: receivedAt, finishedAt: finishedAt
        )
    }

    func testPluginBridgePassesOriginalESPNEnglishTeamNamesAndIdentityMetadata() {
        var match = makeMatch(state: .live)
        match.homeTeam = FootballLiveTeam(
            id: "espn-home-123", name: "Manchester United", shortName: "Man Utd",
            abbreviation: "MUN", logoURL: nil
        )
        match.awayTeam = FootballLiveTeam(
            id: "espn-away-456", name: "Coventry City", shortName: "Coventry",
            abbreviation: "COV", logoURL: nil
        )

        let liveMatch = FootballLivePluginBridge.makeSeries(for: match)?.liveMatch
        XCTAssertEqual(liveMatch?.home.name, "Manchester United")
        XCTAssertEqual(liveMatch?.away.name, "Coventry City")
        XCTAssertEqual(liveMatch?.home.sourceID, "espn-home-123")
        XCTAssertEqual(liveMatch?.away.sourceID, "espn-away-456")
        XCTAssertEqual(liveMatch?.home.abbreviation, "MUN")
        XCTAssertEqual(liveMatch?.away.abbreviation, "COV")
    }

    func testPluginChineseNameIsUsedAndUnknownTeamFallsBackToESPNEnglish() {
        let team = FootballLiveTeam(
            id: "espn-home-123", name: "Manchester United", shortName: "Man Utd",
            abbreviation: "MUN", logoURL: nil, pluginChineseName: "曼彻斯特联"
        )
        XCTAssertEqual(team.displayName, "曼彻斯特联")
        XCTAssertNil(team.displayEnglishName)

        let fallback = FootballLiveTeam(
            id: "espn-home-456", name: "Manchester United", shortName: "Man Utd",
            abbreviation: "MUN", logoURL: nil
        )
        XCTAssertEqual(fallback.displayName, "Man Utd")
        XCTAssertNil(fallback.displayEnglishName)
    }

    func testRequestPolicyKeepsAutomaticLeadTimeAndPostMatchGrace() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: makeMatch(state: .scheduled, kickoff: now.addingTimeInterval(3 * 60 * 60)), now: now),
            .notStarted
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: makeMatch(state: .scheduled, kickoff: now.addingTimeInterval(60 * 60)), now: now),
            .allowed
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: makeMatch(state: .scheduled), now: now),
            .kickoffUnknown
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: makeMatch(state: .finished, finishedAt: now.addingTimeInterval(-179 * 60)), now: now),
            .allowed
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: makeMatch(state: .finished, finishedAt: now.addingTimeInterval(-181 * 60)), now: now),
            .postMatchExpired
        )
    }

    func testHistoricalFinishedMatchDoesNotReceiveFreshGraceFromReceivedAt() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // Six hours after kickoff: even the conservative three-hour match-duration
        // estimate places the finish three hours ago, so the grace period has expired.
        let oldMatch = makeMatch(
            state: .finished,
            kickoff: now.addingTimeInterval(-6 * 60 * 60),
            receivedAt: now
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.effectiveFinishedAt(for: oldMatch),
            now.addingTimeInterval(-3 * 60 * 60)
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: oldMatch, now: now),
            .postMatchExpired
        )

        // A match first observed shortly after its conservative finish estimate
        // still receives only the remaining portion of the grace period.
        let recentMatch = makeMatch(
            state: .finished,
            kickoff: now.addingTimeInterval(-4 * 60 * 60),
            receivedAt: now
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: recentMatch, now: now),
            .allowed
        )

        let unknownTimeMatch = makeMatch(state: .finished, receivedAt: now)
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: unknownTimeMatch, now: now),
            .postMatchExpired
        )
    }

    func testProviderCacheKeySeparatesSourceVersionAndMatchContext() {
        let match = makeMatch(state: .live, kickoff: Date(timeIntervalSince1970: 1_800_000_000))
        let first = FootballLivePluginBridge.cacheKey(for: match, pluginID: "com.example.a", version: "1.0.0")
        let otherSource = FootballLivePluginBridge.cacheKey(for: match, pluginID: "com.example.b", version: "1.0.0")
        let updatedSource = FootballLivePluginBridge.cacheKey(for: match, pluginID: "com.example.a", version: "1.1.0")
        XCTAssertNotEqual(first, otherSource)
        XCTAssertNotEqual(first, updatedSource)
    }

    func testLineCacheKeySeparatesLifecycleButIgnoresScore() {
        let scheduled = makeMatch(state: .scheduled, homeScore: 0)
        let live = makeMatch(state: .live, homeScore: 2)
        let finished = makeMatch(state: .finished, homeScore: 3)
        let base = FootballLivePluginBridge.cacheKey(for: scheduled, pluginID: "com.example.a", version: "1.0.0")
        XCTAssertEqual(base, FootballLivePluginBridge.cacheKey(for: live, pluginID: "com.example.a", version: "1.0.0"))
        XCTAssertNotEqual(base, FootballLivePluginBridge.cacheKey(for: finished, pluginID: "com.example.a", version: "1.0.0"))
        XCTAssertEqual(
            base,
            FootballLivePluginBridge.cacheKey(
                for: finished,
                pluginID: "com.example.a",
                version: "1.0.0",
                lifecycle: "live"
            )
        )
    }

}
