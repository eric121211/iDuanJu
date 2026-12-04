# 赛事首页比赛数据加载、刷新与缓存问题审查

- 日期：2026-12-04
- 仓库：`ericto888/iDuanJu`
- 审查分支：`main`
- 审查性质：只读静态代码审查；本次仅记录问题，不修改业务代码
- 涉及模块：`STV/FootballLive` 的首页 View、Store、Scheduler、Cache、ESPN Service/Provider，以及 Store 单元测试

## 1. 审查目标与结论

目标是梳理赛事首页比赛数据从请求、解析、缓存、合并到 SwiftUI 卡片呈现的完整链路，并解释为什么用户主动下拉刷新后，比赛卡片信息仍可能没有变化。

**总体结论：** 首页下拉刷新确实调用了强制网络加载，不是单纯刷新 UI，也不是只读取缓存。但“请求成功”目前不完全等于“所有联赛数据完整且确实更新”。部分联赛失败处理、单场补查覆盖范围、数据新鲜度判断，是当前最值得优先处理的风险点。现有 Store、缓存、调度器及卡片分组架构可继续保留，不建议先重写 UI。

本报告是静态审查结论。尚未进行真机抓包、线上 ESPN/CDN 响应对照或运行时性能验证；涉及实际线上表现的原因需在整改时增加日志验证。

## 2. 当前数据链路

```text
FootballLiveHomeView
  └─ .refreshable / 页面加载 / 日期或联赛切换
       └─ FootballLiveStore.load(...)
            ├─ 非强制加载：尝试复用内存快照
            ├─ 首次无数据时：尝试读取磁盘缓存
            └─ ESPNFootballService.fetchScoreboards(...)
                 └─ ESPNFootballProvider.fetchScoreboard(...)
                      ├─ 联赛 scoreboard 请求
                      ├─ 日期范围请求（如适用）
                      ├─ 主/备用 ESPN host 与重试
                      └─ DTO / mapper 解析为 FootballLiveMatch
            └─ Store 合并、版本保护、发布 matches
                 ├─ 更新内存快照
                 ├─ 写入磁盘缓存
                 └─ @Published matches 驱动 SwiftUI
       └─ refreshKickedOffButScheduled()
            └─ 对符合条件的“开球后仍未开始”比赛做单场补查

详情数据另走 detail / summary 请求与独立详情缓存，不应作为首页比分的主数据源。
FootballLiveScheduler 负责前台可见时的周期刷新与失败退避。
```

### 首页手动刷新入口

`STV/FootballLive/Views/FootballLiveViews.swift` 的 `.refreshable` 执行：

1. `store.load(leagueSlugs:selectedSlugs, date:queryDate, forceRefresh:true, userInitiated:true)`
2. `store.refreshKickedOffButScheduled()`

因此强制刷新会跳过内存快照、磁盘缓存的直接复用路径并发起 scoreboard 加载。请求使用 `.reloadIgnoringLocalCacheData`，但这只能绕过设备本地 URLCache，不能证明上游 ESPN/CDN 没有返回旧快照。

## 3. 问题清单

### P0-1：部分联赛失败可能被当作整批成功，导致比赛数据不完整

**现象/风险**

例如用户选中五个联赛，其中四个请求成功、一个超时。当前 Service 只要存在成功响应就可以返回聚合结果；失败联赛可能没有被明确保留为失败分区。Store 随后可能把聚合结果作为整批数据应用，导致失败联赛原有比赛从当前快照中消失，且整体状态可能被标记为刷新成功、清除错误提示。

跨多个日期请求时也需要检查相同问题：部分日期成功不能代表整个联赛日期范围完整。

**影响**

- 某个联赛的比赛可能短暂或持续消失。
- 用户看见部分比赛更新，误以为全部刷新成功。
- `isStale`、`lastError` 与调度器退避无法准确反映部分失败。
- 不完整数据可能被写入缓存。

**整改要求**

- Service 返回按联赛、日期维度拆分的结果与成功/失败状态，而不是只返回一个无来源的比赛数组。
- 仅替换本次成功获取的联赛/日期分区。
- 失败分区保留当前有效快照及缓存，不得因其他分区成功而清空。
- 明确区分“全部成功 / 部分成功 / 全部失败”。
- 部分成功时展示可理解的提示，并让 Scheduler 记录失败分区、参与退避。
- 只有完整成功的分区才能更新对应分区的新鲜度时间和缓存。

**验收标准**

模拟多联赛请求：一个联赛成功、一个联赛失败。成功联赛更新；失败联赛原有比赛仍在；Store 标记部分失败；日志能指出失败联赛；后续轮询只需补齐失败分区。

### P0-2：单场补查只覆盖“开球后仍显示未开始”的少量比赛

**现状**

手动刷新后调用 `refreshKickedOffButScheduled()`。当前筛选条件针对原始状态仍为 `.scheduled`、开球已超过一定时间且未超过上限的比赛，并有限量（当前实现最多处理 2 场）。

**风险**

已被标记为 `.live`、`.halftime`、加时或点球，但比分/时钟长期不变的比赛不会因为这一补查入口得到单场纠正。完场状态滞后的比赛也不属于该入口的目标。因此，整批接口返回旧快照时，用户下拉刷新仍可能看不到比分推进。

**整改要求**

- 将补查候选条件扩展为数据异常/陈旧判断，而不是只看 `.scheduled`。
- 覆盖至少：直播比分长时间不变、比赛时钟异常停滞、状态疑似回退、开球后仍未开始、完场状态滞后。
- 采用优先级队列、单场请求去重、并发上限、超时和冷却时间，避免对所有比赛无差别逐场请求。
- 单场结果与整批结果仍由 Store 统一合并，并保留 revision 防旧数据覆盖机制。
- 单场补查失败不得清空当前有效比赛数据。

**验收标准**

构造 live 比赛且整批返回旧比分，手动刷新后触发该场单场补查；新比分和状态更新到卡片。连续刷新不得重复并发请求同一 eventID。

### P0-3：请求成功时间与比赛数据新鲜度没有充分区分

**现状/风险**

HTTP 请求成功并拿到响应，不代表响应内容比当前数据更新。当前接收时间（如 `receivedAt` / `lastReceivedAt`）主要反映 App 收到响应的时间；如果上游重复返回旧快照，接收时间仍然会刷新，可能让缓存 TTL 和“最近成功刷新”状态看起来正常。

请求的 `.reloadIgnoringLocalCacheData` 也不能保证绕过上游 CDN 缓存。

**整改要求**

- 分开记录请求完成时间、上游数据更新时间（若响应提供）、本地数据内容变化时间。
- 以比赛为单位比较比分、状态、period、时钟、事件等字段，判断数据是否推进。
- 对直播比赛增加合理的“长时间无变化”诊断；不能简单把比分不变判为错误，因为真实比赛可能一段时间没有进球。
- 若上游没有提供可信更新时间，应明确标记“无法确认上游新鲜度”，结合字段变化、请求间隔和单场复查判断。
- 不得仅因 HTTP 200 就把所有比赛标记为最新；缓存写入应遵循分区成功与数据质量规则。

**验收标准**

模拟连续两次 HTTP 200、内容完全相同的响应：请求成功时间可更新，但不能把“比赛数据已推进”记录为成功；日志明确区分请求成功和内容变化。

### P1-1：部分失败没有充分传递到 Scheduler 失败退避

如果 Service 把部分联赛失败折叠成一次成功返回，Store 可能清除错误状态，Scheduler 无法按失败分区退避或及时重试。

整改时应让调度器接收结构化的分区结果，区分完整成功、部分失败、全部失败；退避粒度至少能识别失败联赛/日期，避免一个联赛失败拖慢全部正常联赛。

### P1-2：空比赛列表的轮询间隔偏长

当前空列表仍可继续轮询，但空数据场景的间隔约为 600 秒。若当天赛事数据尚未发布或首次请求得到空结果，下一次自动发现可能需要等待较长时间。

建议空列表使用单独的短周期（建议初始 60–120 秒，最终结合请求预算验证），并保留网络失败退避；空列表与“全部完场”必须区分，不能共用停止/慢速策略。

### P1-3：全部完场后停止轮询，后续新赛事发现依赖重新触发加载

