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
- 静态审查发现 QuickJS 实例最初只登记普通插件导出函数，已在 `STV/Plugins/PluginRuntime.swift` 将五个 live 协议函数加入导出能力集合，使 manifest 能力预检与运行时导出识别一致。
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

状态：JRS、88 两个独立 Provider 的首版 JS 与 manifest 已提交到站源仓库的隔离开发分支；尚未发布到站源 main，仍需静态审查、协议核对和最终统一测试。

- 已确认旧源仓库目录：`ericto888/iduanju-sources/sources/com.eric.idj.footballlive`。
- 旧插件 manifest 为 v0.7.28，类型为 `video`，同时包含 JRS 与 88 两条播放源链路。
- 已确认 JRS 使用独立赛程索引和 sportsteam 播放页；88 使用 88 看球赛事页、双入口线路发现和播放器解析。
- ESPN 比分、赛程、联赛和球队事实模型不应迁移到任一 Provider；继续由原生赛事中心统一提供。
- 已新增真实源拆分审查文档：`docs/football-live-provider-source-split-audit.md`。
- 已在 `ericto888/iduanju-sources` 的 `feature/split-football-live-providers` 分支新增 `com.eric.idj.live.jrs` 与 `com.eric.idj.live.88kanqiu` 两套 `type=live` manifest / main.js。
- JRS 首版迁移独立赛程索引、赛事候选匹配、sportsteam 频道页、XXTEA 解密和 HLS 解析；不包含 ESPN 比分或赛程事实。
- 88 首版迁移首页/联赛页赛事索引、双入口线路发现、88player / sportsteam 播放解析；不包含 ESPN 比分或赛程事实。
- 两个 Provider 均实现 getMatches、matchEvent、getChannels、resolve、getStatus；各自声明独立 HTTP / media 域名权限。
- 初始阶段曾将两个 Provider 临时登记在站源开发分支 `index.json`；现已迁移至独立 `football-live-index.json`，普通商店索引不再展示直播 Provider 或旧足球直播入口。
- 站源开发分支文件尚未发布到 `iduanju-sources/main`，旧插件目录未改动、未删除；App 的旧插件兼容仍保留。
- 迁移首版尚未通过运行时验证；后续静态审查需重点核对 JRS 队名别名覆盖、88 赛事卡片解析和两者的媒体域名实际命中情况。
- 两个 Provider 代码迁移完成后，统一执行 XCTest、UI 测试、iOS 构建及赛事/普通短剧/TVBox 回归。
- 当前未运行测试、未触发 IPA 构建、未合并 main。

## 专用 JSON 索引导入与更新检查

状态：首版已落地，待静态审查及最终统一测试。

- 新增站源仓库专用 `football-live-index.json`，只列出 JRS、88 两个 `type=live` Provider。
- 普通站源商店 `index.json` 已移除直播分类、旧足球直播入口及 JRS/88 条目；源文件和旧安装兼容代码不删除。
- 赛事线路管理新增专用索引导入/更换入口，默认使用开发分支 JSON URL，索引地址保存在 UserDefaults。
- 刷新索引会读取索引并逐一拉取 manifest，核对 ID、类型、协议能力和版本，自动标记可更新项；安装/更新仍需用户确认权限。
- Provider 更新使用原有安装器和签名/完整性校验；更新完成保留原有关联，不会进入普通插件中心的站源列表。
- 未运行 XCTest、UI 测试、iOS build 或 IPA；未发布站源 main，未合并 App main。

### JSON 索引导入实现补充

- 赛事线路管理现已改为专用 JSON 索引导入，不再在界面提供单个 manifest URL 或本地 JS/插件包直接安装入口。
- 默认索引地址为当前隔离开发分支 `https://raw.githubusercontent.com/ericto888/iduanju-sources/feature/split-football-live-providers/football-live-index.json`，用户可更换并持久化自定义索引 URL。
- 刷新时对索引和各 manifest 增加缓存规避参数，验证重复 ID、live 类型、manifest ID 及五项协议能力；单个 Provider manifest 失败不会阻断其他有效 Provider。
- 安装、更新均从索引中的 manifest URL 下载；更新比较 manifest 实际 SemVer，保留已有关联，继续经过原有权限确认和完整性/签名验证。单个 Provider 行不再提供绕过索引的独立 manifest 更新入口。
- 本轮仅完成代码与静态结构检查；仍未运行测试或构建。
