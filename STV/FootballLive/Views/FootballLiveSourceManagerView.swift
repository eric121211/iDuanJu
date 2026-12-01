import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// 我的 → 赛事设置 → 直播线路管理。这里只管理赛事关联，不修改插件中心全局状态。
@MainActor
struct FootballLiveSourceManagerView: View {
    @ObservedObject private var manager = FootballLiveSourceManager.shared
    @ObservedObject private var store = PluginStore.shared
    @State private var pending: PendingInstall?
    @State private var urlText = ""
    @State private var showURL = false
    @State private var busy = false
    @State private var message: String?
    @State private var logPlugin: InstalledPlugin?
    @State private var catalogURL = UserDefaults.standard.string(forKey: "stv.footballLive.catalogURL") ?? "https://raw.githubusercontent.com/ericto888/iduanju-sources/feature/split-football-live-providers/football-live-index.json"
    @State private var catalogEntries: [FootballLiveCatalogEntry] = []
    @State private var latestVersions: [String: String] = [:]
    @State private var updateAvailable: Set<String> = []
    @State private var catalogUpdatedAt: String?

    private var compatibleUnlinkedPlugins: [InstalledPlugin] {
        store.plugins.filter { plugin in
            FootballLiveProviderCapability.isCompatible(plugin)
                && !manager.configuration.sources.contains(where: { $0.pluginID == plugin.id })
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                DSSection("赛事模块", footer: "关闭后不请求任何赛事直播源；不会删除线路配置、缓存或卸载插件。", separatorInset: 58) {
                    Toggle(isOn: Binding(
                        get: { manager.configuration.moduleEnabled },
                        set: { manager.setModuleEnabled($0) }
                    )) {
                        DSRowLabel(title: "启用赛事直播", subtitle: "ESPN 赛事数据仍可正常浏览")
                    }
                    .tint(STVTheme.accent)
                    .dsRow()
                }

                DSSection("已关联线路（\(manager.orderedSources.count)）", footer: "这里的启停、排序和移除只影响赛事模块。插件中心的安装状态和全局启用状态保持不变。", separatorInset: 58) {
                    if manager.orderedSources.isEmpty {
                        Text("尚未关联直播源。可以从已安装插件中添加，或导入新的直播插件。")
                            .dsFont(14, relativeTo: .subheadline)
                            .foregroundStyle(STVTheme.secondary)
                            .dsRow(vertical: 14)
                    }
                    ForEach(manager.orderedSources) { entry in
                        sourceRow(entry)
                    }
                }

                DSSection("赛事 Provider JSON 索引", footer: "通过一个 JSON 索引统一发现 JRS、88 等赛事线路。刷新时重新读取索引并核对每个 Provider 的 manifest 版本；更新仍需经过权限确认。此索引与普通站源商店完全分离。", separatorInset: 58) {
                    if catalogEntries.isEmpty {
                        Text("尚未导入赛事 Provider 索引。")
                            .dsFont(13, relativeTo: .caption)
                            .foregroundStyle(STVTheme.tertiary)
                            .dsRow(vertical: 10)
                    } else {
                        ForEach(catalogEntries) { entry in catalogRow(entry) }
                    }
                    if let catalogUpdatedAt {
                        Text("索引最近刷新：\(catalogUpdatedAt)")
                            .dsFont(11, relativeTo: .caption)
                            .foregroundStyle(STVTheme.tertiary)
                            .dsRow(vertical: 4)
                    }
                    DSRow("导入 / 更换 JSON 索引", icon: "link", subtitle: catalogURL.isEmpty ? "粘贴赛事 Provider 索引地址" : catalogURL, value: "设置", chevron: true) {
                        urlText = catalogURL
                        showURL = true
                    }
                    DSRow("刷新索引并检查更新", icon: "arrow.clockwise", subtitle: "检查索引内容及已安装 Provider 版本") {
                        Task { await refreshCatalog() }
                    }
                    .disabled(catalogURL.isEmpty)
                }

                DSSection("本机已安装的兼容 Provider", footer: "这里只列出已安装但尚未关联到赛事模块的 Provider；不提供普通站源商店入口。", separatorInset: 58) {
                    let candidates = compatibleUnlinkedPlugins
                    if candidates.isEmpty {
                        Text("没有其他可关联的已安装 Provider。")
                            .dsFont(13, relativeTo: .caption)
                            .foregroundStyle(STVTheme.tertiary)
                            .dsRow(vertical: 10)
                    } else {
                        ForEach(candidates) { plugin in
                            DSRow(plugin.manifest.name, icon: "puzzlepiece.extension",
                                  subtitle: "版本 \(plugin.manifest.version) · \(plugin.enabled ? "已启用" : "插件已停用")",
                                  value: "关联", chevron: true) {
                                if manager.add(plugin) { message = "已关联 \(plugin.manifest.name)" }
                            }
                        }
                    }
                }

                if let message {
                    Text(message)
                        .dsFont(13, relativeTo: .caption)
                        .foregroundStyle(STVTheme.secondary)
                        .padding(.horizontal, 16)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .dsNavigation("直播线路管理")
        .overlay { if busy { DSBusyOverlay(label: "正在校验直播源…") } }
        .sheet(item: $pending) { item in
            PluginConsentSheet(pending: item) { approved in
                pending = nil
                guard approved else { return }
                do {
                    try store.commit(item)
                    guard let installed = store.plugin(item.manifest.id) else {
                        message = "插件已提交安装，但未能读取安装记录"
                        return
                    }
                    if item.isUpdate {
                        message = "已更新 \(installed.manifest.name) 至 v\(installed.manifest.version)"
                    } else if manager.add(installed) {
                        message = "已安装并关联 \(installed.manifest.name)"
                    } else {
                        message = "插件已安装，但已存在关联或不符合赛事直播 Provider 能力要求"
                    }
                } catch {
                    message = error.localizedDescription
                }
            }
        }
        .dsDialog("赛事 Provider 索引地址", isPresented: $showURL, message: "粘贴专用 JSON 索引链接。索引只登记 type=live Provider，不接受普通站源。") {
            [.cancel(), .primary("导入并刷新", disabled: { urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                catalogURL = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
                UserDefaults.standard.set(catalogURL, forKey: "stv.footballLive.catalogURL")
                Task { await refreshCatalog() }
            }]
        } extra: {
            DSTextField("https://raw.githubusercontent.com/…/football-live-index.json", text: $urlText, icon: "link")
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
        }
        .sheet(item: $logPlugin) { plugin in
            FootballLiveProviderLogSheet(plugin: plugin)
        }
        .accessibilityIdentifier("football.liveSourceManager")
        .task {
            if !catalogURL.isEmpty && catalogEntries.isEmpty { await refreshCatalog() }
        }
    }

    @ViewBuilder
    private func sourceRow(_ entry: FootballLiveSourceEntry) -> some View {
        let plugin = store.plugins.first(where: { $0.id == entry.pluginID })
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .foregroundStyle(STVTheme.accent)
                    .frame(width: 30, height: 30)
                    .background(STVTheme.accentSoft, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 3) {
                    Text(plugin?.manifest.name ?? entry.pluginID)
                        .dsFont(14, relativeTo: .subheadline)
                        .foregroundStyle(STVTheme.text)
                    Text(plugin.map { "v\($0.manifest.version) · \($0.enabled ? "插件已启用" : "插件中心已停用")" } ?? "插件未安装")
                        .dsFont(11, relativeTo: .caption)
                        .foregroundStyle(plugin?.enabled == true ? STVTheme.tertiary : DSTone.danger)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { entry.isEnabled },
                    set: { manager.setSourceEnabled(entry.pluginID, enabled: $0) }
                ))
                .labelsHidden()
                .tint(STVTheme.accent)
                .disabled(plugin == nil || plugin?.enabled != true)
            }
            HStack(spacing: 14) {
                Button { logPlugin = plugin } label: {
                    Label("诊断日志", systemImage: "doc.text.magnifyingglass")
                }
                .disabled(plugin == nil)
                if let plugin, let updateURL = plugin.manifest.update?.url, !updateURL.isEmpty {
                    Button {
                        Task { await prepareUpdate(plugin, url: updateURL) }
                    } label: {
                        Label("检查更新", systemImage: "arrow.clockwise")
                    }
                }
                Button {
                    let index = manager.orderedSources.firstIndex(where: { $0.pluginID == entry.pluginID }) ?? 0
                    manager.move(entry.pluginID, to: max(0, index - 1))
                } label: { Image(systemName: "arrow.up") }
                .disabled(manager.orderedSources.first?.pluginID == entry.pluginID)
                Button {
                    let index = manager.orderedSources.firstIndex(where: { $0.pluginID == entry.pluginID }) ?? 0
                    manager.move(entry.pluginID, to: index + 1)
                } label: { Image(systemName: "arrow.down") }
                .disabled(manager.orderedSources.last?.pluginID == entry.pluginID)
                Spacer()
                Button(role: .destructive) {
                    manager.remove(entry.pluginID)
                    message = "已移除赛事关联；插件本身仍保留在插件中心"
                } label: { Label("移除关联", systemImage: "minus.circle") }
            }
            .font(.caption)
            .foregroundStyle(STVTheme.secondary)
        }
        .dsRow(vertical: 10)
    }

