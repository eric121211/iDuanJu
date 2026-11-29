import Foundation

protocol FootballLiveMatchDetailProviding: Sendable {
    func fetchMatchDetail(leagueSlug: String, eventID: String) async throws -> FootballLiveMatchDetail
}
