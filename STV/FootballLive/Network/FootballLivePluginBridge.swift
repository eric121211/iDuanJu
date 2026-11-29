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

    static func fetchDetail(for match: FootballLiveMatch) async throws -> (series: HGSeries, detail: HGSeriesDetail) {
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
        let series = try await resolve(match, provider: provider)
        let detail = try await provider.detail(series)
        guard detail.isLive else {
            throw ProviderError.upstream("88 看球没有返回本场直播频道")
        }
        return (series, detail)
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
