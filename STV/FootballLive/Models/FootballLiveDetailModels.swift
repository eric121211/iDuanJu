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

/// 线路状态标识 v1：状态只由真实播放行为回填（点击播放 → 解析中；重解析成功 → 可用；
/// 起播成功 → 播放中；播放失败 → 异常），不做主动网络探测。带 TTL，避免陈旧状态长期占用展示位。
@MainActor
final class FootballLiveLineStatusStore {
    static let shared = FootballLiveLineStatusStore()

    enum Status: String {
        case resolving = "解析中"
        case available = "可用"
        case playing = "播放中"
        case failed = "异常"
    }

    private struct Entry {
        var status: Status
        var updatedAt: Date
    }

    /// 状态记录上限：超出后丢弃过期记录，防止长会话内存增长。
    private static let maxEntries = 256
    private static let ttl: TimeInterval = 10 * 60
    private var entries: [String: Entry] = [:]

    private func key(eventID: String, lineID: String) -> String { "\(eventID)|\(lineID)" }

    func set(_ status: Status, eventID: String, lineID: String) {
        guard !eventID.isEmpty, !lineID.isEmpty else { return }
        entries[key(eventID: eventID, lineID: lineID)] = Entry(status: status, updatedAt: Date())
        if entries.count > Self.maxEntries {
            let cutoff = Date().addingTimeInterval(-Self.ttl)
            entries = entries.filter { $0.value.updatedAt > cutoff }
        }
    }

    func status(eventID: String, lineID: String) -> Status? {
        guard let entry = entries[key(eventID: eventID, lineID: lineID)],
              Date().timeIntervalSince(entry.updatedAt) < Self.ttl else { return nil }
        return entry.status
    }
}
