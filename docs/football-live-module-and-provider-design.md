# 赛事中心独立模块与多线路插件架构设计

> 文档状态：静态审查完成，设计待确认；本提交仅新增设计文档，不修改 Swift、JS 插件或现有配置。
>
> 目标分支：`feature/live-match-score-card`
>
> 对照上游：`my-name-is-alan/iDuanJu` `dev/v1.6.48`
>
> 审查基准：当前分支 `3ae2c920072707f77b518f617dc9bacab7f3cc05`
>
> 核心目标：参考上游音乐模块的独立 Store + 多数据源管理 + 统一 Provider Hub 模式，将赛事中心升级为独立业务模块，并允许 JRS、88 看球及未来每个直播网站以独立 JS 插件接入。

---

## 1. 设计结论

赛事中心应采用：

- 一个独立赛事模块（FootballLiveModule）。
- 一个独立配置和状态管理器（FootballLiveStore / FootballLiveSourceManager）。
- 一个统一线路调度器（FootballLiveProviderHub）。
- 一个直播网站对应一个独立 JS 插件，例如 JRS 插件、88 看球插件。
- 主程序继续负责 ESPN 赛事数据、比分、赛程、详情、线路展示和播放器路由。
- 插件中心继续负责插件安装、更新、启用、停用、卸载和运行时生命周期。

赛事中心不得绑定某个固定直播插件 ID。新增兼容插件后，用户可在赛事设置中将其添加为线路数据源，无须重新编译 IPA。

## 2. 上游音乐模块对照

审查对象：上游 `dev/v1.6.48`。

### 2.1 可借鉴的模块分层

| 上游音乐模块 | 主要职责 | 赛事中心对应设计 |
|---|---|---|
| `MusicHomeView` / 独立根 Tab | 模块入口和页面 | `FootballLiveModuleView` |
| `MusicSettingsView` | 模块专属设置入口 | `FootballLiveSettingsView` |
| `MusicStore` | 模块数据、偏好、缓存等 | `FootballLiveStore` |
| `MusicProviderHub` | 聚合和调度多个平台 | `FootballLiveProviderHub` |
| `LXMusicSourceStore` | 自定义 JS 音源导入、探测、启停、排序、移除 | `FootballLiveSourceManager` |
| QuickJS / 插件运行环境 | 沙箱执行脚本 | 复用现有 `PluginRuntime` |
| `MusicPlayerEngine` | 音乐专用播放引擎 | 不照搬；继续复用现有视频播放器 |

### 2.2 LXMusicSourceStore 的关键模式

上游 `STV/Music/MusicLXSource.swift` 中的 `LXMusicSourceStore`：

- 独立保存自定义音源列表。
- 支持从 URL 或脚本内容导入。
- 导入时先解析脚本元数据，再通过 QuickJS probe 验证能力。
- 保存唯一 ID、名称、作者、版本、脚本、支持平台、启用状态、添加时间和错误状态。
- 提供启用/停用、置顶排序、刷新和移除操作。
- 通过本地 JSON 持久化配置。
- 运行时只使用启用的音源。

赛事中心应借鉴“独立管理数据源关联”的思想，但不应复制音乐脚本导入和 QuickJS 沙箱。赛事线路脚本已经由现有 PluginStore 安装并由 PluginRuntime 执行；赛事管理器只挑选符合赛事能力契约的已安装插件。

### 2.3 上游模块入口模式

上游通过 `SourceGate.showMusicTab` 控制根 Tab 是否显示，音乐首页可从自身设置按钮进入 `MusicSettingsView`，同时也可从“我的”进入同一设置路由。

我们当前分支已具备独立根导航结构：`RootTabView` 的赛事入口通过独立 `Stack` 承载 `FootballLiveModuleView`。因此无需重新设计导航架构，只需补齐模块开关语义和专属设置路由。

## 3. 当前分支静态审查结果

### 3.1 已具备，可直接复用

