# 赛事模块完整文档（上游合并支撑）

> 生成日期：2026-12-03 · 分支：`feature/live-match-score-card`（352a586）
> 上游：https://github.com/my-name-is-alan/iDuanJu `main` = `b379a77`
> 结论先行：**上游 main 中不存在任何赛事模块代码**（无 `STV/FootballLive/`、无 `.live` 插件类型）。
> 本次合并是"全新引入"，且 fork 相对上游还有大量非赛事演进（App 版本 1.6.45 vs 1.0.11、
> HomeView/PluginViews 重写、上游独有 desktop/ 与 examples/ 目录），**整树 git merge 不可行**，
> 必须按本文件的清单做文件级提取 + 共享层补丁施加。

---

## 1. 模块概述

赛事（足球直播）模块提供独立的"赛事中心"一级 Tab：

- **首页**：ESPN 赛程数据驱动的比赛列表。联赛分类（固定头部，可自定义启停）、状态筛选
  （全部/进行中/未开始/已结束）、日期横滑换天（手势仅绑定在比赛列表区）、比分卡
  （展开/收起随滚动缩放——**缩放实现已锁定，不再改动**）、直播红点与"正在直播"分组。
- **详情页**：吸顶比分卡（滚动收缩）、事件/阵容/统计/概述子页、内嵌 16:9 直播播放器
  （详情页内直接播，支持横屏铺满与画中画）、线路选择页。
- **播放**：复用全局播放内核 `PlaybackCoordinator`（共享文件，零足球代码），插件化
  线路解析，失败自愈阶梯，PiP 会话保留。
- **设置**：我的页"显示赛事中心"开关（隐藏/显示 Tab）、清除缓存联动清理赛事缓存。

## 2. 文件清单与职责

### 模块代码（全部新增，共 16 个 Swift 文件 / 约 7,683 行）

| 文件 | 行数 | 职责 |
|---|---|---|
| `STV/FootballLive/FootballLiveModule.swift` | 10 | Tab 入口 `FootballLiveModuleView` → 首页 |
| `STV/FootballLive/Views/FootballLiveViews.swift` | 4,171 | 首页 `FootballLiveHomeView`、详情 `FootballMatchDetailView`、比分卡 `FootballMatchScoreHero`、比赛卡、线路选择页、内嵌播放器 `FootballInlineLivePlayer`、PiP 会话所有者 `FootballPiPSessionOwner`、线路状态库 |
| `STV/FootballLive/Views/FootballLogoView.swift` | 161 | 队徽加载视图 |
| `STV/FootballLive/Store/FootballLiveStore.swift` | 442 | `FootballLiveStore.shared`：比赛/详情/评论状态，ESPN 轮询驱动，失败退避与 stale 状态 |
| `STV/FootballLive/Scheduler/FootballLiveScheduler.swift` | 138 | 前后台轮询调度：20s 直播刷新、开球后截断、失败指数退避 30→60→120→240→300s |
| `STV/FootballLive/Cache/FootballLiveCache.swift` | 179 | 磁盘缓存（赛程/详情/队徽），"我的-清除缓存"联动 |
| `STV/FootballLive/Models/FootballLiveModels.swift` | 189 | 比赛/球队/事件/阵容等领域模型 |
| `STV/FootballLive/Models/FootballLiveDetailModels.swift` | 121 | 详情页子模型 + `FootballLiveLineStatusStore`（线路状态 v1） |
| `STV/FootballLive/Models/FootballTeamNames.swift` | 299 | 中文队名映射表访问 |
| `STV/FootballLive/Network/ESPNFootballProvider.swift` | 528 | ESPN 赛程/比分 Provider（分区/日期/联赛参数） |
| `STV/FootballLive/Network/ESPNFootballService.swift` | 101 | ESPN HTTP 会话封装 |
| `STV/FootballLive/Network/ESPNFootballDTO.swift` | 264 | 赛程 DTO + 映射 |
| `STV/FootballLive/Network/ESPNFootballDetailDTO.swift` | 360 | 详情 DTO + 映射 |
| `STV/FootballLive/Network/ESPNFootballDetailService.swift` | 5 | 详情服务组合根 |
| `STV/FootballLive/Network/FootballLiveJSProvider.swift` | 147 | JS 插件协议适配：resolve（20s 总超时）、vid 解码、`series.liveMatch` 语义 |
| `STV/FootballLive/Network/FootballLivePluginBridge.swift` | 558 | 双通道线路发现（jrs + 88看球）、5 分钟线路结构缓存、`escalatedResolve` 旧 vid 升级重匹配（90s 冷却）、30s 聚合超时 `withTimeout` |

### 测试（新增）

- `STVTests/FootballLiveMapperTests.swift` — DTO 映射
- `STVTests/FootballLivePluginBridgeTests.swift` — 线路桥/缓存
- `STVTests/FootballLiveStoreTests.swift` — Store/退避阶梯
- `STVUITests/FootballLiveUITests.swift` — 首页/详情冒烟（断言当前固定头部行为）

### 资源（新增）

