import Foundation

/// Compatibility gate for the one football plugin exposed to the App.
/// The fixed ID remains temporary until the published source manifest has migrated to type=live.
enum FootballLiveProviderCapability {
    static let legacyPluginID = "com.eric.idj.footballlive"
    static let requiredLiveCapabilities: Set<String> = [
        "getMatches", "matchEvent", "getChannels", "resolve", "getStatus"
    ]

    static func isCompatible(_ plugin: InstalledPlugin) -> Bool {
        let capabilities = Set(plugin.manifest.capabilities)
        if plugin.manifest.type == .live {
            return requiredLiveCapabilities.isSubset(of: capabilities)
        }
        return plugin.id == legacyPluginID
            && plugin.manifest.type == .video
            && capabilities.contains("detail")
            && capabilities.contains("play")
    }
}

enum FootballLiveSourceRequestAvailability: Equatable {
    case allowed
    case notStarted
    case kickoffUnknown
    /// 比赛已取消或延期，不再请求任何直播线路。
    case notPlayable
    case postMatchExpired
}

enum FootballLiveSourceRequestPolicy {
    static let leadTime: TimeInterval = 2 * 60 * 60
    /// 赛事接口确认完场后保留 3 小时，覆盖杯赛颁奖、采访和赛后直播。
    static let postMatchGrace: TimeInterval = 3 * 60 * 60

    static let historicalMatchDurationEstimate: TimeInterval = 3 * 60 * 60

    static func effectiveFinishedAt(for match: FootballLiveMatch) -> Date {
        if let finishedAt = match.finishedAt { return finishedAt }
        if let kickoffAt = match.kickoffAt {
            return kickoffAt.addingTimeInterval(historicalMatchDurationEstimate)
        }
        // 无终场时间、无开球时间时不授予新的宽限期；直接允许后续回放查询。
        return .distantPast
    }

    static func availability(
        for match: FootballLiveMatch,
        now: Date = Date()
    ) -> FootballLiveSourceRequestAvailability {
        switch match.state {
        case .live, .halftime, .extraTime, .penalties, .suspended:
            return .allowed
        case .finished:
            // 已在运行期间观察到完场时，finishedAt 是准确的状态转换时间。
            // 冷启动首次读到历史完赛赛事时没有转换时间，使用开球后 3 小时作为保守终场估计，
            // 避免把本次 receivedAt（只是数据接收时间）误当作完赛时间并重新赠送完整宽限期。
            let finishedAt = effectiveFinishedAt(for: match)
            return now < finishedAt.addingTimeInterval(postMatchGrace) ? .allowed : .postMatchExpired
        case .cancelled, .postponed:
            // 已取消/延期的比赛没有可播信号，不能因为开球时间已过就当作进行中处理。
            return .notPlayable
        default:
            break
        }

        guard let kickoff = match.kickoffAt else { return .kickoffUnknown }
        return kickoff.timeIntervalSince(now) > leadTime ? .notStarted : .allowed
    }
}

/// Adapts an ESPN match to the existing football JS plugin contract.
/// The plugin remains the only owner of 88 Kanqiu discovery, matching and stream resolution.
enum FootballLivePluginBridge {
    static let pluginID = "com.eric.idj.footballlive"

    static func makeSeries(for match: FootballLiveMatch) -> HGSeries? {
        makeSeries(for: match, pluginID: pluginID)
    }

