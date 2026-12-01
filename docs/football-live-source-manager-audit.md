# 赛事直播线路管理：现状审查与改造边界

> 审查分支：`feature/live-source-manager`  
> 基准提交：`71170365b3ef218c91327f26ef387b414805ce15`  
> 审查范围：赛事详情线路获取、JS 插件桥接、插件清单/运行时、导航开关、现有测试。  
> 本文是静态代码审查记录；尚未执行 iOS 构建或真机回归。

## 1. 现状结论

当前实现仍是“ESPN 原生赛事中心 + 一个固定足球直播 JS 插件”的单 Provider 模式，并非多线路源管理器。

实际调用链：

`FootballMatchDetailView`（赛事详情页）
→ `FootballLivePluginBridge.fetchDetail(for:)`
→ 固定插件 `com.eric.idj.footballlive`
→ `JSVideoProvider.detail(HGSeries)`
→ 插件返回 `lines[] / episodes[]`
→ `Catalog.primeDetail`
→ 现有 `Route.play` / 播放器。

ESPN 的比赛、比分、赛程和详情由 `FootballLiveStore` / `ESPNFootballService` 管理。线路插件只在详情页根据 ESPN 生成的 `HGSeries.liveMatch` 上下文寻找频道；当前没有把线路插件结果写回 ESPN 比赛数据的代码路径。

## 2. 已确认的问题

### P0：单插件 ID 写死，无法多源

- `STV/FootballLive/Network/FootballLivePluginBridge.swift` 的 `pluginID` 固定为 `com.eric.idj.footballlive`。
- `resolveAndLoad` 只读取该插件，且要求 `type == video`、能力包含 `detail` 和 `play`。
- `FootballLiveViews.swift` 的详情页状态、提示文案、加载前检查和线路请求均再次引用这个固定 ID。
- 当前一个插件返回多条 line，但这些 line 是同一个站点插件内部的线路，不等于多个独立 Provider。

### P0：赛事线路与普通插件系统存在执行耦合

- 赛事桥接通过 `JSVideoProvider` 执行插件的 `detail`，播放仍依赖相同插件的 `play`。
- 插件清单已有 `PluginType.live`，但它的 required capabilities 只有 `play`；当前赛事桥接并不使用该类型。
- 因此不能简单把现有插件改成 `type: live`：这会与当前 `JSVideoProvider` / `HGSeries` / `Catalog` 播放链不兼容。
- QuickJS、PluginStore、PluginRuntime 已经提供现有插件隔离执行、安装、更新、启停和卸载能力。赛事模块应建立独立的 Provider 关联和调度层，不应再造 JS 引擎或绕过既有安全权限校验。

### P1：无独立关联配置和管理 UI

- 赛事详情页直接从 `PluginStore.snapshot(pluginID)` 读取固定插件状态。
- 没有赛事专属的已关联线路清单、赛事内启停、排序、添加/移除关联和状态诊断 UI。
- `PluginStore.setEnabled` 是全 App 插件启停；不能拿它充当赛事线路开关，否则会影响该插件在其他模块的使用。
- 移除赛事关联必须只移除赛事配置，不得调用插件卸载。

### P1：模块入口开关不等于运行总开关

- `RootTabView` 的 `stv.home.showFootballLive` 只过滤赛事 Tab，并在关闭时把当前 Tab 切回首页。
- 赛事 Store / Scheduler / 详情请求和线路请求没有统一的模块总开关生命周期协调。
- 未来总开关需要同时控制入口可见性、赛事刷新任务和 Provider Hub 请求，并在关闭时取消任务、使旧请求结果失效；不能删除缓存或卸载插件。

### P1：线路缓存缺少 Provider 维度

- 当前桥接缓存键只有 `match.id`，单插件时可用，多插件时会造成跨 Provider 结果覆盖。
- 新缓存至少需要区分 match ID、plugin ID、插件版本和规范化比赛上下文；聚合缓存还需纳入启用线路及顺序配置。
- 已有 request token / cancellation 保护值得保留，但扩展到每个 Provider 和聚合请求，并防止停用、移除、卸载或模块关闭后的旧结果回写。

### P2：仓库未包含独立 JRS / 88 源代码

- 对当前分支 `PluginsSrc/` 做了完整文件清单检查，没有发现足球直播、JRS 或 88 看球的内置 JS 插件目录。
- 因而当前 `com.eric.idj.footballlive` 是从已安装插件仓库/插件中心提供的运行时依赖；其内部站点脚本不能仅靠当前仓库的 `PluginsSrc` 拆分。
- 在获得现有足球直播插件的实际 manifest 与 JS 文件前，不应猜测 JRS、88 的实现细节，也不能宣称已完成拆分迁移。

