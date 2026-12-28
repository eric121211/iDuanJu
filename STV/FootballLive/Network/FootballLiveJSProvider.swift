import Foundation

/// Dedicated protocol adapter for PluginType.live. It deliberately does not use the normal
/// video-plugin detail/play contract. PluginRuntime is reused only for the existing QuickJS
/// sandbox, network allow-list, cookies, storage and signature/integrity enforcement.
enum FootballLiveJSProvider {
    static let protocolVersion = 1

    static func status(pluginID: String) async throws -> [String: Any] {
        try await PluginRuntime.call(pluginID, "getStatus", ["protocol": protocolVersion]) as? [String: Any] ?? [:]
    }

    /// 读取插件本地联赛目录；不触发 ESPN、88、JRS 或咪咕网络请求。
    @MainActor
    static func leagueCatalog(pluginID: String = FootballLivePluginBridge.pluginID) async -> [String: FootballLeaguePluginMetadata] {
        guard let installed = PluginStore.snapshot(pluginID),
              installed.enabled,
              installed.manifest.type == .live,
              installed.manifest.capabilities.contains("getLeagueCatalog") else { return [:] }
        do {
            let raw = try await PluginRuntime.call(
                pluginID,
                "getLeagueCatalog",
                ["protocol": protocolVersion],
                timeout: 2,
                countWatchdog: false
            )
            let object = raw as? [String: Any] ?? [:]
            guard object["schemaVersion"] as? Int == 1,
                  let entries = object["leagues"] as? [[String: Any]] else { return [:] }
            var result: [String: FootballLeaguePluginMetadata] = [:]
            for item in entries {
                let slug = PluginOut.s(item["slug"], max: 100)
                let name = PluginOut.s(item["name"], max: 100)
                let abbreviation = PluginOut.s(item["abbreviation"], max: 40)
                let region = PluginOut.s(item["region"], max: 60)
                let containsHan = name.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
                guard !slug.isEmpty, containsHan, !region.isEmpty else { continue }
                result[slug] = FootballLeaguePluginMetadata(
                    name: name,
                    abbreviation: abbreviation,
                    region: region
                )
            }
            return result
        } catch {
            // 插件目录不可用时保留 ESPN 原名和默认地区，绝不阻断赛事加载。
            return [:]
        }
    }

    private struct TeamLocalizationCacheValue {
        let chineseName: String?
    }

    @MainActor private static var teamLocalizationCache: [String: TeamLocalizationCacheValue] = [:]

    /// 一次性批量读取插件本地球队映射。该入口不得请求赛事索引或直播线路。
    @MainActor
    static func localizeTeams(_ teams: [FootballLiveTeam], pluginID: String = FootballLivePluginBridge.pluginID) async -> [String: String] {
        guard let installed = PluginStore.snapshot(pluginID),
              installed.enabled,
              installed.manifest.type == .live,
              installed.manifest.capabilities.contains("localizeTeams") else { return [:] }

        func cacheKey(_ team: FootballLiveTeam) -> String {
            [
                installed.manifest.version,
                team.id,
                FootballTeamNameMap.normalize(team.name),
                FootballTeamNameMap.normalize(team.shortName ?? ""),
                FootballTeamNameMap.normalize(team.abbreviation ?? "")
            ].joined(separator: "|")
        }

        var result: [String: String] = [:]
        var pending: [FootballLiveTeam] = []
        var seen = Set<String>()
        for team in teams {
            guard !team.id.isEmpty, !team.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let key = cacheKey(team)
            if let cached = teamLocalizationCache[key] {
                if let chinese = cached.chineseName { result[team.id] = chinese }
            } else if seen.insert(key).inserted {
                pending.append(team)
            }
        }
        guard !pending.isEmpty else { return result }

        let payload: [[String: Any]] = pending.map { team in
            [
                "id": team.id,
                "name": team.name,
                "shortName": team.shortName ?? "",
                "abbreviation": team.abbreviation ?? ""
            ]
        }
        do {
            let raw = try await PluginRuntime.call(
                pluginID,
                "localizeTeams",
                ["protocol": protocolVersion, "teams": payload],
                timeout: 2,
                countWatchdog: false
            )
            let object = raw as? [String: Any] ?? [:]
            let localized = object["teams"] as? [[String: Any]] ?? []
            var byID: [String: String] = [:]
            for item in localized {
                guard item["confirmed"] as? Bool == true,
                      PluginOut.s(item["source"], max: 40) == "football-team-map" else { continue }
                let id = PluginOut.s(item["id"], max: 160)
                let chinese = PluginOut.s(item["chineseName"], max: 80)
                let containsHan = chinese.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
                guard !id.isEmpty, containsHan else { continue }
                byID[id] = chinese
            }
            for team in pending {
                let key = cacheKey(team)
                let chinese = byID[team.id]
                teamLocalizationCache[key] = TeamLocalizationCacheValue(chineseName: chinese)
                if let chinese { result[team.id] = chinese }
            }
            if teamLocalizationCache.count > 5_000 {
                teamLocalizationCache.removeAll(keepingCapacity: true)
            }
        } catch {
            // 本地化失败不能影响 ESPN 赛事加载；下次批量刷新可再次尝试。
        }
        return result
    }