- `STV/Resources/football_names_zh.json` + `STV/Resources/Licenses/football-team-names-zh-LICENSE.txt`

## 3. 架构与数据流

```
RootTabView (tab 4, 受 stv.home.showFootballLive 开关控制)
  └─ FootballLiveModuleView
       └─ FootballLiveHomeView ──滚动──> FootballMatchDetailView
                                             ├─ FootballInlineLivePlayer（内嵌播放/PiP）
                                             └─ FootballLiveLineSelectionView（线路选择）

数据层：
  FootballLiveStore.shared ←── FootballLiveScheduler（前台 20s / 退避至 300s）
       │                              │
       │ ESPNFootballProvider/Service/DTO（赛程+比分+详情，无鉴权公开 API）
       │
       └─ FootballLivePluginBridge ── 5min 线路结构缓存 ──> 插件(.live) getChannels/matchEvent
                └─ resolve 时实时解析 vid（vid = "eventId|channelId" 仅是标识符，
                   签名直播地址永不过期缓存——每次播放实时向插件取新地址）

播放层：
  Catalog.resolve ─> PluginProviders.resolve(live 分支) ─> FootballLiveJSProvider.resolve
       │                     └─ E_UNSUPPORTED → FootballLivePluginBridge.escalatedResolve
       │                        （强制重新 matchEvent 派生新 vid，90s/比赛冷却）
       └─ PlaybackCoordinator（共享内核：换核→重解析→绕代理→换画质→换线路→错误卡）
            └─ FootballPiPSessionOwner（PiP retain/claim + 3s/12s 延迟兜底）
```

## 4. 共享层集成面（合并时必须随模块带入的补丁）

以下是与上游 `main` 的全部足球相关共享层差异。**注意**：fork 相对上游在共享文件里还有大量
非足球演进，合并不是照搬这些文件的 diff，而是按下述清单手工施加足球补丁。

### 4.1 `STV/Plugins/PluginManifest.swift`

- 插件类型新增 `case live`（label "直播"）。
- `.live` 的必需方法集：`["getMatches", "matchEvent", "getChannels", "resolve", "getStatus"]`。
- 新增 `isVisibleInHomeVideoSources(id:type:)`：足球插件 `com.eric.idj.footballlive`
  与 `[.video, .shortdrama]` 之外的类型**不得出现在首页视频源/搜索**（模块级 Provider 隔离）。
- 兼容豁免：旧版 football-live 插件以 `type=video` 存在时按 id 识别豁免。

### 4.2 `STV/Plugins/PluginProviders.swift`

`resolve(_:_:)` 新增 live 分支：

```swift
if rec.manifest.type == .live {
    do { o = try await FootballLiveJSProvider.resolve(s, episode: ep, pluginID: pluginID) }
    catch let error as PluginError {
        guard case .runtime(let code, _) = error, code == "E_UNSUPPORTED" else { throw error }
        guard rec.enabled else { throw error }   // 停用/未安装不升级
        o = try await FootballLivePluginBridge.escalatedResolve(s, episode: ep, pluginID: pluginID)
    }
}
```

- `PluginRuntime.swift`：**无任何足球专属改动**（已核实）。
- `STV/Playback/PlaybackCoordinator.swift`：**零足球代码**（grep=0），纯复用，不随模块改动。

### 4.3 App 外壳

| 文件 | 补丁 |
|---|---|
| `STV/Views/RootTabView.swift` | tab 4 = `FootballLiveModuleView()`，受 `@AppStorage("stv.home.showFootballLive")` 条件显示，开关变化时同步导航栈 |
| `STV/Views/ProfileView.swift` | "显示赛事中心"开关行；"清除缓存"追加 `FootballLiveCache().removeAll()` |
| `STV/Views/SharedViews.swift` | 路由枚举新增 `case footballPlay(HGSeries, Int?, FootballLiveMatch, FootballLiveMatchDetail?)` |
| `STV/Views/VerticalPlayerView.swift` | 播放器接受 `footballMatch/footballDetail` 参数；订阅 `FootballLiveStore.shared` 驱动直播比分/事件面板 `FootballLivePlayerInfoView`（阵容/统计/事件）；直播态控件常显逻辑；`FootballLiveScheduler.detailRefreshInterval` 驱动的详情定时刷新；直播强制深色作用域 |

### 4.4 工程

- `project.yml` 使用目录 glob（`STV/**`），**无需逐文件注册**新文件；xcodegen 重新生成即可。
- fork 的版本号/Bundle 显示名差异（1.6.45/KDJ vs 1.0.11/i短剧）与赛事模块无关，合并时以仓库所有者决策为准。

## 5. 插件协议（.live 插件契约）

包格式：`.idjplugin`（JSON bundle，manifest.integrity sha256 校验），
足球插件 id：`com.eric.idj.footballlive`（打包脚本 `scripts/pack-plugins.py` 输出到
`STV/Resources/Plugins/`，随 App 内置分发）。

方法集与语义（这是地址时效正确性的关键，评审重点）：

