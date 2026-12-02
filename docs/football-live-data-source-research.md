# Football Live 数据源调研记录

> 日期：2026-11-29
> 目标分支：`feature/live-match-score-card`
> 阶段：Phase A（数据契约确认）
> 状态：已确定 ESPN Public Soccer Feed 为首期开发主数据源；商业使用与正式发布许可仍需单独核验

## 1. 结论摘要

比分数据与直播播放地址必须完全解耦：

- **比分/赛程/联赛/球队/事件/统计**：由 FootballLive 的赛事 Provider 提供。
- **直播播放地址**：由独立的直播线路 Provider 提供，最终交给 iDuanJu 现有播放入口。
- 两类数据通过稳定的比赛身份映射关联，不允许播放线路接口决定比分状态，也不允许比分 Provider 覆盖播放源。

开发决策：首期赛事数据层以 ESPN Soccer public scoreboard 为主数据源，并实现主/备用 Host。该接口能返回真实赛事数据，但属于公开接口，不是已签约商业数据服务。代码开发可继续；正式发布前仍须核验目标联赛覆盖、稳定性、限流/使用条款及商业使用许可。

## 2. 候选一：ESPN Soccer public feed

### 2.1 已验证接口

示例：
`https://site.api.espn.com/apis/site/v2/sports/soccer/eng.1/scoreboard`

备用 Host：
`https://site.web.api.espn.com/`（与主 Host 路径结构相同；Footy 项目实现了主/备用 Host 的失败回退）。

本次实际读取接口成功，返回 JSON，包含联赛信息和赛事列表。样本赛事日期为 2026-11-28，验证结果仅代表本次请求可用，不代表持续 SLA。

### 2.2 已观察到的字段

| 领域 | JSON 字段路径 | 用途 |
|---|---|---|
| 联赛 | `leagues[].id/name/abbreviation/slug/logos[]` | 联赛标识、名称、徽标 |
| 赛季 | `leagues[].season`、`season.year` | 赛季 |
| 比赛身份 | `events[].id/uid/date/name/shortName` | 比赛 ID、开球时间、名称 |
| 赛事阶段 | `events[].competitions[].status.type.state` | pre / in / post 状态 |
| 阶段描述 | `status.type.description/detail/shortDetail` | 未开赛、半场、完场等展示 |
| 比赛时钟 | `status.clock/displayClock/period` | 当前秒数、显示分钟、比赛阶段 |
| 球队 | `competitions[].competitors[].team` | 名称、简称、队徽、球队 ID |
| 比分 | `competitors[].score` | 主客队比分（原始值为字符串） |
| 主客场 | `competitors[].homeAway` | home / away |
| 事件 | `competitions[].details[]` | 进球、黄牌、红牌、事件时间、球员 |
| 统计 | `competitors[].statistics[]` | 控球率、射门、射正、角球等（视覆盖情况） |
| 场地 | `competitions[].venue` | 球场与城市 |
| 转播元数据 | `geoBroadcasts[]`、`broadcasts[]` | 部分地区的电视/流媒体名称；不是可播放 URL |

### 2.3 关键实现注意事项

1. `score` 是字符串，DTO 应严格解析为可选整数；解析失败不能写成 0。
2. 比赛状态以 `status.type.state` 与类型字段为依据，未知状态必须保留为 unknown。
3. 比赛分钟优先使用 `displayClock`，同时保存 `clock`、`period` 和原始状态。不能用客户端当前时间减开球时间伪造分钟。
4. 比赛已完场时仍可能显示补时钟（例如 90'+3'），不能仅凭 clock 大于 90 判定比赛仍在进行。
5. `details` 可能缺失；无事件字段与空事件列表需要区分。
6. 球队统计可能不完整；不能假定每场比赛均有完整统计。
7. 队徽 URL 来自 Provider，后续需通过独立图片缓存与错误回退展示。
8. Provider 的广播名称不能当作比赛直播播放 URL。

### 2.4 已知风险

- 该接口是公开 feed，不是商业 SLA；可能变更、限流或缺少覆盖。
- 不同联赛的赛事、阵容、统计和事件覆盖可能不同。
- ESPN 返回的转播信息有地区限制，不能作为全球可用直播源。
- 不能把某一联赛成功作为全部目标联赛覆盖完整的证据。
- 上游项目 MO7KUN/Footy 明确说明其数据来自 ESPN public football feed，覆盖依赖 Provider，接口可能变化、限流或遗漏数据；其页面可见时每 30 秒轮询。该刷新频率仅为参考，不应直接照搬到 iOS。


## 2.5 单场详情接口（开发接入）

按需请求 ESPN Site API v2：

`https://site.api.espn.com/apis/site/v2/sports/soccer/{league}/summary?event={eventId}`

