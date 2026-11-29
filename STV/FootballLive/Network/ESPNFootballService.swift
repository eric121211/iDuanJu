import Foundation

protocol FootballLiveScoreboardProviding {
    func fetchScoreboard(leagueSlug: String, date: Date?) async throws -> [FootballLiveMatch]
}

/// Aggregates ESPN league scoreboards without coupling the domain layer to a fixed league list.
final class ESPNFootballService {
    private let provider: FootballLiveScoreboardProviding

    init(provider: FootballLiveScoreboardProviding = ESPNFootballProvider()) {
        self.provider = provider
    }

    func fetchScoreboards(leagueSlugs: [String], date: Date? = nil) async throws -> [FootballLiveMatch] {
        var seenSlugs = Set<String>()
        let slugs = leagueSlugs.filter { ESPNFootballProvider.isValidLeagueSlug($0) && seenSlugs.insert($0).inserted }
        guard !slugs.isEmpty else { return [] }

        var result: [FootballLiveMatch] = []
        var seenMatches = Set<String>()
        for slug in slugs {
            try Task.checkCancellation()
            let matches = try await provider.fetchScoreboard(leagueSlug: slug, date: date)
            for match in matches where seenMatches.insert(match.id).inserted {
                result.append(match)
            }
        }
        return result
    }
}
