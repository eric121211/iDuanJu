import Foundation

struct FootballLivePlayerDetail: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var teamID: String?
    var position: String?
    var jersey: String?
    var statistics: [String]
    var isStarter: Bool? = nil
    var formationPlace: Int? = nil
    var subbedIn: Bool? = nil
    var subbedOut: Bool? = nil
}

struct FootballLiveTeamDetail: Codable, Hashable, Identifiable, Sendable {
    var id: String { teamID }
    var teamID: String
    var formation: String? = nil
    var statistics: [FootballLiveStatistic]
}

struct FootballLiveCommentary: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var clock: String?
    var text: String
}

struct FootballLiveMatchDetail: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var providerID: String
    var providerEventID: String
    var summary: String?
    var venueName: String?
    var attendance: Int?
    var officials: [String] = []
    var teamStatistics: [FootballLiveTeamDetail]
    var players: [FootballLivePlayerDetail]
    var events: [FootballLiveEvent]
    var commentary: [FootballLiveCommentary] = []
    var receivedAt: Date
}

struct FootballLiveDetailCacheEntry: Sendable {
    let detail: FootballLiveMatchDetail
    let savedAt: Date
    let expiresAt: Date
    let isStale: Bool
}
