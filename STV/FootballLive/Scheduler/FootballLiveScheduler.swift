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
        self.leagueSlugs = leagueSlugs
        self.date = date
        restartIfNeeded()
    }

    func setVisible(_ visible: Bool) {
        isVisible = visible
        restartIfNeeded()
    }

    func setForeground(_ foreground: Bool) {
        isForeground = foreground
        restartIfNeeded()
    }

    func stop() {
        loopTask?.cancel()
        loopTask = nil
        store.cancelPendingRefresh()
    }

    private func restartIfNeeded() {
        loopTask?.cancel()
        loopTask = nil
        guard isVisible, isForeground else {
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
                let delay = Self.refreshInterval(for: store.matches)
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

    static func refreshInterval(for matches: [FootballLiveMatch]) -> TimeInterval {
        if matches.contains(where: { [.extraTime, .penalties].contains($0.state) }) { return 10 }
        if matches.contains(where: { $0.state == .live }) { return 20 }
        if matches.contains(where: { $0.state == .halftime }) { return 45 }
        // 临近开赛的场次加快轮询，避免开赛后两三分钟还显示“未开始”。
        let soon = matches.contains { match in
            guard match.state == .scheduled, let kickoff = match.kickoffAt else { return false }
            let delta = kickoff.timeIntervalSinceNow
            return delta < 15 * 60 && delta > -10 * 60
        }
        if soon { return 30 }
        if matches.contains(where: { $0.state == .scheduled }) { return 180 }
        return 600
    }
}
