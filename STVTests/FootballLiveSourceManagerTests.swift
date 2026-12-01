import XCTest
@testable import STV

@MainActor
final class FootballLiveSourceManagerTests: XCTestCase {
    private func makePlugin(
        id: String,
        type: PluginType = .live,
        capabilities: [String] = ["getMatches", "matchEvent", "getChannels", "resolve", "getStatus"]
    ) -> InstalledPlugin {
        let manifest = PluginManifest(
            schema: 1,
            id: id,
            name: "Test Provider",
            version: "1.0.0",
            author: .init(name: "Tests", contact: nil),
            description: nil,
            type: type,
            adult: false,
            language: ["zh"],
            minAppVersion: "1.0",
            entry: "main.js",
            icon: nil,
            permissions: .init(http: ["example.com"], media: nil, cloudflare: nil, storage: nil, login: nil),
            capabilities: capabilities,
            homeFeatures: nil,
            settings: nil,
            update: nil,
            integrity: nil
        )
        return InstalledPlugin(manifest: manifest, fileHashes: [:], origin: "unit-test")
    }

    private func makeManager() -> (FootballLiveSourceManager, UserDefaults, String) {
        let suite = "FootballLiveSourceManagerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let key = "sources"
        defaults.removePersistentDomain(forName: suite)
        return (FootballLiveSourceManager(defaults: defaults, storageKey: key), defaults, suite)
    }

    func testOnlyExplicitOrKnownLegacyVideoPluginsAreEligible() {
        let explicit = makePlugin(id: "com.example.provider")
        let legacy = makePlugin(id: FootballLiveProviderCapability.legacyPluginID, type: .video, capabilities: ["detail", "play"])
        let ordinaryVideo = makePlugin(id: "com.example.video", type: .video, capabilities: ["detail", "play"])
        let liveType = makePlugin(id: "com.example.live", type: .live, capabilities: ["play"])

        XCTAssertTrue(FootballLiveProviderCapability.isCompatible(explicit))
        XCTAssertTrue(FootballLiveProviderCapability.isCompatible(legacy))
        XCTAssertFalse(FootballLiveProviderCapability.isCompatible(ordinaryVideo))
        XCTAssertFalse(FootballLiveProviderCapability.isCompatible(liveType))
    }

    func testAssociationToggleAndRemovalDoNotMutateInstalledPlugin() throws {
        let (manager, defaults, suite) = makeManager()
        defer { defaults.removePersistentDomain(forName: suite) }
        let plugin = makePlugin(id: "com.example.provider")

        XCTAssertTrue(manager.add(plugin))
        XCTAssertFalse(manager.add(plugin))
        manager.setSourceEnabled(plugin.id, enabled: false)
        XCTAssertFalse(manager.isEnabled(plugin.id))
        XCTAssertTrue(plugin.enabled, "Association toggle must not change global PluginStore state")

        manager.setSourceEnabled(plugin.id, enabled: true)
        XCTAssertTrue(manager.isEnabled(plugin.id))
        manager.remove(plugin.id)
        XCTAssertFalse(manager.isEnabled(plugin.id))
        XCTAssertTrue(plugin.enabled, "Removing association must not uninstall or disable the plugin")
        XCTAssertEqual(manager.configuration.sources, [])
    }

    func testModuleSwitchIsIndependentOfSourceSwitch() throws {
        let (manager, defaults, suite) = makeManager()
        defer { defaults.removePersistentDomain(forName: suite) }
        let plugin = makePlugin(id: "com.example.provider")
        XCTAssertTrue(manager.add(plugin))
        manager.setModuleEnabled(false)
        XCTAssertFalse(manager.isEnabled(plugin.id))
        XCTAssertTrue(manager.orderedSources.first?.isEnabled == true)
        manager.setModuleEnabled(true)
        XCTAssertTrue(manager.isEnabled(plugin.id))
    }

    func testOrderPersistsAndMoveClampsDestination() throws {
        let (manager, defaults, suite) = makeManager()
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = makePlugin(id: "com.example.a")
        let b = makePlugin(id: "com.example.b")
        let c = makePlugin(id: "com.example.c")
        XCTAssertTrue(manager.add(a))
        XCTAssertTrue(manager.add(b))
        XCTAssertTrue(manager.add(c))

        manager.move(c.id, to: 0)
        XCTAssertEqual(manager.orderedSources.map(\.pluginID), [c.id, a.id, b.id])
        manager.move(c.id, to: 99)
        XCTAssertEqual(manager.orderedSources.map(\.pluginID), [a.id, b.id, c.id])

        let reloaded = FootballLiveSourceManager(defaults: defaults, storageKey: "sources")
        XCTAssertEqual(reloaded.orderedSources.map(\.pluginID), [a.id, b.id, c.id])
    }

    func testLegacyMigrationIsIdempotentAndRequiresCompatibleManifest() throws {
        let (manager, defaults, suite) = makeManager()
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = makePlugin(id: FootballLiveProviderCapability.legacyPluginID, type: .video, capabilities: ["detail", "play"])
        XCTAssertTrue(manager.migrateLegacyProviderIfNeeded(installed: legacy))
        XCTAssertFalse(manager.migrateLegacyProviderIfNeeded(installed: legacy))
        XCTAssertEqual(manager.orderedSources.map(\.pluginID), [legacy.id])

        let incompatible = makePlugin(id: legacy.id, type: .video, capabilities: ["play"])
        XCTAssertFalse(manager.migrateLegacyProviderIfNeeded(installed: incompatible))
    }

