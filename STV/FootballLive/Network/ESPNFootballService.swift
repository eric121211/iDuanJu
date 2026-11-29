import Foundation

protocol FootballLiveScoreboardProviding: Sendable {
    func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch]
}

final class ESPNFootballService: Sendable {
    private let provider: FootballLiveScoreboardProviding
    private let maximumConcurrentLeagues = 3

    init(provider: FootballLiveScoreboardProviding = ESPNFootballProvider()) {
        self.provider = provider
    }

    func fetchScoreboards(leagueSlugs: [String], date: Date? = nil) async throws -> [FootballLiveMatch] {
        var seenSlugs = Set<String>()
        let slugs = leagueSlugs.filter { ESPNFootballProvider.isValidLeagueSlug($0) && seenSlugs.insert($0).inserted }
        guard !slugs.isEmpty else { return [] }

        let provider = self.provider
        let concurrency = maximumConcurrentLeagues
        let results = await withTaskGroup(of: (Int, [FootballLiveMatch], String?).self) { group in
            var nextIndex = 0
            let initialCount = min(concurrency, slugs.count)
            for _ in 0..<initialCount {
                let index = nextIndex
                nextIndex += 1
                group.addTask {
                    do { return (index, try await provider.fetchScoreboard(leagueSlug: slugs[index], date: date), nil) }
                    catch is CancellationError { return (index, [], "cancelled") }
                    catch { return (index, [], String(describing: error)) }
                }
            }

            var collected: [(Int, [FootballLiveMatch], String?)] = []
            while let item = await group.next() {
                collected.append(item)
                if nextIndex < slugs.count {
                    let index = nextIndex
                    nextIndex += 1
                    group.addTask {
                        do { return (index, try await provider.fetchScoreboard(leagueSlug: slugs[index], date: date), nil) }
                        catch is CancellationError { return (index, [], "cancelled") }
                        catch { return (index, [], String(describing: error)) }
                    }
                }
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        try Task.checkCancellation()
        var matches: [FootballLiveMatch] = []
        var seenMatches = Set<String>()
        var failures: [String] = []
        for (_, leagueMatches, failure) in results {
            if let failure { failures.append(failure) }
            for match in leagueMatches where seenMatches.insert(match.id).inserted { matches.append(match) }
        }
        if matches.isEmpty, let failure = failures.last {
            throw NSError(domain: "FootballLive.ESPN", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: failure])
        }
        return matches
    }

    func fetchMatchDetail(leagueSlug: String, eventID: String) async throws -> FootballLiveMatchDetail {
        guard ESPNFootballProvider.isValidLeagueSlug(leagueSlug),
              ESPNFootballProvider.isValidEventID(eventID) else {
            throw ESPNFootballProviderError.invalidEventID
        }
        guard let detailProvider = provider as? FootballLiveMatchDetailProviding else {
            throw ESPNFootballProviderError.invalidResponse
        }
        return try await detailProvider.fetchMatchDetail(leagueSlug: leagueSlug, eventID: eventID)
    }
}