当前全部完场场景会停止持续轮询。若同一查询范围稍后新增赛事或上游修正赛程，可能要等用户重新进入、切换日期/联赛或手动刷新才能发现。

建议确认产品预期：如果需要自动发现补录赛事，应为完场日期保留低频校验；如果明确不需要，则记录为已知行为。

### P1-4：缓存新鲜度与部分数据分区应解耦

现有内存缓存按联赛/日期 Key 组织，磁盘缓存也按 provider 与 query key 隔离，整体结构合理。直播、未开始、其他状态使用不同 TTL，过期磁盘缓存可以作为 stale 数据展示。

但当一个查询包含多个联赛/日期时，必须避免用单一整体时间戳覆盖各分区的新鲜度。建议为分区记录 fetchedAt、sourceUpdatedAt（若可得）、状态与完整性，避免一个成功分区刷新后掩盖另一个失败分区的陈旧状态。

### P2-1：诊断日志不足以快速定位刷新链路断点

建议为每次刷新生成 refreshID，并记录：

- 触发来源：手动下拉、自动轮询、首次加载、日期/联赛切换、单场补查。
- 联赛 slug、查询日期、eventID。
- 请求类型、host、HTTP 状态、耗时、重试次数。
- 每个分区返回数量、成功/失败、解析失败数量。
- 新旧比赛数、比分/状态/时钟变化数。
- 是否被 revision 保护、是否拒绝旧响应。
- 缓存读取/写入/跳过原因。
- 最终结果：全部成功、部分成功、失败。
- UI 发布的 matches 数量与对应刷新版本。

日志不得记录敏感凭据；eventID 等业务标识按现有日志规范处理。

## 4. 已确认可保留的现有设计

以下设计方向合理，整改不应无故删除：

- Store 集中管理首页比赛数据，详情 Summary 与首页 scoreboard 分离。
- 内存快照、磁盘缓存分层，缓存 Key 区分 provider、联赛和日期。
- 直播与未开始比赛使用不同缓存 TTL。
- 过期磁盘缓存可标记 stale，而不是直接丢弃，便于弱网时展示旧数据。
- 整批请求开始时记录 fixture revision，避免较新的单场结果被较旧整批结果覆盖。
- 单场快照对 unknown/缺失字段有保护逻辑，避免轻易擦除已知比分状态。
- ESPN 请求关闭本地 URLCache、设置超时，并具备主/备用 host、有限重试。
- Scheduler 前台可见性控制、状态相关轮询频率和失败退避机制。
- SwiftUI 使用稳定 Section ID 与比赛 ID，比赛状态变化时可在分组间移动。

## 5. 首页卡片是否为主要故障点

当前静态代码显示，首页通过 `@Published matches` 驱动 SwiftUI，并根据 `displayState()` 分组；卡片以比赛稳定 ID 构建。暂未发现足以认定卡片本身不刷新或身份复用必然导致旧数据的证据。

因此优先检查和整改数据层：请求是否拿到新内容、分区是否完整、Store 是否接受并发布、缓存时间是否准确。只有在确认 Store 的 `matches` 已变化而卡片仍未变化时，再单独定位 View/子视图观察依赖与 Equatable/缓存问题。

## 6. 推荐整改顺序

1. **先修 P0-1：** 分区级结果与部分失败保护，避免丢比赛。
2. **再修 P0-3：** 请求成功、内容变化、上游更新时间分离。
3. **再修 P0-2：** 扩展异常比赛单场补查，同时控制并发与频率。
4. 修正 Scheduler 对部分失败的识别、空列表轮询和完场后校验策略。
5. 补充 refreshID 全链路日志。
6. 增加 Service、Store、Scheduler 单元测试及 UI/真机验收。

## 7. 必须补充的测试用例

- 多联赛部分成功：失败联赛旧数据保留，不被成功联赛结果清除。
- 单联赛多日期部分成功：失败日期数据保留。
- 全部联赛失败：旧数据保留、错误状态可见、退避生效。
- 连续 HTTP 200 但响应内容相同：不能误判比赛数据已更新。
- live 比分长期不变：触发受控单场补查。
- halftime、extraTime、penalties、finished 状态滞后：候选检测符合策略。
- 整批旧响应晚于单场新响应返回：revision 保护有效。
- 单场补查失败：旧比赛卡片仍可展示。
- 空列表：按短周期重试；网络失败时退避。
- 全部完场后出现补录比赛：按产品定义的低频校验策略发现。
- 下拉刷新：确认 forceRefresh 确实发出网络请求，并能从日志追踪到 Store 发布。
- 真机弱网/超时/429/主站不可用/备用站成功：卡片不闪空、不丢比赛，错误提示准确。

## 8. 涉及文件

- `STV/FootballLive/Views/FootballLiveViews.swift`
- `STV/FootballLive/Store/FootballLiveStore.swift`
- `STV/FootballLive/Cache/FootballLiveCache.swift`
- `STV/FootballLive/Scheduler/FootballLiveScheduler.swift`
- `STV/FootballLive/Network/ESPNFootballService.swift`
- `STV/FootballLive/Network/ESPNFootballProvider.swift`
- `STV/FootballLive/Models/FootballLiveModels.swift`
- `STVTests/FootballLiveStoreTests.swift`


## 9. 用户补充的真机复现：常驻赛事首页比赛状态与比分不再更新

### 9.1 复现现象（用户反馈，2026-12-04）

用户补充了更明确的真机表现：

1. App 冷启动后首次进入赛事版块，能够加载最新比赛数据，首次加载正常。
2. 赛事版块保持常驻/停留期间，比赛到达开球时间后，比赛卡片仍显示“未开始”。
3. 同一场比赛却会被移动到“正在直播”分类，卡片上也可能出现“进行中”标签。
4. 点击比赛进入详情页，详情页显示的直播状态正常。
5. 在首页执行强制下拉刷新，卡片比赛状态仍不更新。
6. 多个联赛同时直播时（用户举例英超、西甲、德甲等约 5 个联赛、超过 10 场比赛），首页已有的比赛卡片都无法持续更新；用户观察到只有首次加载时取得的比分、比赛进行时间等数据曾经显示，之后不再推进。

以上为用户真机反馈，尚未通过本次静态审查独立复现。修复时必须以该场景作为核心回归用例。

### 9.2 新增核心问题：分类状态、卡片状态与详情状态不一致

**优先级：P0**

同一场比赛在同一时刻出现以下不一致：
- 分类逻辑认为比赛属于“正在直播”；
- 卡片标签可能根据开球时间显示“进行中”；
- 卡片主体仍展示旧的比赛状态（例如“未开始”）；
- 详情页却显示正常直播状态。

这强烈提示分类/标签与卡片主体使用的状态字段或计算路径可能不同，也可能是分类使用本地时间推导，而卡片主体使用首次加载后未更新的 Scoreboard 状态。当前只能将其列为待验证假设，不能在未追踪具体字段前认定根因。

**整改要求**
- 追踪同一 eventID 的原始 ESPN 状态字段、解析后的 FootballLiveMatch 状态、displayState() 分类结果、卡片标签与卡片主体状态。
- 明确区分上游赛事状态、Store 中的规范化状态、展示层的推导状态；避免多个 View 各自独立推导出互相矛盾的状态。
- 分类、状态标签和卡片主体应基于同一份最新规范化比赛模型；若标签确实使用时间推导，必须明确标注其仅为预测/临时状态，且不得与主体状态冲突。
- 比赛跨越开球时间时，即使 Scoreboard 尚未更新，也应有明确、可控的状态过渡策略；不能只移动分组而让卡片主体永久停留在旧状态。
- 不得为了让 UI 看起来进入直播而伪造比分、比赛时钟或上游状态。

**验收标准**
同一 eventID 在开球前后，分类、标签、卡片主体状态与详情状态不存在互相矛盾；当上游确认进入直播后，卡片状态正确更新。

### 9.3 新增核心问题：常驻赛事首页的直播数据停止推进

**优先级：P0**

用户反馈不只是开球状态错误：多联赛超过 10 场正在直播的比赛，在首次加载后，比分和比赛进行时间也不再持续更新。强制刷新仍不能恢复更新。

