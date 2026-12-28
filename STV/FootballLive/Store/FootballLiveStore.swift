import Combine
import Foundation

@MainActor
final class FootballLiveStore: ObservableObject {
    /// Shared ESPN snapshot for match center, detail and live playback.
    static let shared = FootballLiveStore(service: FootballLiveStore.makeSharedService())

    private static func makeSharedService() -> ESPNFootballService {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-football-ui-test-fixture") {
            return ESPNFootballService(provider: FootballLiveUITestFixtureProvider())
        }
#endif
        return ESPNFootballService()
    }

#if DEBUG
    /// Deterministic scoreboard data for UI tests; never used in normal app launches.
    private struct FootballLiveUITestFixtureProvider: FootballLiveScoreboardProviding {
        func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch] {
            guard leagueSlug == "eng.1" else { return [] }
            let now = Date()
            return (0..<8).map { index in
                let eventID = String(401879227 + index)
                return FootballLiveMatch(
                    id: "espn:\(eventID)", providerID: "espn", providerEventID: eventID,
                    leagueSlug: "eng.1",
                    competition: FootballLiveCompetition(
                        id: "eng.1", name: "Premier League", abbreviation: "EPL",
                        logoURL: nil, seasonYear: Calendar.current.component(.year, from: now)
                    ),
                    kickoffAt: now.addingTimeInterval(Double(index * 90)),
                    homeTeam: FootballLiveTeam(
                        id: "fixture-home-\(index)", name: "Northbridge FC \(index + 1)",
                        shortName: "Northbridge", abbreviation: "NBR", logoURL: nil
                    ),
                    awayTeam: FootballLiveTeam(
                        id: "fixture-away-\(index)", name: "Riverside United \(index + 1)",
                        shortName: "Riverside", abbreviation: "RSU", logoURL: nil
                    ),
                    homeScore: 1, awayScore: 0, state: .live,
                    periodNumber: 2, period: .secondHalf, elapsedSeconds: 2_700,
                    displayClock: "45′", events: [], homeStatistics: [], awayStatistics: [],
                    venueName: "Test Stadium", venueCity: "London", rawStatus: "In Progress",
                    sourceUpdatedAt: now, receivedAt: now
                )
            }
        }
    }
