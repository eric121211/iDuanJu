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

## 11. 当前状态声明

本文是架构设计文档。写入文档不代表已经实施 JS Engine 抽象、赛事独立 Store、协议迁移或播放器接入。后续实施应继续在指定赛事开发分支进行，未经明确授权不合并 main、不新建分支、不触发 IPA 构建。