这意味着需要把排查范围从“未开赛转直播的状态切换”扩展到所有 live fixtures 的持续数据推进。可能断点包括：
- 常驻页面期间 Scheduler 是否持续运行，是否错误认为页面不可见、无活动赛事或全部完场。
- 定时任务是否在首次刷新后被取消、未重新调度，或因任务去重/状态标志而无法再次启动。
- 手动 forceRefresh 是否对当前选中全部联赛发起请求，还是只刷新部分范围。
- ESPN Scoreboard 是否返回了更新内容，或持续返回旧快照。
- Service 是否正确解析每次响应中的比分、period、clock、状态等字段。
- Store 是否因 revision、请求代次、合并策略或 stale 快照保护而拒绝新响应。
- Store 的 matches 是否实际变化并发布，SwiftUI 卡片是否订阅到相应字段。
- 详情页正常是否因为其使用独立 Summary 请求/刷新机制；必须对比详情与首页请求，不能以详情正常推断首页 Scoreboard 正常。

**整改要求**
- 选取至少一场正在直播的比赛，记录连续多轮自动刷新和一次手动强制刷新的全链路数据。
- 对约 5 个联赛、10 场以上 live fixtures 的负载进行验证，检查轮询是否覆盖所有选中联赛，而非只处理少数异常比赛。
- 对每轮刷新分别记录：调度器是否触发、请求是否发出、每个联赛是否返回、eventID 是否存在、比分/状态/period/clock 是否变化、Store 是否接收、最终是否发布到 UI。
- 检查 Scheduler 的前台可见性、任务取消/重启、in-flight 去重、轮询周期和错误退避，确保常驻赛事版块不会在首次加载后停止更新。
- 手动强制刷新应刷新当前选定联赛/日期的完整 Scoreboard 数据；不能依赖仅针对少量 scheduled 比赛的单场补查来更新正在直播的比赛。
- 对上游返回相同内容、请求失败、解析失败、Store 拒绝更新等情况分别记录原因，不能只显示“刷新成功”。
- 对直播比分、period、clock 分别验证更新。比分长时间不变不一定是故障，但比赛时钟/period 或状态应按上游数据及其更新机制持续推进。

**验收标准**
- App 常驻赛事版块时，自动刷新在前台持续工作。
- 手动强制刷新后，当前所选联赛的所有比赛均参与 scoreboard 刷新。
- 5 个联赛、10 场以上同时直播时，各场比赛均能持续接收更新；不因候选限量为 2 场而漏掉正常 live 比赛。
- 比分、比赛状态、period、clock 只要上游有变化，首页卡片都能在合理刷新周期内反映。
- 详情页与首页对于同一 eventID 的状态和比分一致（允许因接口刷新时差存在短暂延迟，但不得长期不一致）。
- 离开再返回、切换分类、卡片收缩/展开、手动刷新后，不能恢复成首次加载的旧数据。

### 9.4 对原有问题优先级与整改顺序的调整

结合新增真机反馈，原有问题清单按以下顺序执行：

1. **P0-A：常驻首页自动刷新生命周期。** 首先确认 Scheduler 在赛事版块常驻期间是否持续触发，以及强制刷新是否真正覆盖全部所选联赛。
2. **P0-B：Scoreboard 响应到 Store 发布的更新链路。** 用同一 eventID 对比每轮原始响应、解析模型、revision/合并决策和最终 matches。
3. **P0-C：分类/卡片/标签/详情状态一致性。** 找出 displayState、卡片标签和主体状态是否使用不同来源。
4. **P0-D：多联赛部分失败保护。** 沿用 P0-1，确保任一联赛失败不清空该分区旧数据，也不把部分成功误报为完整成功。
5. **P0-E：数据新鲜度与旧快照识别。** 沿用 P0-3，区分 HTTP 请求成功与比赛数据实际推进。
6. **P0-F：异常比赛单场补查。** 沿用 P0-2，但单场补查只能作为整批 Scoreboard 刷新的补充，不能替代多联赛全量刷新。
7. 再处理空列表/完场低频校验、退避细化与日志完善。

### 9.5 新增必须执行的回归测试

- 冷启动首次加载正常后，保持赛事首页前台停留，验证 Scheduler 连续多轮触发。
- 一场 scheduled 比赛跨过开球时间：分类、标签、卡片主体状态按预期同步转换。
- 同一场比赛首页卡片仍显示未开始、详情已显示 live 的场景：日志能定位差异来自请求、解析、Store 还是 View。
- 五个联赛、十场以上 live fixtures：连续多轮自动刷新，逐场验证 eventID、比分、period、clock。
- 在上述多联赛直播负载下执行手动强制刷新：确认每个选中联赛均发出请求并处理响应。
- 模拟某个联赛成功、其他联赛失败：成功分区更新，失败分区保留旧数据并明确标记部分失败。
- 模拟 Scoreboard 返回 HTTP 200 但内容不变：区分请求成功与比赛数据未推进。
- 模拟新 Scoreboard 响应晚于旧请求返回：验证 revision/请求代次保护不会拒绝真正较新的数据，也不会让旧请求覆盖新数据。
- 详情 Summary 正常更新、Scoreboard 返回旧数据时：首页应准确记录两条链路差异，不得把详情数据未经校验直接覆盖首页全量模型。
- App 从后台回到前台、切换赛事分类、收缩/展开卡片后：自动刷新任务正确恢复，卡片继续使用最新 Store 数据。

### 9.6 本次补充的结论

新增反馈进一步表明，问题不能只按“开球后状态没有转换”处理。**核心故障范围是常驻首页的 Scoreboard 持续刷新与发布链路，并伴随分类/卡片/详情状态不一致。** 后续修复应先证明数据是否持续从 ESPN 到达 Store，再验证 Store 是否发布，最后检查 View 的展示依赖。不得先用 UI 时间推算掩盖真实比分数据未更新的问题。


---

**本文件仅记录审查发现和整改要求，不代表上述问题已修复。后续实施应以本文件为验收依据，先修数据层，再验证首页卡片。**


## 10. 多联赛 Scoreboard 调度、失败重试与定向补查设计（新增技术方案）

本节是后续实施前的设计约束。本次只更新文档，不修改业务代码。

### 10.1 ESPN 请求模型与当前代码行为

ESPN Site API 的 Scoreboard 路径按单个 sport/league 组织，例如：
- https://site.api.espn.com/apis/site/v2/sports/soccer/eng.1/scoreboard
- https://site.api.espn.com/apis/site/v2/sports/soccer/esp.1/scoreboard
- https://site.api.espn.com/apis/site/v2/sports/soccer/ger.1/scoreboard

当前仓库没有证据表明现有 Scoreboard 调用可以把任意多个足球联赛 slug 合并为一个跨联赛请求。因此设计按“每个联赛一个请求”处理。

对 main 当前代码的静态核对结果：
- ESPNFootballService.maximumConcurrentLeagues = 3。
- fetchLeagues 使用 TaskGroup，初始最多启动 3 个请求；任意一个完成后，再加入下一个待请求联赛。
- 因此当前是“并发上限为 3 的滚动队列”，不是只请求前 3 个，也不是固定等第一批全部完成后才启动下一批。
- 选择 10 个联赛时，仍会分别请求全部 10 个联赛；任意时刻最多 3 个请求在途。
- 当前会收集失败联赛，等待约 600ms 后统一重试一次。
- 重试后仍失败的联赛，没有以完整的分区结果返回给 Store；只要至少一个联赛成功，Service 就可能返回聚合比赛数组。Store 因此无法准确知道哪个联赛成功、哪个失败。
- Provider 层对多日期请求也可能聚合成功与失败结果，未把每个日期的完整状态传递给上层。

所以当前问题不是“只刷新 3 个联赛”，而是分区结果丢失：Store/Scheduler 不知道具体哪个联赛失败、陈旧或需要补查。

### 10.2 10 个联赛的正确请求方式：滚动队列

建议保留最大并发 3 作为初始安全值，不要直接把 10 个请求同时打出去。10 个联赛意味着 10 个独立 Scoreboard 请求，最多 3 个同时进行。某个请求完成后，空出的槽位立即处理下一个联赛。