    static func detail(
        _ series: HGSeries,
        pluginID: String,
        forceRefresh: Bool = false,
        allowPostMatchLive: Bool = false
    ) async throws -> HGSeriesDetail {
        guard let match = series.liveMatch else {
            throw ProviderError.invalid("赛事直播 Provider 缺少 ESPN 比赛上下文")
        }
        let espnMatch = matchPayload(match)
        // getStatus is a local plugin entry point; older v1 plugins may omit messages.
        let pluginStatus = (try? await status(pluginID: pluginID)) ?? [:]
        let matchDate = match.matchDate ?? ""
        let matchesValue = try await PluginRuntime.call(pluginID, "getMatches", [
            "protocol": protocolVersion,
            "date": matchDate,
            "league": match.league ?? "",
            "status": match.status,
            "forceRefresh": forceRefresh,
            "liveFallback": allowPostMatchLive
        ])
        let sourceMatches: [[String: Any]]
        if let array = matchesValue as? [[String: Any]] {
            sourceMatches = array
        } else if let object = matchesValue as? [String: Any] {
            sourceMatches = (object["matches"] as? [[String: Any]]) ?? (object["items"] as? [[String: Any]]) ?? []
        } else {
            sourceMatches = []
        }
        let suppliedMatchMessage = PluginOut.s((matchesValue as? [String: Any])?["message"], max: 180)
        guard !sourceMatches.isEmpty else {
            throw ProviderError.upstream(suppliedMatchMessage.nonEmptyOr(Self.message("no_match", status: pluginStatus, fallback: "暂无直播线路可用")))
        }

        let matchResult = try await PluginRuntime.call(pluginID, "matchEvent", [
            "protocol": protocolVersion,
            "espnMatch": espnMatch,
            "matches": sourceMatches
        ])
        let matched = matchResult as? [String: Any] ?? [:]
        let eventID = PluginOut.s(matched["eventId"] ?? matched["id"], max: 160)
        let isMatched = matched["matched"] as? Bool ?? !eventID.isEmpty
        guard isMatched, !eventID.isEmpty else {
            let supplied = PluginOut.s(matched["message"], max: 180)
            throw ProviderError.upstream(supplied.nonEmptyOr(Self.message("no_match", status: pluginStatus, fallback: "暂无直播线路可用")))
        }

        let channelResult: Any
        do {
            channelResult = try await PluginRuntime.call(pluginID, "getChannels", [
                "protocol": protocolVersion,
                "eventId": eventID,
                "espnMatch": espnMatch
            ])
        } catch {
            // Older v1 plugins throw a raw E_NOT_FOUND string instead of returning NO_CHANNELS.
            let legacyError = error.localizedDescription
            if legacyError.contains("均未返回可用直播频道") || legacyError.contains("没有返回可播放频道") {
                throw ProviderError.upstream(Self.message("no_channels", status: pluginStatus, fallback: "暂无直播线路可用"))
            }
            throw error
        }
        let channelObject = channelResult as? [String: Any] ?? [:]
        let rawLines = (channelObject["lines"] as? [[String: Any]]) ?? []
        let lines: [HGPlayLine] = rawLines.prefix(30).enumerated().compactMap { lineIndex, rawLine in
            let lineID = PluginOut.s(rawLine["id"], max: 120).nonEmptyOr("line-\(lineIndex + 1)")
            let lineName = PluginOut.s(rawLine["name"], max: 60).nonEmptyOr("线路\(lineIndex + 1)")
            let rawChannels = (rawLine["channels"] as? [[String: Any]]) ?? (rawLine["episodes"] as? [[String: Any]]) ?? []
            let channels = rawChannels.prefix(3000).enumerated().compactMap { channelIndex, rawChannel -> HGEpisode? in
                let channelID = PluginOut.s(rawChannel["id"] ?? rawChannel["channelId"], max: 1200)
                guard !channelID.isEmpty else { return nil }
                let title = PluginOut.s(rawChannel["name"] ?? rawChannel["title"], max: 100).nonEmptyOr("频道\(channelIndex + 1)")
                // event ID is carried with the episode so the shared player can resolve it later.
                return HGEpisode(ep: channelIndex + 1, vid: eventID + "|" + channelID, duration: 0, title: title, page: lineID)
            }
            guard !channels.isEmpty else { return nil }
            return HGPlayLine(id: lineID, name: lineName, episodes: channels)
        }
        guard !lines.isEmpty else {
            let supplied = PluginOut.s(channelObject["message"], max: 180)
            throw ProviderError.upstream(supplied.nonEmptyOr(Self.message("no_channels", status: pluginStatus, fallback: "暂无直播线路可用")))
        }
        let channels = lines.first?.episodes ?? []
        let title = PluginOut.s(channelObject["title"], max: 200).nonEmptyOr(series.title)
        return HGSeriesDetail(
            source: series.source,
            seriesId: series.seriesId,
            title: title,
            cover: series.cover,
            desc: PluginOut.s(channelObject["description"], max: 2000),
            author: nil,
            actors: [],
            onlineTime: 0,
            totalEps: channels.count,
            episodes: channels,
            tags: [],
            episodeLabel: allowPostMatchLive ? "赛后直播" : (match.status == "finished" ? "回放" : "直播频道"),
            lines: lines,
            // finished 状态下插件只返回录像回放；宽限期内保留的旧直播详情走缓存，
            // 不会经过这里，因此不能把所有已完赛但仍在播的旧线路误标为 VOD。
            isLive: allowPostMatchLive || match.status != "finished"
        )
    }

