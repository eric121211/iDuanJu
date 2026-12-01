# 赛事直播 JS Provider 架构方案

> 状态：设计方案，待代码实施  
> 目标分支：`feature/live-match-score-card`  
> 原则：本方案只定义架构和协议，不代表相关能力已经实现。

## 1. 核心职责边界

赛事模块采用 **ESPN 唯一提供比赛事实，赛事 JS Provider 按 ESPN 比赛上下文反向查找直播源** 的模式。

- **ESPN**：唯一比赛数据事实来源，负责赛程、联赛、比赛 ID、开赛时间、主客队、球队缩写、比赛状态、比分、事件、阵容和统计。
- **赛事 JS Provider（JRS、88 等）**：不负责向 App 提供另一套比赛赛程，也不负责比分展示；它接收 App 传入的 ESPN 比赛上下文，访问自己的服务，查找对应的直播场次，并提供频道和播放解析。
- **App 赛事模块**：选择当前 ESPN 比赛，将标准化比赛上下文分发给已启用的 Provider，聚合匹配结果，展示线路，并把选中的播放结果交给现有播放器。
- **现有播放器**：继续负责实际播放。赛事模块不另写播放器；普通短剧和 TVBox 的播放流程不应改变。

特别禁止把 JRS、88 返回的比赛列表当成赛事中心的比赛数据源，也禁止 Provider 返回的比分、状态覆盖 ESPN。

## 2. 端到端数据流

1. App 从 ESPN 加载比赛列表和比赛详情。
2. 用户在某一场 ESPN 比赛中打开“直播线路”页面。
3. App 将**当前这场 ESPN 比赛**转换为统一的 `LiveMatchContext`，传给每一个已启用且可用的赛事 JS Provider。
4. Provider 根据上下文请求自己的服务（例如 JRS 或 88），获取或读取缓存的源站赛事索引，并在 Provider 内部完成匹配。
5. 每个 Provider 只返回与该 ESPN 比赛匹配的候选直播场次及自己的线路引用，不返回独立赛程供 App 再次匹配。
6. App 汇总各 Provider 的匹配结果，按 Provider 启用状态、用户排序和匹配可信度展示线路。
7. 用户选择某个 Provider 的某个频道后，App 将该 Provider 的事件引用和频道引用交回同一 Provider，调用解析接口。
8. Provider 返回播放地址及必要的请求头等播放信息；App 校验结果后交给现有播放器。

JRS 与 88 可以并发查询，单个 Provider 超时或失败不应阻断其他 Provider 的结果。用户重新进入线路页或手动刷新时，可按缓存策略更新匹配。

## 3. ESPN 比赛上下文契约

建议定义稳定、可版本化的 `LiveMatchContext`。字段以 ESPN 规范化后的比赛数据为准，示意如下：

```json
{
  "schemaVersion": 1,
  "eventId": "ESPN event id",
  "sport": "soccer",
  "league": {
    "id": "league id",
    "name": "league name",
    "abbreviation": "league abbreviation"
  },
  "kickoff": {
    "utc": "2026-12-01T19:00:00Z",
    "timestamp": 1796151600
  },
  "status": {
    "state": "in_progress",
    "period": 1,
    "clock": "32:10"
  },
  "competitors": [
    {
      "homeAway": "home",
      "teamId": "ESPN team id",
      "name": "home team",
      "abbreviation": "HOM"
    },
    {
      "homeAway": "away",
      "teamId": "ESPN team id",
      "name": "away team",
      "abbreviation": "AWY"
    }
  ]
}
```

说明：

- 上述 JSON 仅用于说明字段结构，具体 Swift 类型和字段名以实施时的现有 ESPN 赛事模型为准。
- 必须传递 ESPN event ID、开赛时间、主客队方向和球队名称/缩写；联赛信息作为辅助匹配线索。
- 比分、比赛状态等可以随上下文传递作辅助信息，但它们不是 Provider 匹配成功的必要条件，也不能被 Provider 的数据覆盖。
- 不应把整个 ESPN 赛程列表无差别传给 Provider；默认只传当前正在选择线路的比赛。若未来要批量预热，必须另行定义批量接口和调用上限。