#endif

    @Published private(set) var matches: [FootballLiveMatch] = []
    @Published private(set) var matchDetails: [String: FootballLiveMatchDetail] = [:]
    @Published private(set) var detailLoadingIDs: Set<String> = []
    @Published private(set) var detailErrors: [String: String] = [:]
    @Published private(set) var isLoading = false
    /// 用户主动触发的加载（下拉刷新/失败重试/点击图标）：仅此期间首页足球图标旋转，
    /// 后台轮询不点亮图标，避免“没在加载也一直转”的感知。
    /// 以计数支撑：多次用户刷新重叠时，最后一个结束才熄灭，避免先返回的一次提前清零。
    @Published private(set) var isUserLoading = false
    private var userLoadingCount = 0
    @Published private(set) var lastError: String?
    @Published private(set) var lastReceivedAt: Date?
    @Published private(set) var isStale = false

    private let service: ESPNFootballService
    private let cache: FootballLiveCache
    private let providerID = ESPNFootballProvider.providerID
    private var generation: UInt64 = 0
    /// Per-fixture revisions prevent an older full-scoreboard response from overwriting
    /// a newer single-fixture refresh that completed while the full request was in flight.
    private var matchUpdateRevisions: [String: UInt64] = [:]
    private var refreshTask: Task<Void, Never>?
    private var detailTasks: [String: Task<Void, Never>] = [:]
    private var detailTaskTokens: [String: UUID] = [:]
    /// 同一场比赛的并发刷新合并成一个请求，避免下拉刷新与定时刷新重复请求。
    private var matchRefreshTasks: [String: Task<Void, Never>] = [:]
    /// Pull-to-refresh invalidates every in-flight single-fixture response started
    /// before the authoritative batch request.
    private var matchRefreshEpoch: UInt64 = 0
    /// While an authoritative pull batch is running, background single-fixture writes
    /// are suppressed so they cannot beat the full-day response.
    private var isAuthoritativeRefreshInProgress = false
    /// Prevent duplicate status-only scoreboard requests for the same active date/league query.
    private var statusRefreshInProgressKeys: Set<String> = []
    /// 每场直播比赛最近一次单场刷新时间，避免 20 秒调度周期内重复请求同一场。
    private var lastLiveSnapshotAttemptAt: [String: Date] = [:]
    private var activeCacheKey: String?
    private var activeCacheDate: Date?
    /// Changes whenever the selected query changes, including A→B→A transitions.
    /// Prevents an old status-only response from being accepted after switching back to the same cache key.
    private var activeQueryRevision: UInt64 = 0
    /// Timestamp of the last successful full-league scoreboard, distinct from single-match updates.
    private var lastBatchScoreboardAt: Date?
    /// 跨查询、跨日期保留每场比赛首次确认完场的时间，避免切换赛事/日期后重新计时。
    private var finishObservations: [String: Date] = [:]

    /// 首页按日期保留的内存快照：切换回已请求过的日期时直接展示，避免重复请求。
    private struct MemorySnapshot {
        var matches: [FootballLiveMatch]
        var savedAt: Date
    }
    private var memorySnapshots: [String: MemorySnapshot] = [:]
    /// 当天静态赛程内存快照的有效期，与动态比分/状态的单场刷新相互独立。
    private static let memorySnapshotFreshness: TimeInterval = 7 * 24 * 60 * 60

    init(service: ESPNFootballService = ESPNFootballService(), cache: FootballLiveCache = FootballLiveCache()) {
        self.service = service
        self.cache = cache
    }

    func load(leagueSlugs: [String], date: Date? = nil, forceRefresh: Bool = false, userInitiated: Bool = false) async {
        // A background scheduler pass must not cancel the authoritative pull batch.
        guard !isAuthoritativeRefreshInProgress || userInitiated else { return }
        generation &+= 1
        let requestGeneration = generation
        let matchRevisionsAtRequestStart = matchUpdateRevisions
        refreshTask?.cancel()
        refreshTask = nil
        // 用户主动加载的可见窗口：按计数进出，重叠调用时最后一个结束才熄灭；
        // defer 保证任何早退路径都会归还计数。
        if userInitiated {
            userLoadingCount += 1
            if !isUserLoading { isUserLoading = true }
        }
        defer {
            if userInitiated {
                userLoadingCount = max(0, userLoadingCount - 1)
                if userLoadingCount == 0, isUserLoading { isUserLoading = false }
            }
        }
        var seenSlugs = Set<String>()
        let slugs = leagueSlugs.filter { ESPNFootballProvider.isValidLeagueSlug($0) && seenSlugs.insert($0).inserted }
        guard !slugs.isEmpty else {
            matches = []; matchUpdateRevisions.removeAll(); activeCacheKey = nil; lastReceivedAt = nil; isStale = false; isLoading = false
            return
        }
        let key = Self.makeCacheKey(slugs: slugs, date: date)
        let queryChanged = activeCacheKey != key
        activeCacheKey = key
        activeCacheDate = date
        if queryChanged {
            activeQueryRevision &+= 1
            lastBatchScoreboardAt = nil
            if let snapshot = memorySnapshots[key] {
                matches = snapshot.matches
                lastReceivedAt = snapshot.savedAt
                isStale = false
            } else {
                matches = []; lastReceivedAt = nil; isStale = false
            }
        }

        // 已请求过的日期直接使用内存快照：直播中的比分和进行时间仍需刷新，
        // 已完场等不再变化的赛程不再重复请求。
        if !forceRefresh, let snapshot = memorySnapshots[key], !snapshot.matches.isEmpty,
           Self.canServeFromMemory(snapshot) {
            let localized = await localizedTeamNames(in: snapshot.matches)
            guard requestGeneration == generation, activeCacheKey == key else { return }
            matches = localized
            storeMemorySnapshot(localized, key: key, savedAt: snapshot.savedAt)
            lastReceivedAt = snapshot.savedAt
            isStale = false
            isLoading = false
            lastError = nil
            return
        }

        if !forceRefresh, matches.isEmpty, let cached = await cache.read(providerID: providerID, cacheKey: key) {
            let localizedCached = await localizedTeamNames(in: cached.matches)
            guard requestGeneration == generation, activeCacheKey == key else { return }
            matches = localizedCached; lastReceivedAt = cached.savedAt
            // Historical/finished-only snapshots are immutable enough to serve from disk
            // across app restarts. Only live or still-changeable schedules need a request.
            // A past local date is served even if a stale row still says scheduled/live,
            // because re-requesting yesterday must not leave the screen empty when offline.
            let snapshot = MemorySnapshot(matches: localizedCached, savedAt: cached.savedAt)
            let isHistoricalDate = date.map { $0 < Self.localQueryDate(containing: Date()) } ?? false
            if !cached.matches.isEmpty, isHistoricalDate || Self.canServeFromMemory(snapshot) {
                storeMemorySnapshot(localizedCached, key: key, savedAt: cached.savedAt)
                isStale = false
                isLoading = false
                lastError = nil
                return
            }
            isStale = cached.isStale
        }

        // A snapshot for the same date survives league-set/catalog changes that alter the
        // exact query key. This lets a finished day open from disk after an app restart
        // instead of re-downloading the whole scoreboard.
        if !forceRefresh, matches.isEmpty,
           let cached = await cache.readLatestScoreboard(
               providerID: providerID,
               dateLabel: Self.cacheDateLabel(date ?? Self.localQueryDate(containing: Date()))
           ) {
            let localizedCached = await localizedTeamNames(in: cached.matches)
            guard requestGeneration == generation, activeCacheKey == key else { return }
            let snapshot = MemorySnapshot(matches: localizedCached, savedAt: cached.savedAt)
            let isHistoricalDate = date.map { $0 < Self.localQueryDate(containing: Date()) } ?? false
            if !localizedCached.isEmpty, isHistoricalDate || Self.canServeFromMemory(snapshot) {
                matches = localizedCached
                lastReceivedAt = cached.savedAt
                storeMemorySnapshot(localizedCached, key: key, savedAt: cached.savedAt)
                isStale = false
                isLoading = false
                lastError = nil
                return
            }
        }

        isLoading = true
        lastError = nil
        let service = self.service
        refreshTask = Task { [weak self] in
            do {
                let fetched = try await service.fetchScoreboards(leagueSlugs: slugs, date: date)
                try Task.checkCancellation()
                guard let self, self.generation == requestGeneration, self.activeCacheKey == key else { return }
                // 整批 ESPN 数据返回后批量读取赛事插件的本地球队中文映射；不触发插件网络请求。
                let localizedFetched = await self.localizedTeamNames(in: fetched)
                try Task.checkCancellation()
                guard self.generation == requestGeneration, self.activeCacheKey == key else { return }
                // 整批与单场刷新共用同一个写入入口，避免两套合并逻辑产生状态分歧。
                self.apply(localizedFetched, source: .batch, revisionsAtRequestStart: matchRevisionsAtRequestStart)
                let now = Date()
                self.lastReceivedAt = now; self.lastBatchScoreboardAt = now
                self.isStale = false; self.isLoading = false; self.refreshTask = nil
                self.storeMemorySnapshot(self.matches, key: key, savedAt: now)
                await self.cache.write(matches: self.matches, providerID: self.providerID, cacheKey: key,
                                       ttl: Self.cacheTTL(for: self.matches), now: now)
                let dateKey = Self.makeDateCacheKey(date: date)
                if dateKey != key {
                    await self.cache.write(matches: self.matches, providerID: self.providerID, cacheKey: dateKey,
                                           ttl: Self.cacheTTL(for: self.matches), now: now)
                }
            } catch is CancellationError {
                // Superseded request.
            } catch {
                guard let self, self.generation == requestGeneration else { return }
                self.lastError = String(describing: error); self.isStale = !self.matches.isEmpty
                self.isLoading = false; self.refreshTask = nil
            }
        }
        await refreshTask?.value
    }

    /// 切换日期/联赛时同步换上内存快照，避免先闪出“暂无赛事”再异步加载。
    func activate(leagueSlugs: [String], date: Date? = nil) {
        var seenSlugs = Set<String>()
        let slugs = leagueSlugs.filter { ESPNFootballProvider.isValidLeagueSlug($0) && seenSlugs.insert($0).inserted }
        guard !slugs.isEmpty else { return }
        let key = Self.makeCacheKey(slugs: slugs, date: date)
        guard activeCacheKey != key, let snapshot = memorySnapshots[key] else { return }
        activeQueryRevision &+= 1
        activeCacheKey = key
        activeCacheDate = date
        lastBatchScoreboardAt = nil
        matches = snapshot.matches
        lastReceivedAt = snapshot.savedAt
        isStale = false
        isLoading = false
        lastError = nil
    }

    /// 写入内存快照，并对旧日期做上限淘汰，避免长时间使用后无限增长。
    private func storeMemorySnapshot(_ matches: [FootballLiveMatch], key: String, savedAt: Date) {
        memorySnapshots[key] = MemorySnapshot(matches: matches, savedAt: savedAt)
        let limit = 16
        guard memorySnapshots.count > limit else { return }
        let overflow = memorySnapshots.count - limit
        let staleKeys = memorySnapshots
            .sorted { $0.value.savedAt < $1.value.savedAt }
            .prefix(overflow)
            .map { $0.key }
        for staleKey in staleKeys {
            memorySnapshots[staleKey] = nil
        }
    }

    /// The task is registered before the first suspension, so simultaneous callers coalesce.
    func loadDetail(leagueSlug: String, eventID: String, forceRefresh: Bool = false) async {
        guard ESPNFootballProvider.isValidLeagueSlug(leagueSlug),
              ESPNFootballProvider.isValidEventID(eventID) else {
            detailErrors[eventID] = "Invalid match identifier"
            return
        }
        let detailFreshnessInterval: TimeInterval = 15 * 60
        if !forceRefresh,
           let existing = matchDetails[eventID],
           Date().timeIntervalSince(existing.receivedAt) < detailFreshnessInterval {
            return
        }
        if let existing = detailTasks[eventID] { await existing.value; return }

        detailLoadingIDs.insert(eventID)
        detailErrors[eventID] = nil
        let service = self.service
        let cache = self.cache
        let providerID = self.providerID
        let token = UUID()
        let task = Task { [weak self] in
            do {
                if !forceRefresh, let cached = await cache.readDetail(providerID: providerID, eventID: eventID) {
                    // 已被取消/替换的旧任务不得用磁盘缓存覆盖更新的详情。
                    try Task.checkCancellation()
                    guard self?.detailTaskTokens[eventID] == token else { throw CancellationError() }
                    self?.matchDetails[eventID] = cached.detail
                    if !cached.isStale {
                        if self?.detailTaskTokens[eventID] == token {
                            self?.detailLoadingIDs.remove(eventID)
                            self?.detailTasks[eventID] = nil
                            self?.detailTaskTokens[eventID] = nil
                        }
                        return
                    }
                }
                try Task.checkCancellation()
                let payload = try await service.fetchMatchDetail(leagueSlug: leagueSlug, eventID: eventID)
                try Task.checkCancellation()
                guard let self else { return }
                self.matchDetails[eventID] = payload.detail; self.detailErrors[eventID] = nil
                // 详情 summary 只负责详情内容；首页比分与状态由 scoreboard / 单场 scoreboard 接口维护。
                // 不允许详情请求与首页轮询并发写入同一份比分状态。
                await cache.writeDetail(payload.detail, ttl: detailFreshnessInterval, now: payload.detail.receivedAt)
            } catch is CancellationError {
                // Explicit cancellation or module shutdown.
            } catch {
                self?.detailErrors[eventID] = String(describing: error)
            }
            if self?.detailTaskTokens[eventID] == token {
                self?.detailLoadingIDs.remove(eventID)
                self?.detailTasks[eventID] = nil
                self?.detailTaskTokens[eventID] = nil
            }
        }
        detailTaskTokens[eventID] = token
        detailTasks[eventID] = task
        await task.value
    }

    /// Refresh only one fixture without replacing the match-center's selected league query.
    /// `force` 跳过“刚整批刷新过就直接复用”的短路，用于整批结果明显滞后时对单场硬查一次。
    func refreshMatch(leagueSlug: String, eventID: String, date: Date? = nil, force: Bool = false) async {
        guard ESPNFootballProvider.isValidLeagueSlug(leagueSlug), ESPNFootballProvider.isValidEventID(eventID) else { return }
        guard !isAuthoritativeRefreshInProgress else { return }
        let key = "\(leagueSlug)#\(eventID)"
        if let running = matchRefreshTasks[key] {
            await running.value
            return
        }
        // 首页调度器刚刷新过整批：若这场比赛确实已被更新，直接复用，避免重复请求。
        // 但整批结果里这场仍停在“开球了却未开始”的滞后状态时，必须继续走单场接口纠正。
        if !force, canReuseRecentBatch(for: eventID) { return }
        if let running = refreshTask {
            await running.value
            if !force, canReuseRecentBatch(for: eventID) { return }
        }
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.performRefreshMatch(leagueSlug: leagueSlug, eventID: eventID)
        }
        matchRefreshTasks[key] = task
        await task.value
        matchRefreshTasks[key] = nil
    }

    /// 从后台恢复当天赛事页时：
    /// 先展示/读取已有赛程，再用 ESPN 整联赛 scoreboard 批量校准动态状态。
    /// 命中旧缓存时不强制重载赛程列表，也不把所有比赛拆成单场请求。
    @discardableResult
    func refreshAfterForeground(leagueSlugs: [String], date: Date?) async -> Bool {
        await load(leagueSlugs: leagueSlugs, date: date)
        guard !Task.isCancelled else { return false }
        let reconciled = await refreshCachedMatchStatuses(leagueSlugs: leagueSlugs, date: date)
        // 校准后若页面已切走/进入后台，不再发起单场直播请求；保留已完成的校准结果。
        guard !Task.isCancelled else { return reconciled }
        // 保留原有直播、临近开球及 4 小时内纠偏通道。
        await refreshLiveMatches(leagueSlugs: leagueSlugs)
        return reconciled
    }

    /// 只通过每个联赛一次批量 scoreboard 核对当前缓存比赛。
    /// 仅按 ESPN event ID 更新已有比赛的动态字段；不新增/删除/重排赛程，
    /// 也不覆盖球队、联赛、赛事事件和统计等静态/详情数据。
    @discardableResult
    func refreshCachedMatchStatuses(leagueSlugs: [String], date: Date?, requiredEventIDs: Set<String>? = nil) async -> Bool {
        guard !Task.isCancelled else { return false }
        var seenSlugs = Set<String>()
        let slugs = leagueSlugs.filter {
            ESPNFootballProvider.isValidLeagueSlug($0) && seenSlugs.insert($0).inserted
        }
        guard !slugs.isEmpty else { return false }
        let key = Self.makeCacheKey(slugs: slugs, date: date)
        guard activeCacheKey == key, !matches.isEmpty,
              !isAuthoritativeRefreshInProgress,
              statusRefreshInProgressKeys.insert(key).inserted else { return false }
        defer { statusRefreshInProgressKeys.remove(key) }

        // 刚刚由 load() 从网络取得的整批数据已经足够新，不要立即重复请求。
        if requiredEventIDs == nil,
           let lastBatchScoreboardAt,
           Date().timeIntervalSince(lastBatchScoreboardAt) < FootballLiveScheduler.sharedScoreboardFreshness {
            return true
        }

        let revisionsAtRequestStart = matchUpdateRevisions
        let queryRevisionAtRequestStart = activeQueryRevision
        do {
            let fetched = try await service.fetchScoreboards(leagueSlugs: slugs, date: date)
            try Task.checkCancellation()
            // 同时校验 query revision，防止今天→明天→今天后旧请求因 cache key 相同而误写。
            guard activeCacheKey == key,
                  activeQueryRevision == queryRevisionAtRequestStart,
                  !matches.isEmpty else { return false }
            guard !fetched.isEmpty else {
                // An empty scoreboard is not a successful reconciliation; keep the
                // cached snapshot visible and mark it stale so the caller can retry.
                isStale = true
                return false
            }

            let fetchedByEventID = Dictionary(
                fetched.map { ($0.providerEventID, $0) },
                uniquingKeysWith: { _, latest in latest }
            )
            // Historical calibration is successful only when every cached fixture
            // that required correction is represented in this batch response.
            // Partial responses may still improve matched fixtures, but remain retryable.
            let requiredFixturesMatched = requiredEventIDs.map {
                $0.isSubset(of: Set(fetchedByEventID.keys))
            } ?? true
            let receivedAt = Date()
            for index in matches.indices {
                let current = matches[index]
                guard let incoming = fetchedByEventID[current.providerEventID] else { continue }
                // 请求开始后完成的单场更新优先，不能被较早启动的批量响应覆盖。
                guard matchUpdateRevisions[current.id, default: 0]
                    <= revisionsAtRequestStart[current.id, default: 0] else { continue }
                guard !Self.isStale(
                    state: incoming.state,
                    elapsedSeconds: incoming.elapsedSeconds,
                    receivedAt: incoming.receivedAt,
                    against: current
                ) else { continue }

                // 后台状态校准与完整 scoreboard load 共用同一套动态字段及完赛时间合并规则。
                // mergingScoreboardUpdate 只合并 scoreboard 字段，current 的球队/联赛/事件/统计等内容保留。
                var scoreboardMerged = current.mergingScoreboardUpdate(incoming)
                // Status-only reconciliation must never replace cached identity, localized teams,
                // competition labels, venue, events, or statistics with partial scoreboard payloads.
                scoreboardMerged.id = current.id
                scoreboardMerged.providerID = current.providerID
                scoreboardMerged.providerEventID = current.providerEventID
                scoreboardMerged.leagueSlug = current.leagueSlug
                scoreboardMerged.competition = current.competition
                scoreboardMerged.competitionDisplayName = current.competitionDisplayName
                scoreboardMerged.homeTeam = current.homeTeam
                scoreboardMerged.awayTeam = current.awayTeam
                scoreboardMerged.events = current.events
                scoreboardMerged.homeStatistics = current.homeStatistics
                scoreboardMerged.awayStatistics = current.awayStatistics
                scoreboardMerged.venueName = current.venueName
                scoreboardMerged.venueCity = current.venueCity
                scoreboardMerged.seasonLabel = current.seasonLabel
                let updated = Self.recordingFinishObservation(
                    [scoreboardMerged],
                    previous: [current],
                    known: finishObservations
                ).first ?? scoreboardMerged
                matches[index] = updated
                matchUpdateRevisions[updated.id, default: 0] &+= 1
                recordFinishObservation(updated)
            }

            // 即使部分联赛没有返回，也只更新成功返回且匹配到的比赛；
            // 缺失比赛保留原样，绝不因批量响应不完整而从缓存列表删除。
            let snapshot = matches
            lastReceivedAt = receivedAt
            lastBatchScoreboardAt = receivedAt
            lastError = nil
            // A partial historical response may improve matched fixtures, but the cache
            // is not fully reconciled until every required event ID is present.
            isStale = !requiredFixturesMatched
            storeMemorySnapshot(snapshot, key: key, savedAt: receivedAt)
            await cache.write(
                matches: snapshot,
                providerID: providerID,
                cacheKey: key,
                ttl: Self.cacheTTL(for: snapshot),
                now: receivedAt
            )
            let dateKey = Self.makeDateCacheKey(date: date)
            if dateKey != key {
                await cache.write(
                    matches: snapshot,
                    providerID: providerID,
                    cacheKey: dateKey,
                    ttl: Self.cacheTTL(for: snapshot),
                    now: receivedAt
                )
            }
            return requiredFixturesMatched
        } catch is CancellationError {
            // 日期切换或页面退出时保留现有缓存。
            return false
        } catch {
            lastError = String(describing: error)
            isStale = !matches.isEmpty
            return false
        }
    }

    /// 已过开球时间但仍标记为未开始的赛事，逐场硬查一次。
    /// 整批 scoreboard 可能整体被 CDN 缓存住：同一份响应里别的场次是新的，这一场却还是赛前状态，
    /// 只靠整批刷新永远纠正不过来（详情页能正常显示，正是因为它走的是这条单场通道）。
    func refreshKickedOffButScheduled(limit: Int = 2) async {
        let now = Date()
        let pending = matches.filter { match in
            guard match.state == .scheduled, let kickoff = match.kickoffAt else { return false }
            let elapsed = now.timeIntervalSince(kickoff)
            return elapsed >= 120 && elapsed <= 4 * 3600
        }
        for match in pending.prefix(limit) {
            guard let slug = match.leagueSlug else { continue }
            await refreshMatch(leagueSlug: slug, eventID: match.providerEventID, date: match.kickoffAt, force: true)
            guard !Task.isCancelled else { return }
        }
    }

    /// Refresh every fixture that is effectively live: upstream live-like state, or a
    /// scheduled fixture whose local kickoff grace has elapsed. This is the notification
    /// gap that a whole-day scoreboard cannot close when the batch snapshot is stale.
    /// Requests are launched in groups of three, matching the shared ESPN transport limit.
    func refreshLiveMatches(
        leagueSlugs: [String]? = nil,
        force: Bool = false,
        userInitiated: Bool = false,
        includeUnconfirmed: Bool = false
    ) async {
        if userInitiated {
            userLoadingCount += 1
            isUserLoading = true
        }
        defer {
            if userInitiated {
                userLoadingCount = max(0, userLoadingCount - 1)
                if userLoadingCount == 0 { isUserLoading = false }
            }
        }
        let now = Date()
        let selectedSlugs = leagueSlugs.map { Set($0) }
        let cooldown: TimeInterval = 8
        let liveStates: Set<FootballLiveMatchState> = [.live, .halftime, .extraTime, .penalties]
        let candidates = matches.filter { match in
            if let selectedSlugs, !selectedSlugs.contains(match.leagueSlug ?? "") { return false }
            if includeUnconfirmed {
                // Pull-to-refresh reconciles every fixture that has not reached a terminal
                // state, including early kickoffs, postponed/cancelled rows and stale
                // scheduled entries outside the normal kickoff window.
                guard match.state != .finished else { return false }
                return force || now.timeIntervalSince(lastLiveSnapshotAttemptAt[match.id] ?? .distantPast) >= cooldown
            }
            let isDisplayedLive = liveStates.contains(match.displayState(now: now))
                || match.isLiveWindow(now: now)
                || match.isKickoffDelayed
                || match.state == .suspended
                || match.state == .unknown
            // Kickoff-window fixtures must enter the correction queue even before the
            // local kickoff so an early ESPN start is picked up promptly.
            let isKickoffWindow: Bool
            if match.state == .scheduled, let kickoff = match.kickoffAt {
                let elapsed = now.timeIntervalSince(kickoff)
                isKickoffWindow = elapsed >= -5 * 60 && elapsed <= 4 * 3600
            } else {
                isKickoffWindow = false
            }
            guard isDisplayedLive || isKickoffWindow else { return false }
            return force || now.timeIntervalSince(lastLiveSnapshotAttemptAt[match.id] ?? .distantPast) >= cooldown
        }.sorted {
            (lastLiveSnapshotAttemptAt[$0.id] ?? .distantPast) <
                (lastLiveSnapshotAttemptAt[$1.id] ?? .distantPast)
        }

        guard !candidates.isEmpty else { return }
        for start in stride(from: 0, to: candidates.count, by: 3) {
            let batch = Array(candidates[start..<min(start + 3, candidates.count)])
            await withTaskGroup(of: Void.self) { group in
                for match in batch {
                    guard let slug = match.leagueSlug else { continue }
                    lastLiveSnapshotAttemptAt[match.id] = Date()
                    group.addTask { [weak self] in
                        guard let self else { return }
                        await self.refreshMatch(
                            leagueSlug: slug,
                            eventID: match.providerEventID,
                            date: match.kickoffAt,
                            force: true
                        )
                    }
                }
                await group.waitForAll()
            }
            guard !Task.isCancelled else { return }
        }
        lastLiveSnapshotAttemptAt = lastLiveSnapshotAttemptAt.filter {
            now.timeIntervalSince($0.value) < 4 * 3600
        }
    }

    private func performRefreshMatch(leagueSlug: String, eventID: String) async {
        let epoch = matchRefreshEpoch
        do {
            // 真正的单场接口：只拉这一场的轻量载荷（实测 ~7KB），不再整联赛 scoreboard 假装单场刷新。
            let snapshot = try await service.fetchMatchSnapshot(leagueSlug: leagueSlug, eventID: eventID)
            guard !Task.isCancelled, epoch == matchRefreshEpoch else { return }
            // 只更新当前查询里正在展示的比赛，避免把其他日期/联赛的数据写进活动快照。
            // 旧响应保护在 applySnapshot 内统一处理，不在这里丢弃合法的详情页刷新。
            guard applySnapshot(snapshot) else { return }

            // Keep every subscriber (home cards, match detail and player) on the same freshness
            // boundary after a single-fixture refresh. Persist the merged snapshot for the active query.
            let now = Date()
            lastReceivedAt = now
            isStale = false
            if let requestCacheKey = activeCacheKey {
                storeMemorySnapshot(matches, key: requestCacheKey, savedAt: now)
                await cache.write(
                    matches: matches,
                    providerID: providerID,
                    cacheKey: requestCacheKey,
                    ttl: Self.cacheTTL(for: matches),
                    now: now
                )
                if let activeCacheDate {
                    let dateKey = Self.makeDateCacheKey(date: activeCacheDate)
                    if dateKey != requestCacheKey {
                        await cache.write(
                            matches: matches,
                            providerID: providerID,
                            cacheKey: dateKey,
                            ttl: Self.cacheTTL(for: matches),
                            now: now
                        )
                    }
                }
            }
        } catch is CancellationError {
            // Leave the last confirmed ESPN snapshot visible.
        } catch {
            // A transient refresh failure must not erase valid match data.
        }
    }

    /// 单场快照写入入口：单场接口与详情页 header 都走这里，保证两条通道的合并规则一致。
    /// 返回是否真正写入（比赛不在当前查询或响应已被判定陈旧时为 false）。
    @discardableResult
    private func applySnapshot(_ snapshot: FootballLiveMatchSnapshot) -> Bool {
        guard let current = matches.first(where: { $0.providerEventID == snapshot.providerEventID }) else { return false }
        return apply([current.applying(snapshot)], source: .single)
    }

    private enum UpdateSource {
        /// 整联赛 scoreboard：完整替换当前查询结果，但保留请求开始后写入的单场更新。
        case batch
        /// 单场接口 / 详情页 header：只 upsert 这一场，并提升其版本号。
        case single
    }

    /// 统一写入口：整批刷新与单场刷新都通过这里落库。
    /// - `batch`: 以整批结果替换当前查询，按请求开始时的版本快照保留更新的单场写入，
    ///   并挡掉状态/时钟回退的旧响应。
    /// - `single`: 只更新传入的场次，不触碰其他比赛与当前查询。
    /// 返回是否至少写入了一场（整批为 true）。
    @discardableResult
    private func apply(
        _ incoming: [FootballLiveMatch],
        source: UpdateSource,
        revisionsAtRequestStart: [String: UInt64] = [:]
    ) -> Bool {
        switch source {
        case .batch:
            let preserved = Self.preservingNewerFixtureUpdates(
                incoming,
                current: matches,
                revisionsAtRequestStart: revisionsAtRequestStart,
                revisionsNow: matchUpdateRevisions
            )
            // 被判定为陈旧的响应保留现有数据，而不是把这场比赛从列表里删掉。
            let accepted = preserved.map { candidate -> FootballLiveMatch in
                guard let current = match(id: candidate.id) else { return candidate }
                guard !Self.isStale(
                    state: candidate.state,
                    elapsedSeconds: candidate.elapsedSeconds,
                    receivedAt: candidate.receivedAt,
                    against: current
                ) else { return current }
                return current.mergingScoreboardUpdate(candidate)
            }
            let merged = Self.recordingFinishObservation(accepted, previous: matches, known: finishObservations)
            matches = merged.sorted(by: Self.isOrderedBefore)
            for updated in merged { recordFinishObservation(updated) }
            let mergedIDs = Set(merged.map(\.id))
            matchUpdateRevisions = matchUpdateRevisions.filter { mergedIDs.contains($0.key) }
            return true
        case .single:
            var written: [FootballLiveMatch] = []
            for candidate in incoming {
                guard let current = match(id: candidate.id),
                      !Self.isStale(
                          state: candidate.state,
                          elapsedSeconds: candidate.elapsedSeconds,
                          receivedAt: candidate.receivedAt,
                          against: current
                      ),
                      let index = matches.firstIndex(where: { $0.id == candidate.id }) else { continue }
                let updated = Self.recordingFinishObservation([candidate], previous: [current], known: finishObservations).first ?? candidate
                matches[index] = updated
                matchUpdateRevisions[updated.id, default: 0] &+= 1
                written.append(updated)
            }
            for updated in written { recordFinishObservation(updated) }
            return !written.isEmpty
        }
    }

    private func recordFinishObservation(_ match: FootballLiveMatch) {
        switch match.state {
        case .finished: finishObservations[match.id] = match.finishedAt
        case .unknown: break
        default: finishObservations[match.id] = nil
        }
    }

    private static func isOrderedBefore(_ lhs: FootballLiveMatch, _ rhs: FootballLiveMatch) -> Bool {
        switch (lhs.kickoffAt, rhs.kickoffAt) {
        case let (a?, b?): return a < b
        case (_?, nil): return true
        case (nil, _?): return false
        default: return lhs.id < rhs.id
        }
    }

    /// 旧响应保护：早发出、晚返回的响应不得把比分/状态写回旧值。
    /// 整批 scoreboard 与单场接口共用同一判定，防止详情页刚写入的新比分被滞后响应覆盖。
    private static func isStale(
        state incomingState: FootballLiveMatchState,
        elapsedSeconds incomingClock: Int?,
        receivedAt: Date,
        against current: FootballLiveMatch
    ) -> Bool {
        // 未知状态通常代表响应字段缺失；不允许它覆盖任何已知状态。
        if incomingState == .unknown, current.state != .unknown { return true }
        // 已完场的比赛不允许回退到任何未结束状态。
        if current.state == .finished, incomingState != .finished { return true }
        // 进行中的比赛不允许被“未开始”回退（ESPN CDN 常见滞后批次）。
        if current.isLiveLike, incomingState == .scheduled { return true }
        // 同一进行状态下累计比赛时钟明显回退，说明是旧响应；允许 60s 的抖动。
        // 跨状态（如进入加时、点球）时钟可能重置，不做回退判定，避免误挡正常推进。
        if incomingState == current.state,
           current.isLiveLike,
           let currentClock = current.elapsedSeconds,
           let incomingClock = incomingClock,
           incomingClock + 60 < currentClock { return true }
        // 状态没有推进且观测时间更早：后到的旧响应不能覆盖已写入的数据。
        if incomingState == current.state, receivedAt < current.receivedAt { return true }
        return false
    }

    func cancelPendingRefresh() {
        generation &+= 1; refreshTask?.cancel(); refreshTask = nil; isLoading = false
    }

    /// Invalidate single-fixture responses started before an authoritative pull refresh.
    private func cancelAllMatchRefreshes() {
        matchRefreshEpoch &+= 1
        for task in matchRefreshTasks.values { task.cancel() }
        matchRefreshTasks.removeAll()
    }

    /// Pull-to-refresh is authoritative: cancel old single-fixture writes, replace the
    /// whole day from ESPN, then reconcile every fixture that has not reached a terminal
    /// state. This is intentionally stronger than background polling.
    func reconcile(leagueSlugs: [String], date: Date?) async {
        cancelAllMatchRefreshes()
        let epoch = matchRefreshEpoch
        isAuthoritativeRefreshInProgress = true
        await load(leagueSlugs: leagueSlugs, date: date, forceRefresh: true, userInitiated: true)
        isAuthoritativeRefreshInProgress = false
        guard epoch == matchRefreshEpoch else { return }
        await refreshLiveMatches(
            leagueSlugs: leagueSlugs,
            force: true,
            userInitiated: true,
            includeUnconfirmed: true
        )
    }

    /// Clear both disk and in-memory caches so "clear cache" takes effect without a restart.
    func clearCache() async {
        cancelAllMatchRefreshes()
        isAuthoritativeRefreshInProgress = false
        generation &+= 1
        activeQueryRevision &+= 1
        refreshTask?.cancel(); refreshTask = nil
        for task in detailTasks.values { task.cancel() }
        detailTasks.removeAll(); detailTaskTokens.removeAll(); detailLoadingIDs.removeAll()
        await cache.removeAll()
        memorySnapshots.removeAll()
        historicalStatusReconciledAt.removeAll()
        matches = []
        matchDetails = [:]
        detailErrors = [:]
        matchUpdateRevisions.removeAll()
        finishObservations.removeAll()
        lastLiveSnapshotAttemptAt.removeAll()
        activeCacheKey = nil
        activeCacheDate = nil
        lastReceivedAt = nil
        lastBatchScoreboardAt = nil
        lastError = nil
        isStale = false
        isLoading = false
        isUserLoading = false
        userLoadingCount = 0
    }

    func cancelDetail(eventID: String) {
        detailTasks[eventID]?.cancel()
        detailTasks[eventID] = nil
        detailTaskTokens[eventID] = nil
        detailLoadingIDs.remove(eventID)
    }

    func match(id: String) -> FootballLiveMatch? { matches.first { $0.id == id } }

    /// 最近一次整批刷新是否已能代表这场比赛的当前状态。
    /// 若这场仍处于“开球时间已过、接口却还是未开始”的滞后状态，则不能复用，必须单场补查。
    private func canReuseRecentBatch(for eventID: String) -> Bool {
        guard let receivedAt = lastReceivedAt,
              Date().timeIntervalSince(receivedAt) < FootballLiveScheduler.sharedScoreboardFreshness,
              let current = matches.first(where: { $0.providerEventID == eventID }) else { return false }
        return current.displayState() == current.state
    }

    /// Historical cache reconciliation is deliberately throttled per league/date query.
    /// A successful pass is remembered for 15 minutes; failures remain retryable.
    private var historicalStatusReconciledAt: [String: Date] = [:]

    /// 校准历史日期的缓存状态：先由 load() 展示缓存，再按需请求每个联赛一次批量 scoreboard。
    /// 完赛且比分完整/已取消的比赛不请求；不触发赛程重载或单场轮询。
    @discardableResult
    func refreshHistoricalCachedStatusesIfNeeded(leagueSlugs: [String], date: Date?) async -> Bool {
        guard !Task.isCancelled, let date,
              date < Self.localQueryDate(containing: Date()) else { return false }

        var seenSlugs = Set<String>()
        let slugs = leagueSlugs.filter {
            ESPNFootballProvider.isValidLeagueSlug($0) && seenSlugs.insert($0).inserted
        }
        guard !slugs.isEmpty else { return false }
        let key = Self.makeCacheKey(slugs: slugs, date: date)
        guard activeCacheKey == key, !matches.isEmpty else { return false }

        let requiredEventIDs = Set(matches.compactMap { match -> String? in
            switch match.state {
            case .scheduled, .live, .halftime, .extraTime, .penalties, .suspended, .postponed, .unknown:
                return match.providerEventID
            case .finished:
                return match.homeScore == nil || match.awayScore == nil ? match.providerEventID : nil
            case .cancelled:
                return nil
            }
        })
        guard !requiredEventIDs.isEmpty else { return true }

        let now = Date()
        if let lastSuccess = historicalStatusReconciledAt[key],
           now.timeIntervalSince(lastSuccess) < 15 * 60 {
            return true
        }

        let reconciled = await refreshCachedMatchStatuses(
            leagueSlugs: slugs,
            date: date,
            requiredEventIDs: requiredEventIDs
        )
        if reconciled { historicalStatusReconciledAt[key] = Date() }
        return reconciled
    }

    /// 每次整批数据只把球队交给插件批量映射；未命中时沿用当前快照中已确认的中文名。
    private func localizedTeamNames(in incoming: [FootballLiveMatch]) async -> [FootballLiveMatch] {
        let teams = incoming.flatMap { [$0.homeTeam, $0.awayTeam] }
        let names = await FootballLiveJSProvider.localizeTeams(teams)
        var existingByTeamID: [String: String] = [:]
        for team in matches.flatMap({ [$0.homeTeam, $0.awayTeam] }) {
            if let chinese = team.pluginChineseName { existingByTeamID[team.id] = chinese }
        }
        return incoming.map { original in
            var match = original
            if let chinese = names[match.homeTeam.id] {
                match.homeTeam.pluginChineseName = chinese
            } else if match.homeTeam.pluginChineseName == nil {
                match.homeTeam.pluginChineseName = existingByTeamID[match.homeTeam.id]
            }
            if let chinese = names[match.awayTeam.id] {
                match.awayTeam.pluginChineseName = chinese
            } else if match.awayTeam.pluginChineseName == nil {
                match.awayTeam.pluginChineseName = existingByTeamID[match.awayTeam.id]
            }
            return match
        }
    }

    /// 静态赛程快照在 7 天有效期内直接复用；动态比分/状态由单场快照通道独立刷新。
    private static func canServeFromMemory(_ snapshot: MemorySnapshot) -> Bool {
        Date().timeIntervalSince(snapshot.savedAt) < memorySnapshotFreshness
    }

    static func matches(onLocalDate date: Date, from matches: [FootballLiveMatch], calendar: Calendar = .current) -> [FootballLiveMatch] {
        matches.filter { match in
            guard let kickoff = match.kickoffAt else { return true }
            return calendar.isDate(kickoff, inSameDayAs: date)
        }
    }

    /// Merge a full scoreboard response with fixture updates that completed after that request began.
    /// The revision snapshot is captured when load() starts; only newer single-fixture writes win.
    static func preservingNewerFixtureUpdates(
        _ fetched: [FootballLiveMatch],
        current: [FootballLiveMatch],
        revisionsAtRequestStart: [String: UInt64],
        revisionsNow: [String: UInt64]
    ) -> [FootballLiveMatch] {
        var result = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let currentByID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for (id, revision) in revisionsNow where revision > revisionsAtRequestStart[id, default: 0] {
            if let newerMatch = currentByID[id] { result[id] = newerMatch }
        }
        return result.values.sorted { $0.id < $1.id }
    }

    /// 记录赛事接口首次确认完场的时间，后续刷新沿用该时间，供完场 1 小时后停止线路请求。
    static func recordingFinishObservation(
        _ fetched: [FootballLiveMatch],
        previous: [FootballLiveMatch],
        known: [String: Date] = [:]
    ) -> [FootballLiveMatch] {
        let previousByID = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return fetched.map { match in
            var match = match
            switch match.state {
            case .finished:
                let previousMatch = previousByID[match.id]
                let previousFinishedAt = previousMatch?.finishedAt
                // Only stamp receivedAt when this store actually observed a transition
                // from a non-finished state. A cold-loaded historical fixture is not
                // a new finish event: estimate its finish from kickoff, never from
                // the time this device happened to fetch the scoreboard.
                let observedTransitionAt = previousMatch.flatMap { previousMatch -> Date? in
                    switch previousMatch.state {
                    case .live, .halftime, .extraTime, .penalties, .suspended:
                        return match.receivedAt
                    default:
                        return nil
                    }
                }
                let historicalEstimate = match.kickoffAt?.addingTimeInterval(
                    FootballLiveSourceRequestPolicy.historicalMatchDurationEstimate
                ) ?? .distantPast
                match.finishedAt = known[match.id]
                    ?? previousFinishedAt
                    ?? observedTransitionAt
                    ?? historicalEstimate
            case .unknown:
                // 状态暂不可解析时沿用已知完场时间，避免短暂异常重置 1 小时窗口。
                match.finishedAt = known[match.id] ?? previousByID[match.id]?.finishedAt
            default:
                match.finishedAt = nil
            }
            return match
        }
    }

    /// 任意时刻 → “设备本地日历日 + UTC 零点”，与首页 queryDate 的编码保持一致。
    static func localQueryDate(containing instant: Date, calendar: Calendar = .current) -> Date {
        let parts = calendar.dateComponents([.year, .month, .day], from: instant)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        return utc.date(from: parts) ?? instant
    }

    static func makeCacheKey(slugs: [String], date: Date?) -> String {
        let sorted = Array(Set(slugs)).sorted().joined(separator: ",")
        guard let date else { return sorted + "|all" }
        return sorted + "|" + Self.cacheDateLabel(date)
    }

    /// League-set-independent cache key used as a restart fallback for historical days.
    static func makeDateCacheKey(date: Date?) -> String {
        guard let date else { return "date|all" }
        return "date|" + Self.cacheDateLabel(date)
    }

    private static func cacheDateLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd"
        return formatter.string(from: date)
    }

    /// 静态赛程缓存统一保留 7 天；动态状态由单场刷新独立更新，不再缩短赛程缓存 TTL。
    static func cacheTTL(for matches: [FootballLiveMatch]) -> TimeInterval {
        7 * 24 * 60 * 60
    }
}
