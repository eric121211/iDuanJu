# 赛事直播线路管理改造进度

## 开发基线

- 仓库：`ericto888/iDuanJu`
- 专用分支：`feature/live-source-manager`
- 基准分支：`feature/live-match-score-card`
- 不合并 main；不改动基准分支。
- 测试策略：全部开发阶段完成后统一执行完整测试与构建回归。

## 阶段一：独立配置模型与 Provider 准入

状态：代码已提交，待最终统一测试。

- 独立 UserDefaults 配置、schema 版本、模块开关、Provider 关联、独立启停和排序。
- 关联移除不卸载插件；赛事内启停不改变 PluginStore 全局状态。
- 新 Provider 使用 `PluginType.live`，要求 getMatches、matchEvent、getChannels、resolve、getStatus 五项能力。
- 仅旧固定足球直播插件 ID 保留 `type=video + detail/play` 兼容。
- 插件卸载或 manifest 升级后不再满足能力要求时，清理失效关联。
- 配置、迁移、启停、排序、能力筛选、请求策略和缓存隔离的测试已编写，未执行。

## 阶段二：独立协议、Provider Hub 与详情页聚合

状态：核心代码已提交，待最终统一测试。

- 新增 `FootballLiveJSProvider`，按独立协议调用五个函数；不调用普通视频插件的 detail/play。
- 新 Provider 使用 `type=live`，不会被 PluginStore.videoSources 加入普通视频/短剧站源分类。
- Bridge 通过 JSVideoProvider 的 live 专用分支接入现有播放器；旧固定插件才走 detail/play 兼容路径。
- Hub 并发请求所有已关联 Provider，并按用户配置顺序聚合结果；某个 Provider 失败不会阻断其他源。
- 每个 Provider 执行 getStatus → getMatches → matchEvent → getChannels；用户点击频道后调用 resolve。
- 缓存键包含比赛 ID、Provider ID、插件版本、开赛时间、球队、比分和比赛状态。
- 详情页按 Provider 分组展示线路；点击线路保留对应 series/detail，继续走原有 Catalog/Route 播放流程。
- ESPN 仍是唯一赛事事实来源；沿用开赛前 2 小时自动加载、手动加载和完场后 1 小时请求窗口。
- Provider 请求开始、状态、成功、空线路和异常写入各自插件诊断日志。

### 相关文件

- `STV/FootballLive/Network/FootballLiveJSProvider.swift`
- `STV/FootballLive/Network/FootballLivePluginBridge.swift`
- `STV/Plugins/PluginProviders.swift`
- `STV/Plugins/PluginManifest.swift`
- `docs/football-live-provider-protocol-v1.md`

## 阶段三：赛事线路管理 UI 与安装入口

状态：已提交，待最终统一测试。

- 入口：「我的 → 赛事设置 → 直播线路管理」。
- 模块总开关：关闭后隐藏赛事 Tab，并停止 Hub 请求；不删除配置、缓存或插件。
- 已关联 Provider：赛事内独立启停、上移/下移排序、移除关联、查看和清空插件诊断日志。
- 已安装且满足 live 协议能力的 Provider 可直接关联；普通插件中心隐藏 live 类型，不把它作为普通站源管理。
- 每个 Provider 可在赛事线路管理内按 manifest.update.url 检查更新，并继续使用统一权限确认和签名校验流程。
- HTTPS manifest / .idjplugin URL 通过现有 PluginInstaller 安装预检。
- 文件支持 .idjplugin / JSON 插件包；也支持同时选择 JS 文件和对应 manifest.json。
- 安装使用现有 PluginConsentSheet，由用户确认后调用 PluginStore.commit；安装完成后才建立赛事关联。
- URL 下载仍强制 HTTPS 公网域名、443 端口、禁止内网解析，并使用原有完整性、签名和权限校验。
- 移除赛事关联不会调用 PluginStore.uninstall；赛事启停不会调用 PluginStore.setEnabled。
- PluginStore 仅提供通用 QuickJS 沙箱、网络权限和安装完整性基础设施；赛事业务入口与 Provider 协议独立于普通视频插件 detail/play。

## 阶段四：真实源迁移与统一回归

仍待完成：

1. 获取旧足球直播插件真实 manifest/JS，核对其赛事匹配逻辑、域名权限和线路解析方式。
2. 获取 JRS、88 的真实源代码或受控安装包，分别改造为 `type=live` 并实现协议 v1。
3. 补齐协议解析、provider 导入、启停、移除、排序、缓存隔离、并发失败隔离、日志与播放器归属测试。
4. 最后一次性执行 XCTest、UI 测试、iOS 构建和赛事/普通短剧/TVBox 播放器回归。
5. 未实际运行的测试不得标记通过。

## 尚未声称完成的事项

- JRS / 88 尚未迁移，仓库中未发现它们的独立源代码。
- 尚未运行任何本轮新增测试或构建。
- 尚未合并基准分支或 main，也未触发 IPA 发布构建。
