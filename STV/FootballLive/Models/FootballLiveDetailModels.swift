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


/// Strict parser for provider-supplied football formations (e.g. 4-3-3).
/// A valid outfield-line total plus the goalkeeper must equal eleven.
enum FootballLiveFormation {
    static func lineCounts(_ formation: String?) -> [Int]? {
        guard let value = formation?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        let components = value.split(separator: "-", omittingEmptySubsequences: false)
        guard !components.isEmpty else { return nil }
        let lines = components.compactMap { Int(String($0).trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard lines.count == components.count,
              lines.allSatisfy({ $0 > 0 }),
              lines.reduce(1, +) == 11 else { return nil }
        return lines
    }
}


/// Parses only non-negative finite values for visual comparison bars.
/// Raw display strings remain untouched in the UI; missing or non-numeric values never become zero.
enum FootballLiveStatisticValue {
    static func number(_ value: String) -> Double? {
        let normalized = value
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let number = Double(normalized), number.isFinite, number >= 0 else { return nil }
        return number
    }
}
