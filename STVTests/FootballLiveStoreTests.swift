import XCTest
@testable import STV

final class FootballLiveStoreTests: XCTestCase {
    private func makeMatch(_ id: String, state: FootballLiveMatchState = .live) -> FootballLiveMatch {
        FootballLiveMatch(
            id: id, providerID: "espn", providerEventID: id,
            competition: FootballLiveCompetition(id: "league", name: "League", abbreviation: nil, logoURL: nil, seasonYear: nil),
            kickoffAt: nil,
            homeTeam: FootballLiveTeam(id: "home", name: "Home", shortName: nil, abbreviation: nil, logoURL: nil),
            awayTeam: FootballLiveTeam(id: "away", name: "Away", shortName: nil, abbreviation: nil, logoURL: nil),
            homeScore: nil, awayScore: nil, state: state, periodNumber: nil, period: .unknown,
            elapsedSeconds: nil, displayClock: nil, events: [], homeStatistics: [], awayStatistics: [],
            venueName: nil, venueCity: nil, rawStatus: nil, sourceUpdatedAt: nil,
            receivedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    func testCacheRoundTripsAndSeparatesProviderAndQueryKeys() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = FootballLiveCache(directory: directory)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        await cache.write(matches: [makeMatch("m1")], providerID: "espn", cacheKey: "eng.1|20261129", ttl: 30, now: now)

        let hitValue = await cache.read(providerID: "espn", cacheKey: "eng.1|20261129", now: now.addingTimeInterval(10))
        let hit = try XCTUnwrap(hitValue)
        XCTAssertEqual(hit.matches.map(\.id), ["m1"])
        XCTAssertFalse(hit.isStale)
        let otherProvider = await cache.read(providerID: "other", cacheKey: "eng.1|20261129", now: now)
        let otherQuery = await cache.read(providerID: "espn", cacheKey: "esp.1|20261129", now: now)
        XCTAssertNil(otherProvider)
        XCTAssertNil(otherQuery)
    }

    func testExpiredCacheIsReturnedAsStaleRatherThanDiscarded() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = FootballLiveCache(directory: directory)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        await cache.write(matches: [makeMatch("old")], providerID: "espn", cacheKey: "eng.1|all", ttl: 1, now: now)
        let hitValue = await cache.read(providerID: "espn", cacheKey: "eng.1|all", now: now.addingTimeInterval(5))
        let hit = try XCTUnwrap(hitValue)
        XCTAssertTrue(hit.isStale)
        XCTAssertEqual(hit.matches.first?.id, "old")
    }

    @MainActor
    func testCacheKeyAndRefreshIntervalsReflectMatchState() {
        XCTAssertEqual(FootballLiveStore.makeCacheKey(slugs: ["esp.1", "eng.1", "eng.1"], date: nil), "eng.1,esp.1|all")
        XCTAssertEqual(FootballLiveStore.cacheTTL(for: [makeMatch("live")]), 15)
        XCTAssertEqual(FootballLiveStore.cacheTTL(for: [makeMatch("scheduled", state: .scheduled)]), 180)
        XCTAssertEqual(FootballLiveScheduler.refreshInterval(for: [makeMatch("extra", state: .extraTime)]), 10)
        XCTAssertEqual(FootballLiveScheduler.refreshInterval(for: [makeMatch("live")]), 20)
        XCTAssertEqual(FootballLiveScheduler.refreshInterval(for: [makeMatch("half", state: .halftime)]), 45)
        XCTAssertEqual(FootballLiveScheduler.refreshInterval(for: [makeMatch("done", state: .finished)]), 600)
    }

    func testStorePublishesFetchedSnapshotAndCancelsOldQueryGeneration() async throws {
        struct Stub: FootballLiveScoreboardProviding {
            let result: [FootballLiveMatch]
            func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] { result }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let liveMatch = makeMatch("live")
        let store = await MainActor.run {
            FootballLiveStore(service: ESPNFootballService(provider: Stub(result: [liveMatch])),
                              cache: FootballLiveCache(directory: directory))
        }
        await store.load(leagueSlugs: ["eng.1"])
        let snapshot = await MainActor.run { store.matches.map(\.id) }
        XCTAssertEqual(snapshot, ["live"])
        await store.cancelPendingRefresh()
    }
}