| 现有代码 | 已有能力 | 处理方式 |
|---|---|---|
| `STV/FootballLive/FootballLiveModule.swift` | 赛事根页面入口 | 保留 |
| `STV/Views/RootTabView.swift` | 赛事独立 Tab / 独立导航栈 | 保留，仅调整模块启用条件和设置路由 |
| `STV/FootballLive/Store/FootballLiveStore.swift` | ESPN 比分数据 Store、请求 generation、列表/详情任务取消 | 保留赛事数据职责，不混入插件生命周期 |
| `FootballLiveCache` | 赛事比分和详情独立缓存 | 保留 |
| `FootballLiveScheduler` | 赛事刷新调度 | 保留；模块关闭时确保停止 |
| `PluginStore.snapshot/allSnapshot` | 读取已安装插件快照 | 用于枚举候选线路插件 |
| `PluginStore.setEnabled/uninstall/commit` | 插件启停、卸载和更新 | 完全复用，不重写 |
| `PluginRuntime.call/unload` | JS 插件执行与实例释放 | 完全复用，不另建 JS 引擎 |
| `JSVideoProvider.detail()` | 将比赛元数据传入 JS 的 `detail`，解析多条线路和频道 | 作为现有播放契约的基础，增加赛事专用能力门槛 |
| `Catalog.primeDetail` + `Route.play` | 将线路详情交给既有 Catalog / 播放器 | 保留，不开发第二套播放器 |

### 3.2 当前主要限制

1. `FootballLivePluginBridge.pluginID` 固定为 `com.eric.idj.footballlive`。
2. `resolveAndLoad()` 只检查一个插件，并要求其为 `.video` 类型且具备 `detail`、`play` 能力。
3. 详情页直接检查固定插件是否安装和启用。
4. 线路缓存键目前只有比赛 ID，不能区分不同线路插件、插件版本和线路配置变化。
5. 当前返回一个 `HGSeries` / `HGSeriesDetail`，不能汇总多个插件的匹配结果。
6. 当前没有赛事专属设置页、已关联线路列表、线路顺序管理和移除关联功能。
7. 当前 `stv.home.showFootballLive` 只控制 Tab 显示；它不是模块运行总开关，也不会完整取消赛事请求。
8. 当前桥接层没有完整的模块关闭/插件解绑请求代次保护；线路请求晚返回时需防止旧数据写入 Store / Catalog。

### 3.3 插件系统的重要兼容边界

当前 `PluginManifest` 已有 `PluginType.live`，但其 required capabilities 只有 `play`；现有赛事适配链使用的是 `JSVideoProvider`，其中 `detail()` 会传入 `liveMatch` 元数据并解析多条直播线路和频道。

因此第一阶段**不应贸然将赛事线路插件改为 `type: live`**。建议保留与当前 `JSVideoProvider` 契约兼容的 `type: video`，新增显式能力标识 `footballLiveProvider`。候选插件必须同时满足：

- `type == video`
- `capabilities` 包含 `detail`
- `capabilities` 包含 `play`
- `capabilities` 包含 `footballLiveProvider`

这样不会把普通短剧/长视频插件误当成赛事线路，也不需要破坏现有 JSVideoProvider / Catalog / 播放器流程。

未来如需正式引入 `PluginType.live`，应另行设计完整的 Live Provider 协议和 Provider 实现，不与本阶段混做。

## 4. 目标架构

