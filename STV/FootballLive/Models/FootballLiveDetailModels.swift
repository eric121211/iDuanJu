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
    /// 双方当前联赛排名（teamID → 名次），来自 summary 自带的 standings 节点；比分卡徽章展示用。
    var teamRanks: [String: Int] = [:]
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

/// 赛事直播线路健康状态：只区分正常/异常，不把解析过程或当前播放状态混入线路状态。
/// 不主动探测线路；播放器成功起播后标记正常，播放失败后标记异常。
/// 退出播放器不会清除异常，只有后续成功起播才恢复正常。
@MainActor
final class FootballLiveLineStatusStore {
    static let shared = FootballLiveLineStatusStore()

    enum Status: String {
        case normal = "正常"
        case abnormal = "异常"
    }

    private struct Entry {
        var status: Status
        var updatedAt: Date
    }

    /// 限制长会话内存占用；只淘汰最早更新的记录，不因退出播放器或时间经过而自动清除异常。
    private static let maxEntries = 256
    private var entries: [String: Entry] = [:]

    private func key(eventID: String, lineID: String) -> String { "\(eventID)|\(lineID)" }

    func set(_ status: Status, eventID: String, lineID: String) {
        guard !eventID.isEmpty, !lineID.isEmpty else { return }
        entries[key(eventID: eventID, lineID: lineID)] = Entry(status: status, updatedAt: Date())
        if entries.count > Self.maxEntries {
            let oldestKeys = entries
                .sorted { $0.value.updatedAt < $1.value.updatedAt }
                .prefix(entries.count - Self.maxEntries)
                .map(\.key)
            for key in oldestKeys {
                entries.removeValue(forKey: key)
            }
        }
    }

    func status(eventID: String, lineID: String) -> Status? {
        entries[key(eventID: eventID, lineID: lineID)]?.status
    }
}
