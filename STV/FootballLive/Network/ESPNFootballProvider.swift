import Foundation

enum ESPNFootballProviderError: Error {
    case invalidLeagueSlug
    case invalidEventID
    case invalidResponse
    case invalidHost
    case httpStatus(Int)
}

final class ESPNFootballProvider: FootballLiveScoreboardProviding, FootballLiveMatchDetailProviding, @unchecked Sendable {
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

    func fetchScoreboard(leagueSlug: String, date: Date? = nil) async throws -> [FootballLiveMatch] {
        guard Self.isValidLeagueSlug(leagueSlug), !hosts.isEmpty else {
            throw ESPNFootballProviderError.invalidLeagueSlug
        }
        let data = try await fetchData { host in
            try Self.makeRequest(host: host, leagueSlug: leagueSlug, date: date)
        }
        let payload = try JSONDecoder().decode(ESPNFootballScoreboardDTO.self, from: data)
        return ESPNFootballMapper.map(payload, leagueSlug: leagueSlug)
    }

    func fetchMatchDetail(leagueSlug: String, eventID: String) async throws -> FootballLiveMatchDetail {
        guard Self.isValidLeagueSlug(leagueSlug) else { throw ESPNFootballProviderError.invalidLeagueSlug }
        guard Self.isValidEventID(eventID), !hosts.isEmpty else { throw ESPNFootballProviderError.invalidEventID }
        let data = try await fetchData { host in
            try Self.makeDetailRequest(host: host, leagueSlug: leagueSlug, eventID: eventID)
        }
        let payload = try JSONDecoder().decode(ESPNFootballDetailDTO.self, from: data)
        return ESPNFootballDetailMapper.map(payload, eventID: eventID)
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
                        event["week"] as? [String: Any]
                            .flatMap { $0["text"] as? String },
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
                    variantResult = "\(label)：HTTP 200，\(chinese ? "检测到中文" : "未检测到中文")；\(hostLabel)\(hostNote)"
                    variantResult! += "\n  " + (values.isEmpty ? "关键字段为空" : values.joined(separator: " | "))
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
                let request = try makeRequest(host)
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw ESPNFootballProviderError.invalidResponse
                }
                guard (200..<300).contains(http.statusCode) else {
                    if http.statusCode == 429,
                       let retryAfter = http.value(forHTTPHeaderField: "Retry-After"),
                       let delay = Self.retryDelay(retryAfter), delay > 0 {
                        try await Task.sleep(nanoseconds: UInt64(min(delay, 30) * 1_000_000_000))
                    }
                    throw ESPNFootballProviderError.httpStatus(http.statusCode)
                }
                return data
            } catch {
                if Task.isCancelled { throw CancellationError() }
                if let providerError = error as? ESPNFootballProviderError,
                   case .httpStatus(let code) = providerError, (400..<500).contains(code) {
                    throw error
                }
                lastError = error
                if index == hosts.count - 1 { throw error }
            }
        }
        throw lastError ?? ESPNFootballProviderError.invalidResponse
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
            var utcCalendar = Calendar(identifier: .gregorian)
            utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let start = utcCalendar.date(byAdding: .day, value: -1, to: date) ?? date
            let end = utcCalendar.date(byAdding: .day, value: 1, to: date) ?? date
            let dateRange = "\(formatter.string(from: start))-\(formatter.string(from: end))"
            components.queryItems = [URLQueryItem(name: "dates", value: dateRange)]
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
            $0 == "." || $0 == "-"
        }
    }

    static func isValidEventID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 24 && value.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
    }
}