    static func makeSeries(for match: FootballLiveMatch, pluginID: String) -> HGSeries? {
        guard match.providerID == "espn",
              let slug = match.leagueSlug,
              slug.range(of: #"^[a-z0-9._-]+$"#, options: .regularExpression) != nil,
              match.providerEventID.range(of: #"^[A-Za-z0-9._-]{1,128}$"#, options: .regularExpression) != nil else {
            return nil
        }

        let status: String
        switch match.state {
        case .live, .halftime, .extraTime, .penalties, .suspended:
            status = "live"
        case .finished:
            status = "finished"
        default:
            status = "scheduled"
        }

        let scoreVisible = status == "live" || status == "finished"
        let date = format(match.kickoffAt, pattern: "yyyy-MM-dd")
        let kickoff = format(match.kickoffAt, pattern: "HH:mm")
        // 插件负责英文球队名→中文标准名映射；App 必须传 ESPN 原始英文全名。
        let leagueName = FootballLeagueOption.localizedName(
            for: match.leagueSlug,
            fallback: match.competition.name
        )
        let homeName = match.homeTeam.name
        let awayName = match.awayTeam.name
        let statusText: String
        switch match.state {
        case .live: statusText = "进行中"
        case .halftime: statusText = "中场休息"
        case .extraTime: statusText = "加时赛"
        case .penalties: statusText = "点球大战"
        case .suspended: statusText = "比赛中断"
        case .finished: statusText = "完场"
        case .postponed: statusText = "延期"
        case .cancelled: statusText = "取消"
        case .scheduled: statusText = "未开始"
        case .unknown: statusText = match.rawStatus ?? "状态未知"
        }

        let liveMatch = LiveMatchInfo(
            home: LiveMatchTeam(
                name: homeName,
                logo: match.homeTeam.logoURL?.absoluteString,
                sourceID: match.homeTeam.id,
                abbreviation: match.homeTeam.abbreviation
            ),
            away: LiveMatchTeam(
                name: awayName,
                logo: match.awayTeam.logoURL?.absoluteString,
                sourceID: match.awayTeam.id,
                abbreviation: match.awayTeam.abbreviation
            ),
            league: leagueName,
            homeScore: scoreVisible ? match.homeScore : nil,
            awayScore: scoreVisible ? match.awayScore : nil,
            status: status,
            matchDate: date,
            kickoff: kickoff,
            statusText: statusText,
            elapsedTime: match.displayClock,
            leagueSlug: slug,
            eventID: match.providerEventID
        )
        return HGSeries(
            source: .plugin(pluginID),
            seriesId: "api:\(slug):\(match.providerEventID)",
            title: "\(match.homeTeam.displayName) vs \(match.awayTeam.displayName)",
            cover: "",
            orientation: "landscape",
            liveMatch: liveMatch
        )
    }

    @MainActor
    static func fetchDetail(
        for match: FootballLiveMatch,
        forceRefresh: Bool = false,
        allowPostMatchLive: Bool = false
    ) async throws -> Source {
        try await fetchDetail(
            for: match, pluginID: pluginID,
            forceRefresh: forceRefresh, allowPostMatchLive: allowPostMatchLive
        )
    }

    @MainActor
    static func fetchDetail(
        for match: FootballLiveMatch,
        pluginID: String,
        forceRefresh: Bool = false,
        allowPostMatchLive: Bool = false
    ) async throws -> Source {
        let installed = PluginStore.snapshot(pluginID)
        guard let installed else { throw ProviderError.invalid("直播源未安装：\(pluginID)") }
        guard installed.enabled else { throw ProviderError.invalid("直播源已在插件中心停用：\(installed.manifest.name)") }
        guard FootballLiveProviderCapability.isCompatible(installed) else { throw ProviderError.invalid("直播源不兼容：\(installed.manifest.name)") }
        let key = cacheKey(
            for: match,
            pluginID: pluginID,
            version: installed.manifest.version,
            lifecycle: allowPostMatchLive ? "live" : nil
        )
        if !forceRefresh, let cached = cache[key],
           Date().timeIntervalSince(cached.savedAt) < cacheLifetime {
            // 线路缓存只保存频道结构；ESPN 比分/状态在读取时用当前比赛信息重建，避免旧比分进入播放器。
            return refreshed(cached, for: match, pluginID: pluginID)
        }
        try Task.checkCancellation()
        let requestID = UUID()
        requestTokens[key] = requestID
        do {
            let (series, detail) = try await resolveAndLoad(
                match, pluginID: pluginID, forceRefresh: forceRefresh,
                allowPostMatchLive: allowPostMatchLive
            )
            // A cancelled or superseded request must not repopulate the shared cache.
            try Task.checkCancellation()
            guard requestTokens[key] == requestID else { throw CancellationError() }
            let source = Source(
                pluginID: pluginID,
                series: series,
                detail: detail,
                savedAt: Date(),
                isReplay: !detail.isLive
            )
            cache[key] = source
            trimCacheIfNeeded()
            requestTokens[key] = nil
            return source
        } catch {
            if requestTokens[key] == requestID { requestTokens[key] = nil }
            throw error
        }
    }

    // MARK: 线路标识失效自愈（足球专属）

    /// resolve() 返回 E_UNSUPPORTED：插件当前索引已不接受旧 vid（线路详情过期，如双源匹配漂移）。
    /// 原地用旧 vid 重试没有意义；强制重新匹配赛事、派生新线路，用同一线路重试一次 resolve。
    /// 每场比赛 90 秒冷却，避免播放失败阶梯把升级放大成风暴。
    @MainActor private static var escalationStamps: [String: Date] = [:]
    @MainActor private static let escalationCooldown: TimeInterval = 90

    @MainActor
    static func escalatedResolve(_ series: HGSeries, episode: HGEpisode, pluginID: String) async throws -> [String: Any] {
        let key = series.liveMatch?.eventID ?? series.seriesId
        if let stamp = escalationStamps[key], Date().timeIntervalSince(stamp) < escalationCooldown {
            throw ProviderError.upstream("线路标识已过期，请稍后重试或换线路")
        }
        escalationStamps[key] = Date()
        if escalationStamps.count > 128 {
            let cutoff = Date().addingTimeInterval(-escalationCooldown)
            escalationStamps = escalationStamps.filter { $0.value > cutoff }
        }
        guard let eventID = series.liveMatch?.eventID,
              let match = FootballLiveStore.shared.matches.first(where: { $0.providerEventID == eventID }) else {
            throw ProviderError.upstream("线路标识已过期，请返回刷新比赛后重试")
        }
        PluginLog.add(pluginID, "赛事线路：旧线路标识被插件拒绝，重新匹配比赛 \(eventID) 后重试")
        let fresh = try await fetchDetail(for: match, pluginID: pluginID, forceRefresh: true)
        let newEpisode = fresh.detail.episodes.first { $0.page?.isEmpty == false && $0.page == episode.page }
            ?? fresh.detail.episodes.first { $0.title == episode.title }
        guard let newEpisode else {
            throw ProviderError.upstream("重新匹配后未找到原线路，请换其他线路")
        }
        return try await FootballLiveJSProvider.resolve(fresh.series, episode: newEpisode, pluginID: pluginID)
    }

    /// 线路加载总体上限：插件内部请求各自有超时，但一次聚合可能串行多个请求；
    /// 总上限保证 UI 不无限等待，已流式命中的线路由调用方保留展示。
    @MainActor
    static func withTimeout<T>(_ seconds: TimeInterval, _ operation: @escaping () async -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(1, seconds) * 1_000_000_000))
                throw ProviderError.upstream("线路加载超时")
            }
            guard let first = try await group.next() else {
                throw ProviderError.upstream("线路加载超时")
            }
            group.cancelAll()
            return first
        }
    }

    struct Source: Identifiable {
        let pluginID: String
        let series: HGSeries
        let detail: HGSeriesDetail
        let savedAt: Date
        /// 线路发现时的生命周期；完赛后保留的旧直播源不能被误判成 VOD 回放。
        let isReplay: Bool
        var id: String { pluginID }
    }

    /// 同一场比赛的线路短时间内不会变化：5 分钟内复用结果，手动刷新可绕过。
    static let cacheLifetime: TimeInterval = 5 * 60
    /// 缓存最多保留的比赛线路数量；线路详情较大，避免长时间浏览后无限增长。
    private static let cacheLimit = 64

    @MainActor private static var cache: [String: Source] = [:]
    @MainActor private static var requestTokens: [String: UUID] = [:]

    static func cacheKey(for match: FootballLiveMatch) -> String { cacheKey(for: match, pluginID: pluginID, version: PluginStore.snapshot(pluginID)?.manifest.version ?? "unknown") }

    static func cacheKey(
        for match: FootballLiveMatch,
        pluginID: String,
        version: String,
        lifecycle overrideLifecycle: String? = nil
    ) -> String {
        // 线路缓存按比赛身份、Provider 版本和生命周期区分；旧直播与完赛回放独立保存。
        let lifecycle = overrideLifecycle ?? (match.state == .finished ? "replay" : "live")
        let context = [match.id, pluginID, version, lifecycle, String(match.kickoffAt?.timeIntervalSince1970 ?? 0), match.homeTeam.name, match.awayTeam.name, match.leagueSlug ?? ""].joined(separator: "|")
        return context
    }

    /// 用当前 ESPN 比赛信息刷新缓存 Source 的 series，保留已缓存的频道结构。
    @MainActor
    private static func refreshed(_ source: Source, for match: FootballLiveMatch, pluginID: String) -> Source {
        // 旧直播缓存跨入 finished 后必须保留原始 liveMatch.status；
        // 否则插件解析旧频道时可能把它当成回放上下文。
        let series: HGSeries
        if match.state == .finished && !source.isReplay {
            series = source.series
        } else {
            series = makeSeries(for: match, pluginID: pluginID) ?? source.series
        }
        return Source(
            pluginID: source.pluginID,
            series: series,
            detail: source.detail,
            savedAt: source.savedAt,
            isReplay: source.isReplay
        )
    }

    @MainActor
    private static func trimCacheIfNeeded(now: Date = Date()) {
        guard cache.count > cacheLimit else { return }
        // 完赛前的直播线路需跨过 3 小时宽限期继续可用，不能按普通 10 分钟缓存清理。
        let retention = FootballLiveSourceRequestPolicy.postMatchGrace + 3 * 60 * 60
        let cutoff = now.addingTimeInterval(-retention)
        cache = cache.filter { $0.value.savedAt >= cutoff }
        if cache.count > cacheLimit {
            let kept = cache.sorted { $0.value.savedAt > $1.value.savedAt }.prefix(cacheLimit)
            cache = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
    }

    /// 已缓存的线路（可能过期，用于先渲染再刷新，避免返回详情页时清空重载）。
    /// Prevent an outstanding request from writing cache after its detail screen is gone.
    @MainActor
    static func invalidatePendingRequest(for match: FootballLiveMatch) {
        let prefix = match.id + "|"
        requestTokens = requestTokens.filter { !$0.key.hasPrefix(prefix) }
    }

    @MainActor
    static func cachedSource(for match: FootballLiveMatch) -> Source? {
        guard let installed = PluginStore.snapshot(pluginID),
              let cached = cache[cacheKey(for: match, pluginID: pluginID, version: installed.manifest.version)] else { return nil }
        return refreshed(cached, for: match, pluginID: pluginID)
    }

    private static func resolveAndLoad(
        _ match: FootballLiveMatch,
        pluginID: String,
        forceRefresh: Bool,
        allowPostMatchLive: Bool
    ) async throws -> (HGSeries, HGSeriesDetail) {
        guard let series = makeSeries(for: match, pluginID: pluginID) else {
            throw ProviderError.invalid("ESPN 赛事编号或联赛编号无效")
        }

        let detail: HGSeriesDetail
        if let installed = PluginStore.snapshot(pluginID), installed.manifest.type == .live {
            // .live 使用独立赛事协议，不得回退到普通 video 插件的 detail/play 合约。
            detail = try await FootballLiveJSProvider.detail(
                series, pluginID: pluginID,
                forceRefresh: forceRefresh,
                allowPostMatchLive: allowPostMatchLive
            )
        } else {
            // 仅用于固定 ID 的旧版 .video 插件过渡兼容。
            let provider = JSVideoProvider(source: series.source)
            detail = try await provider.detail(series)
        }
        // 完赛赛事可以返回 VOD 回放；两种生命周期都必须包含真实可播放线路。
        let hasPlayableChannels = detail.lines.contains(where: { !$0.episodes.isEmpty }) || !detail.episodes.isEmpty
        guard hasPlayableChannels else {
            throw ProviderError.upstream("赛事源没有返回可播放线路")
        }
        if match.state != .finished && !detail.isLive {
            throw ProviderError.upstream("未完赛赛事不能加载点播回放")
        }
        return (series, detail)
    }

    private static func format(_ date: Date?, pattern: String) -> String? {
        guard let date else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // The plugin's ESPN/88 matching logic deliberately normalizes kickoff to China time (UTC+8).
        formatter.timeZone = TimeZone(secondsFromGMT: 8 * 60 * 60)
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    @MainActor
    static func cachedSources(for match: FootballLiveMatch) -> [Source] {
        cachedSources(for: match, lifecycle: match.state == .finished ? "replay" : "live")
    }

    /// 完赛后仍可读取完赛前缓存的直播线路；该缓存不会被回放查询覆盖。
    @MainActor
    static func cachedLiveSources(for match: FootballLiveMatch) -> [Source] {
        cachedSources(for: match, lifecycle: "live")
    }

    @MainActor
    private static func cachedSources(for match: FootballLiveMatch, lifecycle: String) -> [Source] {
        let pluginID = FootballLivePluginBridge.pluginID
        guard let installed = PluginStore.snapshot(pluginID),
              installed.enabled,
              FootballLiveProviderCapability.isCompatible(installed),
              let cached = cache[cacheKey(
                for: match,
                pluginID: pluginID,
                version: installed.manifest.version,
                lifecycle: lifecycle
              )] else {
            return []
        }
        return [refreshed(cached, for: match, pluginID: pluginID)]
    }
}

/// 一次性恢复 continuation 的线程安全闸门，用于让 Provider 结果与超时/取消赛跑。
private final class SingleResumeGate<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?
    private var settledValue: Value?
    private var isSettled = false

    func attach(_ continuation: CheckedContinuation<Value, Never>) {
        lock.lock()
        if isSettled, let value = settledValue {
            lock.unlock()
            continuation.resume(returning: value)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    @discardableResult
    func settle(_ value: Value) -> Bool {
        lock.lock()
        guard !isSettled else { lock.unlock(); return false }
        isSettled = true
        settledValue = value
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: value)
        return true
    }
}

/// ESPN remains the only match-data authority. The App calls one football plugin; internal line aggregation belongs to that plugin.
@MainActor
enum FootballLiveProviderHub {
    struct Result {
        var sources: [FootballLivePluginBridge.Source]
        var errors: [String]
    }

    /// App 对唯一足球插件调用的总等待上限；JRS/88 各自的超时隔离由插件内部实现。
    private static let providerTimeout: TimeInterval = 30

    private struct Outcome: @unchecked Sendable {
        let pluginID: String
        let source: FootballLivePluginBridge.Source?
        let error: String?
    }

    /// 把可能捕获 @State 的回调包成 Sendable 句柄，回调本身仍在 MainActor 上执行。
    private final class PartialRelay: @unchecked Sendable {
        let handler: (FootballLivePluginBridge.Source) -> Void
        init(_ handler: @escaping (FootballLivePluginBridge.Source) -> Void) {
            self.handler = handler
        }
    }

    static func fetchSources(
        for match: FootballLiveMatch,
        forceRefresh: Bool = false,
        allowPostMatchLive: Bool = false,
        onPartial: ((FootballLivePluginBridge.Source) -> Void)? = nil
    ) async -> Result {
        // ESPN remains the only match authority. App calls exactly one football plugin;
        // JRS/88 aggregation and independent switches belong inside that plugin.
        let pluginID = FootballLivePluginBridge.pluginID
        guard let installed = PluginStore.snapshot(pluginID) else {
            return Result(sources: [], errors: ["足球直播插件尚未安装"])
        }
        guard installed.enabled else {
            return Result(sources: [], errors: ["足球直播插件已在插件管理中停用"])
        }
        guard FootballLiveProviderCapability.isCompatible(installed) else {
            return Result(sources: [], errors: ["足球直播插件版本不兼容，请更新插件"])
        }

        let relay = onPartial.map(PartialRelay.init)
        let outcome = await fetchOutcome(
            for: pluginID, match: match, forceRefresh: forceRefresh,
            allowPostMatchLive: allowPostMatchLive, relay: relay
        )
        return Result(
            sources: outcome.source.map { [$0] } ?? [],
            errors: outcome.error.map { [$0] } ?? []
        )
    }

    /// 给唯一足球插件调用设置总超时。超时或页面取消后立即返回，不再等待无法协作取消的
    /// QuickJS 任务；JRS/88 单线路故障隔离必须由插件内部聚合器负责。
    private static func fetchOutcome(
        for pluginID: String,
        match: FootballLiveMatch,
        forceRefresh: Bool,
        allowPostMatchLive: Bool,
        relay: PartialRelay?
    ) async -> Outcome {
        let cancelledOutcome = Outcome(pluginID: pluginID, source: nil, error: nil)
        guard !Task.isCancelled else { return cancelledOutcome }
        let timeoutOutcome = Outcome(pluginID: pluginID, source: nil, error: "线路加载超时，请重试")
        let gate = SingleResumeGate<Outcome>()
        let loadTask = Task {
            await loadOutcome(
                for: pluginID, match: match, forceRefresh: forceRefresh,
                allowPostMatchLive: allowPostMatchLive, relay: relay
            )
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
                gate.attach(continuation)
                Task {
                    gate.settle(await loadTask.value)
                }
                Task {
                    try? await Task.sleep(nanoseconds: UInt64(providerTimeout * 1_000_000_000))
                    if gate.settle(timeoutOutcome) { loadTask.cancel() }
                }
            }
        } onCancel: {
            if gate.settle(cancelledOutcome) { loadTask.cancel() }
        }
    }

    private static func loadOutcome(
        for pluginID: String,
        match: FootballLiveMatch,
        forceRefresh: Bool,
        allowPostMatchLive: Bool,
        relay: PartialRelay?
    ) async -> Outcome {
        guard let plugin = PluginStore.snapshot(pluginID),
              plugin.enabled,
              FootballLiveProviderCapability.isCompatible(plugin) else {
            return Outcome(pluginID: pluginID, source: nil, error: nil)
        }
        PluginLog.add(pluginID, "赛事线路：开始获取比赛 \(match.providerEventID)")
        do {
            // 健康检查仅用于独立诊断，不应占用首次取线路的总超时预算。
            // 实际线路是否可用，以 detail/getChannels/resolve 的结果为准。
            let source = try await FootballLivePluginBridge.fetchDetail(
                for: match, pluginID: pluginID,
                forceRefresh: forceRefresh,
                allowPostMatchLive: allowPostMatchLive
            )
            guard !Task.isCancelled,
                  PluginStore.snapshot(pluginID)?.enabled == true else {
                return Outcome(pluginID: pluginID, source: nil, error: nil)
            }
            guard !source.detail.lines.isEmpty else {
                PluginLog.add(pluginID, "赛事线路：返回空线路")
                return Outcome(pluginID: pluginID, source: nil, error: nil)
            }
            PluginLog.add(pluginID, "赛事线路：匹配成功，返回 \(source.detail.lines.count) 条线路")
            relay?.handler(source)
            return Outcome(pluginID: pluginID, source: source, error: nil)
        } catch is CancellationError {
            return Outcome(pluginID: pluginID, source: nil, error: nil)
        } catch {
            let message = error.localizedDescription
            PluginLog.add(pluginID, "赛事线路异常：\(message)")
            return Outcome(pluginID: pluginID, source: nil, error: FootballLiveJSProvider.displayErrorMessage(message))
        }
    }
}

