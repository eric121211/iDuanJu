import Foundation

@MainActor
final class FootballLiveScheduler {
    private let store: FootballLiveStore
    private var loopTask: Task<Void, Never>?
    private var leagueSlugs: [String] = []
    private var date: Date?
    private var isVisible = false
    private var isForeground = true

    init(store: FootballLiveStore) { self.store = store }

    func configure(leagueSlugs: [String], date: Date? = nil) {
        // 参数未变化时不重启轮询：从详情页返回首页不应再次请求整份赛程。
        guard self.leagueSlugs != leagueSlugs || self.date != date else { return }
        self.leagueSlugs = leagueSlugs
        self.date = date
        restartIfNeeded()
    }

    func setVisible(_ visible: Bool) {
        guard isVisible != visible else { return }
        isVisible = visible
        restartIfNeeded()
    }

    func setForeground(_ foreground: Bool) {
        guard isForeground != foreground else { return }
        isForeground = foreground
        restartIfNeeded()
    }

    func stop() {
        isVisible = false
        loopTask?.cancel()
        loopTask = nil
        store.cancelPendingRefresh()
    }

    private func restartIfNeeded() {
        loopTask?.cancel()
        loopTask = nil
        guard isVisible, isForeground, !leagueSlugs.isEmpty else {
            store.cancelPendingRefresh()
            return
        }
        let slugs = leagueSlugs
        let selectedDate = date
        loopTask = Task { [weak self, weak store] in
            guard let store else { return }
            await store.load(leagueSlugs: slugs, date: selectedDate)
            while !Task.isCancelled {
                guard self?.isVisible == true, self?.isForeground == true else { break }
                // 完场等不再变化的日期直接沿用已加载数据，不再重复请求；
                // 直播/未开始的赛程继续轮询以刷新比分与状态。
                guard Self.needsPolling(store.matches) else { break }
                // 上一次刷新失败时快速重试，避免首页长时间停留在旧的“未开始”快照。
                let delay = store.isStale ? 30 : Self.refreshInterval(for: store.matches)
                do {
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                } catch { break }
                guard !Task.isCancelled, self?.isVisible == true, self?.isForeground == true else { break }
                await store.load(leagueSlugs: slugs, date: selectedDate, forceRefresh: true)
            }
        }
    }

    /// Refresh detailed commentary/events while a match is active; stop polling completed fixtures.
    static func detailRefreshInterval(for state: FootballLiveMatchState) -> TimeInterval? {
        switch state {
        case .live, .extraTime, .penalties, .suspended: return 60
        case .halftime: return 120
        default: return nil
        }
    }

    /// 首页调度器刷新后，详情页在该时长内直接复用比分数据，避免重复请求同一份 scoreboard。
    static let sharedScoreboardFreshness: TimeInterval = 30

    static func refreshInterval(for matches: [FootballLiveMatch], now: Date = Date()) -> TimeInterval {
        if matches.contains(where: { [.extraTime, .penalties].contains($0.state) }) { return 10 }
        if matches.contains(where: { $0.state == .live }) { return 20 }
        if matches.contains(where: { $0.state == .halftime }) { return 45 }
        // 已过开球时间但仍标记为未开始的比赛，缩短轮询间隔以便尽快纠正状态。
        if matches.contains(where: { $0.state == .scheduled && ($0.kickoffAt.map { $0 < now } ?? false) }) { return 60 }
        if matches.contains(where: { $0.state == .scheduled }) { return 180 }
        return 600
    }

    /// 只有直播或未开始的赛程才需要持续轮询；全部完场/延期时停止。
    /// 空结果保持轮询，避免首次请求失败或赛程尚未发布时不再重试。
    /// `.unknown` 也保留轮询，让状态解析暂时失败的比赛有机会自愈。
    static func needsPolling(_ matches: [FootballLiveMatch]) -> Bool {
        guard !matches.isEmpty else { return true }
        return matches.contains {
            [.live, .halftime, .extraTime, .penalties, .scheduled, .suspended, .unknown].contains($0.state)
        }
    }
}