```
RootTabView
  └── FootballLiveModuleView
        ├── FootballLiveHomeView
        ├── FootballMatchDetailView
        ├── FootballLiveLineSelectionView
        └── FootballLiveSettingsView
              ├── 模块总开关
              ├── 直播线路数据源列表
              ├── 添加线路（从已安装兼容插件中选择）
              └── 线路优先级 / 启停 / 解除关联

FootballLiveStore
  ├── ESPN 比分、赛程、详情和状态
  ├── 模块启用状态
  └── 生命周期 / 请求协调

FootballLiveSourceManager
  ├── 已关联 plugin IDs
  ├── 每个线路的 enabled / order
  ├── 配置 schema 版本
  ├── 安装状态与兼容状态（由 PluginStore 快照派生）
  └── 持久化与配置迁移

FootballLiveProviderHub
  ├── 读取已启用且仍兼容的线路插件
  ├── 按优先级调度匹配
  ├── 单线路错误隔离和超时
  ├── 汇总线路结果
  └── 请求取消、缓存和诊断

PluginStore / PluginRuntime
  └── 插件安装、更新、启停、卸载、QuickJS 执行（不改造）

Catalog / Route.play / 现有播放器
  └── 继续负责线路播放
```

## 5. 插件身份和线路协议

### 5.1 一条线路对应一个插件

建议独立插件 ID 示例：

- JRS：`com.eric.idj.provider.jrs`
- 88 看球：`com.eric.idj.provider.88kanqiu`
- 后续其他网站：每个网站分配自己的稳定插件 ID。

名称、作者、版本、更新 URL 和权限以各自 manifest 为准。不要在主程序中维护 JRS/88 等站点名称白名单。

旧的 `com.eric.idj.footballlive` 插件应作为迁移对象处理：在确认它实际承担的线路职责后，将其中各站点适配逻辑拆分为独立插件；迁移前不得直接删除旧插件或覆盖其现有能力。

### 5.2 Manifest 能力标识

线路插件仍使用当前 JS 插件格式和 `type: video`，在 capabilities 中声明：

```json
{
  "type": "video",
  "capabilities": ["detail", "play", "footballLiveProvider"]
}
```

上面是设计示意，实际 manifest 仍需遵守现有 schema、权限域名、完整性和签名规则。

### 5.3 统一输入

每个线路插件接收同一份规范化比赛上下文，由主程序转换为现有 `LiveMatchInfo` / `HGSeries`：

- provider：`espn`
- providerEventId
- leagueSlug / leagueName
- homeTeam / awayTeam（名称、可选徽标）
- homeScore / awayScore（可空）
- status / statusText
- kickoffAt（规范化时间）
- displayClock（可空）
- matchDate / kickoff（按既有插件契约转换的时间字符串）

每个插件只能使用此比赛上下文去匹配自己的站点，不得改变 ESPN 比分和赛程数据。

### 5.4 统一输出

复用当前 JS `detail({id, liveMatch})` 返回结构：

- 插件返回匹配到的比赛详情。
- `lines[]` 表示该网站的直播线路。
- 每条线路的 `episodes[]` 表示可选择频道。
- 选中频道后仍由对应插件的 `play()` 解析最终播放地址。

主程序增加赛事 Provider 校验，拒绝普通视频插件。对输出做数量、字符串长度、空 ID、空频道和 URL/域名权限校验。一个插件匹配失败、超时或返回空线路，不得阻断其他插件。

## 6. 数据模型与持久化

新增独立的 `FootballLiveSourceManager`，不把赛事关联关系写进 `PluginStore`，也不把 PluginStore 的 enabled 字段当作赛事线路开关。

建议数据模型：

```swift
struct FootballLiveSourceEntry: Codable, Identifiable, Hashable {
    var pluginID: String
    var enabled: Bool
    var order: Int
    var addedAt: Date
    var id: String { pluginID }
}

struct FootballLiveSourceConfiguration: Codable {
    var schemaVersion: Int
    var moduleEnabled: Bool
    var sources: [FootballLiveSourceEntry]
}
```

字段建议：

- `moduleEnabled`：赛事模块总开关。
- `pluginID`：关联插件稳定 ID。
- `enabled`：该插件在赛事模块内是否参与匹配。
- `order`：线路优先级；UI 可用上移/下移或拖动排序。
- `addedAt`：添加时间。
- `schemaVersion`：未来配置升级使用。

