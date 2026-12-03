import Foundation

/// 详情请求的结果：详情内容 + 同一份响应 header 里的单场快照。
/// 快照随详情一起回写 store，详情页的状态/比分因此与首页共用同一条写入管线。
struct FootballLiveMatchDetailPayload: Sendable {
    let detail: FootballLiveMatchDetail
    let snapshot: FootballLiveMatchSnapshot?
}

protocol FootballLiveMatchDetailProviding: Sendable {
    func fetchMatchDetail(leagueSlug: String, eventID: String) async throws -> FootballLiveMatchDetailPayload
}

protocol FootballLiveMatchSnapshotProviding: Sendable {
    func fetchMatchSnapshot(leagueSlug: String, eventID: String) async throws -> FootballLiveMatchSnapshot
}
