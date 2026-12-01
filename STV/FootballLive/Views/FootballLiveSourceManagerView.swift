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

                DSSection("添加直播源", footer: "新 Provider 使用独立 live 协议（getMatches、matchEvent、getChannels、resolve、getStatus），不进入普通站源分类。旧版固定插件保留兼容。安装前会经过现有插件完整性和域名权限校验。", separatorInset: 58) {
                    let candidates = compatibleUnlinkedPlugins
                    if candidates.isEmpty {
                        Text("没有可添加的已安装兼容插件。")
                            .dsFont(13, relativeTo: .caption)
                            .foregroundStyle(STVTheme.tertiary)
                            .dsRow(vertical: 10)
                    } else {
                        ForEach(candidates) { plugin in
                            DSRow(plugin.manifest.name, icon: "puzzlepiece.extension",
                                  subtitle: "版本 \(plugin.manifest.version) · \(plugin.enabled ? "插件已启用" : "插件中心已停用")",
                                  value: "添加", chevron: true) {
                                if manager.add(plugin) { message = "已关联 \(plugin.manifest.name)" }
                            }
                        }
                    }
                    DSRow("从 GitHub JSON / HTTPS 地址安装", icon: "link", subtitle: "支持 manifest.json 或 .idjplugin") {
                        urlText = ""
                        showURL = true
                    }
                    DSRow("导入 JS 文件 / 插件包", icon: "doc.badge.plus", subtitle: "选择 .js + 对应 manifest.json，或 .idjplugin 包") {
                        Task { await importFiles() }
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
                    if manager.add(installed) {
                        message = "已安装并关联 \(installed.manifest.name)"
                    } else {
                        message = "插件已安装，但不符合赛事直播 Provider 能力要求，未加入赛事线路"
                    }
                } catch {
                    message = error.localizedDescription
                }
            }
        }
        .dsDialog("直播源地址", isPresented: $showURL, message: "粘贴 GitHub 上的 manifest.json、.idjplugin 或 HTTPS 插件地址。") {
            [.cancel(), .primary("校验并安装", disabled: { urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                let target = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
                Task { await prepareURL(target) }
            }]
        } extra: {
            DSTextField("https://raw.githubusercontent.com/…/manifest.json", text: $urlText, icon: "link")
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
        }
        .sheet(item: $logPlugin) { plugin in
            FootballLiveProviderLogSheet(plugin: plugin)
        }
        .accessibilityIdentifier("football.liveSourceManager")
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