例如选择 10 个联赛：
- 首先启动英超、西甲、德甲 3 个请求。
- 任意一个完成，立即把意甲加入空槽。
- 后续法甲、欧冠、荷甲等依次补入空槽。
- 直到第 10 个联赛完成或进入失败重试队列。

这是滚动并发池，不是严格固定批次。若每个请求耗时接近，10 个联赛约需 4 轮请求时长；若有请求超时，完整轮次会更久。**不能等 10 个联赛全部结束后才统一更新首页。** 每个联赛成功解析后，应立即把该联赛结果交给 Store 合并和发布；其他联赛继续请求。失败联赛显示上次有效数据并标记 stale。

手动强制刷新应把当前选中的全部联赛加入高优先级队列，而不是只刷新当前分类、前 3 个联赛或最多 2 场比赛。若用户在队列尚未结束时再次下拉，不应创建第二套 10 联赛请求风暴：同一联赛 in-flight 请求应去重，并在当前请求结束后最多安排一个 follow-up。

### 10.3 每个联赛拥有独立刷新状态

建议新增 LeagueRefreshState（名称可调整），以 leagueSlug + queryDate 为主键，至少记录：
- leagueSlug、queryDate。
- 最近请求开始时间、完成时间、耗时。
- 最近一次完整成功时间 lastSuccessAt。
- 最近一次内容变化时间 lastContentChangedAt。
- 上游更新时间 sourceUpdatedAt（仅当响应提供可信字段时）。
- 最近成功结果比赛数、解析失败数。
- 状态：idle / queued / fetching / success / empty / partialFailure / failed / backingOff。
- 连续失败次数、最近错误类型、最近错误信息、nextRetryAt。
- 请求代次/refreshID，避免旧结果覆盖新结果。
- live、scheduled、finished 比赛数量，以及陈旧比赛数量。

必须区分：
1. 请求成功且解析到比赛。
2. 请求成功且确认当天确实没有比赛（合法空结果）。
3. 网络或 HTTP 请求失败。
4. HTTP 成功但响应结构无法解析。
5. 部分日期成功、部分日期失败。
6. 请求被取消或被新一轮请求替代。

只有完整成功的结果（包括合法空结果）才能更新该分区的新鲜度。失败、解析失败、部分日期失败不能覆盖或清空旧数据。

### 10.4 失败重试：失败联赛进入独立队列

不能只在整批请求结束后统一重试一次，然后丢失失败名单。每个失败分区都进入自己的 retry queue。

建议初始策略，最终以日志和真机测试校准：
- 网络断开、连接超时、临时 DNS 错误：当前轮最多快速重试 1 次；仍失败进入退避队列。
- HTTP 5xx、502/503/504：有限重试，指数退避并加入随机抖动。
- HTTP 429：优先遵守 Retry-After；没有该字段才使用退避。
- HTTP 408：可有限重试。
- 明确不可恢复的 HTTP 4xx：不做高频重试，记录错误并等待下一轮或配置修正。
- HTTP 200 但 JSON/DTO 解析失败：记录解析错误，可短延迟重试一次；仍失败按 schema failure 退避。
- Task cancellation：不计入网络失败，不重试已取消的旧任务。

建议退避基线为 2s、5s、10s、20s、40s，之后封顶 60–120s，并叠加小幅随机抖动；429 优先遵守 Retry-After。退避按 leagueSlug + date 独立维护。一个联赛连续失败不能阻止其他联赛刷新，也不能让健康联赛继承失败联赛的退避。

重试队列优先级建议：
1. 手动强制刷新尚未完成的联赛。
2. 正在直播且已过期/连续失败的联赛。
3. 即将开球（例如未来 15 分钟内）的联赛。
4. 其他正在直播的联赛。
5. 一般赛程联赛。
6. 已完场/历史日期的低频校验。

重试仍受全局最大并发数约束。优先级决定谁先占用空闲槽位，不得用无限并发绕过限制。

### 10.5 自动轮询按联赛独立到期

当前 Scheduler 的 10/20/45/180 秒等状态间隔可以作为基础，但应按联赛和状态计算 nextDueAt，而不是让所有联赛绑成一个全局周期。

建议目标：
- 有正常 live 比赛：沿用约 20 秒目标周期。
- 加时/点球：沿用更短周期（约 10 秒）。
- 中场：可使用较低频率（约 45 秒）。
- 临近开球：提前进入高优先级队列，不能等未开始的 180 秒周期结束后才首次检查。
- 普通未开始赛事：保留较低频率，靠近开球逐步提高频率。
- 空列表：单独低频检查，不能与全部完场混为一类。
- 全部完场：按产品策略低频校验，或停止并在重新进入时刷新。

这些是目标调度间隔，不意味着同一秒向 ESPN 发出所有请求。调度器应错开请求并遵守最大并发数，避免 10 个联赛每 20 秒同时请求。

自动刷新只取到期联赛；手动强制刷新把全部选中联赛临时提升为立即到期。一个联赛成功不应把其他联赛的到期时间一起重置。

### 10.6 定向补查：先识别哪个联赛落后，再判断是否单场补查

补查分为两级，不能再只依赖 refreshKickedOffButScheduled(limit: 2)，也不能无条件对所有 live 比赛逐场请求。

**第一级：联赛级健康检查。** 每个联赛独立比较：
- 最近一次完整 Scoreboard 成功时间。
- 是否有比赛已进入 live。
- live 比赛是否仍出现在本轮 Scoreboard 中。
- 每场比赛最近一次成功观察时间、比分、状态、period、clock。
- 本轮响应是否缺少之前已知的 eventID。
- 是否处于失败退避、部分日期失败或解析失败。
- 最近连续几轮响应是否完全相同。

若一个联赛的多场 live 比赛同时陈旧、该联赛 scoreboard 请求失败，或已知 eventID 在响应中异常缺失，优先重拉**该联赛** Scoreboard。不能只挑一场比赛补查来掩盖整个联赛请求失败。

**第二级：比赛级异常检查。** 若联赛 Scoreboard 已成功且同联赛其他比赛持续更新，只有某一场比赛的状态/时钟明显落后，则将该 eventID 放入单场补查队列。候选包括：
- 已过开球时间但 Scoreboard 仍为 scheduled。
- 已处于 live，但 period/clock 长时间不推进，且同联赛其他比赛已正常刷新。
- 同一 eventID 状态出现不合理回退。
- 比赛疑似完场但 Scoreboard 长时间没有确认 finished。
- 详情或其他可信数据通道已显示状态变化，而首页 Scoreboard 连续多轮不变（只能作为异常线索，不能未经校验直接覆盖首页）。

单场补查必须保留 leagueSlug 与 eventID 的映射。不能只存 eventID 而丢失联赛来源。

| 异常 | 优先动作 |
|---|---|
| 某联赛请求失败/解析失败 | 重试该联赛 Scoreboard |
| 某联赛多场比赛同时陈旧 | 重试该联赛 Scoreboard |
| 某 eventID 从成功响应中持续缺失 | 先重试该联赛 Scoreboard，再确认是否改期/移日 |
| 联赛 Scoreboard 正常，只有一场状态/时钟异常 | 对该 eventID 单场补查 |
| 所有联赛 HTTP 200，但多个 live event 内容长期不变 | 标记上游快照疑似陈旧；按优先级抽样单场复查并检查备用 host/接口 |
| 单场补查成功 | 只合并该比赛，不替换整个联赛快照 |
| 单场补查失败 | 保留旧数据，按 eventID 冷却和退避 |

比分不变不等于数据陈旧，足球比赛可能长时间没有进球。应综合 status、period、clock、event timeline（若可用）、响应更新时间和同联赛其他比赛表现。若上游没有可信更新时间，标记“无法确认上游新鲜度”，不得伪造 freshness。

### 10.7 Service、Store 与缓存的分区契约

Service 不应再只返回无来源的单一 [FootballLiveMatch]。建议返回结构化结果：
- LeagueScoreboardResult：leagueSlug、date、resultStatus、matches、requestMetadata、sourceUpdatedAt、error。
- DateScoreboardResult：单个联赛包含多个日期时，保留每个日期自己的成功/失败状态。
- ScoreboardRefreshSummary：本轮成功联赛、空结果联赛、失败联赛、部分成功联赛、总耗时。