## 4. 赛事 JS 协议建议

赛事 Provider 使用独立业务协议（例如 `football-live-v1`），不复用洛雪音乐协议，也不要求 Provider 实现影视站源的首页、分类、搜索、详情等接口。

建议接口语义：

| 接口 | 输入 | 输出 |
|---|---|---|
| `getInfo` | 无或运行环境信息 | Provider ID、名称、版本、协议版本 |
| `getStatus` | 无 | Provider 可用状态、必要诊断信息 |
| `matchEvent` | 单场 `LiveMatchContext` | 该 Provider 对应的零个或多个候选直播场次 |
| `getChannels` | Provider 返回的事件引用 | 该场次的频道/线路列表 |
| `resolve` | 事件引用、频道引用及必要上下文 | 播放 URL、headers、必要的播放选项 |

关键约束：

- `matchEvent` 的输入必须是 App 提供的 ESPN 比赛上下文。Provider 不得把自己的全量赛程列表作为接口结果交给 App，要求 App 再承担源站匹配。
- Provider 可以在内部请求 JRS、88 的源站赛事索引，建立短期缓存，再与输入的 ESPN 比赛进行匹配。
- 返回的 `providerEventId`、`channelId` 是 Provider 自己的引用，不得冒充 ESPN event ID。
- `getChannels` 和 `resolve` 必须绑定原 Provider，不能把一个 Provider 的事件或频道引用交给另一个 Provider。
- Provider 不得返回或修改 ESPN 比分、赛程、比赛状态、事件、阵容和统计事实。

建议匹配结果结构（示意）：

```json
{
  "providerId": "com.example.live.jrs",
  "providerEventId": "source-side-event-id",
  "match": {
    "confidence": 0.93,
    "matchedBy": ["home_team", "away_team", "kickoff", "league"]
  },
  "display": {
    "title": "源站场次标题"
  }
}
```

建议频道结果结构（示意）：

```json
{
  "providerEventId": "source-side-event-id",
  "channels": [
    {
      "channelId": "channel-1",
      "name": "线路一",
      "quality": "HD",
      "available": true
    }
  ]
}
```

建议解析结果结构（示意）：

```json
{
  "url": "https://media.example/path/index.m3u8",
  "headers": {
    "Referer": "https://source.example/"
  },
  "mimeType": "application/vnd.apple.mpegurl"
}
```

以上均为协议设计示例，不是当前代码已经支持的 JSON 格式。

## 5. 匹配原则

- 以 ESPN 的主客队、球队别名/缩写、开赛时间和联赛信息作为输入线索。
- Provider 根据自身网站实际字段进行名称归一化、时区换算和候选评分。
- 匹配时应保留主客队方向；不能只因两支球队名称相同就忽略主客场颠倒。
- 时间差、联赛差异和队名冲突应参与评分或排除判断。
- 可将单一有效维度命中作为候选线索，但必须结合冲突检查；存在多个同分或无法区分的候选时应返回歧义，不得随意选取。
- App 展示 Provider 的匹配状态和必要诊断信息，但不应重新实现一套 JRS/88 专属匹配逻辑。

## 6. Store、Runtime 与隔离

推荐采用：**统一 JS 执行引擎 + 赛事独立 Store + 赛事独立业务协议**。

- 统一 JS Engine 负责 QuickJS 执行、受控网络、Cookie、Storage、Crypto、日志、超时和资源限制等底层能力。
- 赛事 Store 独立管理赛事 JS 文件、JSON 订阅、版本、来源 URL、启停、排序、权限和更新。
- 赛事协议适配层负责将 `LiveMatchContext` 传给脚本，并校验脚本返回结构。
- 音乐仍使用洛雪音乐协议和音乐 Store；影视仍保留现有 PluginStore/PluginRuntime 兼容路径。
- 不直接复制整套洛雪 Runtime，也不推倒重写现有 PluginRuntime。先提炼最小、稳定的通用脚本执行接口，再让赛事 Store 通过独立命名空间调用。
- 每个 Provider 的 Cookie、Storage、日志、缓存和授权域名必须隔离；单个 Provider 的脚本异常、超时或网络失败不能拖垮赛事模块或其他 Provider。

