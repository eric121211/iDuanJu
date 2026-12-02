# JRS / 88 旧足球直播插件拆分审查

## 审查对象

- 仓库：`ericto888/iduanju-sources`
- 目录：`sources/com.eric.idj.footballlive`
- manifest：`manifest.json`，当前版本 `0.7.28`
- 入口：`main.js`，约 2,720 行 / 133.8 KB
- 当前插件类型：`video`
- 当前普通插件能力：`search`、`detail`、`play`
- 当前设置：自动（JRS 优先，88 回退）/ 仅 JRS / 仅 88

## 已确认的真实源边界

### JRS Provider

真实来源和播放链路：

1. 赛程索引：`https://im-imgs-bucket.oss-accelerate.aliyuncs.com/index.js`
2. 从索引中的 `document.write(...)` 还原赛事列表，筛选足球（sportId=1）。
3. 读取比赛 ID、联赛、日期/时间、主客队和 `getPlayUrl(...)` 提供的 steamId。
4. 根据 ESPN 传入的比赛上下文匹配 JRS 赛事；JRS 自身不提供比分事实。
5. 赛事线路页：`/play/steam{steamId}.html`，从 `data-play` 提取 wen/pao/mgxl/wlive 频道。
6. 用户选择频道后读取播放器页面的 `encodedStr`，使用现有 XXTEA 解密并提取 HLS 地址。

应迁移到 JRS 独立 Provider 的函数/逻辑：
- `jrsDecodeWrites`
- `jrsParseIndex`
- `jrsIndex`
- `jrsKickoffSlot`
- `jrsFindMatch`（需按协议 v1 的“任一有效维度可形成候选、歧义拒绝”规则调整）
- `jrsChannelLines` / `jrsDetailLines`
- `playerPageInfo`、`resolveSportsTeam`
- XXTEA 解密和受控 HLS 提取逻辑

JRS 的 ESPN 映射只消费 App 传入的 ESPN 数据，不迁移旧插件里的比分、赛程和联赛目录代码。

### 88 Provider

真实来源和播放链路：

1. 赛事列表/联赛页来源：`https://www.88kanqiu.cx`
2. 从首页发现足球联赛路径，读取首页及联赛页赛事卡片。
3. 解析 88 比赛 ID、联赛、日期、开赛时间、主客队、比分和状态；这些字段只作为匹配线索，不覆盖 ESPN。
4. 将 ESPN 比赛与 88 赛事索引匹配，取回 88 自身比赛 ID。
5. 线路发现同时读取：
   - `/live/{id}/source`
   - `/live/{id}/play`
   两路独立请求、合并去重，单路失败不阻断另一路。
6. 频道选择后按原线路 ID 重新读取线路，并解析 88player 包装地址或 sportsteam 播放页；播放页解密后只接受已授权媒体域名上的 HLS。

应迁移到 88 独立 Provider 的逻辑：
- 88 页面赛事列表解析（`targetListRows`、`parseMatches` 等 HTML helper）
- 联赛路径发现与赛事索引构建
- `find88SourceMatch`（保留多维度评分、冲突扣分和歧义拒绝）
- `sourceLinks`、`parseSourceList`、`parsePlayPageLinks`
- 线路指纹与频道标识
- 88player 包装地址解析
- 必要的 sportsteam 页面解析/解密辅助函数

## 不应拆进两个 Provider 的旧逻辑

- ESPN 比分 API、联赛目录、赛程加载、球队中文映射和赛事事实模型。
- 旧插件首页、分类、搜索、卡片、详情展示 UI。
- “JRS 优先 / 88 回退”的单源设置。新架构应由 App 对两个 Provider 独立启停、排序和聚合，不再由源内设置控制另一个 Provider。
- 旧版 `type=video` 的普通站源 `home/category/search/detail/play` 入口。

## 新 Provider 标识与权限建议

- JRS：`com.eric.idj.live.jrs`，`type=live`。
- 88：`com.eric.idj.live.88kanqiu`，`type=live`。
- 两个 manifest 分别声明各自真实访问域名，禁止把旧 manifest 的全部 HTTP/media 域名复制给两个 Provider。
- 两者均实现协议 v1：`getMatches`、`matchEvent`、`getChannels`、`resolve`、`getStatus`。
- ESPN 是唯一赛事事实来源；Provider 只返回自己的 eventId、线路、频道和流地址。

## 尚需完成

- 把上述逻辑从旧入口中真正拆成两个独立 JS 文件和 manifest。
- 对照新 App 的 QuickJS Host 能力核对网络请求、缓存、解密、日志与错误结构。
- 核对旧播放器流域名与两个新 manifest 的最小权限清单。
- 旧插件暂时保留兼容，不在迁移尚未完成时删除或覆盖。
- 两个 Provider 完成后再执行用户要求的统一测试；当前不运行测试、不触发 IPA 构建。
