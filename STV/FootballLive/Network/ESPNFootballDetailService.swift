import Foundation

protocol FootballLiveMatchDetailProviding {
    func fetchMatchDetail(leagueSlug: String, eventID: String) async throws -> FootballLiveMatchDetail
}
