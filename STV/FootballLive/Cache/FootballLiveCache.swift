import Foundation

struct FootballLiveCacheSnapshot: Codable {
    var schemaVersion: Int
    var providerID: String
    var cacheKey: String
    var savedAt: Date
    var expiresAt: Date
    var matches: [FootballLiveMatch]
}

struct FootballLiveCacheEntry {
    let matches: [FootballLiveMatch]
    let savedAt: Date
    let expiresAt: Date
    let isStale: Bool
}

/// Disk cache is isolated to Application Support/FootballLive and serialized by an actor.
actor FootballLiveCache {
    private let directory: URL
    private let fileManager: FileManager
    private let schemaVersion = 1

    init(directory: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.directory = directory ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FootballLive", isDirectory: true)
    }

    func read(providerID: String, cacheKey: String, now: Date = Date()) -> FootballLiveCacheEntry? {
        let url = fileURL(providerID: providerID, cacheKey: cacheKey)
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(FootballLiveCacheSnapshot.self, from: data),
              snapshot.schemaVersion == schemaVersion,
              snapshot.providerID == providerID,
              snapshot.cacheKey == cacheKey else {
            return nil
        }
        return FootballLiveCacheEntry(matches: snapshot.matches, savedAt: snapshot.savedAt, expiresAt: snapshot.expiresAt, isStale: now >= snapshot.expiresAt)
    }

    func write(matches: [FootballLiveMatch], providerID: String, cacheKey: String, ttl: TimeInterval, now: Date = Date()) {
        let snapshot = FootballLiveCacheSnapshot(
            schemaVersion: schemaVersion, providerID: providerID, cacheKey: cacheKey,
            savedAt: now, expiresAt: now.addingTimeInterval(max(0, ttl)), matches: matches
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        let url = fileURL(providerID: providerID, cacheKey: cacheKey)
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            // Cache is best-effort; network data remains usable even when disk storage fails.
        }
    }

    func removeAll() {
        try? fileManager.removeItem(at: directory)
    }

    private func fileURL(providerID: String, cacheKey: String) -> URL {
        let raw = Data((providerID + "|" + cacheKey).utf8).base64EncodedString()
        let safe = raw.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
        return directory.appendingPathComponent(safe + ".json")
    }
}