Store 按分区合并：
- 成功联赛：只替换该联赛/日期数据。
- 成功空结果：仅在请求完整成功且确认为空时，才允许清除该分区旧赛事。
- 失败联赛：保留旧数据，标记 stale，记录 nextRetryAt。
- 部分日期成功：只更新成功日期，失败日期保留旧数据。
- 单场补查：只更新该 eventID，不替换整联赛数据。
- 旧 refreshID 返回：不得覆盖更新一轮已确认的数据。
- 缓存新鲜度按 leagueSlug + date 记录，不能用一个联赛成功时间掩盖其他联赛失败。

每个联赛成功后增量发布，不等待全部联赛结束；同时避免每个字段变化都引发无意义的全量重绘。

### 10.8 请求预算与时延评估

10 个联赛、最大并发 3，意味着每轮完整刷新仍是 10 个 Scoreboard 请求。若请求耗时 1–3 秒，队列会逐步完成；遇到长超时，完整轮次可能明显变长。因此不能简单把全局刷新间隔设为 10 秒，再每 10 秒无条件重新启动 10 个请求。

- 自动刷新：只取到期联赛，不重复请求尚未到期且刚成功的联赛。
- 手动强制刷新：全部当前选中联赛立即入队。
- 失败重试：只把失败联赛入队，遵守退避和 Retry-After。
- 单场补查：只请求已识别异常的 eventID。
- Scoreboard 与单场请求应有统一并发预算，避免两个队列各自并发导致总请求失控。
- 请求超时必须有限，一个卡住的请求不能永久占据槽位。
- 后续统计每个联赛 P50/P95 请求耗时、失败率、重试率、内容变化率，再调整并发和周期。

### 10.9 外部成熟项目与公开实践调研

需要区分公开产品行为与未公开的内部实现。ESPN 官方 App/网站内部轮询、缓存和调度代码没有公开，不能声称已知其私有实现。本节只引用可公开验证的开源项目、API 文档和供应商架构文章。

**A. 多联赛独立刷新与请求去重**
- SeanConte/scoreboard：公开更新记录明确提到独立联赛更新；一个联赛无响应不阻塞其他联赛；每联赛请求去重；手动刷新遇到正在执行的检查时，只为同一联赛排一个 follow-up，避免多个赛事同时刷新造成请求风暴；还区分不完整 feed 与确认无比赛。这是最贴近本项目问题的参考实现，重点研究 league-level refresh、request deduplication 和 cache precedence。  
  https://github.com/SeanConte/scoreboard
- jayscott-dev/espn-scoreboard：将 ESPN 请求、解析、数据模型、API 和 UI 分层；可借鉴 provider/parser 分层，但其 UI 轮询方式不足以单独作为生产级多联赛调度方案。  
  https://github.com/jayscott-dev/espn-scoreboard

**B. ESPN 轮询、失败处理和单场请求**
- HamsterPark/GoalAlert：指定比赛按 20 秒周期轮询 ESPN，比较前后比分变化后再触发通知，并提供可注入 fetch 的单元测试。它是轻量单场监控，可借鉴“比较快照变化，而不是只看 HTTP 成功”。  
  https://github.com/HamsterPark/GoalAlert
- julianrinaldi/nfl-live-scoreboard：按赛事状态采用不同轮询间隔；live/delayed 更频繁、临近开球次之、空闲时更慢；比赛期间改为请求单场而非整日 scoreboard，以减少数据量。它是 NFL 看板项目，不能直接照搬数值，但可借鉴状态驱动轮询和 live event 定向请求。  
  https://github.com/julianrinaldi/nfl-live-scoreboard
- LeSingh1/espn-api：请求层使用 timeout、有限重试；对 429/5xx 处理 Retry-After 与指数退避，并提醒 ESPN 接口非官方、没有 SLA，应合理缓存、避免过度请求。  
  https://github.com/LeSingh1/espn-api

**C. 实时比分系统架构**
- adityab-sd/sportscore_realtime_sports_tracking_application：后端约 30 秒轮询 ESPN，将 live match 更新发布到事件总线，再由 SignalR 推送前端。可借鉴“上游采集与客户端展示解耦”；本项目是单机 iOS App，不需要为了照搬而引入云端消息总线。  
  https://github.com/adityab-sd/sportscore_realtime_sports_tracking_application
- Sportmonks 实时比分架构文章将数据链路拆成数据源确认、采集、缓存/更新、推送和客户端渲染，强调逐跳观测延迟。可借鉴为 refreshID 日志与端到端时延指标设计。  
  https://www.sportmonks.com/blogs/how-to-build-a-live-score-app-architecture-for-sub-second-updates/

**D. ESPN 接口行为与限制**
- Public ESPN API 社区文档记录 Site API scoreboard、summary 等接口路径，并声明接口未正式公开支持、可能变化、没有官方 SLA/公开限流承诺。因此不能把其他项目的 5 秒或 10 秒轮询值当作 ESPN 保证。  
  https://github.com/pseudo-r/Public-ESPN-API
- 第三方接口说明观察到 scoreboard 响应存在短时间 HTTP 缓存，并建议 live 比赛使用约 10–30 秒轮询，而不是每秒请求。该观察不是 ESPN 官方承诺，实际缓存行为必须在本项目日志和响应头中验证。  
  https://cors.dev/guides/espn-api

### 10.10 从外部实践提炼出的本项目原则

1. 每个联赛独立刷新、独立成功/失败、独立退避；一个失败联赛不能阻塞其他联赛。
2. 并发上限控制总请求量；10 个联赛通过滚动队列逐步完成，不做无上限并发。
3. 单联赛请求完成即增量合并发布，不等待全部联赛。
4. 手动刷新全部选中联赛，但与 in-flight 请求去重；同一联赛最多排一个 follow-up。
5. 失败联赛有可追踪的重试队列和 nextRetryAt，失败信息不能在 Service 聚合时丢失。
6. 先联赛级检查，再比赛级补查；只有单场异常才调用单场 endpoint。
7. 以比赛字段变化和来源时间判断数据推进，HTTP 200 仅表示请求成功。
8. 对不完整 feed、合法空列表、请求失败和解析失败分别处理。
9. 保留上次有效比分；失败时宁可显示 stale 数据，也不闪空或把失败当成 0 场。
10. 对调度、请求、解析、Store 合并、UI 发布建立可关联的端到端日志。

### 10.11 推荐实施阶段与验收顺序

**阶段 0：只做诊断，不改变刷新策略**
- 对 5–10 个联赛记录每个联赛的请求开始/结束、并发数、HTTP 状态、耗时、重试、响应比赛数、解析数。
- 对同一 eventID 连续记录原始状态、比分、period、clock、Store 接收结果和发布结果。
- 确认真机是 Scheduler 未触发、某些联赛未请求、ESPN 返回旧数据、解析丢字段、Store 拒绝，还是 View 未更新。
- 用真实 10 联赛日志计算完整队列耗时及失败联赛分布。

**阶段 1：Service/Provider 结构化分区结果**
- Provider 保留每个日期的结果状态。
- Service 保留每个联赛的结果状态，不再只返回无来源聚合数组。
- 单联赛成功、空结果、部分日期成功、失败和解析失败均有明确表示。
- 测试 10 联赛中 1、2、5 个失败时，其他联赛仍正常完成。

**阶段 2：Store 按联赛增量合并和缓存**
- 成功分区更新；失败分区保留旧数据。
- 分区新鲜度独立记录。
- 增量发布，不等待所有联赛完成。
- revision / refreshID 防止旧批次覆盖新数据。

**阶段 3：Scheduler 联赛队列、优先级与重试**
- 保留最大并发 3 的初始限制。
- 每个联赛独立 nextDueAt、失败计数和退避。
- 自动刷新按到期联赛调度；手动刷新把所有所选联赛立即入队。
- 同联赛请求去重，并最多保留一个 follow-up。
- 失败重试遵守 Retry-After、指数退避、抖动和总请求预算。

**阶段 4：联赛健康检查与比赛级补查**
- 先识别失败/陈旧联赛，优先重拉联赛 Scoreboard。
- 只有单场落后时才单场补查。
- 单场补查有 eventID 去重、冷却、并发上限和失败退避。
- 不对全部 live fixtures 无差别发单场请求。

