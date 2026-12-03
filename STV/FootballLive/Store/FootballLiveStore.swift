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
    private var activeCacheKey: String?
    /// 跨查询、跨日期保留每场比赛首次确认完场的时间，避免切换赛事/日期后重新计时。
    private var finishObservations: [String: Date] = [:]

    /// 首页按日期保留的内存快照：切换回已请求过的日期时直接展示，避免重复请求。
    private struct MemorySnapshot {
        var matches: [FootballLiveMatch]
        var savedAt: Date
    }
    private var memorySnapshots: [String: MemorySnapshot] = [:]
    /// 含未开始比赛的日期可直接复用内存快照的时长；超过后仅在切换时补一次请求。
    private static let memorySnapshotFreshness: TimeInterval = 60

    init(service: ESPNFootballService = ESPNFootballService(), cache: FootballLiveCache = FootballLiveCache()) {
        self.service = service
        self.cache = cache
    }

    func load(leagueSlugs: [String], date: Date? = nil, forceRefresh: Bool = false, userInitiated: Bool = false) async {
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
        if queryChanged {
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
            matches = snapshot.matches
            lastReceivedAt = snapshot.savedAt
            isStale = false
            isLoading = false
            lastError = nil
            return
        }

        if !forceRefresh, matches.isEmpty, let cached = await cache.read(providerID: providerID, cacheKey: key) {
            guard requestGeneration == generation else { return }
            matches = cached.matches; lastReceivedAt = cached.savedAt; isStale = cached.isStale
        }

        isLoading = true
        lastError = nil
        let service = self.service
        refreshTask = Task { [weak self] in
            do {
                let fetched = try await service.fetchScoreboards(leagueSlugs: slugs, date: date)
                try Task.checkCancellation()
                guard let self, self.generation == requestGeneration, self.activeCacheKey == key else { return }
                // A single-match refresh may have completed after this full request started.
                // Keep those newer fixture values instead of rolling the home cards back.
                let freshnessMerged = Self.preservingNewerFixtureUpdates(
                    fetched,
                    current: self.matches,
                    revisionsAtRequestStart: matchRevisionsAtRequestStart,
                    revisionsNow: self.matchUpdateRevisions
                )
                let merged = Self.recordingFinishObservation(
                    freshnessMerged,
                    previous: self.matches,
                    known: self.finishObservations
                )
                self.matches = merged.sorted {
                    switch ($0.kickoffAt, $1.kickoffAt) {
                    case let (a?, b?): return a < b
                    case (_?, nil): return true
                    case (nil, _?): return false
                    default: return $0.id < $1.id
                    }
                }
                for match in merged {
                    switch match.state {
                    case .finished: self.finishObservations[match.id] = match.finishedAt
                    case .unknown: break
                    default: self.finishObservations[match.id] = nil
                    }
                }
                let mergedIDs = Set(merged.map(\.id))
                self.matchUpdateRevisions = self.matchUpdateRevisions.filter { mergedIDs.contains($0.key) }
                let now = Date()
                self.lastReceivedAt = now; self.isStale = false; self.isLoading = false; self.refreshTask = nil
                self.storeMemorySnapshot(self.matches, key: key, savedAt: now)
                await self.cache.write(matches: self.matches, providerID: self.providerID, cacheKey: key,
                                       ttl: Self.cacheTTL(for: self.matches), now: now)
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
        activeCacheKey = key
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
                let detail = try await service.fetchMatchDetail(leagueSlug: leagueSlug, eventID: eventID)
                try Task.checkCancellation()
                guard let self else { return }
                self.matchDetails[eventID] = detail; self.detailErrors[eventID] = nil
                await cache.writeDetail(detail, ttl: detailFreshnessInterval, now: detail.receivedAt)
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
        let key = "\(leagueSlug)#\(eventID)"
        if let running = matchRefreshTasks[key] {
            await running.value
            return
        }
        // 首页调度器正在整批刷新时，等待并复用同一份 scoreboard 结果：
        // 一次请求即可同时更新首页比分卡和详情页比分头，不再重复请求。
        if let running = refreshTask {
            let queryKey = activeCacheKey
            await running.value
            if !force,
               activeCacheKey == queryKey,
               let receivedAt = lastReceivedAt,
               Date().timeIntervalSince(receivedAt) < FootballLiveScheduler.sharedScoreboardFreshness,
               matches.contains(where: { $0.providerEventID == eventID }) {
                return
            }
        }
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.performRefreshMatch(leagueSlug: leagueSlug, eventID: eventID, date: date)
        }
        matchRefreshTasks[key] = task
        await task.value
        matchRefreshTasks[key] = nil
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

    private func performRefreshMatch(leagueSlug: String, eventID: String, date: Date?) async {
        // A player refresh belongs to the query that was active when it started.
        // If the user changes league/date while ESPN is responding, discard the stale response.
        let requestGeneration = generation
        let requestCacheKey = activeCacheKey
        do {
            // 与首页 queryDate 使用同一编码：本地日历日 → UTC 零点，保证日期查询覆盖该场。
            let queryDate = date.map { Self.localQueryDate(containing: $0) }
            let fetched = try await service.fetchScoreboards(leagueSlugs: [leagueSlug], date: queryDate)
            guard generation == requestGeneration, activeCacheKey == requestCacheKey else { return }
            guard let incoming = fetched.first(where: { $0.providerEventID == eventID }) else { return }
            let previous = match(id: incoming.id).map { [$0] } ?? []
            let updated = Self.recordingFinishObservation([incoming], previous: previous, known: finishObservations).first ?? incoming
            // 单场刷新只更新当前查询中的比赛，避免把其他日期的赛事写进活动快照。
            guard let index = matches.firstIndex(where: { $0.id == updated.id }) else { return }
            matchUpdateRevisions[updated.id, default: 0] &+= 1
            matches[index] = updated
            if updated.state == .finished, let finishedAt = updated.finishedAt { finishObservations[updated.id] = finishedAt }

            // Keep every subscriber (home cards, match detail and player) on the same freshness
            // boundary after a single-fixture refresh. Persist the merged snapshot for the active query.
            let now = Date()
            lastReceivedAt = now
            isStale = false
            if let requestCacheKey {
                storeMemorySnapshot(matches, key: requestCacheKey, savedAt: now)
                await cache.write(
                    matches: matches,
                    providerID: providerID,
                    cacheKey: requestCacheKey,
                    ttl: Self.cacheTTL(for: matches),
                    now: now
                )
            }
        } catch is CancellationError {
            // Leave the last confirmed ESPN snapshot visible.
        } catch {
            // A transient refresh failure must not erase valid match data.
        }
    }

    func cancelPendingRefresh() {
        generation &+= 1; refreshTask?.cancel(); refreshTask = nil; isLoading = false
    }

    func cancelDetail(eventID: String) {
        detailTasks[eventID]?.cancel()
        detailTasks[eventID] = nil
        detailTaskTokens[eventID] = nil
        detailLoadingIDs.remove(eventID)
    }

    func match(id: String) -> FootballLiveMatch? { matches.first { $0.id == id } }

    /// 判断某个日期能否直接用内存快照展示而不发起请求。
    /// 直播中的比分与进行时间必须继续刷新；含未开始比赛的日期在有效期内直接复用。
    private static func canServeFromMemory(_ snapshot: MemorySnapshot) -> Bool {
        let liveStates: [FootballLiveMatchState] = [.live, .halftime, .extraTime, .penalties]
        if snapshot.matches.contains(where: { liveStates.contains($0.state) }) { return false }
        let canChange = snapshot.matches.contains {
            $0.state == .scheduled || $0.state == .suspended || $0.state == .unknown
        }
        if !canChange { return true }
        return Date().timeIntervalSince(snapshot.savedAt) < memorySnapshotFreshness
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
                let previousFinishedAt = previousByID[match.id].flatMap { previousMatch in
                    previousMatch.finishedAt ?? (previousMatch.state == .finished ? previousMatch.receivedAt : nil)
                }
                match.finishedAt = known[match.id] ?? previousFinishedAt ?? match.receivedAt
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
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0); formatter.dateFormat = "yyyyMMdd"
        return sorted + "|" + formatter.string(from: date)
    }

    static func cacheTTL(for matches: [FootballLiveMatch]) -> TimeInterval {
        if matches.contains(where: { [.live, .halftime, .extraTime, .penalties].contains($0.state) }) { return 15 }
        if matches.contains(where: { $0.state == .scheduled }) { return 180 }
        return 900
    }
}
