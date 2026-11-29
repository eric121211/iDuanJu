import Foundation

enum FootballLiveSourceRequestAvailability: Equatable {
    case allowed
    case notStarted
    case kickoffUnknown
}

enum FootballLiveSourceRequestPolicy {
    static let leadTime: TimeInterval = 2 * 60 * 60

    static func availability(
        for match: FootballLiveMatch,
        now: Date = Date()
    ) -> FootballLiveSourceRequestAvailability {
        switch match.state {
        case .finished, .live, .halftime, .extraTime, .penalties, .suspended:
            // Finished matches may still have award ceremonies, interviews, or post-match streams.
            return .allowed
        default:
            break
        }

        guard let kickoff = match.kickoffAt else { return .kickoffUnknown }
        return kickoff.timeIntervalSince(now) > leadTime ? .notStarted : .allowed
    }
}

/// jrs33 负责赛程/比分，播放仍然交给「足球直播」插件（88 看球）。
/// 两边都是中文队名，这里按队名匹配到 88 的比赛条目，再复用插件已有的线路解析。
enum FootballLivePluginBridge {
    static let pluginID = "com.eric.idj.footballlive"

    struct Source {
        let series: HGSeries
        let detail: HGSeriesDetail
        let savedAt: Date
    }

    /// 同一场比赛的线路短时间内不会变化：5 分钟内复用结果，手动刷新可绕过。
    static let cacheLifetime: TimeInterval = 5 * 60

    @MainActor private static var cache: [String: Source] = [:]

    static func cacheKey(for match: FootballLiveMatch) -> String { match.id }

    /// 已缓存的线路（可能过期，用于先渲染再刷新，避免返回详情页时清空重载）。
    @MainActor
    static func cachedSource(for match: FootballLiveMatch) -> Source? {
        cache[cacheKey(for: match)]
    }

    @MainActor
    static func fetchDetail(for match: FootballLiveMatch, forceRefresh: Bool = false) async throws -> Source {
        let key = cacheKey(for: match)
        if !forceRefresh, let cached = cache[key],
           Date().timeIntervalSince(cached.savedAt) < cacheLifetime {
            return cached
        }
        let (series, detail) = try await resolveAndLoad(match)
        let source = Source(series: series, detail: detail, savedAt: Date())
        cache[key] = source
        return source
    }

    /// 首页加载后为正在直播的比赛预取线路；已有缓存的跳过，插件线程串行执行。
    @MainActor
    static func prefetchLiveSources(for matches: [FootballLiveMatch]) async {
        guard PluginStore.snapshot(pluginID)?.enabled == true else { return }
        for match in matches {
            guard !Task.isCancelled else { return }
            guard FootballLiveSourceRequestPolicy.availability(for: match) == .allowed,
                  cachedSource(for: match) == nil else { continue }
            _ = try? await fetchDetail(for: match)
        }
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

        let provider = JSVideoProvider(source: .plugin(pluginID))
        // 插件「直播来源」设置：仅 jrs 时不再回退 88，避免把 jrs 的失败误报成 88 匹配失败。
        let sourceMode = installed.settings["source"] ?? ""
        var jrsError: Error?
        if sourceMode != "仅 88" {
            if let series = jrsSeries(for: match) {
                do {
                    let detail = try await provider.detail(series)
                    if detail.isLive, !detail.lines.isEmpty {
                        return (series, detail)
                    }
                    jrsError = ProviderError.upstream("jrs 没有返回本场直播线路")
                    PluginLog.add(pluginID, "赛事中心：jrs 返回 0 条线路（steamId \(series.seriesId)）")
                } catch {
                    jrsError = error
                    PluginLog.add(pluginID, "赛事中心：jrs 线路失败（steamId \(series.seriesId)）\(error.localizedDescription)")
                }
            } else {
                jrsError = ProviderError.upstream("该场比赛没有 jrs 线路编号")
                PluginLog.add(pluginID, "赛事中心：本场没有 jrs steamId，已跳过 jrs")
            }
        }
        if sourceMode == "仅 jrs" {
            throw jrsError ?? ProviderError.upstream("jrs 暂无本场直播线路")
        }
        PluginLog.add(pluginID, "赛事中心：jrs 未成功，回退 88 匹配")
        let series = try await resolve(match, provider: provider)
        let detail = try await provider.detail(series)
        guard detail.isLive else {
            throw ProviderError.upstream("88 看球没有返回本场直播频道")
        }
        return (series, detail)
    }

    /// jrs 赛程中的 `steamId` 对应 sportsteam 赛事页，插件据此返回全部直播线路。
    private static func jrsSeries(for match: FootballLiveMatch) -> HGSeries? {
        guard let steamID = match.steamID?.trimmingCharacters(in: .whitespacesAndNewlines),
              steamID.range(of: #"^\d{4,12}$"#, options: .regularExpression) != nil else { return nil }
        let status: String
        switch match.state {
        case .live, .halftime, .extraTime, .penalties, .suspended: status = "live"
        case .finished: status = "finished"
        default: status = "scheduled"
        }
        let scoreVisible = status != "scheduled"
        let liveMatch = LiveMatchInfo(
            home: LiveMatchTeam(name: match.homeTeam.name, logo: match.homeTeam.logoURL?.absoluteString),
            away: LiveMatchTeam(name: match.awayTeam.name, logo: match.awayTeam.logoURL?.absoluteString),
            league: match.competition.name,
            homeScore: scoreVisible ? match.homeScore : nil,
            awayScore: scoreVisible ? match.awayScore : nil,
            status: status,
            statusText: match.displayClock
        )
        return HGSeries(
            source: .plugin(pluginID),
            seriesId: "jrs:\(steamID)",
            title: "\(match.homeTeam.name) vs \(match.awayTeam.name)",
            cover: "",
            orientation: "landscape",
            liveMatch: liveMatch
        )
    }

    private static func resolve(_ match: FootballLiveMatch, provider: JSVideoProvider) async throws -> HGSeries {
        let keywords = [match.homeTeam.name, match.awayTeam.name].filter { !$0.isEmpty }
        for keyword in keywords {
            guard let page = try? await provider.search(keyword, page: 1) else { continue }
            if let item = page.items.first(where: { sameMatch($0, match) }) {
                return item
            }
        }
        throw ProviderError.upstream("88 看球暂未匹配到本场比赛")
    }

    private static func sameMatch(_ series: HGSeries, _ match: FootballLiveMatch) -> Bool {
        guard let live = series.liveMatch else { return false }
        let home = normalize(live.home.name)
        let away = normalize(live.away.name)
        let targetHome = normalize(match.homeTeam.name)
        let targetAway = normalize(match.awayTeam.name)
        guard !home.isEmpty, !away.isEmpty, !targetHome.isEmpty, !targetAway.isEmpty else { return false }
        let direct = sameTeam(home, targetHome) && sameTeam(away, targetAway)
        let reverse = sameTeam(home, targetAway) && sameTeam(away, targetHome)
        return direct || reverse
    }

    private static func normalize(_ value: String) -> String {
        var text = value.lowercased()
        for token in ["足球俱乐部", "俱乐部", "足球", "fc", "cf", "afc", "sc", "club", "队", " ", "·", "-"] {
            text = text.replacingOccurrences(of: token, with: "")
        }
        return text.filter { $0.isLetter || $0.isNumber }
    }

    private static func sameTeam(_ lhs: String, _ rhs: String) -> Bool {
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        if lhs == rhs { return true }
        guard min(lhs.count, rhs.count) >= 2 else { return false }
        return lhs.contains(rhs) || rhs.contains(lhs)
    }
}
