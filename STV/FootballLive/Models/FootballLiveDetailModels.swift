import Foundation

struct FootballLivePlayerDetail: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var teamID: String?
    var position: String?
    var jersey: String?
    var statistics: [String]
}

struct FootballLiveTeamDetail: Codable, Hashable, Identifiable {
    var id: String { teamID }
    var teamID: String
    var statistics: [FootballLiveStatistic]
}

struct FootballLiveMatchDetail: Codable, Hashable, Identifiable {
    var id: String
    var providerID: String
    var providerEventID: String
    var summary: String?
    var venueName: String?
    var attendance: Int?
    var teamStatistics: [FootballLiveTeamDetail]
    var players: [FootballLivePlayerDetail]
    var events: [FootballLiveEvent]
    var receivedAt: Date
}

struct FootballLiveDetailCacheEntry {
    let detail: FootballLiveMatchDetail
    let savedAt: Date
    let expiresAt: Date
    let isStale: Bool
}
