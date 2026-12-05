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
            // Persisted live/overdue fixtures must not wait for the first timer tick.
            await store.refreshLiveMatches(leagueSlugs: slugs)
            var failureStreak = 0
            var lastFullScoreboardAt = Date()
            while !Task.isCancelled {
                guard self?.isVisible == true, self?.isForeground == true else { break }
                // 完场等不再变化的日期直接沿用已加载数据，不再重复请求；
                // 直播/未开始的赛程继续轮询以刷新比分与状态。
                guard Self.needsPolling(store.matches) else { break }
                // 连续失败说明 ESPN 限流或网络不可用：指数退避，避免固定 30s 重试
                // 与多级子请求叠加把限流窗口无限拉长（比分卡冻结 15-30 分钟的根源）。
                if store.lastError != nil { failureStreak += 1 } else { failureStreak = 0 }
                let base = store.isStale ? Self.backoffDelay(for: failureStreak)
                                         : Self.refreshInterval(for: store.matches)
                // 未开始时段轮询间隔最长 180s，而开球常发生在休眠途中；
                // 把休眠截止到最近一场开球后约 10s，比分卡即可在开球后尽快切到直播态，
                // 不必等完这轮最长 3 分钟的休眠才纠正状态与比分。
                let delay = Self.delayCappedToNextKickoff(in: store.matches, baseDelay: base)
                do {
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                } catch { break }
                guard !Task.isCancelled, self?.isVisible == true, self?.isForeground == true else { break }
                let tickNow = Date()
                let hasActiveMatch = store.matches.contains {
                    [.live, .halftime, .extraTime, .penalties].contains($0.displayState(now: tickNow))
                        || $0.isLiveWindow(now: tickNow)
                        || $0.isKickoffDelayed
                }
                // While live, single-event snapshots carry the fast updates. Re-downloading
                // the full day every 20s wastes the shared ESPN budget, so keep a 60s
                // scoreboard backstop for discovery/completeness.
                if !hasActiveMatch || tickNow.timeIntervalSince(lastFullScoreboardAt) >= 60 {
                    await store.load(leagueSlugs: slugs, date: selectedDate, forceRefresh: true)
                    lastFullScoreboardAt = Date()
                }
                // 整批结果可能对个别已开球的场次滞后（同一响应里其余场次是新的）。
                // 所有有效直播场次（含开球宽限后仍 scheduled 的比赛）都走单场接口纠正。
                await store.refreshLiveMatches(leagueSlugs: slugs)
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
        // 轮询节奏按展示态判定：接口停在“未开始”但开球时间已过的比赛按进行中频率刷新，
        // 避免被固定 180s 间隔拖住，比分卡迟迟切不到直播态。
        let states = matches.map { $0.displayState(now: now) }
        if states.contains(where: { [.extraTime, .penalties].contains($0) }) { return 10 }
        if states.contains(.live) { return 20 }
        if states.contains(.halftime) { return 45 }
        // Delayed/suspended fixtures past kickoff stay in the live window and must keep
        // polling so they can flip back to live or finish without waiting 10 minutes.
        if matches.contains(where: { $0.isLiveWindow(now: now) }) { return 20 }
        // A delayed kickoff is displayed under upcoming, but it still needs frequent
        // polling to leave "延迟开球" as soon as ESPN starts the match.
        if matches.contains(where: { $0.isKickoffDelayed }) { return 30 }
        if states.contains(.scheduled) { return 180 }
        return 600
    }

    /// 连续刷新失败时的轮询退避：30s → 60 → 120 → 240 → 300（封顶）。
    /// 成功一次即清零。ESPN 限流窗口通常持续数分钟，退避能让窗口自然过期，
    /// 而不是被固定间隔重试持续命中、把冻结时间拉长到十几分钟。
    static func backoffDelay(for failureStreak: Int) -> TimeInterval {
        switch max(0, failureStreak) {
        case 0: return 30
        case 1: return 60
        case 2: return 120
        case 3: return 240
        default: return 300
        }
    }

    /// 只有直播或未开始的赛程才需要持续轮询；全部完场/延期时停止。
    /// 空结果保持轮询，避免首次请求失败或赛程尚未发布时不再重试。
    /// `.unknown` 也保留轮询，让状态解析暂时失败的比赛有机会自愈。
    static func needsPolling(_ matches: [FootballLiveMatch]) -> Bool {
        guard !matches.isEmpty else { return true }
        return matches.contains {
            [.live, .halftime, .extraTime, .penalties, .scheduled, .suspended, .unknown].contains($0.state)
                || $0.isLiveWindow()
                || $0.isKickoffDelayed
        }
    }

    /// 把本轮休眠截止到最近一场未开球比赛的开球时刻 +10s。
    /// 全部未开始时基础间隔最长 180s，开球恰好落在休眠途中时，比分卡会滞后到下一轮才纠正；
    /// 截断后开球后 ~10s 内必有一次刷新把卡片切到直播态并带出比分。
    static func delayCappedToNextKickoff(
        in matches: [FootballLiveMatch],
        baseDelay: TimeInterval,
        now: Date = Date()
    ) -> TimeInterval {
        var cap = baseDelay
        for match in matches where match.state == .scheduled {
            guard let kickoff = match.kickoffAt else { continue }
            if kickoff > now {
                // 开球前 10s 以内时至少再睡 10s，保证醒来时 ESPN 已开出状态而非恰好踩在开球秒。
                cap = min(cap, max(10, kickoff.timeIntervalSince(now) + 10))
            } else {
                // 刚过开球、展示态尚未切到进行中的窗口（开球后 10 秒）：
                // 在切换点醒来一次，配合单场接口把“未开始”卡片尽快纠正。
                let untilDisplayLive = kickoff.addingTimeInterval(10).timeIntervalSince(now) + 5
                if untilDisplayLive > 0 {
                    cap = min(cap, max(10, untilDisplayLive))
                }
            }
        }
        return cap
    }
}
