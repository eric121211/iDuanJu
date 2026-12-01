# 赛事直播 Provider JS 协议 v1

## 目标与边界

赛事直播源使用独立的 `PluginType.live`，不作为普通视频/短剧插件加入站源分类，不实现普通站源的 `home/category/search/detail/play` 契约。

运行时复用 App 已有的 QuickJS 隔离、独立插件线程、域名权限、Cookie/Storage 隔离、签名与完整性校验；赛事业务只通过本协议的五个入口调用。旧版固定插件 `com.eric.idj.footballlive` 暂时保留 `type=video + detail/play` 兼容适配，不作为新插件开发模板。

## Manifest

新 Provider 使用 `type: "live"`，并声明全部五项能力：

- `getMatches`
- `matchEvent`
- `getChannels`
- `resolve`
- `getStatus`

新 Provider 不应声明为 `type=video`，也不应加入普通视频分类。

## 函数协议

所有函数均为 async 函数，入参是一个对象。调用时会传入 `protocol: 1`。

### 1. getMatches(args)

输入：`date`（yyyy-MM-dd）、`league`（ESPN 联赛名称）、`status`（scheduled/live/finished）。

输出可以是数组，也可以是 `{ "matches": [...] }` 或 `{ "items": [...] }`。每个赛事对象至少应有来源赛事 ID，并建议包含主客队、开赛时间、联赛和状态。

### 2. matchEvent(args)

输入：`espnMatch`（ESPN 主客队、比分、比赛状态、联赛、日期和开赛时间）以及 `matches`（getMatches 返回的来源赛事数组）。

输出示例：`{ "matched": true, "eventId": "provider-event-123" }`。至少使用日期、开赛时间、主客队名称这三个维度进行比对；其中任一维度得到有效匹配即可作为候选，但若存在多个候选或冲突信息，应继续消歧，无法唯一确认时返回 `{ "matched": false }`。不要为了返回线路而强行匹配其他比赛。

### 3. getChannels(args)

输入：`eventId`、`espnMatch`。输出示例：

```json
{
  "title": "Home vs Away",
  "description": "",
  "lines": [
    {
      "id": "line-1",
      "name": "线路一",
      "channels": [
        { "id": "channel-1", "name": "高清直播" }
      ]
    }
  ]
}
```

兼容字段：`episodes` 可作为 `channels` 的别名。没有有效频道的线路会被丢弃。

### 4. resolve(args)

输入：`eventId`、`lineId`、`channelId`、`espnMatch`。输出沿用现有安全播放流结构：

```json
{
  "streams": [
    { "name": "1080P", "url": "https://media.example-cdn.com/live.m3u8", "format": "hls", "headers": {} }
  ],
  "expiresAt": 1800000000
}
```

流地址仍须通过 manifest 的 media/http 域名白名单、HTTPS、443 端口和内网 DNS 检查。Provider 返回的地址不会绕过现有播放器安全校验。

### 5. getStatus(args)

输入：`{ "protocol": 1 }`。输出建议：`{ "status": "online", "available": true, "message": "线路服务正常" }`。`available=false` 或 `ok=false` 表示当前 Provider 不可用，本轮跳过其匹配请求。

## 执行顺序与错误隔离

1. 调用 getStatus。
2. 调用 getMatches 获取来源赛事。
3. 调用 matchEvent 将 ESPN 比赛映射到来源 eventId。
4. 调用 getChannels 获取多线路频道。
5. 用户点击具体频道后调用 resolve。
6. 每个 Provider 独立缓存、独立日志；单个 Provider 错误不应阻断其他 Provider。
7. ESPN 仍是唯一赛程、比分、球队和联赛事实来源；直播 Provider 只能返回匹配、频道和播放信息。

## 旧版兼容

仅 `com.eric.idj.footballlive` 可继续以 `type=video`、`detail/play` 方式运行。新安装和新迁移的 JRS、88 等 Provider 应按本协议实现 `type=live`。