持久化优先使用赛事独立命名空间，例如 `Application Support/FootballLiveSources.json`，原子写入；也可沿用项目已经验证的 UserDefaults 小配置模式。不得存储插件脚本副本、Cookie 或插件凭证；这些仍由 PluginStore / PluginSecrets 管理。

插件安装、启用状态、版本、能力和 manifest 元数据一律从 `PluginStore.snapshot/allSnapshot` 派生，不重复保存，避免双重真相。

### 6.1 三种启用状态必须区分

- 赛事模块总开关：决定赛事中心是否运行。
- 赛事线路关联开关：决定该插件是否参与赛事线路匹配。
- 插件中心启用开关：决定插件在全 App 是否可运行。

有效线路条件为：模块启用 AND 赛事关联启用 AND 插件已安装 AND 插件在 PluginStore 中启用 AND manifest 满足赛事能力协议。

赛事关联开关不能擅自调用 `PluginStore.setEnabled`，否则会影响插件在其他模块的使用。

## 7. 添加、移除和插件生命周期

### 7.1 添加线路

1. 打开赛事设置 → 直播线路。
2. 点击“添加线路”。
3. 从 `PluginStore.allSnapshot()` 中筛选已安装且声明 `footballLiveProvider` 的兼容插件。
4. 展示插件名称、作者、版本、安装/启用状态和能力说明。
5. 用户选择后创建 `FootballLiveSourceEntry`，默认启用并排在列表末尾（或按明确的默认策略）。
6. 若无可添加插件，提供进入现有插件中心的入口；不在赛事设置内重做安装流程。
7. 未安装的插件不得伪装成已添加或显示可用。

### 7.2 移除线路

“移除”仅删除赛事模块的关联记录，不调用 `PluginStore.uninstall`，也不删除插件文件、凭证或其他模块配置。

### 7.3 插件在插件中心被停用、卸载或更新

- 插件停用：线路条目保留，显示“插件已停用”，不参与请求。
- 插件卸载：关联条目保留为不可用/待恢复状态，允许用户手动移除；若同 ID 重新安装并兼容，自动恢复可用。
- 插件更新：重新读取 manifest/version/capabilities；若不兼容则暂停该线路并给出原因。
- 插件 watchdog 自动停用：从 PluginStore 快照观察到 enabled=false 后立即停止调度该线路。
- 插件更新或停用触发 PluginRuntime.unload 的既有机制继续由 PluginStore 负责。

不在本阶段修改 PluginStore 的安装、卸载和更新逻辑。可通过观察 PluginStore.revision 或进入页面时刷新快照完成状态同步。

## 8. 多线路调度和回退策略

### 8.1 默认自动匹配

- 按用户设定优先级读取有效线路插件。
- 对同一场比赛依次调用每个插件的 `detail()`。
- 只要返回有效频道列表，就将其加入该比赛的线路结果集合。
- 单线路失败记录独立错误并继续下一个线路。
- 所有线路都尝试后返回聚合结果；不因一个插件失败而显示整个直播服务失败。
- 默认采用顺序请求，避免同一时刻对多个站点造成不必要并发和限流；未来可基于实际耗时评估有限并发。

### 8.2 不只“首个成功就停止”

建议默认收集所有已启用线路的可用结果，用户可以在比赛详情页看到 JRS、88 和其他线路，并手动选择。优先级用于排序和请求顺序，不应导致其他成功线路永远不可见。

若未来增加“快速模式”，可配置为首个成功即停止，但不能作为默认行为。

### 8.3 失败隔离

每个插件有独立超时、异常捕获和诊断信息。脚本抛错、超时、空结果、无有效频道或域名权限错误均视为该线路失败，继续处理后续线路。

不应将线路请求错误写入比分 Store 的 `lastError`，两者属于不同业务域。

### 8.4 比赛请求时间规则

继续保留现有规则：

