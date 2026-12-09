import Foundation

@MainActor
final class FootballLiveScheduler {
    private let store: FootballLiveStore
    private var loopTask: Task<Void, Never>?
    /// 快速切 Tab 时的可见性防抖任务，避免每次进出都重建轮询、重复请求。
    private var pendingVisibilityRestart: Task<Void, Never>?
    private static let visibilityRestartDelay: UInt64 = 200_000_000
    private var leagueSlugs: [String] = []
    private var date: Date?
    private var isVisible = false
    private var isForeground = true
    private var needsForegroundReconciliation = false
    /// 冷启动时进程已处于前台，不会收到后台→前台切换；记录当前选择是否已在可见状态下校准过，
    /// 让首次进入赛事首页、切回赛事 Tab 时也能立即校准当天的缓存的比分与状态。
    private var hasReconciledTodayForCurrentSelection = false

    init(store: FootballLiveStore) { self.store = store }

    func configure(leagueSlugs: [String], date: Date? = nil) {
        // 参数未变化时不重启轮询：从详情页返回首页不应再次请求整份赛程。
        guard self.leagueSlugs != leagueSlugs || self.date != date else { return }
        self.leagueSlugs = leagueSlugs
        self.date = date
        hasReconciledTodayForCurrentSelection = false
        restartIfNeeded()
    }