    func testReconcileDropsUninstalledOrIncompatibleSourcesOnly() throws {
        let (manager, defaults, suite) = makeManager()
        defer { defaults.removePersistentDomain(forName: suite) }
        let kept = makePlugin(id: "com.example.kept", capabilities: ["detail", "play", "footballLiveProvider"])
        let previouslyCompatible = makePlugin(id: "com.example.changed", capabilities: ["detail", "play", "footballLiveProvider"])
        let upgradedIncompatible = makePlugin(id: "com.example.changed", capabilities: ["detail", "play"])
        let uninstalled = makePlugin(id: "com.example.uninstalled", capabilities: ["detail", "play", "footballLiveProvider"])
        XCTAssertTrue(manager.add(kept))
        XCTAssertTrue(manager.add(previouslyCompatible))
        XCTAssertTrue(manager.add(uninstalled))

        manager.reconcileInstalledPlugins([kept, upgradedIncompatible])
        XCTAssertEqual(manager.orderedSources.map(\.pluginID), [kept.id])
        XCTAssertTrue(kept.enabled)
        XCTAssertTrue(previouslyCompatible.enabled)
        XCTAssertTrue(upgradedIncompatible.enabled)
    }

    func testConfigurationDecodingDefaultsAndRejectsUnknownSchemaOnLoad() throws {
        let legacyJSON = Data("{\"moduleEnabled\":false}".utf8)
        let decoded = try JSONDecoder().decode(FootballLiveSourceConfiguration.self, from: legacyJSON)
        XCTAssertEqual(decoded.schema, 0)
        XCTAssertFalse(decoded.moduleEnabled)
        XCTAssertTrue(decoded.sources.isEmpty)

        let (manager, defaults, suite) = makeManager()
        defer { defaults.removePersistentDomain(forName: suite) }
        let unknown = FootballLiveSourceConfiguration(schema: 999, moduleEnabled: false, sources: [])
        defaults.set(try JSONEncoder().encode(unknown), forKey: "sources")
        let recovered = FootballLiveSourceManager(defaults: defaults, storageKey: "sources")
        XCTAssertEqual(recovered.configuration.schema, FootballLiveSourceConfiguration.currentSchema)
        XCTAssertTrue(recovered.configuration.moduleEnabled)
    }

    private func makeMatch(
        state: FootballLiveMatchState,
        kickoff: Date? = nil,
        finishedAt: Date? = nil,
        homeScore: Int = 1,
        receivedAt: Date = Date(timeIntervalSince1970: 1_800_000_000)
    ) -> FootballLiveMatch {
        FootballLiveMatch(
            id: "espn:event-1", providerID: "espn", providerEventID: "event-1", leagueSlug: "eng.1",
            competition: FootballLiveCompetition(id: "league", name: "League", abbreviation: nil, logoURL: nil, seasonYear: nil),
            kickoffAt: kickoff,
            homeTeam: FootballLiveTeam(id: "home", name: "Home", shortName: nil, abbreviation: nil, logoURL: nil),
            awayTeam: FootballLiveTeam(id: "away", name: "Away", shortName: nil, abbreviation: nil, logoURL: nil),
            homeScore: homeScore, awayScore: 0, state: state, periodNumber: nil, period: .unknown,
            elapsedSeconds: nil, displayClock: nil, events: [], homeStatistics: [], awayStatistics: [],
            venueName: nil, venueCity: nil, rawStatus: nil, sourceUpdatedAt: nil,
            receivedAt: receivedAt, finishedAt: finishedAt
        )
    }

    func testRequestPolicyKeepsAutomaticLeadTimeAndPostMatchGrace() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: makeMatch(state: .scheduled, kickoff: now.addingTimeInterval(3 * 60 * 60)), now: now),
            .notStarted
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: makeMatch(state: .scheduled, kickoff: now.addingTimeInterval(60 * 60)), now: now),
            .allowed
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: makeMatch(state: .scheduled), now: now),
            .kickoffUnknown
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: makeMatch(state: .finished, finishedAt: now.addingTimeInterval(-30 * 60)), now: now),
            .allowed
        )
        XCTAssertEqual(
            FootballLiveSourceRequestPolicy.availability(for: makeMatch(state: .finished, finishedAt: now.addingTimeInterval(-61 * 60)), now: now),
            .postMatchExpired
        )
    }

    func testProviderCacheKeySeparatesSourceVersionAndMatchContext() {
        let match = makeMatch(state: .live, kickoff: Date(timeIntervalSince1970: 1_800_000_000))
        let first = FootballLivePluginBridge.cacheKey(for: match, pluginID: "com.example.a", version: "1.0.0")
        let otherSource = FootballLivePluginBridge.cacheKey(for: match, pluginID: "com.example.b", version: "1.0.0")
        let updatedSource = FootballLivePluginBridge.cacheKey(for: match, pluginID: "com.example.a", version: "1.1.0")
        XCTAssertNotEqual(first, otherSource)
        XCTAssertNotEqual(first, updatedSource)
    }

    func testLineCacheKeyIgnoresScoreAndState() {
        let scheduled = makeMatch(state: .scheduled, homeScore: 0)
        let live = makeMatch(state: .live, homeScore: 2)
        let finished = makeMatch(state: .finished, homeScore: 3)
        let base = FootballLivePluginBridge.cacheKey(for: scheduled, pluginID: "com.example.a", version: "1.0.0")
        XCTAssertEqual(base, FootballLivePluginBridge.cacheKey(for: live, pluginID: "com.example.a", version: "1.0.0"))
        XCTAssertEqual(base, FootballLivePluginBridge.cacheKey(for: finished, pluginID: "com.example.a", version: "1.0.0"))
    }

}
