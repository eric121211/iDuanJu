import Foundation

enum ESPNFootballProviderError: Error {
    case invalidLeagueSlug
    case invalidEventID
    case invalidResponse
    case invalidHost
    case httpStatus(Int)
}

final class ESPNFootballProvider: FootballLiveScoreboardProviding, FootballLiveMatchDetailProviding, FootballLiveMatchSnapshotProviding, @unchecked Sendable {
    static let providerID = "espn"
    private let session: URLSession
    private let hosts: [URL]

    init(session: URLSession? = nil, hosts: [URL] = [
        URL(string: "https://site.api.espn.com")!,
        URL(string: "https://site.web.api.espn.com")!
    ]) {
        if let session { self.session = session }
        else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForResource = 20
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.httpMaximumConnectionsPerHost = 3
            self.session = URLSession(configuration: configuration)
        }
        self.hosts = hosts
    }


    /// Loads ESPN's complete soccer league directory. Directory references are expanded
    /// into league metadata with bounded concurrency and cached for seven days.
    func fetchLeagueCatalog(forceRefresh: Bool = false) async throws -> [FootballLeagueOption] {
        let cacheKey = "football.live.espnLeagueCatalog.v3"
        if !forceRefresh,
           let cachedData = UserDefaults.standard.data(forKey: cacheKey),
           let cachedAt = UserDefaults.standard.object(forKey: cacheKey + ".date") as? Date,
           Date().timeIntervalSince(cachedAt) < 7 * 24 * 60 * 60,
           let cached = try? JSONDecoder().decode([FootballLeagueOption].self, from: cachedData),
           !cached.isEmpty {
            return cached
        }

        guard let directoryURL = URL(string: "https://sports.core.api.espn.com/v2/sports/soccer/leagues") else {
            throw ESPNFootballProviderError.invalidResponse
        }
        var references: [String] = []
        var page = 1
        var pageCount = 1
        repeat {
            try Task.checkCancellation()
            var components = URLComponents(url: directoryURL, resolvingAgainstBaseURL: false)
            components?.queryItems = [
                URLQueryItem(name: "limit", value: "100"),
                URLQueryItem(name: "page", value: String(page))
            ]
            guard let url = components?.url else { throw ESPNFootballProviderError.invalidResponse }
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("iDuanJu/FootballLive", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw ESPNFootballProviderError.invalidResponse
            }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = root["items"] as? [[String: Any]] else {
                throw ESPNFootballProviderError.invalidResponse
            }
            references.append(contentsOf: items.compactMap { $0["$ref"] as? String })
            pageCount = max(1, root["pageCount"] as? Int ?? page)
            page += 1
        } while page <= pageCount && page <= 100

        var slugs: [String] = []
        var seen = Set<String>()
        for reference in references {
            guard let components = URLComponents(string: reference),
                  let slug = components.path.split(separator: "/").last.map(String.init),
                  Self.isValidLeagueSlug(slug), seen.insert(slug).inserted else { continue }
            slugs.append(slug)
        }
        guard !slugs.isEmpty else { throw ESPNFootballProviderError.invalidResponse }

        var options: [FootballLeagueOption] = []
        for start in stride(from: 0, to: slugs.count, by: 8) {
            try Task.checkCancellation()
            let batch = Array(slugs[start..<min(start + 8, slugs.count)])
            let resolved = await withTaskGroup(of: FootballLeagueOption.self, returning: [FootballLeagueOption].self) { group in
                for slug in batch {
                    group.addTask { await self.fetchLeagueOption(slug: slug) }
                }
                var values: [FootballLeagueOption] = []
                for await value in group { values.append(value) }
                return values
            }
            options.append(contentsOf: resolved)
        }

        let sorted = options.sorted {
            if $0.region != $1.region { return $0.region.localizedCompare($1.region) == .orderedAscending }
            return $0.name.localizedCompare($1.name) == .orderedAscending
        }
        if let encoded = try? JSONEncoder().encode(sorted) {
            UserDefaults.standard.set(encoded, forKey: cacheKey)
            UserDefaults.standard.set(Date(), forKey: cacheKey + ".date")
        }
        return sorted
    }

    private func fetchLeagueOption(slug: String) async -> FootballLeagueOption {
        guard let url = URL(string: "https://sports.core.api.espn.com/v2/sports/soccer/leagues/\(slug)") else {
            return FootballLeagueOption(slug: slug, name: slug, region: Self.region(for: slug), abbreviation: nil)
        }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 12
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return FootballLeagueOption(slug: slug, name: slug, region: Self.region(for: slug), abbreviation: nil)
            }
            let name = (json["name"] as? String)
                ?? (json["displayName"] as? String)
                ?? (json["shortName"] as? String)
                ?? (json["abbreviation"] as? String)
                ?? slug
            return FootballLeagueOption(
                slug: slug,
                name: name,
                region: Self.region(for: slug),
                abbreviation: json["abbreviation"] as? String
            )
        } catch {
            return FootballLeagueOption(slug: slug, name: slug, region: Self.region(for: slug), abbreviation: nil)
        }
    }

    private static func region(for slug: String) -> String {
        let prefix = slug.split(separator: ".").first.map(String.init) ?? slug
        if ["uefa", "fifa", "afc", "caf", "concacaf", "conmebol", "ofc", "intl"].contains(prefix) {
            return "洲际赛事 / 国家队"
        }

        // ESPN league slugs generally use a country/association prefix. Keep this
        // mapping explicit and deterministic; ESPN's league endpoint does not expose
        // a dependable country/continent field for every competition.
        let europe: Set<String> = [
            "eng", "esp", "ger", "ita", "fra", "ned", "por", "sco", "tur", "bel",
            "gre", "aut", "sui", "ukr", "rus", "irl", "nir", "wal", "den", "swe",
            "nor", "fin", "isl", "pol", "cze", "svk", "hun", "rou", "bul", "cro",
            "srb", "svn", "bih", "mkd", "alb", "mne", "lux", "mlt", "cyp", "est",
            "lat", "ltu", "geo", "arm", "aze", "isr", "kaz", "and", "far"
        ]
        let asia: Set<String> = [
            "chn", "jpn", "kor", "ind", "tha", "ksa", "qat", "uae", "irn",
            "irq", "uzb", "kgz", "tjk", "tkm", "hkg", "mac", "tpe", "idn", "mys",
            "sgp", "vnm", "phl", "ban", "pak", "nep", "sri", "mng", "bhr", "oma",
            "jor", "lib", "syr", "yem", "afg", "brn", "camb", "lao"
        ]
        let africa: Set<String> = [
            "rsa", "egy", "mar", "nga", "gha", "tun", "sen", "alg", "ang", "cmr",
            "civ", "cod", "cgo", "eth", "gab", "gam", "gui", "ken", "mali", "moz",
            "nam", "niger", "rwa", "slo", "som", "ssd", "sudan", "tza", "uga",
            "zam", "zim", "bfa", "ben", "bot", "bur", "cpv", "cha", "com", "les",
            "mad", "maw", "mau", "sey", "swz", "tog"
        ]
        let northAmerica: Set<String> = [
            "usa", "mex", "can", "crc", "hon", "jam", "pan", "gua", "slv", "cub",
            "hai", "tri", "ber", "nca", "dom", "pur", "atg", "aru", "bah", "bar",
            "blz", "dma", "grn", "skn", "lca", "vin"
        ]
        let southAmerica: Set<String> = [
            "bra", "arg", "col", "chi", "uru", "ecu", "per", "par", "bol", "ven", "guy", "sur"
        ]
        let oceania: Set<String> = ["aus", "nzl", "fij", "png", "sol", "van", "samoa", "tah", "cal"]
        if europe.contains(prefix) { return "欧洲" }
        if asia.contains(prefix) { return "亚洲" }
        if africa.contains(prefix) { return "非洲" }
        if northAmerica.contains(prefix) { return "北美洲" }
        if southAmerica.contains(prefix) { return "南美洲" }
        if oceania.contains(prefix) { return "大洋洲" }
        return "其他地区"
    }

    func fetchScoreboard(leagueSlug: String, date: Date? = nil) async throws -> [FootballLiveMatch] {
        guard Self.isValidLeagueSlug(leagueSlug), !hosts.isEmpty else {
            throw ESPNFootballProviderError.invalidLeagueSlug
        }

        // ESPN's soccer site API has begun rejecting dates=START-END with HTTP 400.
        // Query individual UTC calendar days instead. `date` encodes a local calendar
        // day as UTC midnight; only query the UTC days that day actually touches.
        let queryDates: [Date?] = date.map { Self.utcDaysCovering(localDate: $0).map { Optional($0) } } ?? [nil]
        var batches = await fetchBatches(
            indices: Array(queryDates.indices),
            queryDates: queryDates,
            leagueSlug: leagueSlug
        )
        // 单个日期的超时不应直接决定整场刷新结果：失败日期短暂等待后重试一次。
        let failedIndices = batches.filter { $0.2 != nil }.map(\.0)
        if !failedIndices.isEmpty, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !Task.isCancelled {
                let retried = await fetchBatches(
                    indices: failedIndices,
                    queryDates: queryDates,
                    leagueSlug: leagueSlug
                )
                var byIndex = Dictionary(uniqueKeysWithValues: batches.map { ($0.0, $0) })
                for item in retried { byIndex[item.0] = item }
                batches = queryDates.indices.compactMap { byIndex[$0] }
            }
        }
        try Task.checkCancellation()

        var matches: [FootballLiveMatch] = []
        var seen = Set<String>()
        var failures: [String] = []
        var decodableResponses = 0
        for (_, data, failure) in batches {
            if let failure { failures.append(failure) }
            guard let data else { continue }
            do {
                let payload = try JSONDecoder().decode(ESPNFootballScoreboardDTO.self, from: data)
                decodableResponses += 1
                for match in ESPNFootballMapper.map(payload, leagueSlug: leagueSlug) where seen.insert(match.id).inserted {
                    matches.append(match)
                }
            } catch {
                failures.append(String(describing: error))
            }
        }
        // 只要有一天成功返回，空结果就表示“该日无赛事”。不能因为相邻日期的请求超时，
        // 让整个联赛刷新失败并保留旧的“未开始”快照。
        if decodableResponses == 0, let failure = failures.last {
            throw NSError(domain: "FootballLive.ESPN", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: failure])
        }
        return matches
    }

    private func fetchBatches(
        indices: [Int],
        queryDates: [Date?],
        leagueSlug: String
    ) async -> [(Int, Data?, String?)] {
        await withTaskGroup(of: (Int, Data?, String?).self, returning: [(Int, Data?, String?)].self) { group in
            for index in indices {
                let queryDate = queryDates[index]
                group.addTask {
                    do {
                        let data = try await self.fetchData { host in
                            try Self.makeRequest(host: host, leagueSlug: leagueSlug, date: queryDate)
                        }
                        return (index, data, nil)
                    } catch is CancellationError {
                        return (index, nil, "cancelled")
                    } catch {
                        return (index, nil, String(describing: error))
                    }
                }
            }
            var values: [(Int, Data?, String?)] = []
            for await value in group { values.append(value) }
            return values
        }
    }

    /// 把“本地日历日编码成 UTC 零点”的查询日期展开为覆盖该本地日的 UTC 日期。
    /// 通常 1–2 天（如 UTC+8 的本地日横跨两个 UTC 日），避免每次都固定多查一天。
    private static func utcDaysCovering(localDate date: Date) -> [Date] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let timeZone = TimeZone.autoupdatingCurrent
        // 本地日区间 = [date - 时区偏移, +24h]。DST 切换日两端偏移可能不同，取并集。
        let offsetStart = timeZone.secondsFromGMT(for: date)
        let offsetEnd = timeZone.secondsFromGMT(for: date.addingTimeInterval(86_400))
        let start = date.addingTimeInterval(-Double(max(offsetStart, offsetEnd)))
        let end = date.addingTimeInterval(86_400 - 1 - Double(min(offsetStart, offsetEnd)))
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        var days = [first]
        var day = first
        while day < last, days.count < 3 {
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            days.append(next)
            day = next
        }
        return days
    }

    func fetchMatchDetail(leagueSlug: String, eventID: String) async throws -> FootballLiveMatchDetailPayload {
        guard Self.isValidLeagueSlug(leagueSlug) else { throw ESPNFootballProviderError.invalidLeagueSlug }
        guard Self.isValidEventID(eventID), !hosts.isEmpty else { throw ESPNFootballProviderError.invalidEventID }
        let data = try await fetchData { host in
            try Self.makeDetailRequest(host: host, leagueSlug: leagueSlug, eventID: eventID)
        }
        // 观测时间取响应到达时刻：写入合并用它判断新旧，请求发起时刻会被先发后到的响应误导。
        let receivedAt = Date()
        let payload = try JSONDecoder().decode(ESPNFootballDetailDTO.self, from: data)
        return FootballLiveMatchDetailPayload(
            detail: ESPNFootballDetailMapper.map(payload, eventID: eventID, receivedAt: receivedAt),
            snapshot: ESPNFootballDetailMapper.snapshot(from: payload, receivedAt: receivedAt)
        )
    }

    /// 真正的单场刷新：`/scoreboard/{eventID}` 只返回这一场（实测约 7KB），
    /// 用它替代“拉整个联赛 scoreboard 再筛一场”，也避免 dates= 查询命中 CDN 旧响应。
    func fetchMatchSnapshot(leagueSlug: String, eventID: String) async throws -> FootballLiveMatchSnapshot {
        guard Self.isValidLeagueSlug(leagueSlug) else { throw ESPNFootballProviderError.invalidLeagueSlug }
        guard Self.isValidEventID(eventID), !hosts.isEmpty else { throw ESPNFootballProviderError.invalidEventID }
        let data = try await fetchData { host in
            try Self.makeSnapshotRequest(host: host, leagueSlug: leagueSlug, eventID: eventID)
        }
        // 观测时间取响应到达时刻，保证乱序返回时以“谁先观测到”判定新旧。
        let receivedAt = Date()
        let event = try JSONDecoder().decode(ESPNFootballScoreboardDTO.Event.self, from: data)
        guard let snapshot = ESPNFootballMapper.snapshot(from: event, receivedAt: receivedAt) else {
            throw ESPNFootballProviderError.invalidResponse
        }
        return snapshot
    }

    /// One-shot, user-triggered probe. It does not alter normal scoreboard requests or cached data.
    func diagnoseChineseLanguage(leagueSlug: String = "eng.1") async -> String {
        guard Self.isValidLeagueSlug(leagueSlug) else {
            return "诊断失败：联赛标识无效。"
        }
        guard !hosts.isEmpty else {
            return "诊断失败：ESPN 服务地址不可用。"
        }

        let variants: [(String, String?, String?)] = [
            ("默认", nil, nil),
            ("lang=zh", "zh", nil),
            ("lang=zh-CN", "zh-CN", nil),
            ("lang=zh-Hans", "zh-Hans", nil),
            ("lang=zh&region=cn", "zh", "cn")
        ]
        var lines = ["ESPN 中文参数实测（\(leagueSlug)）"]

        for (label, language, region) in variants {
            var variantResult: String?
            var lastFailure = "所有备用域名均请求失败"

            for (hostIndex, host) in hosts.enumerated() {
                do {
                    var request = try Self.makeRequest(host: host, leagueSlug: leagueSlug, date: nil)
                    guard let originalURL = request.url,
                          var components = URLComponents(url: originalURL, resolvingAgainstBaseURL: false) else {
                        throw ESPNFootballProviderError.invalidResponse
                    }

                    var items = components.queryItems ?? []
                    if let language {
                        items.removeAll { $0.name == "lang" }
                        items.append(URLQueryItem(name: "lang", value: language))
                    }
                    if let region {
                        items.removeAll { $0.name == "region" }
                        items.append(URLQueryItem(name: "region", value: region))
                    }
                    components.queryItems = items
                    guard let url = components.url else {
                        throw ESPNFootballProviderError.invalidResponse
                    }
                    request.url = url
                    request.timeoutInterval = 15

                    let (data, response) = try await session.data(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw ESPNFootballProviderError.invalidResponse
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        lastFailure = "HTTP \(http.statusCode)（\(host.host ?? "未知域名")）"
                        continue
                    }
                    guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let events = root["events"] as? [[String: Any]],
                          let event = events.first else {
                        variantResult = "\(label)：HTTP 200，但未找到赛事数据（\(host.host ?? "未知域名")）"
                        break
                    }

                    let competition = (event["competitions"] as? [[String: Any]])?.first
                    let competitors = competition?["competitors"] as? [[String: Any]] ?? []
                    let teams = competitors.compactMap { competitor -> String? in
                        guard let team = competitor["team"] as? [String: Any] else { return nil }
                        let names = ["displayName", "shortDisplayName", "name", "abbreviation"]
                            .compactMap { team[$0] as? String }
                            .filter { !$0.isEmpty }
                        return names.isEmpty ? nil : names.joined(separator: " / ")
                    }
                    let status = competition?["status"] as? [String: Any]
                    let statusType = status?["type"] as? [String: Any]
                    let league = event["season"] as? [String: Any]
                    let values = [
                        event["name"] as? String,
                        event["shortName"] as? String,
                        (event["week"] as? [String: Any])?["text"] as? String,
                        competition?["name"] as? String,
                        competition?["shortName"] as? String,
                        league?["name"] as? String,
                        teams.joined(separator: " | "),
                        statusType?["description"] as? String,
                        statusType?["detail"] as? String,
                        statusType?["shortDetail"] as? String
                    ].compactMap { $0 }.filter { !$0.isEmpty }

                    let chinese = values.contains { value in
                        value.unicodeScalars.contains {
                            let scalar = Int($0.value)
                            return (0x3400...0x4DBF).contains(scalar) ||
                                   (0x4E00...0x9FFF).contains(scalar) ||
                                   (0xF900...0xFAFF).contains(scalar)
                        }
                    }
                    let hostLabel = host.host ?? "未知域名"
                    let hostNote = hostIndex > 0 ? "（备用域名）" : ""
                    variantResult = "\(label)：HTTP 200，\(chinese ? "检测到中文" : "未检测到中文")；\(hostLabel)\(hostNote)" +
                        "\n  " + (values.isEmpty ? "关键字段为空" : values.joined(separator: " | "))
                    break
                } catch {
                    lastFailure = "\(error.localizedDescription)（\(host.host ?? "未知域名")）"
                }
            }

            lines.append(variantResult ?? "\(label)：请求失败，\(lastFailure)")
        }

        lines.append("说明：本测试逐个尝试 ESPN 域名，成功后停止切换。中文检测仅代表返回字段中出现汉字，无法单凭响应证明服务端接受或应用了 lang/region 参数；本次也只检测比分列表字段。")
        return lines.joined(separator: "\n")
    }

    private func fetchData(makeRequest: (URL) throws -> URLRequest) async throws -> Data {
        var lastError: Error?
        for (index, host) in hosts.enumerated() {
            try Task.checkCancellation()
            do {
                return try await fetchData(from: host, makeRequest: makeRequest)
            } catch {
                if Task.isCancelled { throw CancellationError() }
                // A 400/404 can be host-specific for ESPN's site API. Try the
                // alternate ESPN host before reporting the league as unavailable.
                lastError = error
                if index == hosts.count - 1 { throw error }
            }
        }
        throw lastError ?? ESPNFootballProviderError.invalidResponse
    }

    /// 命中 429 时按 Retry-After 等待并原地重试一次，再切到备用域名。
    private func fetchData(
        from host: URL,
        makeRequest: (URL) throws -> URLRequest,
        isRetry: Bool = false
    ) async throws -> Data {
        let request = try makeRequest(host)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ESPNFootballProviderError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 429, !isRetry,
               let retryAfter = http.value(forHTTPHeaderField: "Retry-After"),
               let delay = Self.retryDelay(retryAfter), delay > 0 {
                try await Task.sleep(nanoseconds: UInt64(min(delay, 30) * 1_000_000_000))
                try Task.checkCancellation()
                return try await fetchData(from: host, makeRequest: makeRequest, isRetry: true)
            }
            throw ESPNFootballProviderError.httpStatus(http.statusCode)
        }
        return data
    }

    static func makeRequest(host: URL, leagueSlug: String, date: Date?) throws -> URLRequest {
        guard host.scheme?.lowercased() == "https", host.host != nil else {
            throw ESPNFootballProviderError.invalidHost
        }
        guard isValidLeagueSlug(leagueSlug),
              var components = URLComponents(url: host, resolvingAgainstBaseURL: false) else {
            throw ESPNFootballProviderError.invalidLeagueSlug
        }
        components.path = "/apis/site/v2/sports/soccer/\(leagueSlug)/scoreboard"
        if let date {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyyMMdd"
            // ESPN soccer scoreboard reliably accepts a single YYYYMMDD date.
            // Multi-day date ranges have been returning HTTP 400 on the site API.
            components.queryItems = [URLQueryItem(name: "dates", value: formatter.string(from: date))]
        }
        return try makeGETRequest(components: components)
    }

    static func makeDetailRequest(host: URL, leagueSlug: String, eventID: String) throws -> URLRequest {
        guard host.scheme?.lowercased() == "https", host.host != nil else {
            throw ESPNFootballProviderError.invalidHost
        }
        guard isValidLeagueSlug(leagueSlug), isValidEventID(eventID),
              var components = URLComponents(url: host, resolvingAgainstBaseURL: false) else {
            throw ESPNFootballProviderError.invalidEventID
        }
        components.path = "/apis/site/v2/sports/soccer/\(leagueSlug)/summary"
        components.queryItems = [URLQueryItem(name: "event", value: eventID)]
        return try makeGETRequest(components: components)
    }

    static func makeSnapshotRequest(host: URL, leagueSlug: String, eventID: String) throws -> URLRequest {
        guard host.scheme?.lowercased() == "https", host.host != nil else {
            throw ESPNFootballProviderError.invalidHost
        }
        guard isValidLeagueSlug(leagueSlug), isValidEventID(eventID),
              var components = URLComponents(url: host, resolvingAgainstBaseURL: false) else {
            throw ESPNFootballProviderError.invalidEventID
        }
        components.path = "/apis/site/v2/sports/soccer/\(leagueSlug)/scoreboard/\(eventID)"
        return try makeGETRequest(components: components)
    }

    private static func makeGETRequest(components: URLComponents) throws -> URLRequest {
        guard let url = components.url else { throw ESPNFootballProviderError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("iDuanJu/FootballLive", forHTTPHeaderField: "User-Agent")
        return request
    }

    private static func retryDelay(_ value: String) -> TimeInterval? {
        if let seconds = TimeInterval(value) { return seconds }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        return formatter.date(from: value)?.timeIntervalSinceNow
    }

    static func isValidLeagueSlug(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 32 else { return false }
        return value.unicodeScalars.allSatisfy {
            ($0.value >= 48 && $0.value <= 57) ||
            ($0.value >= 65 && $0.value <= 90) ||
            ($0.value >= 97 && $0.value <= 122) ||
            $0 == "." || $0 == "-" || $0 == "_"
        }
    }

    static func isValidEventID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 24 && value.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
    }
}
