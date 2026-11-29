import Foundation

struct FootballLiveCacheSnapshot: Codable {
    var schemaVersion: Int
    var providerID: String
    var cacheKey: String
    var savedAt: Date
    var expiresAt: Date
    var matches: [FootballLiveMatch]
}

private struct FootballLiveDetailCacheSnapshot: Codable {
    var schemaVersion: Int
    var providerID: String
    var cacheKey: String
    var savedAt: Date
    var expiresAt: Date
    var detail: FootballLiveMatchDetail
}

struct FootballLiveCacheEntry: Sendable {
    let matches: [FootballLiveMatch]
    let savedAt: Date
    let expiresAt: Date
    let isStale: Bool
}

actor FootballLiveCache {
    private let directory: URL
    private let fileManager: FileManager
    private let schemaVersion = 2

    init(directory: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.directory = directory ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FootballLive", isDirectory: true)
    }

    func read(providerID: String, cacheKey: String, now: Date = Date()) -> FootballLiveCacheEntry? {
        let url = fileURL(providerID: providerID, cacheKey: cacheKey, kind: "scoreboard")
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(FootballLiveCacheSnapshot.self, from: data),
              snapshot.schemaVersion == schemaVersion,
              snapshot.providerID == providerID,
              snapshot.cacheKey == cacheKey else { return nil }
        return FootballLiveCacheEntry(matches: snapshot.matches, savedAt: snapshot.savedAt,
                                       expiresAt: snapshot.expiresAt, isStale: now >= snapshot.expiresAt)
    }

    func write(matches: [FootballLiveMatch], providerID: String, cacheKey: String, ttl: TimeInterval, now: Date = Date()) {
        let snapshot = FootballLiveCacheSnapshot(
            schemaVersion: schemaVersion, providerID: providerID, cacheKey: cacheKey,
            savedAt: now, expiresAt: now.addingTimeInterval(max(0, ttl)), matches: matches
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        writeData(data, providerID: providerID, cacheKey: cacheKey, kind: "scoreboard")
    }

    func readDetail(providerID: String, eventID: String, now: Date = Date()) -> FootballLiveDetailCacheEntry? {
        let key = "event:\(eventID)"
        let url = fileURL(providerID: providerID, cacheKey: key, kind: "detail")
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(FootballLiveDetailCacheSnapshot.self, from: data),
              snapshot.schemaVersion == schemaVersion,
              snapshot.providerID == providerID, snapshot.cacheKey == key else { return nil }
        return FootballLiveDetailCacheEntry(detail: snapshot.detail, savedAt: snapshot.savedAt,
                                            expiresAt: snapshot.expiresAt, isStale: now >= snapshot.expiresAt)
    }

    func writeDetail(_ detail: FootballLiveMatchDetail, ttl: TimeInterval = 900, now: Date = Date()) {
        let key = "event:\(detail.providerEventID)"
        let snapshot = FootballLiveDetailCacheSnapshot(
            schemaVersion: schemaVersion, providerID: detail.providerID, cacheKey: key,
            savedAt: now, expiresAt: now.addingTimeInterval(max(0, ttl)), detail: detail
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        writeData(data, providerID: detail.providerID, cacheKey: key, kind: "detail")
    }

    func removeAll() { try? fileManager.removeItem(at: directory) }

    private func writeData(_ data: Data, providerID: String, cacheKey: String, kind: String) {
        let url = fileURL(providerID: providerID, cacheKey: cacheKey, kind: kind)
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch { /* best-effort cache */ }
    }

    private func fileURL(providerID: String, cacheKey: String, kind: String) -> URL {
        let raw = Data((providerID + "|" + kind + "|" + cacheKey).utf8).base64EncodedString()
        let safe = raw.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
        return directory.appendingPathComponent(safe + ".json")
    }
}
