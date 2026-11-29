import Combine
import Foundation

/// 赛程数据源抽象：默认使用 jrs33，ESPN 实现保留用于旧测试与回退。
protocol FootballLiveMatchProviding: Sendable {
    var liveProviderID: String { get }
    func fetchMatches(leagueSlugs: [String], date: Date?) async throws -> [FootballLiveMatch]
}

protocol FootballLiveDetailProviding: Sendable {
    func fetchDetail(leagueSlug: String, eventID: String) async throws -> FootballLiveMatchDetail
}

extension ESPNFootballService: FootballLiveMatchProviding {
    var liveProviderID: String { ESPNFootballProvider.providerID }

    func fetchMatches(leagueSlugs: [String], date: Date?) async throws -> [FootballLiveMatch] {
        try await fetchScoreboards(leagueSlugs: leagueSlugs, date: date)
    }
}

extension ESPNFootballService: FootballLiveDetailProviding {
    func fetchDetail(leagueSlug: String, eventID: String) async throws -> FootballLiveMatchDetail {
        try await fetchMatchDetail(leagueSlug: leagueSlug, eventID: eventID)
    }
}

extension JRS33FootballService: FootballLiveMatchProviding {
    var liveProviderID: String { Self.providerID }

    func fetchMatches(leagueSlugs: [String], date: Date?) async throws -> [FootballLiveMatch] {
        try await self.fetchMatches()
    }
}

@MainActor
final class FootballLiveStore: ObservableObject {
    @Published private(set) var matches: [FootballLiveMatch] = []
    @Published private(set) var matchDetails: [String: FootballLiveMatchDetail] = [:]
    @Published private(set) var detailLoadingIDs: Set<String> = []
    @Published private(set) var detailErrors: [String: String] = [:]
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?
    @Published private(set) var lastReceivedAt: Date?
    @Published private(set) var isStale = false

    private let service: any FootballLiveMatchProviding
    private let cache: FootballLiveCache
    private var generation: UInt64 = 0
    private var refreshTask: Task<Void, Never>?
    private var detailTasks: [String: Task<Void, Never>] = [:]
    private var detailTaskTokens: [String: UUID] = [:]
    private var activeCacheKey: String?

    init(service: any FootballLiveMatchProviding = JRS33FootballService(),
         cache: FootballLiveCache = FootballLiveCache()) {
        self.service = service
        self.cache = cache
    }

    private var providerID: String { service.liveProviderID }

    func load(leagueSlugs: [String], date: Date? = nil, forceRefresh: Bool = false) async {
        generation &+= 1
        let requestGeneration = generation
        refreshTask?.cancel()
        refreshTask = nil
        var seenSlugs = Set<String>()
        let slugs = leagueSlugs.filter { seenSlugs.insert($0).inserted }
        let key = Self.makeCacheKey(slugs: slugs, date: date)
        let queryChanged = activeCacheKey != key
        activeCacheKey = key
        if queryChanged { matches = []; lastReceivedAt = nil; isStale = false }

        if !forceRefresh, matches.isEmpty, let cached = await cache.read(providerID: providerID, cacheKey: key) {
            guard requestGeneration == generation else { return }
            matches = cached.matches; lastReceivedAt = cached.savedAt; isStale = cached.isStale
        }

        isLoading = true
        lastError = nil
        let service = self.service
        refreshTask = Task { [weak self] in
            do {
                let fetched = try await service.fetchMatches(leagueSlugs: slugs, date: date)
                try Task.checkCancellation()
                guard let self, self.generation == requestGeneration, self.activeCacheKey == key else { return }
                self.matches = Self.sorted(fetched)
                let now = Date()
                self.lastReceivedAt = now; self.isStale = false; self.isLoading = false; self.refreshTask = nil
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

    /// jrs33 不提供 ESPN 级别的统计/阵容；保留接口以兼容旧调用。
    func loadDetail(leagueSlug: String, eventID: String, forceRefresh: Bool = false) async {
        guard let detailService = service as? FootballLiveDetailProviding else {
            detailErrors[eventID] = "当前赛事源不提供详情数据"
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
        let cache = self.cache
        let providerID = self.providerID
        let token = UUID()
        let task = Task { [weak self] in
            do {
                if !forceRefresh, let cached = await cache.readDetail(providerID: providerID, eventID: eventID) {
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
                let detail = try await detailService.fetchDetail(leagueSlug: leagueSlug, eventID: eventID)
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

    static func matches(onLocalDate date: Date, from matches: [FootballLiveMatch], calendar: Calendar = .current) -> [FootballLiveMatch] {
        matches.filter { match in
            guard let kickoff = match.kickoffAt else { return true }
            return calendar.isDate(kickoff, inSameDayAs: date)
        }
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

    static func sorted(_ matches: [FootballLiveMatch]) -> [FootballLiveMatch] {
        matches.sorted {
            let liveA = [.live, .halftime, .extraTime, .penalties].contains($0.state)
            let liveB = [.live, .halftime, .extraTime, .penalties].contains($1.state)
            if liveA != liveB { return liveA }
            switch ($0.kickoffAt, $1.kickoffAt) {
            case let (a?, b?): return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.id < $1.id
            }
        }
    }
}