**阶段 5：真机回归**
- 10 个联赛，至少 3–5 个联赛同时有 live 比赛、总计 10 场以上。
- 记录每轮请求队列完成时间，确认每个联赛都有独立结果。
- 模拟一个联赛超时、429、5xx、解析失败；确认其单独重试，其他联赛继续更新。
- 模拟单个 live event 落后：只补查该场；模拟整个联赛落后：重拉该联赛。
- 确认首页分类、标签、主体状态一致，比分、period、clock 有变化时能更新。
- 后台恢复、手动下拉、切换联赛/分类、连续快速下拉均不造成请求风暴或旧数据覆盖。

### 10.12 实施前必须回答的待验证问题

- Provider 对多日期请求是否能把每个日期失败原因完整暴露；如不能，先修复返回契约。
- ESPN 实际响应头是否包含可用的 Cache-Control、Age、ETag、Last-Modified；不能预设一定有。
- 备用 host 是否返回相同缓存快照，是否值得对单个异常联赛切换 host。
- 单场 snapshot endpoint 的字段是否足以修复状态、比分、period、clock；不同比赛状态下是否有字段缺失。
- Scheduler 是否按预期持续运行，还是 task lifecycle / in-flight 状态导致常驻页面停更。
- 10 个联赛完整队列的实际耗时、失败率和请求预算是多少；是否需要动态调整并发上限。
- 是否对全部完场联赛保留低频赛程校验，以及空列表的校验周期。

**本节最终设计结论：** 采用“每联赛独立状态 + 最大并发 3 的滚动请求队列 + 增量发布 + 失败联赛独立重试 + 联赛级健康检查 + 异常 eventID 单场补查”。10 个联赛不是只刷新 3 个，而是 10 个分别请求、最多 3 个同时进行。先判断哪个联赛失败或陈旧，再决定重拉整个联赛还是补查某场比赛。完成诊断和接口契约设计后，再开始业务代码改造。


## 11. ESPN API 调用链专项审查（源码核对 + 公开实现对照）

本节补充 ESPN API 本身的调用逻辑审查。核对 main 当前的 ESPNFootballProvider.swift、ESPNFootballService.swift、ESPNFootballDTO.swift、FootballLiveStore.swift、FootballLiveScheduler.swift 与 FootballLiveCache.swift。本节只记录审查发现和改造要求，不修改业务代码。

### 11.1 当前实际调用的接口

当前 iDuanJu 足球数据不是一个统一接口，而是三类 ESPN Site API 请求：

| 用途 | 当前请求路径 | 用途边界 |
|---|---|---|
| 首页整联赛赛程/比分 | /apis/site/v2/sports/soccer/{league}/scoreboard?dates=YYYYMMDD | 首页比分、状态、时钟的主数据源 |
| 单场轻量快照 | /apis/site/v2/sports/soccer/{league}/scoreboard/{eventID} | 纠正单场首页比分/状态/时钟 |
| 详情内容 | /apis/site/v2/sports/soccer/{league}/summary?event={eventID} | 详情页统计、事件等；当前设计不允许它直接覆盖首页比分状态 |

当前主 Host 为 site.api.espn.com，备用 Host 为 site.web.api.espn.com。联赛目录另用 sports.core.api.espn.com/v2/sports/soccer/leagues，它不是比分数据接口。

公开 ESPN 接口资料也将 scoreboard 与 summary 作为不同资源：scoreboard 用于赛事列表，summary 用于单场详情。ESPN 并未提供面向第三方开发者的稳定公开 SLA 或正式限流契约；接口路径和字段必须通过实际响应验证，不能把社区观察当作官方保证。

### 11.2 当前请求并发的真实上限不是 3 个 HTTP 请求

当前 ESPNFootballService.maximumConcurrentLeagues = 3，限制的是同时处理的联赛任务数。但 Provider 在单个本地日期下可能把日期展开为 1–2 个 UTC 日期，并在 fetchBatches 中并发请求这些日期。

例如东京/中国等 UTC+8 本地日期通常跨越两个 UTC 日：
- 一个联赛任务可能同时发出 dates=前一UTC日 和 dates=当前UTC日 两个 HTTP 请求。
- Service 同时运行 3 个联赛任务时，可能产生最多约 6 个 Scoreboard HTTP 请求。
- 某些日期失败后，Provider 再对失败日期重试；Service 还会对失败联赛重试一次。
- URLSession 的 httpMaximumConnectionsPerHost = 3 是每 Host 连接限制，不等同于应用层所有请求的统一并发预算；两个 Host 也可能分别占用连接。

因此原方案中“最大并发 3”需要更精确定义：3 是全局 ESPN HTTP 请求预算，还是联赛任务预算？推荐后续改为 Provider/Transport 共享的全局请求信号量，所有 Scoreboard、单场 Snapshot、Summary 与目录请求按优先级共享总预算；联赛队列并发只是上层调度，不应绕过底层 HTTP 上限。

建议先以全局 HTTP 并发 3 作为保守基线，再用真机 P50/P95 耗时和 429/5xx 数据评估，不要在两个层级分别各设 3，导致实际并发翻倍。

### 11.3 日期参数与时区请求审查

当前 fetchScoreboard(leagueSlug:date:)：
- 传入 date 时，调用 utcDaysCovering(localDate:) 按设备当前时区计算覆盖该本地日的 UTC 日期。
- 每个 UTC 日期单独构造 dates=YYYYMMDD 请求，不使用 START-END 日期范围。
- 不传 date 时，URL 不包含 dates 参数。
- 多个日期的事件在 Provider 层按 eventID 去重后合并。

公开第三方 ESPN 接口测试也记录了日期范围查询可能返回 HTTP 400，逐日请求更稳妥；但日期范围行为并非 ESPN 官方承诺，必须持续验证。参考：
- https://actorstack.dev/guides/sports/espn-hidden-api-endpoints
- https://github.com/pseudo-r/Public-ESPN-API
- https://py.sportsdataverse.org/docs/0.0.75/epl/reference/site

需要继续验证的日期问题：
1. queryDate 在 Store 中以“本地年月日编码成 UTC 零点”保存，再由 Provider 按设备当前时区解释；要通过 UTC−12、UTC、UTC+8、UTC+14 和夏令时切换测试，确保不会漏赛或多带一天。
2. 相邻 UTC 日重复赛事时，当前 Provider 先遇到的 eventID 快照胜出；应比较状态等级、响应到达时间和关键字段，避免先返回的 Scheduled 覆盖后返回的 Live/Final。
3. 多日期只要有一个日期解码成功，当前 Provider 就把整个联赛视为成功。若另一个日期失败，缺失日期的赛事可能消失且不会进入联赛失败重试队列。必须保留 DateScoreboardResult 分区状态。
4. date == nil 会不带 dates 查询。首页应明确传入日期；其他调用不应在无意中依赖 ESPN 默认日期。公开项目报告过不带 dates 时可能拿到陈旧 Final 数据，应将无日期请求列入回归测试，而不是直接认定所有 ESPN Host 都有同样行为。

### 11.4 Host 主备切换存在“请求成功但内容陈旧”盲区

当前 fetchData(makeRequest:) 按顺序尝试：
1. site.api.espn.com
2. site.web.api.espn.com

只要某个 Host 返回 2xx，就立即返回 Data，不再访问另一个 Host。只有网络错误或非 2xx 才切换 Host。

这意味着：
- 主 Host 返回 HTTP 200 + 旧的 Scheduled/旧比分时，备用 Host 不会被查询。
- 备用 Host 当前主要是可用性故障转移，不是新鲜度校验或数据源交叉验证。
- 两个 Host 的返回内容是否相同、缓存层是否独立、是否有不同延迟，目前没有在 App 中采集证据。
- 不能在没有验证前直接把备用 Host 视为“更新数据源”。

建议诊断阶段对少量被判定陈旧的联赛/赛事进行受控双 Host 对照探测：
- 记录两个 Host 的 HTTP 状态、响应体摘要/hash、eventID、state、score、period、clock。
- 比较响应头的 Date、Age、Cache-Control、ETag、Last-Modified、Via、各类 CDN 标识（若存在）。
- 记录 Host、请求 URL（去除敏感信息）、开始/结束时间和响应耗时。
- 只对异常样本抽样双探测，不要每轮对所有联赛同时请求两个 Host。
- 如果备用 Host 的数据更旧或字段更少，不得覆盖主数据；只有在响应完整且状态/版本可信时才可参与合并。