## 7. 导入与管理

赛事线路管理入口保持独立，不出现在普通影视站源商店和首页分类中。支持：

1. 导入本地 JS 文件；
2. 输入 JS URL；
3. 导入 JSON 订阅（管理一个或多个 Provider）。

统一进入赛事 Store，支持查看信息、启用/停用、检查更新、升级、删除、查看/导出日志。导入时校验 manifest、协议版本、脚本语法和权限声明。

现有 JRS、88 线路配置及用户设置应迁移或兼容，不得因 Store 拆分而丢失。必须区分“取消某场比赛的 Provider 关联/匹配结果”和“删除已安装 Provider 及其本地数据”。

## 8. 安全与可靠性

- 仅允许声明且经审核的网络域名；阻止 loopback、内网、link-local、云 metadata 地址及危险重定向目标。
- 下载、脚本执行、网络请求、响应体大小和解析过程均设置超时/资源限制。
- 处理 DNS rebinding、重定向绕过、异常响应、恶意脚本和无限循环风险。
- 播放 URL 和 headers 必须经过 App 侧校验；不能因为 JS 返回 URL 就无条件加载。
- 日志需脱敏 Cookie、Token 和敏感查询参数。
- Provider 失败要返回可诊断错误并隔离，不影响 ESPN 比赛详情、比分和其他 Provider。

## 9. 现有 JRS / 88 迁移原则

- JRS、88 的源站抓取、解析、解密和频道发现逻辑分别留在各自 Provider 内。
- 旧足球直播插件中与 ESPN 比分、赛程、联赛目录、球队映射及首页分类相关的逻辑不迁移到新 Provider。
- 新架构中 JRS 和 88 是两个独立 Provider，由 App 传入同一场 ESPN 比赛上下文后各自匹配；不再由旧插件内部的“JRS 优先、88 回退”设置控制。
- 旧插件兼容入口暂时保留，待新 Provider 完成迁移、数据验证和回归后再决定退役。

## 10. 实施顺序与验收标准

1. 对照现有 `FootballLiveJSProvider`、`PluginRuntime`、`PluginStore` 和洛雪音乐 Store/Runtime，确认最小共享引擎边界。
2. 定义并实现版本化 `LiveMatchContext` 和赛事协议输入/输出模型。
3. 建立赛事独立 Store、manifest、导入/更新/启停/删除和权限隔离。
4. 将 JRS 旧逻辑迁移为独立 Provider，确保只接收 ESPN 比赛上下文并返回 JRS 匹配场次。
5. 将 88 旧逻辑迁移为独立 Provider，确保只接收 ESPN 比赛上下文并返回 88 匹配场次。
6. 接入线路聚合、频道选择和解析结果到现有播放器。
7. 验证赛事功能与短剧、TVBox 的调用链隔离。

验收至少包括：

- 同一场 ESPN 比赛可以并发请求 JRS 和 88，各自独立返回匹配结果。
- 切换 ESPN 比赛时，Provider 收到的是新比赛上下文，不会沿用上一场比赛的缓存结果。
- Provider 自身赛程与 ESPN 不一致时，App 的比赛详情、比分和状态仍完全以 ESPN 为准。
- JRS 失败不影响 88，88 失败不影响 JRS；两者都失败也不影响 ESPN 赛事详情。
- 频道选择和解析严格回到产生该频道的 Provider。
- 普通短剧和 TVBox 播放回归通过，原有影视插件路径保持兼容。
- 完成静态审查、构建测试和用户真机验证后，才能宣称整体验收完成。


## 12. 后期维护：Provider 与源站域名解耦

### 12.1 设计目标

JRS、88 等聚合/直播网站可能更换主域名、备用域名、接口路径、页面结构或播放器参数。维护时应优先更新 Provider 配置或脚本，不应要求每次域名变化都修改 App、重新编译 IPA。

维护目标：

