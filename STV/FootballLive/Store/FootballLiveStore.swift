import Combine
import Foundation

@MainActor
final class FootballLiveStore: ObservableObject {
    @Published private(set) var matches: [FootballLiveMatch] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?
    @Published private(set) var lastReceivedAt: Date?
    @Published private(set) var isStale = false

    private let service: ESPNFootballService
    private let cache: FootballLiveCache
    private let providerID = ESPNFootballProvider.providerID
    private var generation: UInt64 = 0
    private var refreshTask: Task<Void, Never>?
    private var activeCacheKey: String?

    init(service: ESPNFootballService = ESPNFootballService(), cache: FootballLiveCache = FootballLiveCache()) {
        self.service = service
        self.cache = cache
    }

    func load(leagueSlugs: [String], date: Date? = nil, forceRefresh: Bool = false) async {
        generation &+= 1
        let requestGeneration = generation
        refreshTask?.cancel()
        refreshTask = nil
        var seenSlugs = Set<String>()
        let slugs = leagueSlugs.filter {
            ESPNFootballProvider.isValidLeagueSlug($0) && seenSlugs.insert($0).inserted
        }
        guard !slugs.isEmpty else {
            matches = []
            activeCacheKey = nil
            lastReceivedAt = nil
            isStale = false
            isLoading = false
            return
        }
        let key = Self.makeCacheKey(slugs: slugs, date: date)
        let queryChanged = activeCacheKey != key
        activeCacheKey = key
        if queryChanged {
            matches = []
            lastReceivedAt = nil
            isStale = false
        }

        if !forceRefresh, matches.isEmpty, let cached = await cache.read(providerID: providerID, cacheKey: key) {
            guard requestGeneration == generation else { return }
            matches = cached.matches
            lastReceivedAt = cached.savedAt
            isStale = cached.isStale
        }

        isLoading = true
        lastError = nil
        let service = self.service
        refreshTask = Task { [weak self] in
            do {
                let fetched = try await service.fetchScoreboards(leagueSlugs: slugs, date: date)
                try Task.checkCancellation()
                guard let self, self.generation == requestGeneration, self.activeCacheKey == key else { return }
                self.matches = fetched.sorted {
                    switch ($0.kickoffAt, $1.kickoffAt) {
                    case let (a?, b?): return a < b
                    case (_?, nil): return true
                    case (nil, _?): return false
                    default: return $0.id < $1.id
                    }
                }
                let now = Date()
                self.lastReceivedAt = now
                self.isStale = false
                self.isLoading = false
                self.refreshTask = nil
                await self.cache.write(matches: self.matches, providerID: self.providerID, cacheKey: key,
                                       ttl: Self.cacheTTL(for: self.matches), now: now)
            } catch is CancellationError {
                // A newer query or an invisible page superseded this request.
            } catch {
                guard let self, self.generation == requestGeneration else { return }
                self.lastError = String(describing: error)
                self.isStale = !self.matches.isEmpty
                self.isLoading = false
                self.refreshTask = nil
            }
        }
        await refreshTask?.value
    }

    func cancelPendingRefresh() {
        generation &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        isLoading = false
    }

    func match(id: String) -> FootballLiveMatch? {
        matches.first { $0.id == id }
    }

    static func makeCacheKey(slugs: [String], date: Date?) -> String {
        let sorted = Array(Set(slugs)).sorted().joined(separator: ",")
        guard let date else { return sorted + "|all" }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd"
        return sorted + "|" + formatter.string(from: date)
    }

    static func cacheTTL(for matches: [FootballLiveMatch]) -> TimeInterval {
        if matches.contains(where: { [.live, .halftime, .extraTime, .penalties].contains($0.state) }) { return 15 }
        if matches.contains(where: { $0.state == .scheduled }) { return 180 }
        return 900
    }
}