## 3. 必须保留的现有边界

1. ESPN 继续作为唯一赛事事实来源；赛事 Provider 不提供或覆盖比赛比分、赛程、球队和联赛数据。
2. 赛事模块独立保存 Provider 关联配置；插件全局安装状态仍由 PluginStore 管理。
3. 首阶段保持当前 `type: video + detail + play` 兼容方式，新增显式 `footballLiveProvider` capability 作为赛事 Provider 准入标识。不要在未实现新执行器前改成 `type: live`。
4. 复用 `PluginRuntime` 的 QuickJS 隔离、网络域名权限、凭证和插件生命周期；不复制脚本、不在赛事配置中保存 Cookie/密钥。
5. 复用 `JSVideoProvider.detail` 解析的 live lines、`Catalog.primeDetail`、`Route.play` 和现有播放器；本次不修改播放器核心、PiP、方向锁或普通 TVBox/短剧/小说/漫画功能。
6. 普通插件中心的启停、更新和卸载仍是全局状态；赛事内的启停/移除只影响赛事关联。
7. 多 Provider 默认收集所有有效线路，按用户排序显示；单个 Provider 失败、超时、空频道或权限校验失败不得阻断其他 Provider。

## 4. 目标结构

- `FootballLiveSourceManager`：赛事独立配置、模块总开关、Provider 关联、启停、排序、配置迁移。
- `FootballLiveProviderHub`：筛选兼容 Provider、按序调度、超时与错误隔离、聚合线路、请求取消、诊断日志和缓存。
- `FootballLivePluginBridge`：逐步收敛为单 Provider 适配器；不再承担全局固定插件选择。
- 赛事设置 UI：模块开关、已关联线路、添加、启停、排序、移除、版本/安装状态/最近错误。
- 插件安装仍走现有插件中心/PluginStore 的受控安装更新流程。导入 JS 文件或 GitHub JSON 链接时，先经过现有 manifest 校验、完整性和域名权限校验，再安装并关联；不能直接把任意脚本注入运行时。

## 5. 建议实施顺序

### 阶段 1：契约和独立配置
- 新增赛事 Provider manifest 能力常量与兼容性校验。
- 新增版本化 `FootballLiveSourceConfiguration` / `FootballLiveSourceManager`。
- 将旧固定插件作为迁移候选，但仅在 manifest 确认兼容时自动关联；旧配置迁移失败时保留原运行路径，不得让用户突然失去现有直播。
- 增加配置迁移、关联启停/排序/移除和能力筛选测试。

### 阶段 2：Provider Hub
- 以配置为唯一关联来源，替换详情页固定 ID 检查。
- 按顺序调用所有有效 Provider，收集各自线路并隔离错误。
- 缓存键加入 Provider ID / 版本 / 比赛上下文 / 配置版本。
- 为配置变更、插件停用/卸载/更新、页面离开和模块关闭增加取消与 generation 保护。

### 阶段 3：管理 UI 与安装入口
- 增加“我的 → 赛事设置 → 直播线路管理”。
- 支持从已安装兼容插件中添加；文件/JSON URL 导入复用 PluginStore 安装校验，安装成功后再建立赛事关联。
- 提供启停、排序、移除、更新入口和线路级诊断日志。
- 明确赛事内移除不等于卸载插件。

### 阶段 4：迁移和回归
- 获取并审查现有 `com.eric.idj.footballlive` manifest/脚本，确认 JRS、88 的真实实现和域名权限后再拆分。
- 验证 ESPN 数据不受 Provider 影响、普通插件分类不出现赛事 Provider、每个 Provider 独立启停和失败回退。
- 执行 XCTest、赛事 UI 测试、构建及 iPhone 真机回归；未实际执行的测试不得标记通过。

## 6. 本次静态审查涉及的主要文件

- `STV/FootballLive/Network/FootballLivePluginBridge.swift`
- `STV/FootballLive/Store/FootballLiveStore.swift`
- `STV/FootballLive/Views/FootballLiveViews.swift`
- `STV/Plugins/PluginManifest.swift`
- `STV/Plugins/PluginStore.swift`
- `STV/Plugins/PluginProviders.swift`
- `STV/Views/RootTabView.swift`
- `STVTests/FootballLiveStoreTests.swift`
- `docs/football-live-module-and-provider-design.md`