- 域名变化：优先通过签名配置更新，不改 App、不改业务脚本。
- 接口路径、请求头或参数变化：更新 Provider 的源站配置；若解析逻辑变化，再更新该 Provider 脚本。
- 单个源站故障：不影响 ESPN 数据、其他 Provider 和现有播放器。
- 更新失败：继续使用最后一次验证通过的配置（last-known-good），不得覆盖可用配置。
- 自动发现只负责提供候选项，不能把未经信任验证的网页内容或跳转地址直接变成可访问源站。

### 12.2 配置、脚本、运行状态和缓存分层

不得把域名、解析代码、健康状态全部硬编码在同一个 JS 文件中。建议拆分为四类对象：

| 对象 | 责任 | 更新方式 |
|---|---|---|
| Provider Manifest | Provider 身份、协议版本、脚本版本、最低 App 版本、权限声明 | 随 Provider 发布 |
| SourceConfig | 候选域名、接口路径、请求配置、超时和健康探针 | 独立签名配置更新 |
| ProviderRuntimeState | 当前活动域名、最近成功域名、失败计数、健康状态、最近错误 | App 本地维护 |
| ProviderCache | 赛事索引、响应缓存、解析中间结果 | 本地缓存，按 TTL/版本失效 |

建议的配置文件布局：

- `manifest.json`：Provider ID、名称、版本、协议版本、最低 App 版本、脚本入口和权限。
- `index.js`：匹配、频道提取、页面解析、播放地址解析等业务逻辑。
- `config.json`：域名候选、路径模板、请求头策略、超时、健康检查规则。
- `providers.json`：可信 Provider 注册/订阅索引；它只负责发现和分发元数据，不直接执行脚本。

Provider 脚本通过受控配置接口取得当前活动的 baseURL 和 endpoint，不应在多处散落硬编码域名。URL 拼接应集中处理，所有最终请求仍由宿主网络层校验。

### 12.3 域名候选与发现信任链

每个 Provider 可以维护多个域名候选，并明确用途和优先级：

1. **当前活动域名**：最近一次通过完整业务健康检查的域名。
2. **备用域名**：签名配置中列出的候选域名，按优先级逐个验证。
3. **可信发现入口**：维护者控制的签名配置仓库、Release 或多个独立配置分发入口。

域名发现不应依赖源站自身唯一的公告页或首页，因为主域名失效时发现入口可能同时失效。也不应无条件搜索互联网、抓取搜索结果并自动信任新域名。

发现入口返回的地址只是候选值。候选域名必须先通过签名配置验证、域名安全校验和业务健康检查，才能成为活动域名。若没有可信的新配置，应保留最后可用域名并提示检查更新，而不是猜测或自动切换到未知网站。

### 12.4 SourceConfig 建议字段

以下为逻辑字段建议，实施时可按现有 Swift Codable 模型调整：

- `providerId`、`configVersion`、`protocolVersion`
- `updatedAt`、`expiresAt`、`minimumAppVersion`
- `domains[]`：`baseURL`、`priority`、`enabled`、`purpose`、可选区域标签
- `endpoints`：赛事索引、赛事详情、频道列表、播放解析等路径或模板
- `requestProfiles`：允许的 headers、Referer 策略、Cookie 策略
- `timeouts`：连接、读取、整体操作超时
- `healthChecks`：探针类型、路径、预期状态码或响应结构断言
- `allowedRedirectHosts[]`：允许的重定向主机
- `allowedMediaHosts[]`：允许返回的媒体主机或媒体域名规则

配置应有严格 schema 校验。未知字段可以按兼容策略忽略，但关键字段缺失、Provider ID 不匹配、协议不兼容或权限超范围时必须拒绝激活。

### 12.5 配置签名、版本和原子更新

远程配置应由维护者控制的私钥签名，App 内置对应公钥。建议使用明确、可审计的签名格式，并对配置原始字节或规范化后的确定性内容进行验签。

更新流程：

1. 从可信配置入口下载候选配置。
2. 校验签名、Provider ID、schema、协议版本、最低 App 版本和权限范围。
3. 校验配置版本必须高于本地已接受版本，防止旧配置重放；检查发布时间和有效期。
4. 对候选域名执行安全校验与分层健康检查。
5. 将候选配置写入 staging，不覆盖当前活动配置。
6. 只有在必要探针通过后，才原子切换活动配置指针。
7. 保留上一份 last-known-good 配置；若切换后实际业务检查连续失败，自动回滚并记录原因。