- 开赛前超过 2 小时：不请求直播线路。
- 开赛时间未知：不请求。
- 开赛临近、比赛中、半场、加时、点球、暂停：按现有策略允许。
- 已结束：以赛事接口返回的完场状态为准，记录首次确认完场的时间；确认后 1 小时内允许请求，保留颁奖、采访和赛后直播可能性；超过 1 小时后不再请求直播线路。不得用开球时间估算完场，避免加时、点球比赛被提前关闭。

时间策略由主程序统一判断，不允许每个插件自行改变。

## 9. 缓存、并发与取消

当前缓存键仅为比赛 ID，升级后必须区分插件：

`matchID + pluginID + pluginVersion + matchContextFingerprint`

聚合结果缓存则至少包含：

- 比赛 ID
- 当前启用线路 ID 列表及顺序
- 各插件版本
- 规范化比赛上下文摘要
- 缓存时间和 schema 版本

建议继续保留现有 5 分钟线路缓存基准，手动刷新绕过缓存。线路关联、启停、排序、插件版本或比赛上下文发生变化时，失效对应聚合缓存。

必须增加请求代次/Token：

- 模块关闭时 generation 递增、取消所有线路请求。
- 线路被停用或移除时，取消或丢弃该线路未完成请求。
- 插件卸载/停用/更新时，运行时错误应被隔离；旧结果不得写入当前缓存。
- 比赛详情页面离开时可取消该页面不再需要的请求，但不得误取消其他仍在使用的共享请求。
- 每次 await 后校验 Task cancellation、模块状态、请求 generation 和插件仍有效。
- 旧请求即使不能被底层 QuickJS 立即中断，也必须保证结果不会回写 Store 或 Catalog。

Catalog 的 key 由 `HGSeries.source` 和 `seriesId` 决定；不同插件必须使用各自 `DramaSource.plugin(pluginID)`，并为同一比赛生成稳定且插件隔离的 `seriesId`，防止线路串源。

## 10. 模块开关和导航语义

### 10.1 总开关

赛事模块总开关应控制：

- 是否显示赛事根 Tab。
- 是否启动赛事首页刷新调度。
- 是否加载比赛详情。
- 是否请求任何直播线路插件。
- 是否接受线路请求结果写入缓存和 Catalog。

关闭时：
- 取消赛事列表、详情和线路任务。
- 停止 Scheduler。
- 清理临时 loading 状态。
- 不卸载任何插件。
- 不删除赛事缓存、线路关联和用户排序。
- 当前停留在赛事 Tab 时切回首页，沿用 RootTabView 现有行为。

### 10.2 兼容当前开关

当前 `stv.home.showFootballLive` 只控制 Tab 可见性。新设计应将它迁移为模块总开关的旧版兼容来源，避免出现“入口隐藏但后台继续请求”的双重语义。

迁移规则：
- 若新配置键不存在，首次启动时读取旧 `stv.home.showFootballLive` 作为 `moduleEnabled` 初始值。
- 写入新配置后，新配置成为唯一权威状态。
- 不再保留两个独立且互相矛盾的“显示赛事入口”和“赛事模块总开关”。
- 赛事设置页可从赛事首页齿轮进入；“我的”提供同一设置页入口，确保模块关闭后仍能重新开启。

### 10.3 独立设置页

建议设置页分区：

1. 赛事模块：总开关、数据更新时间、模块状态。
2. 直播线路：已添加线路列表、启用状态、优先级、版本、兼容状态。
3. 添加线路：从已安装兼容插件选择；提供插件中心入口。
4. 线路策略：自动收集全部可用线路、手动刷新、缓存有效期（如有必要）。
5. 诊断：各线路最近匹配时间、最近错误、插件版本；不展示敏感凭证。

设置页从赛事首页右上角设置入口和“我的”进入同一 Router destination，不复制两套页面。

## 11. 赛事数据、线路数据与播放器边界

