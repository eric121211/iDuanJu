import Foundation

enum ESPNFootballProviderError: Error {
    case invalidLeagueSlug
    case invalidResponse
    case invalidHost
    case httpStatus(Int)
}

final class ESPNFootballProvider: FootballLiveScoreboardProviding {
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

    /// Fetch one competition's scoreboard. A date is sent as ESPN's YYYYMMDD query value.
    /// The second host is a fallback, not a second concurrent request.
    func fetchScoreboard(leagueSlug: String, date: Date? = nil) async throws -> [FootballLiveMatch] {
        guard Self.isValidLeagueSlug(leagueSlug), !hosts.isEmpty else {
            throw ESPNFootballProviderError.invalidLeagueSlug
        }

        var lastError: Error?
        for (index, host) in hosts.enumerated() {
            try Task.checkCancellation()
            do {
                let request = try Self.makeRequest(host: host, leagueSlug: leagueSlug, date: date)
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw ESPNFootballProviderError.invalidResponse
                }
                guard (200..<300).contains(http.statusCode) else {
                    // Client errors are deterministic; do not retry the same request on another host.
                    if (400..<500).contains(http.statusCode) {
                        throw ESPNFootballProviderError.httpStatus(http.statusCode)
                    }
                    throw ESPNFootballProviderError.httpStatus(http.statusCode)
                }
                let payload = try JSONDecoder().decode(ESPNFootballScoreboardDTO.self, from: data)
                return ESPNFootballMapper.map(payload)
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
            components.queryItems = [URLQueryItem(name: "dates", value: formatter.string(from: date))]
        }
        guard let url = components.url else { throw ESPNFootballProviderError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("iDuanJu/FootballLive", forHTTPHeaderField: "User-Agent")
        return request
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
}
