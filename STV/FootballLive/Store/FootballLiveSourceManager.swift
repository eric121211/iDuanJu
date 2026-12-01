import Foundation
import Combine

/// A plugin is eligible only when it can provide the existing JS live-detail/play contract.
/// The legacy ID is an explicit compatibility exception for already-installed football sources.
enum FootballLiveProviderCapability {
    static let legacyPluginID = "com.eric.idj.footballlive"

    static let requiredLiveCapabilities: Set<String> = [
        "getMatches", "matchEvent", "getChannels", "resolve", "getStatus"
    ]

    static func isCompatible(_ plugin: InstalledPlugin) -> Bool {
        let capabilities = Set(plugin.manifest.capabilities)
        if plugin.manifest.type == .live {
            return requiredLiveCapabilities.isSubset(of: capabilities)
        }
        // Narrow compatibility bridge for the previously shipped fixed-ID video plugin.
        return plugin.id == legacyPluginID
            && plugin.manifest.type == .video
            && capabilities.contains("detail")
            && capabilities.contains("play")
    }
}

struct FootballLiveSourceEntry: Codable, Hashable, Identifiable, Sendable {
    var pluginID: String
    var isEnabled: Bool
    var sortOrder: Int
    var addedAt: Date
    var id: String { pluginID }

    init(pluginID: String, isEnabled: Bool = true, sortOrder: Int, addedAt: Date = Date()) {
        self.pluginID = pluginID
        self.isEnabled = isEnabled
        self.sortOrder = sortOrder
        self.addedAt = addedAt
    }
}

/// Versioned, app-owned association data. It never owns plugin files, credentials or global enabled state.
struct FootballLiveSourceConfiguration: Codable, Equatable {
    static let currentSchema = 1
    var schema: Int
    var moduleEnabled: Bool
    var sources: [FootballLiveSourceEntry]

    init(schema: Int = currentSchema, moduleEnabled: Bool = true, sources: [FootballLiveSourceEntry] = []) {
        self.schema = schema
        self.moduleEnabled = moduleEnabled
        self.sources = sources
    }

    private enum CodingKeys: String, CodingKey { case schema, moduleEnabled, sources }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schema = try values.decodeIfPresent(Int.self, forKey: .schema) ?? 0
        moduleEnabled = try values.decodeIfPresent(Bool.self, forKey: .moduleEnabled) ?? true
        sources = try values.decodeIfPresent([FootballLiveSourceEntry].self, forKey: .sources) ?? []
    }
}

@MainActor
final class FootballLiveSourceManager: ObservableObject {
    static let shared = FootballLiveSourceManager()

    static let storageKey = "stv.footballLive.sources.v1"
    @Published private(set) var configuration: FootballLiveSourceConfiguration

    private let defaults: UserDefaults
    private let storageKey: String

    init(defaults: UserDefaults = .standard, storageKey: String = FootballLiveSourceManager.storageKey) {
        self.defaults = defaults
        self.storageKey = storageKey
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(FootballLiveSourceConfiguration.self, from: data),
           decoded.schema == FootballLiveSourceConfiguration.currentSchema {
            configuration = Self.normalized(decoded)
        } else {
            configuration = FootballLiveSourceConfiguration()
        }
        persist()
    }

    var orderedSources: [FootballLiveSourceEntry] {
        configuration.sources.sorted {
            $0.sortOrder == $1.sortOrder ? $0.addedAt < $1.addedAt : $0.sortOrder < $1.sortOrder
        }
    }

    func isEnabled(_ pluginID: String) -> Bool {
        configuration.moduleEnabled && (orderedSources.first { $0.pluginID == pluginID }?.isEnabled ?? false)
    }

    func setModuleEnabled(_ enabled: Bool) {
        configuration.moduleEnabled = enabled
        persist()
    }

    @discardableResult
    func add(_ plugin: InstalledPlugin) -> Bool {
        guard FootballLiveProviderCapability.isCompatible(plugin),
              !configuration.sources.contains(where: { $0.pluginID == plugin.id }) else { return false }
        let nextOrder = (configuration.sources.map(\.sortOrder).max() ?? -1) + 1
        configuration.sources.append(FootballLiveSourceEntry(pluginID: plugin.id, sortOrder: nextOrder))
        persist()
        return true
    }

    func setSourceEnabled(_ pluginID: String, enabled: Bool) {
        guard let index = configuration.sources.firstIndex(where: { $0.pluginID == pluginID }) else { return }
        configuration.sources[index].isEnabled = enabled
        persist()
    }

    /// Removes only the association. PluginStore installation and global enabled state are untouched.
    func remove(_ pluginID: String) {
        configuration.sources.removeAll { $0.pluginID == pluginID }
        normalizeOrder()
        persist()
    }

    func move(_ pluginID: String, to destination: Int) {
        var items = orderedSources
        guard let sourceIndex = items.firstIndex(where: { $0.pluginID == pluginID }),
              !items.isEmpty else { return }
        let item = items.remove(at: sourceIndex)
        items.insert(item, at: min(max(0, destination), items.count))
        configuration.sources = items.enumerated().map { index, entry in
            var updated = entry
            updated.sortOrder = index
            return updated
        }
        persist()
    }

    /// Idempotent migration for the previously hard-coded football provider.
    /// Existing installs are associated only if their manifest still satisfies the legacy execution contract.
    @discardableResult
    func migrateLegacyProviderIfNeeded(installed: InstalledPlugin?) -> Bool {
        guard let installed, installed.id == FootballLiveProviderCapability.legacyPluginID else { return false }
        return add(installed)
    }

    /// Drop stale associations after uninstall or reject incompatible upgrades; never uninstalls a plugin.
    func reconcileInstalledPlugins(_ plugins: [InstalledPlugin]) {
        let byID = Dictionary(uniqueKeysWithValues: plugins.map { ($0.id, $0) })
        let sources = configuration.sources.filter { entry in
            guard let plugin = byID[entry.pluginID] else { return false }
            return FootballLiveProviderCapability.isCompatible(plugin)
        }
        let normalized = Self.renumbered(sources)
        // 每次取线路都会调用；内容未变化时不要发布/落盘，避免无谓的 UI 刷新。
        guard normalized != configuration.sources else { return }
        configuration.sources = normalized
        persist()
    }

    private static func normalized(_ value: FootballLiveSourceConfiguration) -> FootballLiveSourceConfiguration {
        var result = value
        var seen = Set<String>()
        result.sources = value.sources
            .filter { !$0.pluginID.isEmpty && seen.insert($0.pluginID).inserted }
            .sorted { $0.sortOrder < $1.sortOrder }
            .enumerated()
            .map { index, entry in
                var item = entry
                item.sortOrder = index
                return item
            }
        return result
    }

    private func normalizeOrder() {
        configuration.sources = Self.renumbered(orderedSources)
    }

    private static func renumbered(_ sources: [FootballLiveSourceEntry]) -> [FootballLiveSourceEntry] {
        sources
            .sorted {
                $0.sortOrder == $1.sortOrder ? $0.addedAt < $1.addedAt : $0.sortOrder < $1.sortOrder
            }
            .enumerated()
            .map { index, entry in
                var item = entry
                item.sortOrder = index
                return item
            }
    }

    private func persist() {
        configuration.schema = FootballLiveSourceConfiguration.currentSchema
        if let data = try? JSONEncoder().encode(configuration) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
