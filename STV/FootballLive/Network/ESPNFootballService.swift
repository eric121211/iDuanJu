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

        var results = await fetchLeagues(indices: Array(slugs.indices), slugs: slugs, date: date)
        // 个别联赛超时不应让首页整批刷新失败：失败联赛短暂等待后重试一次。
        let failedIndices = results.filter { $0.2 != nil }.map(\.0)
        if !failedIndices.isEmpty, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !Task.isCancelled {
                let retried = await fetchLeagues(indices: failedIndices, slugs: slugs, date: date)
                var byIndex = Dictionary(uniqueKeysWithValues: results.map { ($0.0, $0) })
                for item in retried { byIndex[item.0] = item }
                results = slugs.indices.compactMap { byIndex[$0] }
            }
        }

        try Task.checkCancellation()
        var matches: [FootballLiveMatch] = []
        var seenMatches = Set<String>()
        var failures: [String] = []
        var successfulResponses = 0
        for (_, leagueMatches, failure) in results {
            if let failure { failures.append(failure) } else { successfulResponses += 1 }
            for match in leagueMatches where seenMatches.insert(match.id).inserted { matches.append(match) }
        }
        // 只要有一个联赛成功返回，空结果就是“该联赛当天没有比赛”；
        // 仅当所有联赛都失败时才整体报错，避免一个联赛超时让首页卡在旧比分。
        if successfulResponses == 0, let failure = failures.last {
            throw NSError(domain: "FootballLive.ESPN", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: failure])
        }
        return matches
    }

    private func fetchLeagues(
        indices: [Int],
        slugs: [String],
        date: Date?
    ) async -> [(Int, [FootballLiveMatch], String?)] {
        let provider = self.provider
        let concurrency = maximumConcurrentLeagues
        return await withTaskGroup(
            of: (Int, [FootballLiveMatch], String?).self,
            returning: [(Int, [FootballLiveMatch], String?)].self
        ) { group in
            var nextIndex = 0
            let initialCount = min(concurrency, indices.count)
            for _ in 0..<initialCount {
                let slugIndex = indices[nextIndex]
                nextIndex += 1
                group.addTask {
                    do { return (slugIndex, try await provider.fetchScoreboard(leagueSlug: slugs[slugIndex], date: date), nil) }
                    catch is CancellationError { return (slugIndex, [], "cancelled") }
                    catch { return (slugIndex, [], String(describing: error)) }
                }
            }

            var collected: [(Int, [FootballLiveMatch], String?)] = []
            while let item = await group.next() {
                collected.append(item)
                if nextIndex < indices.count {
                    let slugIndex = indices[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        do { return (slugIndex, try await provider.fetchScoreboard(leagueSlug: slugs[slugIndex], date: date), nil) }
                        catch is CancellationError { return (slugIndex, [], "cancelled") }
                        catch { return (slugIndex, [], String(describing: error)) }
                    }
                }
            }
            return collected.sorted { $0.0 < $1.0 }
        }
    }

    func fetchMatchDetail(leagueSlug: String, eventID: String) async throws -> FootballLiveMatchDetailPayload {
        guard ESPNFootballProvider.isValidLeagueSlug(leagueSlug),
              ESPNFootballProvider.isValidEventID(eventID) else {
            throw ESPNFootballProviderError.invalidEventID
        }
        guard let detailProvider = provider as? FootballLiveMatchDetailProviding else {
            throw ESPNFootballProviderError.invalidResponse
        }
        return try await detailProvider.fetchMatchDetail(leagueSlug: leagueSlug, eventID: eventID)
    }

    /// 单场刷新：只请求这一场的轻量接口，不经过整联赛 scoreboard。
    func fetchMatchSnapshot(leagueSlug: String, eventID: String) async throws -> FootballLiveMatchSnapshot {
        guard ESPNFootballProvider.isValidLeagueSlug(leagueSlug),
              ESPNFootballProvider.isValidEventID(eventID) else {
            throw ESPNFootballProviderError.invalidEventID
        }
        guard let snapshotProvider = provider as? FootballLiveMatchSnapshotProviding else {
            throw ESPNFootballProviderError.invalidResponse
        }
        return try await snapshotProvider.fetchMatchSnapshot(leagueSlug: leagueSlug, eventID: eventID)
    }
}
