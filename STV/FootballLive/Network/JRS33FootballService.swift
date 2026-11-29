import Foundation

/// jrs33.com 公开页面数据源。
///
/// 赛程列表来自 `index.js`（一段 `document.write` 的静态 HTML 快照），
/// 实时比分/状态快照来自 `tmp/event?type=zqlq`（AES-128-ECB 加密的 JSON）。
/// 只做只读解析，不执行任何页面脚本。
struct JRS33FootballService: @unchecked Sendable {
    static let providerID = "jrs33"

    private static let listURL = URL(string: "https://im-imgs-bucket.oss-accelerate.aliyuncs.com/index.js")!
    private static let eventURL = URL(string: "https://im-imgs-bucket.oss-accelerate.aliyuncs.com/tmp/event?type=zqlq")!
    private static let aesKey = Data("abcdabcdabcdabcd".utf8)
    private static let china = TimeZone(secondsFromGMT: 8 * 60 * 60)!

    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForResource = 20
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: configuration)
        }
    }

    func fetchMatches() async throws -> [FootballLiveMatch] {
        let list = try await fetch(Self.listURL)
        let events = (try? await fetch(Self.eventURL)) ?? Data()
        let base = parseList(String(decoding: list, as: UTF8.self))
        let live = parseEvents(String(decoding: events, as: UTF8.self))
        let merged = base.map { apply(live[$0.providerEventID], to: $0) }
        return merged.sorted {
            switch ($0.kickoffAt, $1.kickoffAt) {
            case let (a?, b?): return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.id < $1.id
            }
        }
    }

    // MARK: - Networking

    private func fetch(_ url: URL) async throws -> Data {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.queryItems = (components.queryItems ?? []) +
            [URLQueryItem(name: "_", value: String(Int(Date().timeIntervalSince1970)))]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.7 Mobile/15E148 Safari/604.1",
                         forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw JRS33Error.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        return data
    }

    // MARK: - 赛程列表

    private struct LiveRow {
        var status: Int
        var s1: Int?
        var s2: Int?
        var hs1: Int?
        var hs2: Int?
        var corner1: Int?
        var corner2: Int?
        /// 当前阶段开始时间（上半场开球 / 下半场开球），用于本地推算进行分钟。
        var start: Date?
        var clock: String?
    }

    private func parseList(_ raw: String) -> [FootballLiveMatch] {
        let html = decodeWrites(raw)
        let blocks = html.regexMatches(#"<ul class="item play[^"]*"[^>]*data-lid="[^"]+"[\s\S]*?</ul>"#)
        var matches: [FootballLiveMatch] = []
        for block in blocks {
            guard let text = html.substring(block) else { continue }
            guard let lid = text.firstCapture(#"data-lid=["]([^"]+)["]"#) else { continue }
            let parts = lid.split(separator: ",").map(String.init)
            // data-lid = "<matchId>,<sportId>,<id2>"，只保留足球（sportId = 1）。
            guard parts.count >= 2, parts[1] == "1", let matchID = parts.first, !matchID.isEmpty else { continue }

            let league = (text.firstCapture(#"<li class="lab_events"[^>]*>[\s\S]*?<span class="name">([^<]+)</span>"#) ?? "")
                .htmlDecoded.trimmingCharacters(in: .whitespacesAndNewlines)
            let timeText = text.firstCapture(#"<li class="lab_time">([^<]+)</li>"#) ?? ""
            let homeName = (text.firstCapture(#"<li class="lab_team_home"[\s\S]*?<strong class="name">([^<]*)</strong>"#) ?? "")
                .htmlDecoded.trimmingCharacters(in: .whitespacesAndNewlines)
            let awayName = (text.firstCapture(#"<li class="lab_team_away"[\s\S]*?<strong class="name">([^<]*)</strong>"#) ?? "")
                .htmlDecoded.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !homeName.isEmpty, !awayName.isEmpty else { continue }

            let homeLogo = text.firstCapture(#"<li class="lab_team_home"[\s\S]*?<img[^>]+src=["]([^"]+)["]"#)
            let awayLogo = text.firstCapture(#"<li class="lab_team_away"[\s\S]*?<img[^>]+src=["]([^"]+)["]"#)
            // line1/line2/line3 指向同一个 sportsteam 赛事页；取任意一条线路的 steamId。
            let steamID = text.firstCapture(#"getPlayUrl\(["]line\d+["],\s*["](\d+)["]\)"#)

            let competitionName = league.isEmpty ? "足球" : league
            matches.append(FootballLiveMatch(
                id: "\(Self.providerID):\(matchID)",
                providerID: Self.providerID,
                providerEventID: matchID,
                leagueSlug: competitionName,
                competition: FootballLiveCompetition(id: competitionName, name: competitionName,
                                                     abbreviation: nil, logoURL: nil, seasonYear: nil),
                kickoffAt: Self.kickoff(timeText),
                homeTeam: FootballLiveTeam(id: "\(Self.providerID):\(matchID):home", name: homeName,
                                           shortName: nil, abbreviation: nil, logoURL: Self.url(homeLogo)),
                awayTeam: FootballLiveTeam(id: "\(Self.providerID):\(matchID):away", name: awayName,
                                           shortName: nil, abbreviation: nil, logoURL: Self.url(awayLogo)),
                homeScore: nil,
                awayScore: nil,
                state: .scheduled,
                periodNumber: nil,
                period: .unknown,
                elapsedSeconds: nil,
                displayClock: nil,
                events: [],
                homeStatistics: [],
                awayStatistics: [],
                venueName: nil,
                venueCity: nil,
                rawStatus: nil,
                sourceUpdatedAt: nil,
                receivedAt: Date(),
                steamID: steamID
            ))
        }
        return matches
    }

    /// `document.write('...')` 拼接成 HTML。
    private func decodeWrites(_ raw: String) -> String {
        let marker = "document.write('"
        var output = ""
        var cursor = raw.startIndex
        while let start = raw.range(of: marker, range: cursor..<raw.endIndex) {
            let contentStart = start.upperBound
            guard let end = raw.range(of: "');", range: contentStart..<raw.endIndex) else { break }
            output += Self.unescapeJS(String(raw[contentStart..<end.lowerBound]))
            cursor = end.upperBound
        }
        return output
    }

    // MARK: - 实时比分

    private func parseEvents(_ raw: String) -> [String: LiveRow] {
        var rows: [String: LiveRow] = [:]
        let callbacks = raw.regexMatches(#"cb_base_zqlq_\w+\(\[\s*["]([^"]+)["]\s*,\s*["][^"]*["]\s*\]\)"#)
        for callback in callbacks {
            guard let base64 = raw.capture(callback, 1),
                  let cipher = Data(base64Encoded: base64),
                  let plain = try? PluginCrypto.aes(encrypt: false, mode: "ecb", key: Self.aesKey,
                                                    iv: nil, data: cipher, padding: true),
                  let object = try? JSONSerialization.jsonObject(with: plain),
                  let root = object as? [String: Any],
                  let list = root["list"] as? [String: Any],
                  let fields = list["fields"] as? [String],
                  let values = list["values"] as? [[Any]] else { continue }

            for value in values {
                var row: [String: Any] = [:]
                for (index, field) in fields.enumerated() where index < value.count {
                    row[field] = value[index]
                }
                guard let id = Self.int(row["id"]).map(String.init) else { continue }
                rows[id] = LiveRow(
                    status: Self.int(row["status"]) ?? 0,
                    s1: Self.int(row["s1"]),
                    s2: Self.int(row["s2"]),
                    hs1: Self.int(row["hs1"]),
                    hs2: Self.int(row["hs2"]),
                    corner1: Self.int(row["corner1"]),
                    corner2: Self.int(row["corner2"]),
                    start: Self.date(millis: row["st_second"]),
                    clock: Self.text(row["chtime"])
                )
            }
        }
        return rows
    }

    private func apply(_ row: LiveRow?, to match: FootballLiveMatch) -> FootballLiveMatch {
        guard let row else { return match }
        var updated = match
        switch row.status {
        case 0:
            updated.state = .scheduled
            updated.period = .unknown
        case 1:
            updated.state = .live
            updated.period = .firstHalf
        case 2:
            updated.state = .halftime
            updated.period = .halftime
        case 3:
            updated.state = .live
            updated.period = .secondHalf
        case 4:
            updated.state = .finished
            updated.period = .fullTime
        default:
            updated.state = row.status < 0 ? .unknown : .finished
            updated.period = .unknown
        }
        if row.status != 0 {
            updated.homeScore = row.s1
            updated.awayScore = row.s2
            updated.homeHalfScore = row.hs1
            updated.awayHalfScore = row.hs2
            updated.homeCorners = row.corner1
            updated.awayCorners = row.corner2
        }
        // jrs33 的 chtime 通常为空，站点自己用 st_second + status 计算分钟：
        // 上半场 1 = now - 开球；下半场 3 = now - 下半场开球 + 45。
        updated.displayClock = Self.clock(status: row.status, start: row.start, source: row.clock)
        updated.sourceUpdatedAt = Date()
        return updated
    }

    // MARK: - Helpers

    private static func date(millis value: Any?) -> Date? {
        guard let milliseconds = int(value), milliseconds > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    }

    /// 与 jrs33 前端一致的进行时间算法。
    private static func clock(status: Int, start: Date?, source: String?) -> String? {
        if let source, !source.isEmpty { return source }
        guard (status == 1 || status == 3), let start else { return nil }
        let elapsed = Int(Date().timeIntervalSince(start) / 60)
        if status == 1 {
            if elapsed < 0 { return "0'" }
            return elapsed > 45 ? "45+" : "\(elapsed)'"
        }
        let minute = elapsed + 45
        if minute < 46 { return "46'" }
        return minute > 90 ? "90+" : "\(minute)'"
    }

    private static func kickoff(_ value: String) -> Date? {
        let parts = value.split(separator: " ")
        guard parts.count == 2 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = china
        let year = calendar.component(.year, from: Date())
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = china
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        guard var date = formatter.date(from: "\(year)-\(parts[0]) \(parts[1])") else { return nil }
        // 跨年：快照里出现明显早于今天的日期时按明年处理。
        if date.timeIntervalSinceNow < -180 * 24 * 60 * 60 {
            date = formatter.date(from: "\(year + 1)-\(parts[0]) \(parts[1])") ?? date
        }
        return date
    }

    private static func url(_ value: String?) -> URL? {
        guard var value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if value.hasPrefix("//") { value = "https:" + value }
        guard let url = URL(string: value), url.scheme?.hasPrefix("http") == true else { return nil }
        return url
    }

    private static func int(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? Double { return Int(value) }
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String { return Int(value) }
        return nil
    }

    private static func text(_ value: Any?) -> String? {
        if let value = value as? String, !value.isEmpty { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return nil
    }

    private static func unescapeJS(_ value: String) -> String {
        value
            .replacingOccurrences(of: #"\'"#, with: "'")
            .replacingOccurrences(of: #"\""#, with: "\"")
            .replacingOccurrences(of: #"\\"#, with: #"\"#)
    }
}

enum JRS33Error: LocalizedError {
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .http(let code): return "jrs33 请求失败（HTTP \(code)）"
        }
    }
}

private extension String {
    func regexMatches(_ pattern: String) -> [NSTextCheckingResult] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return expression.matches(in: self, range: NSRange(startIndex..., in: self))
    }

    func substring(_ result: NSTextCheckingResult) -> String? {
        guard let range = Range(result.range, in: self) else { return nil }
        return String(self[range])
    }

    func capture(_ result: NSTextCheckingResult, _ index: Int) -> String? {
        guard index < result.numberOfRanges, let range = Range(result.range(at: index), in: self) else { return nil }
        return String(self[range])
    }

    func firstCapture(_ pattern: String) -> String? {
        guard let result = regexMatches(pattern).first else { return nil }
        return capture(result, 1)
    }

    var htmlDecoded: String {
        replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }
}
