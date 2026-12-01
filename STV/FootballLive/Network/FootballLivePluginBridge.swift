import Foundation

enum FootballLiveSourceRequestAvailability: Equatable {
    case allowed
    case notStarted
    case kickoffUnknown
    case postMatchExpired
}

enum FootballLiveSourceRequestPolicy {
    static let leadTime: TimeInterval = 2 * 60 * 60
    /// 赛事接口确认完场后保留 1 小时，覆盖颁奖、采访和赛后直播。
    static let postMatchGrace: TimeInterval = 60 * 60

    static func availability(
        for match: FootballLiveMatch,
        now: Date = Date()
    ) -> FootballLiveSourceRequestAvailability {
        switch match.state {
        case .live, .halftime, .extraTime, .penalties, .suspended:
            return .allowed
        case .finished:
            // 以接口确认完场的时间为准，避免用开球时间估算导致加时、点球比赛被提前关闭。
            let finishedAt = match.finishedAt ?? match.receivedAt
            return now < finishedAt.addingTimeInterval(postMatchGrace) ? .allowed : .postMatchExpired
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
        // 线路插件按中文名匹配：联赛与球队都使用展示层已本地化的名称，
        // 英文原名仅用于界面副标题，不参与插件匹配。
        let leagueName = FootballLeagueOption.localizedName(
            for: match.leagueSlug,
            fallback: match.competition.name
        )
        let homeName = match.homeTeam.displayName
        let awayName = match.awayTeam.displayName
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
            home: LiveMatchTeam(name: homeName, logo: match.homeTeam.logoURL?.absoluteString),
            away: LiveMatchTeam(name: awayName, logo: match.awayTeam.logoURL?.absoluteString),
            league: leagueName,
            homeScore: scoreVisible ? match.homeScore : nil,
            awayScore: scoreVisible ? match.awayScore : nil,
            status: status,
            matchDate: date,
            kickoff: kickoff,
            statusText: statusText,
            elapsedTime: match.displayClock
        )
        return HGSeries(
            source: .plugin(pluginID),
            seriesId: "api:\(slug):\(match.providerEventID)",
            title: "\(homeName) vs \(awayName)",
            cover: "",
            orientation: "landscape",
            liveMatch: liveMatch
        )
    }

    @MainActor
    static func fetchDetail(for match: FootballLiveMatch, forceRefresh: Bool = false) async throws -> Source {
        let key = cacheKey(for: match)
        if !forceRefresh, let cached = cache[key],
           Date().timeIntervalSince(cached.savedAt) < cacheLifetime {
            return cached
        }
        try Task.checkCancellation()
        let requestID = UUID()
        requestTokens[key] = requestID
        do {
            let (series, detail) = try await resolveAndLoad(match)
            // A cancelled or superseded request must not repopulate the shared cache.
            try Task.checkCancellation()
            guard requestTokens[key] == requestID else { throw CancellationError() }
            let source = Source(series: series, detail: detail, savedAt: Date())
            cache[key] = source
            requestTokens[key] = nil
            return source
        } catch {
            if requestTokens[key] == requestID { requestTokens[key] = nil }
            throw error
        }
    }

    struct Source {
        let series: HGSeries
        let detail: HGSeriesDetail
        let savedAt: Date
    }

    /// 同一场比赛的线路短时间内不会变化：5 分钟内复用结果，手动刷新可绕过。
    static let cacheLifetime: TimeInterval = 5 * 60

    @MainActor private static var cache: [String: Source] = [:]
    @MainActor private static var requestTokens: [String: UUID] = [:]

    static func cacheKey(for match: FootballLiveMatch) -> String { match.id }

    /// 已缓存的线路（可能过期，用于先渲染再刷新，避免返回详情页时清空重载）。
    /// Prevent an outstanding request from writing cache after its detail screen is gone.
    @MainActor
    static func invalidatePendingRequest(for match: FootballLiveMatch) {
        requestTokens[cacheKey(for: match)] = nil
    }

    @MainActor
    static func cachedSource(for match: FootballLiveMatch) -> Source? {
        cache[cacheKey(for: match)]
    }

    private static func resolveAndLoad(_ match: FootballLiveMatch) async throws -> (HGSeries, HGSeriesDetail) {
        guard let installed = PluginStore.snapshot(pluginID) else {
            throw ProviderError.invalid("尚未安装「足球直播」插件")
        }
        guard installed.enabled else {
            throw ProviderError.invalid("「足球直播」插件已停用")
        }
        guard installed.manifest.type == .video,
              installed.manifest.capabilities.contains("detail"),
              installed.manifest.capabilities.contains("play") else {
            throw ProviderError.invalid("足球直播插件版本不兼容，请更新插件")
        }
        guard let series = makeSeries(for: match) else {
            throw ProviderError.invalid("ESPN 赛事编号或联赛编号无效")
        }

        let provider = JSVideoProvider(source: series.source)
        let detail = try await provider.detail(series)
        guard detail.isLive else {
            throw ProviderError.upstream("足球直播插件没有返回直播频道数据")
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
}

/// 调试用模拟直播线路：没有真实线路时验证 3 条线路列表、内嵌播放与全屏。
/// 在详情页直播区「长按刷新按钮」开启/关闭；使用公共 HLS 测试流，不代表真实比赛信号。
@MainActor
enum FootballLiveMockLines {
    private static let defaultsKey = "stv.football.mockLiveLines"

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: defaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    /// 公共 HLS 测试流（Mux / Apple / Unified Streaming 样例）。
    static let streamURLs: [String] = [
        "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8",
        "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8",
        "https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.ism/.m3u8"
    ]

    /// 3 条模拟线路，每条线路 1 个频道；`vid` 直接保存测试流地址供播放器解析。
    static func detail(for match: FootballLiveMatch) -> HGSeriesDetail? {
        guard let series = FootballLivePluginBridge.makeSeries(for: match) else { return nil }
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