备用 Host：`site.web.api.espn.com`。单场详情只在用户打开比赛详情页时请求，不会为首页每张卡片额外请求。当前 DTO 尝试读取 header、boxscore teams/players、keyEvents/plays、commentary、rosters（首发/替补/阵型）及 gameInfo（场地/观众数/裁判）；不同联赛字段可能不完整，解码对可选区块采用容错策略，缺失字段不生成占位统计。广播信息即使后续加入展示，也只作为转播元数据，绝不作为播放 URL。该接口文档样例仅作为 DTO 设计参考，仍需真实脱敏 JSON fixture 对照验证。

参考接口目录：
- https://sportsapis.dev/espn-api
- https://github.com/0xShakhawat/ESPN-API/blob/main/docs/sports/soccer.md

## 3. 对 MO7KUN/Footy 的借鉴边界

可借鉴：
- Feed 访问和足球规则与 UI 分离。
- 将多个联赛的 scoreboard 结果归一化后合并。
- 主/备用 Host 仅在请求失败时回退。
- 只接受合法赛事 ID，过滤异常数据。
- 使用赛事状态字段而不是简单按时间推断 live。
- 用测试覆盖网络 Host 回退和状态筛选。

不照搬：
- 不复制 Web 页面结构或 JavaScript 实现。
- 不在 iOS 端采用无约束的 30 秒全量轮询。
- 不把浏览器通知、Supabase 用户系统等无关功能带入 iDuanJu。
- 不直接将 ESPN 类型作为 FootballLive 领域模型；必须保留独立 DTO 和 Mapper。

参考：
- https://github.com/MO7KUN/Footy
- https://github.com/MO7KUN/Footy/blob/main/score-feed.js

## 4. 数据模型映射草案（不代表最终代码）

`FootballLiveMatch` 建议字段：

- `id`: 复合身份，至少包含 providerID + providerEventID。
- `providerID`: 例如 `espn`。
- `competition`: provider league ID、名称、简称、徽标 URL。
- `kickoffAt`: ISO-8601 Date。
- `homeTeam` / `awayTeam`: provider team ID、名称、简称、徽标 URL。
- `homeScore` / `awayScore`: Int?。
- `status`: 统一枚举，未知值保留原始状态。
- `period`: 原始阶段数字 + 统一阶段枚举。
- `elapsedSeconds`: Int?。
- `displayClock`: String?，保留数据源显示语义。
- `events`: 可选事件集合。
- `statistics`: 可选统计集合。
- `venue`: 可选场地信息。
- `providerUpdatedAt`: 若 Provider 明确提供则保存；没有就保持 nil。
- `receivedAt`: 客户端接收时间。
- `rawStatus`: 原始状态值，用于诊断和未来映射修正。

不要假设 ESPN scoreboard 返回了可靠的逐条数据更新时间；客户端接收时间不能冒充数据源更新时间。

## 5. 直播线路关联

播放线路单独建模，例如：

- `matchIdentity`: 映射到统一比赛 ID。
- `sourceID`: 线路来源。
- `title`: 用户可识别的线路名称。
- `playURL`: 实际播放地址。
- `headers`: 仅在来源明确要求时使用，敏感字段不得写日志。
- `availability`: 未验证、可用、失效等状态。
- `updatedAt`: 线路信息更新时间。

比分 Provider 的 `broadcasts` / `geoBroadcasts` 只是转播元数据，不可直接填入 `playURL`。

## 6. Phase A 尚待完成的验证

- [ ] 明确首期支持的联赛范围与地区覆盖。
- [ ] 对首期每个联赛分别验证赛程、live、完场数据。
- [ ] 验证赛事详情、事件、统计接口及字段结构。
- [ ] 验证日期查询参数和时区边界。
- [ ] 验证主/备用 Host 的实际可用性和失败类型。
- [ ] 研究 ESPN 使用条款、商用许可和应用分发风险；未完成前不将其标记为已批准生产 Provider。
- [ ] 确认直播线路来源与比赛 ID 的匹配策略，禁止仅凭队名模糊匹配后自动播放。
- [ ] 将脱敏后的真实 JSON 样本加入 FootballLive 测试 Fixtures。

## 7. 开发状态与剩余验证

用户已批准直接开发。首批 ESPN Models/DTO/Mapper/Provider/Service 已实现；第二批独立 Store、版本化缓存和可见性刷新调度器已实现。当前尚未接首页 UI，也没有将 ESPN 数据用于直播播放地址。\n\n当前代码已接入比分列表、单场详情、最多 3 路联赛并发、失败隔离、429 Retry-After、详情缓存/请求合并和足球 Tab。仍待完成：逐联赛真实覆盖核验、脱敏真实 JSON fixture、主备 Host/HTTP 错误/超时/取消测试、直播线路 Provider 的合法来源与比赛身份匹配、全量 XCTest 与 UI 回归。ESPN 的正式发布/商业许可仍需单独核验。