| 方法 | 语义 |
|---|---|
| `getMatches` | 全量赛程索引（内部双通道：jrs + 88看球，插件侧已合并） |
| `matchEvent` | 把 App 比赛匹配到插件线路源（返回 eventId，如 `jrs:828161;88:133541`） |
| `getChannels` | 比赛的线路列表；**vid 只是 `eventId\|channelId` 标识符，不含签名地址** |
| `resolve` | 播放时实时解析 → 返回流地址；插件内部有末级比赛匹配校验，旧 vid 会被拒（E_UNSUPPORTED） |
| `getStatus` | 插件可用性/诊断 |

因此：detail 5 分钟缓存只缓存**线路结构**；签名直播地址（含 txsecret/txtime 的 m3u8）
**每次播放实时解析**，永不复用旧地址。

## 6. 关键机制与近期修复史（评审背景）

按合并前最后一轮稳定状态列出，均为已验证行为：

1. **首页固定头部**：赛事中心标题 + 联赛分类固定；状态筛选/日期栏/比赛列表随滚动。
   左右滑切日期手势只绑定比赛列表（不与联赛 chips、状态筛选关联）。
2. **比分卡缩放**：随滚动展开/收起——实现已锁定，后续迭代不得改动。
3. **ESPN 轮询**：直播中 20s；开球后首个刷新 ≤10s 触发；连续失败指数退避
   30→60→120→240→300s（成功清零）；失败时列表顶部显示"实时数据刷新失败，点击重试"。
4. **播放自愈阶梯**（PlaybackCoordinator）：换核 → 重解析（403/404/超时判定，`maxFailures` 上限）→ 绕代理 → 换画质 → 换线路 → 错误卡。
   - `FootballLiveJSProvider.resolve` 20s 总超时（插件内部挂死不再无限等待）。
   - PiP 归还窗口内取回死会话（非恢复中且 readyIndex 为空）→ `retry(idx)` 自动重试。
   - **旧 vid 升级重匹配**：resolve 返回 E_UNSUPPORTED（非停用）→ `escalatedResolve`
     强制刷新该比赛线路详情（重新 matchEvent）→ 新 vid 重试一次；每场比赛 90s 冷却。
5. **线路刷新闭环**：聚合加载 30s 总超时；全部 Provider 失败/超时**保留已命中线路**并显示
   可点击重试；插件正常返回但无线路显示中性空态；线路区显示"更新于 HH:mm"。
6. **线路状态 v1**：解析中/可用/播放中/异常，仅由真实播放行为回填（点击播放、起播成功、
   播放失败、升级重解析成功），**无主动网络探测**；TTL 10 分钟，容量 256 自动清理。
7. **PiP**：`FootballPiPSessionOwner` retain/claim 所有权 + 固定延迟（恢复中 12s/普通 3s）
   兜底；PiP 期间播放内核不销毁。

## 7. 约束与回归红线（强制）

- **赛事模块的任何修改不得影响短剧与 TVBox**。共享层（PluginRuntime、PlaybackCoordinator、
  短剧插件链路 `play` 分支）零足球专属代码；`.live` 插件被排除在首页视频源/搜索之外。
- 足球模块专属逻辑统一收口在：`FootballLiveJSProvider` / `FootballLivePluginBridge` /
  `PluginProviders` 的 live 分支 / 模块内视图。
- 回归项：TVBox 播放、短剧竖持横片全屏、短剧插件 resolve、首页视频源列表（不得出现赛事插件）、
  插件中心停用赛事插件后 Tab 与线路加载的降级表现。

## 8. 合并策略建议

1. **新增文件**：直接拷贝 `STV/FootballLive/**`、4 个测试文件、2 个资源文件、
   本文件与 `docs/football-live-*.md`（可选）。
2. **共享层补丁**：按 §4 清单逐文件手工施加（每个补丁都很小，且已用注释标明足球专属语义）。
3. **工程**：xcodegen 重新生成（目录 glob 自动收录新文件）；确认测试 target 同样 glob 收录。
4. **不建议**整树 `git merge`：fork 与上游在非赛事文件上有数千行双向漂移
   （上游含 desktop/ Flutter 工程、examples/ 插件样例；fork 已移除并重写大量 STV 视图）。
5. 合并后按 §7 回归项 + `STVTests` 三个足球测试套件验证。

## 9. 验收清单（合并后）

- [ ] 编译 + `STVTests`（FootballLiveMapper/PluginBridge/Store）通过
- [ ] 赛事 Tab 显示/隐藏开关生效；隐藏后其余 Tab 不受影响
- [ ] 首页：联赛分类横滑不切日期；列表横滑切日期；吸顶固定头部随滚动
- [ ] 比分卡缩放、中场休息日期时间回显、红点定位稳定
- [ ] 详情页：内嵌播放、横屏铺满、PiP 保留、关闭返回
- [ ] 播放自愈：断网重试、旧 vid 升级重匹配（日志"重新匹配比赛…后重试"）
- [ ] 线路区：失败保留线路 + 重试、超时提示、更新时间、状态角标
- [ ] **短剧 / TVBox 回归无影响**