签名只证明配置来自可信发布者且内容未被篡改，不证明域名仍可用；配置仍必须经过健康检查。配置过期时可按明确的宽限策略继续使用最后可用配置，避免短暂断网导致线路立即失效，但不得接受版本倒退或未经签名的替代配置。

JS 脚本与 SourceConfig 应独立版本管理，并记录 SHA-256。脚本更新也要执行协议、权限和兼容性校验；不能因域名变化就强制升级整个脚本。

### 12.6 DomainResolver 与网络安全边界

域名切换不能绕过脚本网络权限。建议由宿主提供统一 DomainResolver/受控网络层：

- 默认只接受 HTTPS；如确有合法源站只能使用 HTTP，必须针对该 Provider 明确审批并记录例外。
- 标准化 hostname，执行 IDNA、端口、userinfo 和 URL 格式校验。
- 拒绝 localhost、loopback、私有网段、link-local、multicast 和云 metadata 地址。
- 每次重定向都重新校验目标主机及解析 IP；不能只校验最初 URL。
- 防护 DNS rebinding，确保实际连接目标与已校验结果一致；在平台网络栈允许时使用受控解析/连接策略。
- 请求目标必须命中该 Provider 的签名 allowlist；脚本不能任意访问未授权域名。
- 媒体 URL 使用独立的媒体主机规则，不能把网页源站 allowlist 自动扩大为任意媒体地址。
- 对域名和 Provider 设置请求频率、并发数、响应体大小及总耗时上限。

### 12.7 分层健康检查与自动故障切换

不能把首页 HTTP 200 等同于线路可用。建议把健康检查分成以下层级：

1. **网络层**：DNS、TLS、连接和 HTTP 状态。
2. **业务接口层**：赛事索引或轻量业务接口能否返回预期结构。
3. **解析层**：赛事记录能否解析，关键字段是否存在。
4. **频道层**：测试场次能否提取频道列表。
5. **播放解析层**：频道能否解析出格式合法、主机受允许的播放 URL。

健康检查应尽量使用轻量 GET/业务接口；不要假定目标站支持 HEAD。对真实比赛的匹配检查应使用当前 ESPN 比赛上下文或受控测试样本，不能为了健康检查无差别抓取大量赛事。

建议切换策略：

- 先使用当前活动域名；遇到可归因于源站的连续失败后，才尝试备用域名。
- 本地离线、DNS 服务异常或用户网络超时等客户端网络故障，不应立即触发全量域名轮换。
- 对 403、404、5xx、接口结构变化、空频道、解析失败分别记录，不把所有错误都归为“域名失效”。
- 使用连续失败阈值、冷却时间、退避、熔断和恢复滞回，避免主备域名反复抖动。
- 备用域名通过必要的业务探针后才切换；切换后观察真实匹配/解析成功率。
- 旧活动域名仍保留在回滚记录中；只有新域名稳定通过检查后，才调整优先级。

### 12.8 错误分类、日志与诊断

统一错误码，便于用户反馈时快速定位问题：

- `network.offline`、`network.timeout`
- `domain.dns_failed`、`domain.tls_failed`、`domain.http_error`
- `source.layout_changed`、`source.api_changed`
- `match.no_candidate`、`match.ambiguous`
- `channel.empty`
- `resolve.failed`、`resolve.invalid_url`

每次关键操作建议记录：`providerId`、脚本版本、配置版本、活动域名、ESPN eventId、操作类型、耗时、错误码和探针结果。日志必须脱敏 Cookie、Token、签名材料及敏感查询参数，并设置本地容量上限和轮转策略。

赛事线路管理页建议显示：

- Provider 运行状态（正常、部分异常、不可用）。
- 当前脚本版本、配置版本和活动域名。
- 最近一次成功匹配、频道提取和播放解析时间。
- 分层检查入口及各层结果。
- 最近错误摘要、查看/导出脱敏诊断日志。
- 配置检查更新、手动切换（仅限已验证候选）和回滚入口。