    @ViewBuilder
    private func catalogRow(_ entry: FootballLiveCatalogEntry) -> some View {
        let installed = store.plugin(entry.id)
        let latestVersion = latestVersions[entry.id] ?? entry.version
        let hasUpdate = updateAvailable.contains(entry.id)
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name).dsFont(14, relativeTo: .subheadline).foregroundStyle(STVTheme.text)
                    Text(installed == nil ? "索引版本 v\(latestVersion) · 尚未安装" : "已安装 v\(installed!.manifest.version) · 最新 v\(latestVersion)")
                        .dsFont(11, relativeTo: .caption)
                        .foregroundStyle(hasUpdate ? STVTheme.accent : STVTheme.tertiary)
                    if let description = entry.description, !description.isEmpty {
                        Text(description).dsFont(11, relativeTo: .caption).foregroundStyle(STVTheme.secondary)
                    }
                }
                Spacer()
                Button(installed == nil ? "安装" : (hasUpdate ? "更新" : (manager.configuration.sources.contains(where: { $0.pluginID == entry.id }) ? "已关联" : "关联"))) {
                    if let installed {
                        if hasUpdate { Task { await prepareCatalogUpdate(entry, installed: installed) } }
                        else if !manager.configuration.sources.contains(where: { $0.pluginID == entry.id }) {
                            if manager.add(installed) { message = "已关联 \(entry.name)" }
                        }
                    } else {
                        Task { await installCatalogEntry(entry) }
                    }
                }
                .font(.caption.weight(.semibold))
                .disabled(installed != nil && !hasUpdate && manager.configuration.sources.contains(where: { $0.pluginID == entry.id }))
            }
        }
        .dsRow(vertical: 9)
    }

    private func refreshCatalog() async {
        guard !catalogURL.isEmpty else { showURL = true; return }
        busy = true
        defer { busy = false }
        do {
            let freshCatalogURL = catalogURL + (catalogURL.contains("?") ? "&" : "?") + "_=" + String(Int(Date().timeIntervalSince1970))
            let data = try await PluginInstaller.download(freshCatalogURL, limit: 1 << 20)
            let catalog = try JSONDecoder().decode(FootballLiveProviderCatalog.self, from: data)
            guard catalog.schema == 1, !catalog.providers.isEmpty else {
                throw PluginError.install("赛事 Provider 索引格式无效或没有 Provider")
            }
            let entries = catalog.providers.filter { $0.type == "live" && !$0.id.isEmpty && !$0.manifest.isEmpty }
            guard !entries.isEmpty else { throw PluginError.install("索引中没有合法的 type=live Provider") }
            guard Set(entries.map(\.id)).count == entries.count else {
                throw PluginError.install("赛事 Provider 索引包含重复 ID")
            }
            var versions: [String: String] = [:]
            var updates = Set<String>()
            var manifestErrors: [String] = []
            var verifiedEntries: [FootballLiveCatalogEntry] = []
            for entry in entries {
                do {
                    let freshManifestURL = entry.manifest + (entry.manifest.contains("?") ? "&" : "?") + "_=" + String(Int(Date().timeIntervalSince1970))
                    let manifestData = try await PluginInstaller.download(freshManifestURL, limit: 2 << 20)
                    let manifest = try PluginManifest.decode(manifestData)
                    try validateProviderManifest(manifest)
                    guard manifest.id == entry.id else {
                        throw PluginError.install("索引 ID 与 manifest ID 不一致：\\(entry.id)")
                    }
                    versions[entry.id] = manifest.version
                    verifiedEntries.append(entry)
                    if let installed = store.plugin(entry.id),
                       PluginManifest.compare(manifest.version, installed.manifest.version) > 0 {
                        updates.insert(entry.id)
                    }
                } catch {
                    manifestErrors.append("\\(entry.name)：\\(error.localizedDescription)")
                }
            }
            guard !verifiedEntries.isEmpty else {
                throw PluginError.install("索引中的 Provider manifest 均无法验证：" + manifestErrors.joined(separator: "；"))
            }
            catalogEntries = verifiedEntries
            latestVersions = versions
            updateAvailable = updates
            catalogUpdatedAt = catalog.updatedAt ?? DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .short)
            let updateMessage = updates.isEmpty ? "所有已安装 Provider 均为最新版本" : "发现 \\(updates.count) 个 Provider 可更新"
            message = manifestErrors.isEmpty
                ? "索引已刷新，\\(updateMessage)"
                : "索引已刷新（部分 Provider 校验失败：\\(manifestErrors.joined(separator: "；"))）"
        } catch {
            message = "刷新赛事 Provider 索引失败：\\(error.localizedDescription)"
        }
    }

    private func installCatalogEntry(_ entry: FootballLiveCatalogEntry) async {
        busy = true
        defer { busy = false }
        do {
            let freshManifestURL = entry.manifest + (entry.manifest.contains("?") ? "&" : "?") + "_=" + String(Int(Date().timeIntervalSince1970))
            let item = try await PluginInstaller.prepare(manifestURL: freshManifestURL, origin: catalogURL)
            try validateProviderManifest(item.manifest)
            guard item.manifest.id == entry.id else { throw PluginError.install("索引与 manifest 的 Provider ID 不一致") }
            pending = item
        } catch {
            message = error.localizedDescription
        }
    }

    private func prepareCatalogUpdate(_ entry: FootballLiveCatalogEntry, installed: InstalledPlugin) async {
        busy = true
        defer { busy = false }
        do {
            let freshManifestURL = entry.manifest + (entry.manifest.contains("?") ? "&" : "?") + "_=" + String(Int(Date().timeIntervalSince1970))
            let item = try await PluginInstaller.prepare(manifestURL: freshManifestURL, origin: installed.origin)
            guard item.manifest.id == installed.id,
                  item.manifest.type == .live,
                  PluginManifest.compare(item.manifest.version, installed.manifest.version) > 0 else {
                throw PluginError.install("索引中的 Provider 没有更新版本，或 ID / 类型不匹配")
            }
            try validateProviderManifest(item.manifest)
            pending = item
        } catch {
            message = error.localizedDescription
        }
    }

    private func prepareUpdate(_ plugin: InstalledPlugin, url: String) async {
        busy = true
        defer { busy = false }
        do {
            let item = try await PluginInstaller.prepare(manifestURL: url, origin: plugin.origin)
            guard item.manifest.id == plugin.id else {
                throw PluginError.install("更新包 ID 与已安装 Provider 不一致")
            }
            try validateProviderManifest(item.manifest)
            pending = item
        } catch {
            message = error.localizedDescription
        }
    }

    private func prepareURL(_ url: String) async {
        busy = true
        defer { busy = false }
        do {
            let item = try await PluginInstaller.prepare(manifestURL: url, origin: url)
            try validateProviderManifest(item.manifest)
            pending = item
        } catch {
            message = error.localizedDescription
        }
    }

    private func importFiles() async {
        let urls = await SystemFilePicker.pick(types: [.json, .data, .plainText, .item], multiple: true)
        guard !urls.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let files = try await Task.detached(priority: .userInitiated) {
                try urls.map { try SystemFilePicker.readAndClean($0, maxBytes: 4 << 20) }
            }.value
            if let bundle = files.first(where: { $0.ext == "idjplugin" }) {
                let item = try PluginInstaller.prepare(bundle: bundle.data, origin: "文件：\(bundle.name)")
                try validateProviderManifest(item.manifest)
                pending = item
                return
            }
            let jsonFiles = files.filter { $0.ext == "json" }
            if let bundleFile = jsonFiles.first,
               let object = try? JSONSerialization.jsonObject(with: bundleFile.data) as? [String: Any],
               object["manifest"] != nil, object["files"] != nil {
                let item = try PluginInstaller.prepare(bundle: bundleFile.data, origin: "文件：\\(bundleFile.name)")
                try validateProviderManifest(item.manifest)
                pending = item
                return
            }
            let jsFiles = files.filter { $0.ext == "js" }
            guard let manifestFile = jsonFiles.first, let jsFile = jsFiles.first else {
                throw PluginError.install("请选择 .idjplugin 包，或同时选择 JS 文件和 manifest.json")
            }
            let rawObject = try JSONSerialization.jsonObject(with: manifestFile.data)
            let manifestData: Data
            if let object = rawObject as? [String: Any], let nested = object["manifest"] {
                manifestData = try JSONSerialization.data(withJSONObject: nested)
            } else {
                manifestData = manifestFile.data
            }
            let manifest = try PluginManifest.decode(manifestData)
            guard manifest.entry == jsFile.name else {
                throw PluginError.install("manifest.entry 为 \(manifest.entry)，但所选脚本文件是 \(jsFile.name)")
            }
            try validateProviderManifest(manifest)
            let item = try PluginInstaller.validate(manifest: manifest, source: jsFile.data, origin: "文件：\(jsFile.name)")
            pending = item
        } catch {
            message = error.localizedDescription
        }
    }

    private func validateProviderManifest(_ manifest: PluginManifest) throws {
        let capabilities = Set(manifest.capabilities)
        let isNewLiveProvider = manifest.type == .live
            && FootballLiveProviderCapability.requiredLiveCapabilities.isSubset(of: capabilities)
        let isLegacyProvider = manifest.id == FootballLiveProviderCapability.legacyPluginID
            && manifest.type == .video
            && capabilities.contains("detail")
            && capabilities.contains("play")
        guard isNewLiveProvider || isLegacyProvider else {
            throw PluginError.install("赛事直播源必须使用 live 类型，并实现 getMatches、matchEvent、getChannels、resolve、getStatus；仅旧版固定 ID 保留 video 兼容")
        }
    }
}

private struct FootballLiveProviderCatalog: Decodable {
    let schema: Int
    let updatedAt: String?
    let providers: [FootballLiveCatalogEntry]
}

private struct FootballLiveCatalogEntry: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let manifest: String
    let type: String
    let version: String
    let description: String?
}

private struct FootballLiveProviderLogSheet: View {
    let plugin: InstalledPlugin
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [String] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(lines.isEmpty ? "暂无诊断日志" : lines.joined(separator: "\n"))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(STVTheme.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(16)
            }
            .background(STVTheme.bg)
            .navigationTitle("\(plugin.manifest.name) · 诊断日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("清空") { PluginLog.clear(plugin.id); lines = [] }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("复制") {
                        UIPasteboard.general.string = lines.joined(separator: "\n")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task { lines = PluginLog.lines(plugin.id) }
        }
    }
}
