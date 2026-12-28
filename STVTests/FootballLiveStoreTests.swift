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

    func testIncompleteScoreboardBatchPreservesLastKnownScoreAndClock() {
        var current = makeMatch("fixture", state: .live)
        current.homeScore = 2
        current.awayScore = 1
        current.periodNumber = 2
        current.period = .secondHalf
        current.elapsedSeconds = 2_700
        current.displayClock = "45′"
        current.rawStatus = "In Progress"

        var incoming = makeMatch("fixture", state: .live)
        incoming.homeScore = nil
        incoming.awayScore = nil
        incoming.periodNumber = nil
        incoming.period = .unknown
        incoming.elapsedSeconds = nil
        incoming.displayClock = nil
        incoming.rawStatus = nil

        let merged = current.mergingScoreboardUpdate(incoming)

        XCTAssertEqual(merged.homeScore, 2)
        XCTAssertEqual(merged.awayScore, 1)
        XCTAssertEqual(merged.periodNumber, 2)
        XCTAssertEqual(merged.period, .secondHalf)
        XCTAssertEqual(merged.elapsedSeconds, 2_700)
        XCTAssertEqual(merged.displayClock, "45′")
        XCTAssertEqual(merged.rawStatus, "In Progress")
    }

    func testUnknownSingleSnapshotCannotEraseKnownScoreboardState() {
        var current = makeMatch("fixture", state: .live)
        current.homeScore = 3
        current.awayScore = 2
        current.periodNumber = 2
        current.period = .secondHalf
        current.elapsedSeconds = 3_000
        current.displayClock = "50′"
        current.rawStatus = "In Progress"

        let snapshot = FootballLiveMatchSnapshot(
            providerEventID: "fixture",
            kickoffAt: nil,
            homeScore: nil,
            awayScore: nil,
            state: .unknown,
            periodNumber: nil,
            period: .unknown,
            elapsedSeconds: nil,
            displayClock: nil,
            venueName: nil,
            venueCity: nil,
            rawStatus: nil,
            receivedAt: Date()
        )

        let merged = current.applying(snapshot)

        XCTAssertEqual(merged.state, .live)
        XCTAssertEqual(merged.homeScore, 3)
        XCTAssertEqual(merged.awayScore, 2)
        XCTAssertEqual(merged.periodNumber, 2)
        XCTAssertEqual(merged.period, .secondHalf)
        XCTAssertEqual(merged.elapsedSeconds, 3_000)
        XCTAssertEqual(merged.displayClock, "50′")
        XCTAssertEqual(merged.rawStatus, "In Progress")
    }

    @MainActor
    func testOlderFullScoreboardCannotOverwriteNewerSingleFixtureRefresh() {
        var stale = makeMatch("fixture", state: .scheduled)
        stale.homeScore = nil
        var fresh = makeMatch("fixture", state: .live)
        fresh.homeScore = 2
        fresh.awayScore = 1

        let merged = FootballLiveStore.preservingNewerFixtureUpdates(
            [stale],
            current: [fresh],
            revisionsAtRequestStart: ["fixture": 4],
            revisionsNow: ["fixture": 5]
        )

        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.state, .live)
        XCTAssertEqual(merged.first?.homeScore, 2)
        XCTAssertEqual(merged.first?.awayScore, 1)
    }

    @MainActor
    func testNewerSingleFixtureUpdateMissingFromFullResponseIsPreserved() {
        let staleOther = makeMatch("other", state: .scheduled)
        let fresh = makeMatch("new-fixture", state: .live)

        let merged = FootballLiveStore.preservingNewerFixtureUpdates(
            [staleOther],
            current: [staleOther, fresh],
            revisionsAtRequestStart: [:],
            revisionsNow: ["new-fixture": 1]
        )

        XCTAssertEqual(Set(merged.map(\.id)), Set(["other", "new-fixture"]))
        XCTAssertEqual(merged.first(where: { $0.id == "new-fixture" })?.state, .live)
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

    @MainActor
    func testForegroundStatusReconciliationFinishesCachedFixtureBeyondFourHourWindow() async throws {
        actor Counter {
            private(set) var value = 0
            func increment() { value += 1 }
        }
        struct Stub: FootballLiveScoreboardProviding {
            let result: [FootballLiveMatch]
            let counter: Counter
            func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] {
                await counter.increment()
                return result
            }
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date()
        let today = FootballLiveStore.localQueryDate(containing: now)

        var cachedFixture = makeMatch("401879227", state: .scheduled)
        cachedFixture.providerEventID = "401879227"
        cachedFixture.leagueSlug = "eng.1"
        cachedFixture.kickoffAt = now.addingTimeInterval(-5 * 3600)
        cachedFixture.receivedAt = now.addingTimeInterval(-60)

        let initialCounter = Counter()
        let initialStore = await MainActor.run {
            FootballLiveStore(
                service: ESPNFootballService(provider: Stub(result: [cachedFixture], counter: initialCounter)),
                cache: FootballLiveCache(directory: directory)
            )
        }
        await initialStore.load(leagueSlugs: ["eng.1"], date: today)
        await initialStore.cancelPendingRefresh()

        var finishedFixture = cachedFixture
        finishedFixture.state = .finished
        finishedFixture.homeScore = 3
        finishedFixture.awayScore = 1
        finishedFixture.rawStatus = "Full Time"
        finishedFixture.receivedAt = now

        let foregroundCounter = Counter()
        let resumedStore = await MainActor.run {
            FootballLiveStore(
                service: ESPNFootballService(provider: Stub(result: [finishedFixture], counter: foregroundCounter)),
                cache: FootballLiveCache(directory: directory)
            )
        }

        // 先从 7 天赛程缓存恢复，不重新下载整份赛程。
        await resumedStore.load(leagueSlugs: ["eng.1"], date: today)
        let cachedState = await MainActor.run { resumedStore.matches.first?.state }
        XCTAssertEqual(cachedState, .scheduled)

        // 后台恢复的批量状态校准不受原有 4 小时单场纠偏窗口限制。
        await resumedStore.refreshCachedMatchStatuses(leagueSlugs: ["eng.1"], date: today)
        let snapshot = await MainActor.run { resumedStore.matches }
        XCTAssertEqual(snapshot.count, 1, "状态校准不得新增或删除赛程")
        XCTAssertEqual(snapshot.first?.state, .finished)
        XCTAssertEqual(snapshot.first?.homeScore, 3)
        XCTAssertEqual(snapshot.first?.awayScore, 1)
        XCTAssertEqual(snapshot.first?.rawStatus, "Full Time")
        XCTAssertNotNil(snapshot.first?.finishedAt)
        let foregroundRequestCount = await foregroundCounter.value
        let initialRequestCount = await initialCounter.value
        XCTAssertEqual(foregroundRequestCount, 1, "应按联赛请求一次批量 scoreboard")
        XCTAssertEqual(initialRequestCount, 1, "恢复时应复用缓存赛程，而非重新下载赛程")
        await resumedStore.cancelPendingRefresh()
    }

    @MainActor
    func testFirstVisibleActivationReconcilesTodayCachedStatus() async throws {
        actor Counter {
            private(set) var value = 0
            func increment() { value += 1 }
        }
        struct Stub: FootballLiveScoreboardProviding {
            let counter: Counter
            let result: [FootballLiveMatch]
            func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] {
                await counter.increment()
                return result
            }
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date()
        let today = FootballLiveStore.localQueryDate(containing: now)

        var cached = makeMatch("first-visible-fixture", state: .scheduled)
        cached.leagueSlug = "eng.1"
        // 开球已超过 4 小时：普通单场刷新与开球纠偏都不会再覆盖它。
        cached.kickoffAt = now.addingTimeInterval(-6 * 3600)
        cached.receivedAt = now.addingTimeInterval(-60)
        var finished = cached
        finished.state = .finished
        finished.homeScore = 2
        finished.awayScore = 0
        finished.rawStatus = "Full Time"
        finished.receivedAt = now

        let cache = FootballLiveCache(directory: directory)
        let cacheKey = FootballLiveStore.makeCacheKey(slugs: ["eng.1"], date: today)
        await cache.write(matches: [cached], providerID: "espn", cacheKey: cacheKey, ttl: 7 * 24 * 60 * 60)

        let counter = Counter()
        let store = FootballLiveStore(
            service: ESPNFootballService(provider: Stub(counter: counter, result: [finished])),
            cache: cache
        )
        let scheduler = FootballLiveScheduler(store: store)
        scheduler.configure(leagueSlugs: ["eng.1"], date: today)
        // 冷启动/首次进入赛事首页：没有经历后台→前台切换，也应立即校准当天缓存。
        scheduler.setVisible(true)

        for _ in 0..<200 {
            if store.matches.first?.state == .finished { break }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        let requestCount = await counter.value

        XCTAssertEqual(store.matches.first?.state, .finished)
        XCTAssertEqual(store.matches.first?.homeScore, 2)
        XCTAssertEqual(requestCount, 1, "首次进入赛事首页应立即触发一次批量状态校准")
        scheduler.stop()
    }

    func testCacheCleanupRemovesEntriesOlderThanRetentionWindow() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = FootballLiveCache(directory: directory)
        let savedAt = Date(timeIntervalSince1970: 1_800_000_000)
        await cache.write(matches: [makeMatch("old")], providerID: "espn", cacheKey: "eng.1|old", ttl: 60, now: savedAt)

        await cache.cleanup(now: savedAt.addingTimeInterval(8 * 24 * 60 * 60))
        let entry = await cache.read(providerID: "espn", cacheKey: "eng.1|old", now: savedAt.addingTimeInterval(8 * 24 * 60 * 60))
        XCTAssertNil(entry)
    }

    func testCacheSizeLimitEvictsOldStaleEntriesButPreservesFreshEntries() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = FootballLiveCache(directory: directory, maximumCacheBytes: 1)
        let savedAt = Date(timeIntervalSince1970: 1_800_000_000)
        await cache.write(matches: [makeMatch("stale")], providerID: "espn", cacheKey: "eng.1|stale", ttl: 1, now: savedAt)
        await cache.write(matches: [makeMatch("fresh")], providerID: "espn", cacheKey: "eng.1|fresh", ttl: 600, now: savedAt)

        await cache.cleanup(now: savedAt.addingTimeInterval(2))
        let stale = await cache.read(providerID: "espn", cacheKey: "eng.1|stale", now: savedAt.addingTimeInterval(2))
        let fresh = await cache.read(providerID: "espn", cacheKey: "eng.1|fresh", now: savedAt.addingTimeInterval(2))
        XCTAssertNil(stale)
        XCTAssertNotNil(fresh)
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
    func testMatchesAreBucketedByDeviceLocalKickoffDate() throws {
        func match(_ id: String, kickoff: String?) -> FootballLiveMatch {
            let date = kickoff.flatMap { FootballLiveDateParser.parse($0) }
            var value = makeMatch(id)
            value.kickoffAt = date
            return value
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let selectedDay = try XCTUnwrap(FootballLiveDateParser.parse("2026-11-29T00:00:00+08:00"))
        let lafc = match("lafc-stl", kickoff: "2026-11-29T01:30:00Z")
        let previousDay = match("previous", kickoff: "2026-11-28T15:00:00Z")
        let noKickoff = match("unknown-time", kickoff: nil)
        let result = FootballLiveStore.matches(onLocalDate: selectedDay, from: [lafc, previousDay, noKickoff], calendar: calendar)
        XCTAssertEqual(result.map(\.id), ["lafc-stl", "unknown-time"])
    }

    @MainActor
    func testMatchesAreBucketedByLondonLocalDateAcrossBritishSummerTime() throws {
        func match(_ id: String, kickoff: String) -> FootballLiveMatch {
            var value = makeMatch(id)
            value.kickoffAt = FootballLiveDateParser.parse(kickoff)
            return value
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let selectedDay = try XCTUnwrap(FootballLiveDateParser.parse("2026-06-01T00:00:00+01:00"))
        let justAfterLocalMidnight = match("included-before-utc-midnight", kickoff: "2026-05-31T23:30:00Z")
        let lateSameDay = match("included-late", kickoff: "2026-06-01T22:30:00Z")
        let nextLocalDay = match("excluded-next-day", kickoff: "2026-06-01T23:30:00Z")
        let result = FootballLiveStore.matches(
            onLocalDate: selectedDay,
            from: [justAfterLocalMidnight, lateSameDay, nextLocalDay],
            calendar: calendar
        )
        XCTAssertEqual(result.map(\.id), ["included-before-utc-midnight", "included-late"])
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
        XCTAssertEqual(FootballLiveScheduler.detailRefreshInterval(for: .live), 60)
        XCTAssertEqual(FootballLiveScheduler.detailRefreshInterval(for: .halftime), 120)
        XCTAssertNil(FootballLiveScheduler.detailRefreshInterval(for: .finished))
        XCTAssertNil(FootballLiveScheduler.detailRefreshInterval(for: .scheduled))
        XCTAssertTrue(FootballLiveScheduler.needsPolling([makeMatch("unknown", state: .unknown)]),
                      "未知状态需要保留轮询以便自愈")
        XCTAssertFalse(FootballLiveScheduler.needsPolling([makeMatch("done", state: .finished)]))
    }

    @MainActor
    func testOverdueScheduledMatchPollsFasterThanScheduled() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var overdue = makeMatch("overdue", state: .scheduled)
        overdue.kickoffAt = now.addingTimeInterval(-15 * 60)
        // 开球已过、接口仍停在“未开始”：按展示态以进行中的频率轮询。
        XCTAssertEqual(FootballLiveScheduler.refreshInterval(for: [overdue], now: now), 20)

        var upcoming = makeMatch("upcoming", state: .scheduled)
        upcoming.kickoffAt = now.addingTimeInterval(2 * 60 * 60)
        XCTAssertEqual(FootballLiveScheduler.refreshInterval(for: [upcoming], now: now), 180)
    }

    @MainActor
    func testPollingDelayIsCappedToNextKickoff() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func scheduledIn(_ seconds: TimeInterval) -> FootballLiveMatch {
            var value = makeMatch("scheduled", state: .scheduled)
            value.kickoffAt = now.addingTimeInterval(seconds)
            return value
        }
        // 开球还远：沿用基础间隔（未开始最长 180s），不提前拉快轮询。
        XCTAssertEqual(
            FootballLiveScheduler.delayCappedToNextKickoff(
                in: [scheduledIn(2 * 60 * 60)], baseDelay: 180, now: now
            ), 180
        )
        // 开球在 70s 后：休眠截断为开球 +10s，开球后立即纠正“未开始”卡片。
        XCTAssertEqual(
            FootballLiveScheduler.delayCappedToNextKickoff(
                in: [scheduledIn(70)], baseDelay: 180, now: now
            ), 80
        )
        // 开球就在眼前：至少再睡 10s，醒来时 ESPN 通常已给出直播状态。
        XCTAssertEqual(
            FootballLiveScheduler.delayCappedToNextKickoff(
                in: [scheduledIn(3)], baseDelay: 180, now: now
            ), 10
        )
        // 刚过开球、展示态仍未切换：在开球 +2 分钟（切换点）醒来一次（+5s 余量）。
        XCTAssertEqual(
            FootballLiveScheduler.delayCappedToNextKickoff(
                in: [scheduledIn(-10)], baseDelay: 180, now: now
            ), 115
        )
        // 已过展示态切换点：不再额外截断，沿用基础间隔。
        XCTAssertEqual(
            FootballLiveScheduler.delayCappedToNextKickoff(
                in: [scheduledIn(-5 * 60)], baseDelay: 20, now: now
            ), 20
        )
        // 基础间隔更短时取更短者；无未开球赛程时原样返回。
        XCTAssertEqual(
            FootballLiveScheduler.delayCappedToNextKickoff(
                in: [scheduledIn(70)], baseDelay: 30, now: now
            ), 30
        )
        XCTAssertEqual(
            FootballLiveScheduler.delayCappedToNextKickoff(
                in: [makeMatch("live")], baseDelay: 20, now: now
            ), 20
        )
    }

    @MainActor
    func testBackoffEscalatesOnConsecutiveFailures() {
        XCTAssertEqual(FootballLiveScheduler.backoffDelay(for: 0), 30)
        XCTAssertEqual(FootballLiveScheduler.backoffDelay(for: 1), 60)
        XCTAssertEqual(FootballLiveScheduler.backoffDelay(for: 2), 120)
        XCTAssertEqual(FootballLiveScheduler.backoffDelay(for: 3), 240)
        XCTAssertEqual(FootballLiveScheduler.backoffDelay(for: 10), 300)
        XCTAssertEqual(FootballLiveScheduler.backoffDelay(for: -1), 30)
    }

    func testPartialLeagueFailureDoesNotFailWholeScoreboard() async throws {
        struct PartialStub: FootballLiveScoreboardProviding {
            func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] {
                if leagueSlug == "esp.1" { throw URLError(.timedOut) }
                return []
            }
        }
        let service = ESPNFootballService(provider: PartialStub())
        let matches = try await service.fetchScoreboards(leagueSlugs: ["eng.1", "esp.1"])
        XCTAssertTrue(matches.isEmpty)
    }

    func testAllLeagueFailuresSurfaceError() async {
        struct FailingStub: FootballLiveScoreboardProviding {
            func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] {
                throw URLError(.timedOut)
            }
        }
        let service = ESPNFootballService(provider: FailingStub())
        do {
            _ = try await service.fetchScoreboards(leagueSlugs: ["eng.1", "esp.1"])
            XCTFail("所有联赛失败时应向上抛出错误")
        } catch {
            // Expected.
        }
    }

    @MainActor
    func testFinishObservationTimeStartsAtFirstConfirmedFinishedSnapshot() {
        let firstSeen = Date(timeIntervalSince1970: 1_800_000_000)
        var live = makeMatch("m1", state: .live)
        live.receivedAt = firstSeen.addingTimeInterval(-600)
        var finished = makeMatch("m1", state: .finished)
        finished.receivedAt = firstSeen

        let merged = FootballLiveStore.recordingFinishObservation([finished], previous: [live])
        XCTAssertEqual(merged.first?.finishedAt, firstSeen)

        var refreshed = makeMatch("m1", state: .finished)
        refreshed.receivedAt = firstSeen.addingTimeInterval(600)
        let mergedAgain = FootballLiveStore.recordingFinishObservation([refreshed], previous: merged)
        XCTAssertEqual(mergedAgain.first?.finishedAt, firstSeen)

        var resumed = makeMatch("m1", state: .live)
        resumed.receivedAt = firstSeen.addingTimeInterval(1200)
        let mergedBack = FootballLiveStore.recordingFinishObservation([resumed], previous: mergedAgain)
        XCTAssertNil(mergedBack.first?.finishedAt)

        // 切换日期/赛事会清空当前快照，但已知完场时间应继续沿用。
        var afterQueryChange = makeMatch("m1", state: .finished)
        afterQueryChange.receivedAt = firstSeen.addingTimeInterval(1800)
        let mergedAcrossQueries = FootballLiveStore.recordingFinishObservation(
            [afterQueryChange],
            previous: [],
            known: ["m1": firstSeen]
        )
        XCTAssertEqual(mergedAcrossQueries.first?.finishedAt, firstSeen)
    }

    @MainActor
    func testColdLoadedHistoricalFinishedFixtureUsesKickoffEstimateNotReceivedAt() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var historical = makeMatch("historic", state: .finished)
        historical.kickoffAt = now.addingTimeInterval(-6 * 60 * 60)
        historical.receivedAt = now

        let merged = FootballLiveStore.recordingFinishObservation(
            [historical],
            previous: []
        )
        XCTAssertEqual(
            merged.first?.finishedAt,
            now.addingTimeInterval(-3 * 60 * 60),
            "首次载入历史完赛赛事时，不能把本次拉取时间当作完场时间"
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: merged[0], now: now),
            .postMatchExpired,
            "真实完场已超过宽限期时必须进入回放查询"
        )
    }

    @MainActor
    func testLegacyFinishedSnapshotWithoutFinishedAtDoesNotReuseReceivedAt() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var cached = makeMatch("historic-legacy", state: .finished)
        cached.kickoffAt = now.addingTimeInterval(-6 * 60 * 60)
        cached.receivedAt = now.addingTimeInterval(-60)
        cached.finishedAt = nil

        var refreshed = cached
        refreshed.receivedAt = now
        let merged = FootballLiveStore.recordingFinishObservation(
            [refreshed],
            previous: [cached]
        )

        XCTAssertEqual(merged.first?.finishedAt, now.addingTimeInterval(-3 * 60 * 60))
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: merged[0], now: now),
            .postMatchExpired
        )
    }

    @MainActor
    func testColdLoadedFinishedFixtureWithoutKickoffDoesNotReceiveFreshGrace() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var historical = makeMatch("historic-no-kickoff", state: .finished)
        historical.kickoffAt = nil
        historical.receivedAt = now

        let merged = FootballLiveStore.recordingFinishObservation(
            [historical],
            previous: []
        )
        XCTAssertEqual(merged.first?.finishedAt, .distantPast)
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: merged[0], now: now),
            .postMatchExpired
        )
    }

    func testHistoricalCachedScheduledFixtureIsReconciledOnceWithoutReloadingSchedule() async throws {
        actor Counter {
            private(set) var value = 0
            func increment() { value += 1 }
        }
        struct Stub: FootballLiveScoreboardProviding {
            let counter: Counter
            let updated: FootballLiveMatch
            func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] {
                await counter.increment()
                return [updated]
            }
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let historicalDate = await MainActor.run {
            FootballLiveStore.localQueryDate(containing: Date().addingTimeInterval(-2 * 24 * 60 * 60))
        }
        let cached = makeMatch("historical-fixture", state: .scheduled)
        var updated = makeMatch("historical-fixture", state: .finished)
        updated.homeScore = 3
        updated.awayScore = 1
        updated.rawStatus = "Full Time"
        let counter = Counter()
        let cache = FootballLiveCache(directory: directory)
        let cacheKey = await MainActor.run {
            FootballLiveStore.makeCacheKey(slugs: ["eng.1"], date: historicalDate)
        }
        await cache.write(matches: [cached], providerID: "espn", cacheKey: cacheKey, ttl: 7 * 24 * 60 * 60)

        let store = await MainActor.run {
            FootballLiveStore(service: ESPNFootballService(provider: Stub(counter: counter, updated: updated)), cache: cache)
        }
        // Historical cache hit must be shown without downloading the full schedule.
        await store.load(leagueSlugs: ["eng.1"], date: historicalDate)
        let cachedState = await MainActor.run { store.matches.first?.state }
        XCTAssertEqual(cachedState, .scheduled)

        let first = await store.refreshHistoricalCachedStatusesIfNeeded(leagueSlugs: ["eng.1"], date: historicalDate)
        let second = await store.refreshHistoricalCachedStatusesIfNeeded(leagueSlugs: ["eng.1"], date: historicalDate)
        let snapshot = await MainActor.run { store.matches }
        let requestCount = await counter.value

        XCTAssertTrue(first)
        XCTAssertTrue(second)
        XCTAssertEqual(requestCount, 1, "成功校准后冷却期内不得重复请求")
        XCTAssertEqual(snapshot.count, 1, "历史校准不得增删赛程")
        XCTAssertEqual(snapshot.first?.state, .finished)
        XCTAssertEqual(snapshot.first?.homeScore, 3)
        XCTAssertEqual(snapshot.first?.awayScore, 1)
        await store.cancelPendingRefresh()
    }

    func testHistoricalPartialScoreboardResponseRemainsRetryable() async throws {
        actor Counter {
            private(set) var value = 0
            func increment() { value += 1 }
        }
        struct Stub: FootballLiveScoreboardProviding {
            let counter: Counter
            let returnedMatch: FootballLiveMatch
            func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] {
                await counter.increment()
                return [returnedMatch]
            }
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let historicalDate = await MainActor.run {
            FootballLiveStore.localQueryDate(containing: Date().addingTimeInterval(-2 * 24 * 60 * 60))
        }
        let cachedA = makeMatch("historical-matched-fixture", state: .scheduled)
        let cachedB = makeMatch("historical-missing-fixture", state: .scheduled)
        var returned = makeMatch("historical-matched-fixture", state: .finished)
        returned.homeScore = 2
        returned.awayScore = 1
        let cache = FootballLiveCache(directory: directory)
        let cacheKey = await MainActor.run {
            FootballLiveStore.makeCacheKey(slugs: ["eng.1"], date: historicalDate)
        }
        await cache.write(matches: [cachedA, cachedB], providerID: "espn", cacheKey: cacheKey, ttl: 7 * 24 * 60 * 60)

        let counter = Counter()
        let store = await MainActor.run {
            FootballLiveStore(
                service: ESPNFootballService(provider: Stub(counter: counter, returnedMatch: returned)),
                cache: cache
            )
        }
        await store.load(leagueSlugs: ["eng.1"], date: historicalDate)

        let first = await store.refreshHistoricalCachedStatusesIfNeeded(leagueSlugs: ["eng.1"], date: historicalDate)
        let second = await store.refreshHistoricalCachedStatusesIfNeeded(leagueSlugs: ["eng.1"], date: historicalDate)
        let snapshot = await MainActor.run { store.matches }
        let requestCount = await counter.value

        XCTAssertFalse(first, "只返回部分待校准赛事时不能记为成功")
        XCTAssertFalse(second, "部分响应不得触发 15 分钟成功冷却")
        let staleAfterPartial = await MainActor.run { store.isStale }
        XCTAssertTrue(staleAfterPartial, "部分响应后缓存仍应标记为 stale")
        XCTAssertEqual(requestCount, 2, "下一次进入时应允许重试")
        XCTAssertEqual(snapshot.count, 2, "校准不得增删缓存赛程")
        XCTAssertEqual(snapshot.first(where: { $0.id == cachedA.id })?.state, .finished,
                       "已匹配赛事可以更新")
        XCTAssertEqual(snapshot.first(where: { $0.id == cachedB.id })?.state, .scheduled,
                       "未匹配赛事应保留原状态")
        await store.cancelPendingRefresh()
    }

    func testHistoricalStatusRequestFailureCanRetryAndClearStaleState() async throws {
        actor RetryProvider: FootballLiveScoreboardProviding {
            private(set) var requestCount = 0
            let updated: FootballLiveMatch

            init(updated: FootballLiveMatch) { self.updated = updated }

            func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] {
                requestCount += 1
                if requestCount == 1 {
                    throw NSError(domain: "HistoricalStatusTest", code: -1)
                }
                return [updated]
            }
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let historicalDate = await MainActor.run {
            FootballLiveStore.localQueryDate(containing: Date().addingTimeInterval(-2 * 24 * 60 * 60))
        }
        let cached = makeMatch("retry-fixture", state: .scheduled)
        var updated = makeMatch("retry-fixture", state: .finished)
        updated.homeScore = 2
        updated.awayScore = 0
        let cache = FootballLiveCache(directory: directory)
        let cacheKey = await MainActor.run {
            FootballLiveStore.makeCacheKey(slugs: ["eng.1"], date: historicalDate)
        }
        await cache.write(matches: [cached], providerID: "espn", cacheKey: cacheKey, ttl: 7 * 24 * 60 * 60)

        let provider = RetryProvider(updated: updated)
        let store = await MainActor.run {
            FootballLiveStore(service: ESPNFootballService(provider: provider), cache: cache)
        }
        await store.load(leagueSlugs: ["eng.1"], date: historicalDate)

        let first = await store.refreshHistoricalCachedStatusesIfNeeded(leagueSlugs: ["eng.1"], date: historicalDate)
        let staleAfterFailure = await MainActor.run { store.isStale }
        let second = await store.refreshHistoricalCachedStatusesIfNeeded(leagueSlugs: ["eng.1"], date: historicalDate)
        let finalState = await MainActor.run { (store.matches.first?.state, store.isStale) }
        let requestCount = await provider.requestCount

        XCTAssertFalse(first, "网络失败不能记录成功冷却")
        XCTAssertTrue(staleAfterFailure, "网络失败后缓存应保持 stale")
        XCTAssertTrue(second, "下一次调用应能重试并成功")
        XCTAssertEqual(requestCount, 2)
        XCTAssertEqual(finalState.0, .finished)
        XCTAssertFalse(finalState.1, "完整校准成功后应清除 stale")
        await store.cancelPendingRefresh()
    }

    func testHistoricalStatusResponseIsDiscardedAfterDateSwitch() async throws {
        actor ControlledProvider: FootballLiveScoreboardProviding {
            private var pending: CheckedContinuation<[FootballLiveMatch], Error>?
            private var startedWaiters: [CheckedContinuation<Void, Never>] = []

            func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] {
                try await withCheckedThrowingContinuation { continuation in
                    pending = continuation
                    let waiters = startedWaiters
                    startedWaiters.removeAll()
                    waiters.forEach { $0.resume() }
                }
            }

            func waitForRequestToStart() async {
                if pending != nil { return }
                await withCheckedContinuation { startedWaiters.append($0) }
            }

            func release(with matches: [FootballLiveMatch]) {
                pending?.resume(returning: matches)
                pending = nil
            }
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let historicalDateA = await MainActor.run {
            FootballLiveStore.localQueryDate(containing: Date().addingTimeInterval(-2 * 24 * 60 * 60))
        }
        let historicalDateB = await MainActor.run {
            FootballLiveStore.localQueryDate(containing: Date().addingTimeInterval(-3 * 24 * 60 * 60))
        }
        let cachedA = makeMatch("date-a-fixture", state: .scheduled)
        let cachedB = makeMatch("date-b-fixture", state: .scheduled)
        let cache = FootballLiveCache(directory: directory)
        let keyA = await MainActor.run {
            FootballLiveStore.makeCacheKey(slugs: ["eng.1"], date: historicalDateA)
        }
        let keyB = await MainActor.run {
            FootballLiveStore.makeCacheKey(slugs: ["eng.1"], date: historicalDateB)
        }
        await cache.write(matches: [cachedA], providerID: "espn", cacheKey: keyA, ttl: 7 * 24 * 60 * 60)
        await cache.write(matches: [cachedB], providerID: "espn", cacheKey: keyB, ttl: 7 * 24 * 60 * 60)

        let provider = ControlledProvider()
        let store = await MainActor.run {
            FootballLiveStore(service: ESPNFootballService(provider: provider), cache: cache)
        }
        await store.load(leagueSlugs: ["eng.1"], date: historicalDateA)
        let oldRequest = Task {
            await store.refreshHistoricalCachedStatusesIfNeeded(leagueSlugs: ["eng.1"], date: historicalDateA)
        }
        await provider.waitForRequestToStart()

        // Switching dates changes the active query revision even if the old request is still in flight.
        await store.load(leagueSlugs: ["eng.1"], date: historicalDateB)
        await provider.release(with: [makeMatch("date-a-fixture", state: .finished)])
        let oldResult = await oldRequest.value
        let activeSnapshot = await MainActor.run { store.matches.map(\.id) }

        XCTAssertFalse(oldResult, "旧日期响应应被丢弃")
        XCTAssertEqual(activeSnapshot, [cachedB.id], "旧日期响应不得污染新日期缓存")
        await store.cancelPendingRefresh()
    }

    func testHistoricalFinishedFixturesWithCompleteScoresSkipStatusRequest() async throws {
        actor Counter {
            private(set) var value = 0
            func increment() { value += 1 }
        }
        struct Stub: FootballLiveScoreboardProviding {
            let counter: Counter
            func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] {
                await counter.increment()
                return []
            }
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let historicalDate = await MainActor.run {
            FootballLiveStore.localQueryDate(containing: Date().addingTimeInterval(-2 * 24 * 60 * 60))
        }
        var cached = makeMatch("finished-fixture", state: .finished)
        cached.homeScore = 2
        cached.awayScore = 0
        let cache = FootballLiveCache(directory: directory)
        let cacheKey = await MainActor.run {
            FootballLiveStore.makeCacheKey(slugs: ["eng.1"], date: historicalDate)
        }
        await cache.write(matches: [cached], providerID: "espn", cacheKey: cacheKey, ttl: 7 * 24 * 60 * 60)

        let counter = Counter()
        let store = await MainActor.run {
            FootballLiveStore(service: ESPNFootballService(provider: Stub(counter: counter)), cache: cache)
        }
        await store.load(leagueSlugs: ["eng.1"], date: historicalDate)
        let reconciled = await store.refreshHistoricalCachedStatusesIfNeeded(leagueSlugs: ["eng.1"], date: historicalDate)
        let requestCount = await counter.value

        XCTAssertTrue(reconciled)
        XCTAssertEqual(requestCount, 0, "完赛且比分完整的历史赛事不应发起请求")
        await store.cancelPendingRefresh()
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

    func testSingleMatchRefreshIsDiscardedAfterActiveLeagueChanges() async throws {
        actor ControlledProvider: FootballLiveScoreboardProviding, FootballLiveMatchSnapshotProviding {
            let initial: FootballLiveMatch
            let replacement: FootballLiveMatch
            private var pending: CheckedContinuation<FootballLiveMatchSnapshot, Error>?
            private var startedWaiters: [CheckedContinuation<Void, Never>] = []

            init(initial: FootballLiveMatch, replacement: FootballLiveMatch) {
                self.initial = initial
                self.replacement = replacement
            }

            func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] {
                leagueSlug == "esp.1" ? [replacement] : [initial]
            }

            func fetchMatchSnapshot(leagueSlug: String, eventID: String) async throws -> FootballLiveMatchSnapshot {
                try await withCheckedThrowingContinuation { continuation in
                    pending = continuation
                    let waiters = startedWaiters
                    startedWaiters.removeAll()
                    waiters.forEach { $0.resume() }
                }
            }

            func waitForRefreshToStart() async {
                if pending != nil { return }
                await withCheckedContinuation { startedWaiters.append($0) }
            }

            func releaseStaleResponse() {
                pending?.resume(returning: Self.snapshot(from: initial))
                pending = nil
            }

            private static func snapshot(from match: FootballLiveMatch) -> FootballLiveMatchSnapshot {
                FootballLiveMatchSnapshot(
                    providerEventID: match.providerEventID,
                    kickoffAt: match.kickoffAt,
                    homeScore: match.homeScore,
                    awayScore: match.awayScore,
                    state: match.state,
                    periodNumber: match.periodNumber,
                    period: match.period,
                    elapsedSeconds: match.elapsedSeconds,
                    displayClock: match.displayClock,
                    venueName: match.venueName,
                    venueCity: match.venueCity,
                    rawStatus: match.rawStatus,
                    receivedAt: match.receivedAt.addingTimeInterval(1)
                )
            }
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var initial = makeMatch("english-match")
        initial.providerEventID = "401879227"
        var replacement = makeMatch("spanish-match")
        replacement.providerEventID = "401879228"
        let provider = ControlledProvider(initial: initial, replacement: replacement)
        let store = await MainActor.run {
            FootballLiveStore(
                service: ESPNFootballService(provider: provider),
                cache: FootballLiveCache(directory: directory)
            )
        }

        await store.load(leagueSlugs: ["eng.1"])
        let refresh = Task {
            await store.refreshMatch(leagueSlug: "eng.1", eventID: "401879227", force: true)
        }
        await provider.waitForRefreshToStart()

        await store.load(leagueSlugs: ["esp.1"])
        await provider.releaseStaleResponse()
        await refresh.value

        let snapshot = await MainActor.run { store.matches.map(\.id) }
        XCTAssertEqual(snapshot, ["spanish-match"],
                       "旧联赛的播放器刷新不得写入新联赛的活动快照")
        await store.cancelPendingRefresh()
    }

    func testDetailCacheRoundTripsAndUsesIndependentNamespace() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = FootballLiveCache(directory: directory)
        let detail = FootballLiveMatchDetail(
            id: "espn:123", providerID: "espn", providerEventID: "123",
            summary: nil, venueName: "Ground", attendance: nil,
            teamStatistics: [], players: [], events: [], receivedAt: Date(timeIntervalSince1970: 100)
        )
        await cache.writeDetail(detail, ttl: 60, now: Date(timeIntervalSince1970: 100))
        let entryValue = await cache.readDetail(providerID: "espn", eventID: "123", now: Date(timeIntervalSince1970: 120))
        let entry = try XCTUnwrap(entryValue)
        XCTAssertEqual(entry.detail.id, "espn:123")
        XCTAssertFalse(entry.isStale)
        let missing = await cache.readDetail(providerID: "other", eventID: "123", now: Date(timeIntervalSince1970: 120))
        XCTAssertNil(missing)
    }

    func testExpiredInMemoryDetailDoesNotSuppressRefresh() async throws {
        actor Counter {
            private(set) var value = 0
            func increment() { value += 1 }
        }
        struct Stub: FootballLiveScoreboardProviding, FootballLiveMatchDetailProviding {
            let counter: Counter
            func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] { [] }
            func fetchMatchDetail(leagueSlug: String, eventID: String) async throws -> FootballLiveMatchDetailPayload {
                await counter.increment()
                return FootballLiveMatchDetailPayload(
                    detail: FootballLiveMatchDetail(
                        id: "espn:\(eventID)", providerID: "espn", providerEventID: eventID,
                        summary: nil, venueName: nil, attendance: nil,
                        teamStatistics: [], players: [], events: [],
                        receivedAt: Date(timeIntervalSinceNow: -901)
                    ),
                    snapshot: nil
                )
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let counter = Counter()
        let store = await MainActor.run {
            FootballLiveStore(
                service: ESPNFootballService(provider: Stub(counter: counter)),
                cache: FootballLiveCache(directory: directory)
            )
        }
        await store.loadDetail(leagueSlug: "eng.1", eventID: "123456")
        await store.loadDetail(leagueSlug: "eng.1", eventID: "123456")
        let requestCount = await counter.value
        XCTAssertEqual(requestCount, 2)
    }

    func testConcurrentDetailLoadsForSameEventShareOneRequest() async throws {
        actor Counter {
            private(set) var value = 0
            func increment() { value += 1 }
        }
        struct Stub: FootballLiveScoreboardProviding, FootballLiveMatchDetailProviding {
            let counter = Counter()
            func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] { [] }
            func fetchMatchDetail(leagueSlug: String, eventID: String) async throws -> FootballLiveMatchDetailPayload {
                await counter.increment()
                try await Task.sleep(nanoseconds: 30_000_000)
                return FootballLiveMatchDetailPayload(
                    detail: FootballLiveMatchDetail(
                        id: "espn:\(eventID)", providerID: "espn", providerEventID: eventID,
                        summary: nil, venueName: nil, attendance: nil,
                        teamStatistics: [], players: [], events: [], receivedAt: Date()
                    ),
                    snapshot: nil
                )
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stub = Stub()
        let store = await MainActor.run {
            FootballLiveStore(service: ESPNFootballService(provider: stub), cache: FootballLiveCache(directory: directory))
        }
        async let first: Void = store.loadDetail(leagueSlug: "eng.1", eventID: "123")
        async let second: Void = store.loadDetail(leagueSlug: "eng.1", eventID: "123")
        _ = await (first, second)
        let requestCount = await stub.counter.value
        XCTAssertEqual(requestCount, 1)
        let detailID = await MainActor.run { store.matchDetails["123"]?.id }
        XCTAssertEqual(detailID, "espn:123")
    }
    func testEmptyLeagueSelectionClearsPreviousMatchSnapshot() async throws {
        struct Stub: FootballLiveScoreboardProviding {
            let result: [FootballLiveMatch]
            func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] { result }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = await MainActor.run {
            FootballLiveStore(
                service: ESPNFootballService(provider: Stub(result: [makeMatch("previous")])),
                cache: FootballLiveCache(directory: directory)
            )
        }
        await store.load(leagueSlugs: ["eng.1"])
        let initialIDs = await MainActor.run { store.matches.map(\.id) }
        XCTAssertEqual(initialIDs, ["previous"])

        await store.load(leagueSlugs: [])
        let snapshot = await MainActor.run { (store.matches, store.isLoading, store.lastReceivedAt) }
        XCTAssertTrue(snapshot.0.isEmpty)
        XCTAssertFalse(snapshot.1)
        XCTAssertNil(snapshot.2)
    }
}


final class FootballLivePluginSeriesBridgeTests: XCTestCase {
    private func makeMatch(
        providerID: String = "espn",
        eventID: String = "401234567",
        leagueSlug: String? = "eng.1",
        state: FootballLiveMatchState = .live,
        kickoff: String = "2026-11-29T17:30:00Z"
    ) -> FootballLiveMatch {
        let date = ISO8601DateFormatter().date(from: kickoff)
        return FootballLiveMatch(
            id: "espn:\(eventID)", providerID: providerID, providerEventID: eventID,
            leagueSlug: leagueSlug,
            competition: FootballLiveCompetition(id: "eng.1", name: "Premier League", abbreviation: "EPL", logoURL: nil, seasonYear: 2026),
            kickoffAt: date,
            homeTeam: FootballLiveTeam(id: "home", name: "Home FC", shortName: "Home", abbreviation: "HOM", logoURL: nil),
            awayTeam: FootballLiveTeam(id: "away", name: "Away FC", shortName: "Away", abbreviation: "AWA", logoURL: nil),
            homeScore: 2, awayScore: 1, state: state, periodNumber: 2, period: .secondHalf,
            elapsedSeconds: 1_380, displayClock: "23′", events: [], homeStatistics: [], awayStatistics: [],
            venueName: nil, venueCity: nil, rawStatus: nil, sourceUpdatedAt: nil, receivedAt: Date()
        )
    }

    func testBuildsPluginSeriesWithProviderQualifiedESPNIdentity() throws {
        let series = try XCTUnwrap(FootballLivePluginBridge.makeSeries(for: makeMatch()))
        XCTAssertEqual(series.source.pluginID, "com.eric.idj.footballlive")
        XCTAssertEqual(series.seriesId, "api:eng.1:401234567")
        XCTAssertEqual(series.liveMatch?.status, "live")
        XCTAssertEqual(series.liveMatch?.homeScore, 2)
        XCTAssertEqual(series.liveMatch?.awayScore, 1)
        XCTAssertEqual(series.liveMatch?.matchDate, "2026-11-30")
        XCTAssertEqual(series.liveMatch?.kickoff, "01:30")
    }

    func testMapsFinishedAndScheduledStatesWithoutOverwritingESPNData() throws {
        let finished = try XCTUnwrap(FootballLivePluginBridge.makeSeries(for: makeMatch(state: .finished)))
        XCTAssertEqual(finished.liveMatch?.status, "finished")
        let scheduled = try XCTUnwrap(FootballLivePluginBridge.makeSeries(for: makeMatch(state: .scheduled)))
        XCTAssertEqual(scheduled.liveMatch?.status, "scheduled")
        XCTAssertNil(scheduled.liveMatch?.homeScore)
        XCTAssertNil(scheduled.liveMatch?.awayScore)
    }

    func testRejectsNonESPNOrMalformedMatchIdentity() {
        XCTAssertNil(FootballLivePluginBridge.makeSeries(for: makeMatch(providerID: "other")))
        XCTAssertNil(FootballLivePluginBridge.makeSeries(for: makeMatch(eventID: "bad/id")))
        XCTAssertNil(FootballLivePluginBridge.makeSeries(for: makeMatch(leagueSlug: nil)))
    }
    
    func testPenaltyShootoutScoreCountsOnlyExplicitShootoutOutcomes() {
        let events = [
            FootballLiveEvent(
                id: "home-1", kind: .penalty, description: "Penalty scored",
                elapsedSeconds: nil, displayClock: nil, teamID: "home", playerNames: ["Home Player"],
                isPenalty: true, isOwnGoal: false, periodNumber: 5,
                isShootoutAttempt: true, shootoutScored: true, shootoutRound: 1
            ),
            FootballLiveEvent(
                id: "away-1", kind: .penalty, description: "Penalty saved",
                elapsedSeconds: nil, displayClock: nil, teamID: "away", playerNames: ["Away Player"],
                isPenalty: true, isOwnGoal: false, periodNumber: 5,
                isShootoutAttempt: true, shootoutScored: false, shootoutRound: 1
            ),
            FootballLiveEvent(
                id: "home-regular", kind: .penalty, description: "Penalty scored in extra time",
                elapsedSeconds: 6_300, displayClock: "105′", teamID: "home", playerNames: ["Home Player"],
                isPenalty: true, isOwnGoal: false, periodNumber: 3,
                isShootoutAttempt: false, shootoutScored: nil
            )
        ]

        let score = FootballLiveShootoutScore.make(
            events: events,
            homeTeamID: "home",
            awayTeamID: "away"
        )

        XCTAssertEqual(score?.home, 1)
        XCTAssertEqual(score?.away, 0)
        XCTAssertEqual(score?.displayText, "1:0")
    }

    func testPenaltyShootoutScoreIsHiddenWhenOutcomeIsUnknown() {
        let events = [
            FootballLiveEvent(
                id: "home-1", kind: .penalty, description: "Penalty",
                elapsedSeconds: nil, displayClock: nil, teamID: "home", playerNames: [],
                isPenalty: true, isOwnGoal: false, periodNumber: 5,
                isShootoutAttempt: true, shootoutScored: nil, shootoutRound: 1
            )
        ]

        XCTAssertNil(FootballLiveShootoutScore.make(
            events: events,
            homeTeamID: "home",
            awayTeamID: "away"
        ))
    }

    func testScoreboardMapperRecognizesShootoutPenaltyFromPeriodAndText() {
        let scored = ESPNFootballScoreboardDTO.Detail(
            type: .init(text: "Penalty"),
            clock: nil,
            team: .init(id: "home"),
            redCard: nil,
            yellowCard: nil,
            penaltyKick: nil,
            ownGoal: nil,
            scoringPlay: true,
            athletesInvolved: nil,
            period: .init(number: 5, displayValue: "Penalty Shootout")
        )
        let missed = ESPNFootballScoreboardDTO.Detail(
            type: .init(text: "Penalty missed"),
            clock: nil,
            team: .init(id: "away"),
            redCard: nil,
            yellowCard: nil,
            penaltyKick: nil,
            ownGoal: nil,
            scoringPlay: false,
            athletesInvolved: nil,
            period: .init(number: 5, displayValue: "Penalty Shootout")
        )

        let homeEvent = ESPNFootballMapper.mapEvent(scored, fallbackID: "home-penalty")
        let awayEvent = ESPNFootballMapper.mapEvent(missed, fallbackID: "away-penalty")

        XCTAssertEqual(homeEvent.kind, .penalty)
        XCTAssertTrue(homeEvent.isShootoutAttempt)
        XCTAssertEqual(homeEvent.shootoutScored, true)
        XCTAssertEqual(awayEvent.kind, .penalty)
        XCTAssertTrue(awayEvent.isShootoutAttempt)
        XCTAssertEqual(awayEvent.shootoutScored, false)
    }
}

extension FootballLiveStoreTests {
    func testLegacyScoreboardCacheWithPersistedFinishTimestampIsRejected() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let cache = FootballLiveCache(directory: directory)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var finished = makeMatch("legacy-finished", state: .finished)
        finished.kickoffAt = now.addingTimeInterval(-6 * 60 * 60)
        finished.finishedAt = now.addingTimeInterval(-30 * 60)

        let key = "eng.1|20261228"
        await cache.write(
            matches: [finished],
            providerID: "espn",
            cacheKey: key,
            ttl: 7 * 24 * 60 * 60,
            now: now
        )

        let files = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )
        let cacheFile = try XCTUnwrap(files.first)
        let data = try Data(contentsOf: cacheFile)
        var snapshot = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        snapshot["schemaVersion"] = 2
        let legacyData = try JSONSerialization.data(withJSONObject: snapshot)
        try legacyData.write(to: cacheFile, options: .atomic)

        let entry = await cache.read(
            providerID: "espn",
            cacheKey: key,
            now: now.addingTimeInterval(60)
        )
        XCTAssertNil(
            entry,
            "旧版缓存中的 finishedAt 来源不可追溯，必须丢弃，不能继续延长完场宽限期"
        )

        let latest = await cache.readLatestScoreboard(
            providerID: "espn",
            dateLabel: "20261228",
            now: now.addingTimeInterval(60)
        )
        XCTAssertNil(
            latest,
            "跨联赛查询键的历史缓存回退也必须拒绝旧 schema"
        )
    }
}