诊断包可包含版本信息、脱敏日志、域名探针结果和脱敏响应结构，不应包含账户 Cookie、Token、私钥或个人数据。

### 12.9 解析器适配与离线回归

域名变化和网页结构变化是两类不同维护事件：

- 仅域名变化：只更新 SourceConfig。
- 路径、请求参数、Referer 或 headers 变化：优先更新 SourceConfig。
- HTML/JSON 结构、加密算法、播放器参数变化：更新对应 Provider 的 adapter/JS。
- App 与 Provider 协议变化：才考虑协议版本升级，并明确最低 App 版本。

每个 Provider 应保留脱敏的历史响应样本（赛事索引、赛事详情、频道列表、播放器页面及必要的解析结构），建立离线 fixture 测试。样本不得包含真实账户 Cookie、Token 或用户隐私。解析器更新先跑离线回归，再进行受控线上探针。

测试至少覆盖：

- 当前域名正常、当前域名失效、备用域名正常。
- 新配置签名错误、版本倒退、配置过期、字段缺失。
- 新域名网络可达但业务结构不兼容。
- 赛事索引正常但频道为空、播放解析失败。
- 本地断网时不误触发域名轮换。
- 单个 Provider 故障时其他 Provider 和 ESPN 不受影响。
- 切换失败自动保留/恢复 last-known-good 配置。

HTTP 200 或解析出 URL 不等同于视频真实播放成功；最终播放兼容性仍需在 iPhone 真机端到端验证。

### 12.10 推荐的维护闭环

维护流程统一为：

1. 监控或用户日志发现某 Provider 异常。
2. 根据错误分类判断是网络、域名、接口、页面结构、频道还是播放解析问题。
3. 若只是域名变化，发布签名 SourceConfig；若解析结构变化，发布该 Provider 的脚本版本。
4. 客户端验证签名、版本、权限和候选域名。
5. staging 健康检查通过后原子激活，失败则保留旧配置。
6. 运行 fixture 回归与线上轻量探针，观察真实匹配和解析成功率。
7. 若异常，回滚配置或脚本，并导出脱敏诊断信息。

最终原则：**域名变化不重新编译 App；解析变化只更新对应 Provider；配置更新必须可信、可验证、可回滚；一个 Provider 的故障不能拖垮 ESPN 或其他 Provider。**

## 13. 更新后的实施顺序与阶段门禁

在原第 10 节基础上，实施顺序调整为：

1. 先盘点现有赛事 Provider、PluginRuntime、网络层、Cookie/Storage 和音乐 Store 的可复用边界。
2. 明确 `LiveMatchContext`、Provider 协议及错误模型。
3. 先实现 Provider Manifest、SourceConfig、RuntimeState、ProviderCache 的数据模型和持久化边界。
4. 实现受控 DomainResolver、域名 allowlist、重定向校验和网络资源限制。
5. 实现签名配置验证、版本防回退、staging、健康检查、原子激活和 last-known-good 回滚。
6. 实现赛事独立 Store 的导入、更新、启停、删除、权限和日志管理。
7. 将 JRS、88 分别迁移为独立 Provider，并把域名/路径配置从脚本硬编码中抽离。
8. 接入 ESPN 单场上下文分发、并发匹配、频道选择和现有播放器。
9. 完成离线 fixture、协议契约、故障切换、回滚、短剧/TVBox 隔离回归。
10. 通过静态审查、构建测试和 iPhone 真机播放验证后，才进入合并评估。

每一阶段都应记录：变更文件、Commit、测试命令及结果、未覆盖项和回滚方式。未经用户明确授权，不提前合并 main、不新建分支、不触发 IPA 构建。

## 14. 当前状态声明

本文已补充 Provider 源站域名维护、签名配置、域名安全校验、分层健康检查、自动故障切换、回滚、诊断和离线回归设计。**本次更新仍然只是设计文档变更**，不代表这些维护机制或原有赛事 Store/Runtime 能力已经写入业务代码、通过测试或完成真机验证。

后续代码实施继续限定在 `feature/live-match-score-card`。未经明确授权不合并 main、不新建分支、不触发 IPA 构建。