    static func message(_ key: String, status: [String: Any], fallback: String) -> String {
        let messages = status["messages"] as? [String: Any] ?? [:]
        let value = PluginOut.s(messages[key], max: 180).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? fallback : value
    }

    static func displayErrorMessage(_ message: String) -> String {
        var value = message.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["上游错误：", "上游错误:", "Upstream error:"] where value.hasPrefix(prefix) {
            value = String(value.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value
    }

    static func resolve(_ series: HGSeries, episode: HGEpisode, pluginID: String) async throws -> [String: Any] {
        let components = episode.vid.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard components.count == 2, !components[0].isEmpty, !components[1].isEmpty else {
            throw ProviderError.invalid("直播频道标识无效")
        }
        let match = series.liveMatch.map(matchPayload) ?? [:]
        // JS 脚本本身有 10s 执行超时，但插件内部网络请求外层没有总超时：挂死时播放会永远转圈。
        // 20s 后抛错，交给线路失败的统一自愈（重解析→换画质→换线路→错误卡）。
        let value = try await Self.withTimeout(20) {
            try await PluginRuntime.call(pluginID, "resolve", [
                "protocol": protocolVersion,
                "eventId": String(components[0]),
                "lineId": episode.page ?? "",
                "channelId": String(components[1]),
                "espnMatch": match
            ])
        }
        return value as? [String: Any] ?? [:]
    }

    private static func withTimeout<T>(_ seconds: TimeInterval, _ op: @escaping () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await op() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw ProviderError.upstream("直播地址解析超时（\(Int(seconds)) 秒），请重试或换线路")
            }
            guard let first = try await group.next() else {
                throw ProviderError.upstream("直播地址解析失败")
            }
            group.cancelAll()
            return first
        }
    }

    private static func matchPayload(_ match: LiveMatchInfo) -> [String: Any] {
        var home: [String: Any] = ["name": match.home.name]
        if let logo = match.home.logo { home["logo"] = logo }
        if let id = match.home.sourceID { home["sourceId"] = id }
        if let abbr = match.home.abbreviation { home["abbreviation"] = abbr }
        var away: [String: Any] = ["name": match.away.name]
        if let logo = match.away.logo { away["logo"] = logo }
        if let id = match.away.sourceID { away["sourceId"] = id }
        if let abbr = match.away.abbreviation { away["abbreviation"] = abbr }
        var result: [String: Any] = [
            "home": home, "away": away, "status": match.status,
            "league": match.league ?? "", "date": match.matchDate ?? "",
            "kickoff": match.kickoff ?? ""
        ]
        if let slug = match.leagueSlug { result["leagueSlug"] = slug }
        if let eventID = match.eventID { result["eventId"] = eventID }
        if let score = match.homeScore { result["homeScore"] = score }
        if let score = match.awayScore { result["awayScore"] = score }
        if let clock = match.elapsedTime { result["elapsedTime"] = clock }
        return result
    }
}