    func setVisible(_ visible: Bool) {
        guard isVisible != visible else { return }
        isVisible = visible
        pendingVisibilityRestart?.cancel()
        pendingVisibilityRestart = nil
        if !visible {
            // 离开赛事页后再次进入时，应重新校准当天缓存状态（即使应用一直处于前台）。
            hasReconciledTodayForCurrentSelection = false
            restartIfNeeded()
            return
        }
        // 快速连续切 Tab 时只在真正停留后启动，避免反复取消/重建和重复批量请求。
        pendingVisibilityRestart = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.visibilityRestartDelay)
            guard !Task.isCancelled else { return }
            self?.pendingVisibilityRestart = nil
            self?.restartIfNeeded()
        }
    }

    func setForeground(_ foreground: Bool) {
        guard isForeground != foreground else { return }
        isForeground = foreground
        if foreground {
            // iOS may suspend this scheduler for hours; mark the next visible run for
            // an authoritative foreground reconciliation rather than trusting its old timer.
            needsForegroundReconciliation = true
        }
        restartIfNeeded()
    }

    func stop() {
        isVisible = false
        hasReconciledTodayForCurrentSelection = false
        pendingVisibilityRestart?.cancel()
        pendingVisibilityRestart = nil
        loopTask?.cancel()
        loopTask = nil
        store.cancelPendingRefresh()
    }

    private func restartIfNeeded() {
        pendingVisibilityRestart?.cancel()
        pendingVisibilityRestart = nil
        loopTask?.cancel()
        loopTask = nil
        guard isVisible, isForeground, !leagueSlugs.isEmpty else {
            store.cancelPendingRefresh()
            return
        }
        let slugs = leagueSlugs
        let selectedDate = date
        // 真实的后台→前台恢复，或今天首次可见激活（冷启动、进入赛事首页、切回赛事 Tab），
        // 都立即用整批 scoreboard 校准当天缓存比分/状态；后者补齐无前后台切换时的隔夜缓存。
        let shouldReconcileForeground = Self.isToday(selectedDate)
            && (needsForegroundReconciliation || !hasReconciledTodayForCurrentSelection)
        let isHistoricalDate = Self.isHistorical(selectedDate)
        loopTask = Task { [weak self, weak store] in
            guard let store else { return }
            if shouldReconcileForeground {
                // Cached cards remain visible while the ESPN batch status reconciliation runs.
                let reconciled = await store.refreshAfterForeground(leagueSlugs: slugs, date: selectedDate)
                // 只有批量状态校准成功才清除标记；任务取消或网络失败都留待轮询重试。
                if reconciled, !Task.isCancelled {
                    self?.needsForegroundReconciliation = false
                    self?.hasReconciledTodayForCurrentSelection = true
                }
            } else {
                await store.load(leagueSlugs: slugs, date: selectedDate)
                if isHistoricalDate {
                    // Historical dates get one status-only batch after cached cards are visible.
                    // Do not run today's live polling/single-fixture correction loop on old dates.
                    await store.refreshHistoricalCachedStatusesIfNeeded(leagueSlugs: slugs, date: selectedDate)
                } else {
                    // Persisted live/overdue fixtures must not wait for the first timer tick.
                    await store.refreshLiveMatches(leagueSlugs: slugs)
                }
            }
            var lastKickoffCorrectionAt = Date()
            var lastFullScoreboardAt = Date()
            if !shouldReconcileForeground, !isHistoricalDate, Self.hasKickoffCorrectionCandidates(store.matches) {
                // Single-event responses can lag right at kickoff; revalidate the full
                // day once so a cached "scheduled" card can become live with its score.
                await store.load(leagueSlugs: slugs, date: selectedDate, forceRefresh: true)
                lastKickoffCorrectionAt = Date()
                lastFullScoreboardAt = Date()
                await store.refreshLiveMatches(leagueSlugs: slugs)
            }
            var failureStreak = 0
            while !Task.isCancelled {
                guard self?.isVisible == true, self?.isForeground == true else { break }
                if isHistoricalDate { break }
                // 完场等不再变化的日期直接沿用已加载数据，不再重复请求；
                // 直播/未开始的赛程继续轮询以刷新比分与状态。
                let needsStatusRetry = Self.isToday(selectedDate)
                    && (self?.needsForegroundReconciliation == true
                        || self?.hasReconciledTodayForCurrentSelection == false)
                guard Self.needsPolling(store.matches) || needsStatusRetry else { break }
                // 连续失败说明 ESPN 限流或网络不可用：指数退避，避免固定 30s 重试
                // 与多级子请求叠加把限流窗口无限拉长（比分卡冻结 15-30 分钟的根源）。
                if store.lastError != nil { failureStreak += 1 } else { failureStreak = 0 }
                let base = needsStatusRetry || store.isStale
                    ? Self.backoffDelay(for: failureStreak)
                    : Self.refreshInterval(for: store.matches)
                // 未开始时段轮询间隔最长 180s，而开球常发生在休眠途中；
                // 把休眠截止到最近一场开球后约 10s，比分卡即可在开球后尽快切到直播态，
                // 不必等完这轮最长 3 分钟的休眠才纠正状态与比分。
                let delay = Self.delayCappedToNextKickoff(in: store.matches, baseDelay: base)
                do {
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                } catch { break }
                guard !Task.isCancelled, self?.isVisible == true, self?.isForeground == true else { break }
                // 后台恢复或首次可见校准若遇到网络/ESPN 临时失败，沿用退避周期重试整联赛批量状态；
                // 这条路径不受单场 4 小时纠偏窗口限制。
                if Self.isToday(selectedDate),
                   self?.needsForegroundReconciliation == true
                       || self?.hasReconciledTodayForCurrentSelection == false {
                    let reconciled = await store.refreshAfterForeground(leagueSlugs: slugs, date: selectedDate)
                    if reconciled, !Task.isCancelled {
                        self?.needsForegroundReconciliation = false
                        self?.hasReconciledTodayForCurrentSelection = true
                    }
                }
                guard !Task.isCancelled else { break }
                // Kickoff correction: while ESPN still reports a kicked-off fixture as
                // scheduled, revalidate the full day at most once a minute. Otherwise the
                // cached card can stay "未开始" forever if the single-event response lags.
                let tickNow = Date()
                if Self.hasKickoffCorrectionCandidates(store.matches, now: tickNow),
                   tickNow.timeIntervalSince(lastKickoffCorrectionAt) >= 60 {
                    await store.load(leagueSlugs: slugs, date: selectedDate, forceRefresh: true)
                    lastKickoffCorrectionAt = Date()
                    lastFullScoreboardAt = Date()
                } else if Self.hasActiveMatches(store.matches, now: tickNow),
                          tickNow.timeIntervalSince(lastFullScoreboardAt) >= 300 {
                    // Low-frequency backstop for live fixtures when the single-event
                    // channel is throttled or its response is stale.
                    await store.load(leagueSlugs: slugs, date: selectedDate, forceRefresh: true)
                    lastFullScoreboardAt = Date()
                }
                // 自动轮询只刷新已缓存赛程中的单场动态状态，不重新下载整天的联赛赛程。
                // 完整赛程仅在首次无缓存、缓存过期、开球纠偏或用户下拉强制刷新时请求。
                await store.refreshLiveMatches(leagueSlugs: slugs)
            }
        }
    }

    /// The app stores the selected local calendar day as a UTC date key.
    /// Compare its UTC components with the device's current local-day components.
    private static func isToday(_ date: Date?) -> Bool {
        guard let date else { return true }
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let selected = utcCalendar.dateComponents([.year, .month, .day], from: date)
        let today = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return selected.year == today.year && selected.month == today.month && selected.day == today.day
    }

    /// Historical selection is compared using the same local-day/UTC-key convention as Store.
    private static func isHistorical(_ date: Date?) -> Bool {
        guard let date else { return false }
        return date < FootballLiveStore.localQueryDate(containing: Date())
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
        // 展示态完全以 ESPN 为准；但开球时间已过的 scheduled 仍要快速轮询，
        // 让单场接口尽快把真实的 live/finished 状态取回来。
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
        if states.contains(.scheduled) {
            let kickoffPassed = matches.contains {
                guard $0.state == .scheduled, let kickoff = $0.kickoffAt else { return false }
                let elapsed = now.timeIntervalSince(kickoff)
                return elapsed >= 0 && elapsed <= 4 * 3600
            }
            return kickoffPassed ? 20 : 180
        }
        return 600
    }

    /// Any fixture that is currently live or in a live window.
    static func hasActiveMatches(_ matches: [FootballLiveMatch], now: Date = Date()) -> Bool {
        matches.contains {
            [.live, .halftime, .extraTime, .penalties].contains($0.displayState(now: now))
                || $0.isLiveWindow(now: now)
                || $0.isKickoffDelayed
        }
    }

    /// A scheduled fixture whose kickoff has passed needs a full-day revalidation
    /// unless/until the upstream actually reports live/finished.
    static func hasKickoffCorrectionCandidates(_ matches: [FootballLiveMatch], now: Date = Date()) -> Bool {
        matches.contains {
            guard $0.state == .scheduled, let kickoff = $0.kickoffAt else { return false }
            let elapsed = now.timeIntervalSince(kickoff)
            return elapsed >= 0 && elapsed <= 4 * 3600
        }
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