### 11.5 URLSession 本地缓存策略不等于绕过 ESPN/CDN 缓存

当前 Provider 使用 ephemeral URLSession，urlCache = nil，Session 与 Request 都设置 reloadIgnoringLocalCacheData。这可以避免复用 App 自身 URLCache，但不能证明请求绕过 ESPN 上游 CDN、反向代理或边缘缓存。

当前请求没有：
- Cache-Control: no-cache / no-store 请求头。
- 条件缓存验证（If-None-Match / If-Modified-Since）。
- 对响应头 Age、Date、Cache-Control、ETag、Last-Modified 的采集。
- 可关联的响应缓存诊断记录。

不要直接加入随机 query 参数作为“防缓存”方案。ESPN 可能忽略未知参数，随机参数还可能制造无意义缓存键、增加请求量。应先用真实响应头和受控请求验证 CDN 行为，再决定是否使用合法的缓存验证机制或其他策略。

尤其需要纠正当前 fetchMatchSnapshot 的注释：它调用 /scoreboard/{eventID} 单场轻量路径，确实能缩小响应范围，但它仍走同一个 fetchData 和 makeGETRequest，没有独立的缓存绕过策略。因此“单场 endpoint 能避免 dates 查询命中旧响应”只能视为待验证假设，不能作为确定事实。

### 11.6 HTTP 状态码、超时、主备与重试逻辑

当前 makeGETRequest：
- GET，timeoutInterval = 12 秒。
- Accept: application/json。
- 自定义 User-Agent。
- reloadIgnoringLocalCacheData。
- Session timeoutIntervalForResource = 20 秒。

当前 fetchData(from:)：
- 2xx 即返回 Data，不检查响应体是否为错误包装、空 events 或结构异常。
- 429 只有在有可解析 Retry-After 且当前不是重试请求时，才在同一 Host 等待后重试一次。
- Retry-After 的等待被硬截断到最多 30 秒，可能早于服务器要求的等待时间；需要尊重 Retry-After，同时设置任务级截止时间，超出本轮预算则延期而不是提前重试。
- 429 没有 Retry-After 时不会在同一 Host 做延迟重试，而是进入备用 Host。
- 其他 4xx、5xx、408、网络错误没有 Provider 内部分类重试；会尝试备用 Host。
- 主备 Host 都失败后，Service 对失败联赛等待约 600ms 再重试一次。

风险：
1. 400/404 可能是请求参数、league slug 或 eventID 错误；无差别切备用 Host 会增加耗时，却不能修复参数错误。
2. 5xx/408 和连接超时可重试，但应该按错误类型和预算执行，而不是简单切 Host。
3. 429 是限流信号，不能把换域名当成绕过限流手段；应遵守 Retry-After、统一请求预算和退避。
4. Provider 日期重试 + Service 联赛重试 + Host failover 会叠加，当前缺少统一 retry budget，失败场景可能放大请求数。
5. 当前错误类型最终常被转成 String/NSError，Service 难以根据 HTTP 状态码、Retry-After、解析错误、超时分别安排策略。

建议把 Transport 层改为结构化 ESPNRequestFailure：failureKind、statusCode、retryAfter、host、requestID、isRetryable、underlyingError。所有层共用有限的总重试预算和 deadline。取消任务不计失败；4xx 参数错误不做盲目重试；429 遵守 Retry-After；408/5xx/网络错误有限指数退避；解析错误独立统计。

### 11.7 Scoreboard DTO 与 Mapper 的字段完整性风险

当前 DTO 重点读取：
- Event：id、date、competitions。
- Competition：date、status、competitors、details、venue。
- Status：clock、displayClock、period、type。
- StatusType：name、state、completed、description、detail、shortDetail。
- Competitor：homeAway、score、team、statistics。

Mapper 的事件映射要求：
- event.competitions.first 存在；
- competitors 同时有 home 和 away；
- home/away 都有 team、team.id、team.displayName。

任一条件不满足，该 event 会被 compactMap 静默丢弃。Provider 只统计 DTO 是否成功 decode，不统计原始 events 数量、成功映射数量、因缺 competition/home/away/team id/name 而丢弃数量和关键字段缺失数量。

因此 HTTP 200 + DTO decode 成功 + Mapper 返回 0 场，当前仍可能被当作合法空赛程。应增加解析完整性校验与诊断：
- 原始 event 数、映射成功数、丢弃数和原因分布。
- 赛事 ID、competitions 数、competitors 数、home/away 标识缺失情况。
- 非空 events 但映射为 0 的响应，判为 parseIncomplete，不允许 Store 清空旧分区。
- 真正 events=[] 的完整响应，才可标记成功空结果。
- 关键比分字段缺失与 score=0 必须区分；当前 FlexibleInt 已避免将非数字值伪造为 0，应继续保留。

### 11.8 上游时间与本地接收时间被混为“数据新鲜”

当前 Mapper 将 FootballLiveMatch.sourceUpdatedAt 固定为 nil。receivedAt 是 Data 收到后由本机 Date() 生成，不代表 ESPN 数据本身更新时间。

Store 在 Service 至少一个联赛成功后：
- 将聚合数组应用到当前列表；
- 将 lastReceivedAt 设置为当前本机时间；
- 将 isStale = false；
- 写入聚合缓存。

如果 10 个联赛中只有 9 个成功、1 个失败，Service 当前仍可能返回 9 个联赛的数组；Store 会将当前整体列表标记为新鲜，缺失的第 10 个联赛数据甚至可能从列表消失。这会产生“整页刷新成功”的假象，是当前数据链路最高优先级问题之一。

必须拆分：
- requestCompletedAt：本机收到响应的时间。
- contentChangedAt：关键字段相对上一份快照实际变化的时间。
- sourceUpdatedAt：上游明确提供且语义可信的更新时间；没有就保持 nil。
- responseAge / cacheAge：从响应头推导，只有字段存在时才记录。
- 每个 league/date 的 lastSuccessAt、lastContentChangedAt、isStale。
- 每个 event 的 lastSeenAt、lastMeaningfulChangeAt。

HTTP 200 和收到新响应不等于内容更新；比分没有变化也不一定陈旧，需联合观察状态、period、clock、event timeline、响应头与同联赛其他赛事。

### 11.9 Scoreboard、Summary、单场 Snapshot 的数据职责

当前设计将职责拆开是正确方向，但需要继续验证实际字段：

**Scoreboard（主数据）**
- 首页完整赛事列表和状态、比分、period、clock 的主通道。
- 需要检查每个联赛所有 live event 是否覆盖、是否有分页/limit/分组过滤导致缺场。
- 每个日期分区必须独立判断完整性。

**Single scoreboard event snapshot（定向补查）**
- 只用于异常 eventID 的轻量状态补查。
- 当前从同一 DTO 的 Event 结构解码，字段理论上与整批 scoreboard 共享。
- 必须验证单场 endpoint 在 live、halftime、extra time、penalties、finished、postponed 等状态下是否都包含比分和状态字段。
- 只合并该 eventID，不得用单场响应覆盖其他比赛。
- 必须记录其响应头和 Host，不得假定单场路径天然绕过 CDN。

**Summary**
- 详情页内容、统计和事件的来源。
- 当前 fetchMatchDetail 会从 Summary 构造 detail 与 snapshot，但 Store 明确禁止 Summary snapshot 直接写首页比分状态。
- 继续保持职责隔离；除非经字段级对照验证 Summary 的 header 状态比 scoreboard 更新且来源可信，否则不应让 Summary 成为首页第二套写入源，避免数据竞争。

### 11.10 公开项目对照后值得借鉴的 API 调用方式