/// 调试用模拟直播线路：没有真实线路时验证多 Provider 分组、内嵌播放与全屏。
/// 在详情页直播区「长按刷新按钮」开启/关闭；使用公共 HLS 测试流，不代表真实比赛信号。
@MainActor
enum FootballLiveMockLines {
    static let pluginID = "mock.live"

    /// 仅当前 App 会话有效，避免正式用户误开后在重启后继续看到测试流。
    static var isEnabled = false

    /// 公共 HLS 测试流（Mux / Apple / Unified Streaming 样例）。
    static let streamURLs: [String] = [
        "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8",
        "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8",
        "https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.ism/.m3u8"
    ]

    /// 包装成一个独立 Provider，便于详情页与真实 Provider 共用分组、选中和播放器逻辑。
    static func source(for match: FootballLiveMatch) -> FootballLivePluginBridge.Source? {
        guard let series = FootballLivePluginBridge.makeSeries(for: match, pluginID: pluginID),
              let detail = detail(for: series) else { return nil }
        return FootballLivePluginBridge.Source(
            pluginID: pluginID,
            series: series,
            detail: detail,
            savedAt: Date(),
            isReplay: false
        )
    }

    /// 兼容旧版详情页的调用方式。
    static func detail(for match: FootballLiveMatch) -> HGSeriesDetail? {
        guard let series = FootballLivePluginBridge.makeSeries(for: match) else { return nil }
        return detail(for: series)
    }

    /// 3 条模拟线路，每条线路 1 个频道；`vid` 直接保存测试流地址供播放器解析。
    static func detail(for series: HGSeries) -> HGSeriesDetail? {
        let lines = streamURLs.enumerated().map { index, url in
            HGPlayLine(
                id: "mock-line-\(index + 1)",
                name: "模拟线路 \(index + 1)",
                episodes: [
                    HGEpisode(ep: 1, vid: url, duration: 0, title: "模拟信号 \(index + 1)")
                ]
            )
        }
        guard let first = lines.first else { return nil }
        return HGSeriesDetail(
            source: series.source,
            seriesId: series.seriesId,
            title: series.title,
            author: nil,
            actors: [],
            onlineTime: 0,
            totalEps: 1,
            episodes: first.episodes,
            episodeLabel: "模拟线路",
            lines: lines,
            isLive: true
        )
    }

    static func makeCoordinator(series: HGSeries, line: HGPlayLine) -> PlaybackCoordinator {
        let url = line.episodes.first.flatMap { URL(string: $0.vid) }
            ?? URL(string: streamURLs[0])!
        return PlaybackCoordinator(series: series, resolve: { _ in
            .remote(url, [:])
        })
    }
}