- ESPN 原生 Provider 仍是比赛、比分、赛程、联赛和球队数据的权威来源。
- 线路插件只做网站赛事匹配、直播频道发现和播放地址解析。
- 插件不得回写或覆盖 ESPN 比分。
- 主程序负责线路结果聚合、展示、排序和选择。
- 播放继续通过 `Catalog.primeDetail`、`Route.play(series, episodeIndex)` 和现有 `JSVideoProvider.play()`。
- 不新建播放器、不修改播放核心、PiP、方向锁、后台音频和播放队列。
- 不为了接入多线路而改变 TVBox、短剧站源、小说和搜索模块。

## 12. 实施拆分

### 阶段 A：文档与契约确认
- [x] 上游音乐模块与当前赛事模块首轮静态对照。
- [x] 确认当前赛事桥接固定单插件 ID 的限制。
- [x] 确认 PluginStore / PluginRuntime / JSVideoProvider / Catalog 可复用边界。
- [ ] 用户确认本设计及线路插件协议。

### 阶段 B：独立配置与设置页
- 新增 `FootballLiveSourceManager` 和持久化配置。
- 将赛事总开关与旧 `stv.home.showFootballLive` 兼容迁移。
- 新增赛事设置 Router destination 和 UI。
- 添加/启停/排序/移除关联，不改插件安装卸载机制。

### 阶段 C：线路能力协议
- 为赛事线路插件增加 `footballLiveProvider` capability。
- 定义统一 manifest 要求和 JS detail 输入/输出样本。
- 将 JRS、88 看球拆分为独立插件；保留旧插件迁移兼容期。
- 为插件能力筛选和协议解析增加单元测试。

### 阶段 D：Provider Hub
- 将固定 ID Bridge 改为按配置调度多插件。
- 增加每插件结果隔离、顺序调度、聚合、缓存和诊断。
- 复用现有 Catalog / 播放流程。
- 增加取消、generation、插件卸载/更新竞态保护。

### 阶段 E：验证
- 模块关闭时无赛事和线路请求。
- JRS、88 独立启停、优先级调整和单源失败回退。
- 新增第三个兼容插件后无需修改主程序即可添加。
- 插件卸载/停用/更新后的状态正确。
- 线路缓存按比赛、插件和版本隔离。
- 详情页返回、重复进入、手动刷新、播放器跳转无旧请求回写。
- XCTest、构建和 iPhone 真机回归；未实际执行的项目必须标记未验证。

## 13. 本阶段明确不做的事情

- 不修改现有播放器或 Catalog 核心。
- 不修改 PluginStore / PluginRuntime 的安装、更新、卸载实现。
- 不将所有直播站点硬编码进 Swift。
- 不让 JRS 或 88 插件提供/覆盖 ESPN 比分数据。
- 不将普通视频、短剧插件自动识别为赛事线路。
- 不在赛事模块关闭时卸载插件。
- 不在本设计确认前拆分或覆盖现有 `com.eric.idj.footballlive` 插件。

---

## 附录：主要源码定位

### 上游音乐模块（`my-name-is-alan/iDuanJu`, `dev/v1.6.48`）
- `STV/Views/RootTabView.swift`
- `STV/Library/SourceGate.swift`
- `STV/Music/MusicViews.swift`
- `STV/Music/MusicSecondaryViews.swift`
- `STV/Music/MusicModels.swift`
- `STV/Music/MusicProviders.swift`
- `STV/Music/MusicLXSource.swift`

### 当前赛事和插件系统（`ericto888/iDuanJu`, `feature/live-match-score-card`）
- `STV/Views/RootTabView.swift`
- `STV/FootballLive/FootballLiveModule.swift`
- `STV/FootballLive/Store/FootballLiveStore.swift`
- `STV/FootballLive/Network/FootballLivePluginBridge.swift`
- `STV/FootballLive/Views/FootballLiveViews.swift`
- `STV/Plugins/PluginManifest.swift`
- `STV/Plugins/PluginStore.swift`
- `STV/Plugins/PluginRuntime.swift`
- `STV/Plugins/PluginProviders.swift`