**SeanConte/scoreboard 的 core.js**
- 主 scoreboard 与辅助覆盖源分离；辅助源失败不阻塞主比分。
- 相邻日期通过 Promise.allSettled 处理；部分日期失败时保留成功数据并明确标记覆盖不完整。
- 每个联赛独立刷新，重复请求去重；手动刷新遇到 in-flight 请求只排一个同联赛 follow-up。
- 显式 Refresh 会绕过应用内部缓存；但不能据此认定绕过了 ESPN CDN。
- 其代码使用赛事状态等级（Scheduled < In Progress < Final）与接收时间合并相邻日期重复 event，避免旧 Scheduled 覆盖 live/final。
- 对辅助覆盖源采用低并发轮转审计，不让补充请求挤占主比分请求。
- 源码：https://github.com/SeanConte/scoreboard/blob/main/core.js
- 公开变更说明：https://github.com/SeanConte/scoreboard

**Grudged/espn-scoreboard-api**
- 每次请求显式带 dates=YYYYMMDD，避免依赖 ESPN 默认日期行为。
- 在服务层做缓存、规范化响应和明确的日期参数。
- 其 README 声称不带 dates 可能取得旧 Final 结果；这属于该项目的实测观察，必须在 iDuanJu 的实际 Host/日期/响应头上复验，不能直接当作 ESPN 全局规律。
- https://github.com/Grudged/espn-scoreboard-api

**0xShakhawat/ESPN-API**
- 公开维护 endpoint 目录、响应 Schema、league slug 和 HTTP 探测记录。
- 可作为比对不同 Host、Scoreboard、Summary、Core API 的参考索引；其测试时间和结果仍需针对本项目接口重新验证。
- https://github.com/0xShakhawat/ESPN-API

**公开接口资料**
- ESPN Site API 是非正式公开接口，缺少官方 SLA/稳定限流承诺；不要把第三方测得的缓存秒数、并发数或轮询周期当作保证。
- 参考：https://cors.dev/guides/espn-api
- 参考：https://actorstack.dev/guides/sports/espn-hidden-api-endpoints
- 参考：https://py.sportsdataverse.org/docs/0.0.75/epl/reference/site

### 11.11 API 专项诊断方案（正式改造前必须完成）

新增一个仅 DEBUG/诊断入口可用的 ESPN Feed Probe，不改变首页业务数据，针对选定联赛和 eventID 输出可复制日志。

每个请求记录：
- requestID / refreshID / leagueSlug / eventID / queryDate。
- 完整请求 Host、path、query 参数。
- 发起时间、结束时间、耗时。
- HTTP status、MIME type、Content-Length。
- Date、Age、Cache-Control、ETag、Last-Modified、Via、Server、CDN 相关响应头（存在则记录）。
- 实际命中 Host（主/备）、是否重试、Retry-After、错误类别。
- 原始 events 数、成功映射数、丢弃数。
- 对目标 eventID 记录 state、completed、score、period、clock、date。
- 与上一响应的内容摘要/hash 和关键字段差异。
- Store 最终接受/拒绝原因、写入前后状态、UI 发布时刻。

受控对照测试：
1. 同一 league/date，主 Host 与备用 Host 并行或短间隔请求，对比状态、比分、时钟和响应头。
2. 同一 eventID，整批 Scoreboard 与 /scoreboard/{eventID} 对照。
3. 同一 eventID，Scoreboard 与 /summary?event= 对照；只比较字段，不让 Summary 写入首页。
4. 同一请求连续两次请求，检查响应头和 payload hash 是否完全相同；记录是否可能命中缓存。
5. 有/无 dates 的请求对照；首页只使用明确日期的请求。
6. HTTP 429、5xx、408、超时、JSON 损坏、合法空 events、非空 events 但 mapper 全丢弃的模拟测试。
7. 本地日期跨 UTC 日和 DST 切换测试。
8. 同联赛多场 live：确认 scoreboard 对所有 eventID 都有持续观察记录，单场补查只针对落后比赛。
9. 10 个联赛：统计实际 HTTP 并发，而不只统计 Service 联赛任务数。

### 11.12 修复优先级调整

结合 API 审查，实施顺序调整为：

**P0-A：先把 API 响应真实性和分区结果做对**
1. Transport 返回结构化 HTTP 响应（Data + status + headers + host + timing），不再只返回 Data。
2. Provider 对每个 league/date 保留独立成功、合法空、部分失败、HTTP 失败、解码失败、映射不完整状态。
3. Service 返回每个联赛的结果，不再把失败联赛折叠成无来源的聚合数组。
4. Store 只更新完整成功的分区；失败/不完整分区保留旧数据并标 stale，不能让部分成功把整页标记为 fresh。
5. 统一 HTTP 请求并发与 retry budget，避免 Service 3 个联赛任务 × Provider 2 个日期请求的并发叠加。

**P0-B：再修正请求和缓存验证**
1. 明确所有首页 Scoreboard 请求必须携带明确日期。
2. 对主备 Host 做受控对照，不在 HTTP 200 旧快照时盲目认为请求成功即新鲜。
3. 采集响应头与 payload 变化；验证 CDN 缓存后再决定缓存验证/绕过策略。
4. 修复 Retry-After 截断和错误分类；429、5xx、408、网络错误、4xx、解析错误使用不同策略。
5. 检查单场 Snapshot 的字段完整性；不能仅凭 endpoint 体积小或注释宣称它绕过缓存。

**P0-C：联赛调度和定向补查**
1. 每联赛 nextDueAt、lastSuccessAt、lastContentChangedAt、失败计数独立维护。
2. 先判断联赛整体是否落后；整联赛异常重拉 Scoreboard。
3. 联赛正常、单场异常才调用 event Snapshot。
4. 单场补查必须 eventID + leagueSlug 关联、去重、冷却和限流。
5. Summary 保持详情职责，不与首页 Scoreboard 竞争写入。

**P1：Mapper 和 UI 一致性**
1. 显示 raw event 数、mapped event 数和丢弃原因。
2. 非空 feed 映射为零场时标记解析不完整，不得清空列表。
3. 分类、卡片主体和状态徽标使用统一规范化状态。
4. 首页显示数据陈旧提示时使用分区 freshness，不用全局 lastReceivedAt 代替。

### 11.13 本轮源码审查已确认与待验证事项

**已由源码确认：**
- 主机/备用 Host 顺序固定；主机 2xx 后不会对比备用 Host 内容。
- Session 禁用本地 URLCache，但请求没有记录响应缓存头，也没有证明绕过 CDN。
- 单场 Snapshot 与整批 Scoreboard 共用同一 Transport 和缓存策略。
- Service 并发 3 个联赛任务，Provider 每联赛可能再并发请求多个 UTC 日期。
- Provider 部分日期失败时，只要至少一个日期可解码，仍返回合并数组。
- Service 部分联赛失败时，只要至少一个联赛成功，仍返回合并数组。
- Store 对 Service 返回的聚合数组按整批应用，并将整体 lastReceivedAt 更新、isStale=false。
- DTO decode 成功但 Mapper 因关键字段缺失而丢弃 event 时，没有显式完整性失败结果。
- Mapper 的 sourceUpdatedAt 当前固定为 nil。
- receivedAt 是本机接收时间，不是 ESPN 源更新时间。
- Retry-After 等待最多被截断为 30 秒；其他错误没有按 HTTP 类型做细粒度重试。

**必须通过实际请求/日志验证，当前不能下结论：**
- ESPN 两个 Host 的实际缓存策略、Age/ETag/Last-Modified 是否存在及其含义。
- 主 Host 返回 HTTP 200 旧数据时，备用 Host 是否更及时。
- /scoreboard/{eventID} 是否在真实 CDN 路径上比日期 Scoreboard 更新。
- Summary header 是否在部分比赛上比 Scoreboard 更新，以及其状态字段是否完整。
- 当前 10 联赛真机请求的 P50/P95、真实并发、429/5xx 比率。
- 某些比赛时钟停滞是否来自 ESPN 本身未推进、响应缓存、Mapper 字段缺失、Store stale guard，或 UI 未重绘。

**本节最终结论：** 不能把“请求返回 200”当作“比赛数据已刷新”。先让 ESPN Transport 暴露完整响应元数据，再让 Provider 保留日期/联赛分区结果，Service 保留失败名单，Store 只更新可信成功分区。主备 Host、Scoreboard、单场 Snapshot 和 Summary 必须通过字段级和响应头对照验证后，才能确定各自的职责与故障切换策略。
