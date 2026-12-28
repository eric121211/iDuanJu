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
    private struct FileRecord {
        let url: URL
        let savedAt: Date
        let expiresAt: Date
        let byteCount: Int
    }

    private let directory: URL
    private let fileManager: FileManager
    // Version 3 drops legacy scoreboard snapshots whose persisted finishedAt may have
    // been stamped from a cold fetch time and incorrectly extended the post-match grace.
    // Detail snapshots share the envelope version and are safely refreshed as well.
    private let schemaVersion = 3
    private let retentionInterval: TimeInterval
    private let maximumCacheBytes: Int
    private let cleanupInterval: TimeInterval
    private var lastCleanupAt: Date?

    init(
        directory: URL? = nil,
        fileManager: FileManager = .default,
        retentionInterval: TimeInterval = 7 * 24 * 60 * 60,
        maximumCacheBytes: Int = 50 * 1024 * 1024,
        cleanupInterval: TimeInterval = 6 * 60 * 60
    ) {
        self.fileManager = fileManager
        self.directory = directory ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FootballLive", isDirectory: true)
        self.retentionInterval = max(0, retentionInterval)
        self.maximumCacheBytes = max(0, maximumCacheBytes)
        self.cleanupInterval = max(0, cleanupInterval)
    }

    func read(providerID: String, cacheKey: String, now: Date = Date()) -> FootballLiveCacheEntry? {
        cleanupIfNeeded(now: now)
        let url = fileURL(providerID: providerID, cacheKey: cacheKey, kind: "scoreboard")
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(FootballLiveCacheSnapshot.self, from: data),
              snapshot.schemaVersion == schemaVersion,
              snapshot.providerID == providerID,
              snapshot.cacheKey == cacheKey else { return nil }
        return FootballLiveCacheEntry(matches: snapshot.matches, savedAt: snapshot.savedAt,
                                       expiresAt: snapshot.expiresAt, isStale: now >= snapshot.expiresAt)
    }

    /// Latest scoreboard snapshot for a date label, regardless of the league-set part of
    /// the cache key. Recovers historical caches written before the query identity changed.
    func readLatestScoreboard(providerID: String, dateLabel: String, now: Date = Date()) -> FootballLiveCacheEntry? {
        cleanupIfNeeded(now: now)
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return nil }
        var best: FootballLiveCacheSnapshot?
        for url in urls where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let snapshot = try? JSONDecoder().decode(FootballLiveCacheSnapshot.self, from: data),
                  snapshot.schemaVersion == schemaVersion,
                  snapshot.providerID == providerID,
                  snapshot.cacheKey.hasSuffix("|" + dateLabel) else { continue }
            if best == nil || snapshot.savedAt > best!.savedAt {
                best = snapshot
            }
        }
        guard let best else { return nil }
        return FootballLiveCacheEntry(matches: best.matches, savedAt: best.savedAt,
                                       expiresAt: best.expiresAt, isStale: now >= best.expiresAt)
    }

    func write(matches: [FootballLiveMatch], providerID: String, cacheKey: String, ttl: TimeInterval, now: Date = Date()) {
        let snapshot = FootballLiveCacheSnapshot(
            schemaVersion: schemaVersion, providerID: providerID, cacheKey: cacheKey,
            savedAt: now, expiresAt: now.addingTimeInterval(max(0, ttl)), matches: matches
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        writeData(data, providerID: providerID, cacheKey: cacheKey, kind: "scoreboard")
        cleanupIfNeeded(now: now)
    }

    func readDetail(providerID: String, eventID: String, now: Date = Date()) -> FootballLiveDetailCacheEntry? {
        cleanupIfNeeded(now: now)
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
        cleanupIfNeeded(now: now)
    }

    /// Removes expired/old files and trims stale entries to the configured disk budget.
    /// Fresh entries are never evicted solely to meet the size limit.
    func cleanup(now: Date = Date()) {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            lastCleanupAt = now
            return
        }

        var records: [FileRecord] = []
        for url in urls where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url) else {
                try? fileManager.removeItem(at: url)
                continue
            }
            let savedAt: Date
            let expiresAt: Date
            if let snapshot = try? JSONDecoder().decode(FootballLiveCacheSnapshot.self, from: data),
               snapshot.schemaVersion == schemaVersion {
                savedAt = snapshot.savedAt
                expiresAt = snapshot.expiresAt
            } else if let snapshot = try? JSONDecoder().decode(FootballLiveDetailCacheSnapshot.self, from: data),
                      snapshot.schemaVersion == schemaVersion {
                savedAt = snapshot.savedAt
                expiresAt = snapshot.expiresAt
            } else {
                try? fileManager.removeItem(at: url)
                continue
            }

            if now.timeIntervalSince(savedAt) > retentionInterval {
                try? fileManager.removeItem(at: url)
                continue
            }
            records.append(FileRecord(url: url, savedAt: savedAt, expiresAt: expiresAt, byteCount: data.count))
        }

        var totalBytes = records.reduce(0) { $0 + $1.byteCount }
        if totalBytes > maximumCacheBytes {
            let staleRecords = records.filter { $0.expiresAt <= now }.sorted { $0.savedAt < $1.savedAt }
            for record in staleRecords where totalBytes > maximumCacheBytes {
                try? fileManager.removeItem(at: record.url)
                totalBytes -= record.byteCount
            }
        }
        lastCleanupAt = now
    }

    func removeAll() {
        try? fileManager.removeItem(at: directory)
        lastCleanupAt = nil
    }

    private func cleanupIfNeeded(now: Date) {
        guard lastCleanupAt.map({ now.timeIntervalSince($0) >= cleanupInterval }) ?? true else { return }
        cleanup(now: now)
    }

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
