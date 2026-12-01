# JRS / 88 独立 Provider 首版迁移记录

## 代码位置

站源仓库：`ericto888/iduanju-sources`

开发分支：`feature/split-football-live-providers`

| Provider | ID | 文件 |
|---|---|---|
| JRS | `com.eric.idj.live.jrs` | `sources/com.eric.idj.live.jrs/main.js`、`manifest.json` |
| 88 看球 | `com.eric.idj.live.88kanqiu` | `sources/com.eric.idj.live.88kanqiu/main.js`、`manifest.json` |

## 已迁移能力

### JRS

- 从旧插件迁移 JRS 独立索引 URL 和 `document.write` 赛程解析。
- 只筛选足球赛事，并输出源赛事 ID、联赛、时间、主客队和 steamId。
- 独立匹配 ESPN 传入的比赛上下文；源端不提供也不覆盖比分事实。
- 从 sportsteam 赛事页提取 wen / pao / mgxl / wlive 频道。
- 迁移播放器页 encodedStr、XXTEA 解密和 HLS 地址提取。
- 对最终播放地址要求 HTTPS、HLS 格式和 manifest media 域名白名单。

### 88 看球

- 迁移 88 首页和联赛页赛事卡片解析。
- 迁移 `/live/{id}/source` 与 `/live/{id}/play` 双入口线路发现、合并去重和独立失败处理。
- 迁移 88player 包装地址和 sportsteam 播放页解析。
- ESPN 只作为匹配输入；不迁移旧插件的 ESPN 联赛目录、比分 API、比分合并和原生赛事事实逻辑。
- 最终播放地址要求 HTTPS、HLS 格式和 media 域名白名单。

## 协议

两者均提供：

- `getStatus`
- `getMatches`
- `matchEvent`
- `getChannels`
- `resolve`

匹配规则允许单个有效维度形成候选，但会根据候选分数和候选间隔拒绝弱匹配、同分或明显冲突，不因单一日期命中就直接选择比赛。

## 权限边界

- JRS HTTP 权限仅声明 JRS 索引及 sportsteam 播放页主机。
- 88 HTTP 权限仅声明 88 看球站点及旧解析器确实访问的 sportsteam 播放页主机。
- 两者 media 权限分别声明旧源已登记的 HLS CDN 域名；不复制旧 manifest 的全部 HTTP 权限。
- 未增加任意 iframe 执行、任意脚本执行或未授权媒体代理能力。

## 当前限制与后续静态审查

这是首版代码迁移，不等于已验证可用。后续必须重点检查：

1. JRS 中文/英文球队别名覆盖是否足以匹配当前 ESPN 队名；必要时从旧名称归一化表迁移明确别名，不能引入模糊错配。
2. JRS 索引日期格式跨年处理、steamId 缺失处理及各播放器域实际可达性。
3. 88 首页及联赛页当前 DOM 是否仍符合旧解析器；首页未识别时应有可诊断日志。
4. 88 双入口单路失败时另一入口是否仍能返回线路；频道顺序与刷新后索引一致性。
5. 两个 Provider 解出的 HLS host 是否均落在各自 manifest media 权限中。
6. Swift 适配器的 episode ID / line ID 拆分是否与两个 JS 的 channel ID 结构一致。

## 未执行事项

- 未运行 XCTest / UI tests。
- 未运行 iOS build / IPA 构建。
- 未进行真实设备播放验证。
- 未发布到站源仓库 main。
- 未删除旧 `com.eric.idj.footballlive`。
- 未合并 App 的 `feature/live-source-manager` 到 main。

所有测试仍按既定要求，待全部迁移与静态审查完成后一次性执行。

## App 侧协议适配补充

静态检查发现 QuickJS `PluginInstance` 最初只把普通站源函数写入导出能力集合，导致即使 JS 定义了五个 live 函数，manifest 能力预检也可能判定缺失。已在 `STV/Plugins/PluginRuntime.swift` 将 `getMatches`、`matchEvent`、`getChannels`、`resolve`、`getStatus` 纳入导出识别。该修正已提交到 App 开发分支；尚未运行测试。

## 本轮补充修正

- 两个匹配器现在允许单一有效维度形成候选；只有候选唯一或明显领先时才接受，弱候选/并列候选拒绝，避免把“候选初筛”误当作“自动认定”。
- 88 频道 ID 保留原始线路 URL 指纹；resolve 不再仅依赖频道数组序号，避免线路刷新后顺序变化导致错播。
- QuickJS 导出能力登记已同步补齐五个协议函数；manifest 的 requiredCapabilities 预检才可识别新 Provider 的函数。

- 两个 Provider 已补入旧源中独立的球队标准化与别名映射表（包括五大联赛、国家队、中超及日职常见别名），避免 ESPN 英文队名与直播源中文队名无法相互识别；不迁移旧源的比分/赛程 API。

- 已在站源开发分支的 `index.json` 登记两个 live Provider，旧 `com.eric.idj.footballlive` 条目仍保留；索引和 manifest 的 raw URL 均暂指向隔离开发分支，尚未发布到 main。

- 两个 JS Provider 已避免使用 QuickJS 宿主未提供的全局 `URL` 构造器；媒体 HTTPS / 主机 / HLS 白名单检查改为纯字符串与正则校验，符合当前 `PluginPrelude` 暴露的宿主 API 边界。

## 赛事 Provider 专用索引导入

- JRS 与 88 不再登记在普通站源商店的 `index.json`，普通目录移除 `live` 分类以及旧足球直播入口，旧插件文件和已安装兼容逻辑仍保留。
- 新增独立 `football-live-index.json`，仅登记 `type=live` 的 JRS、88 Provider；该文件只服务于赛事线路管理，不会进入普通站源商店。
- App「我的 → 赛事设置 → 直播线路管理」使用专用索引 URL 导入；首次默认指向当前隔离开发分支的 `football-live-index.json`，也允许用户更换索引地址。
- 刷新索引时验证 schema、Provider 类型、manifest ID 和五项协议能力，并读取每个 manifest 的实际版本；发现高于已安装版本时标记可更新。
- 安装和更新继续走 PluginInstaller、完整性校验、域名权限差异确认及 PluginConsentSheet；更新后保留原有赛事关联，不重新安装成普通站源。
- 当前专用索引及 manifest URL 暂指向 `feature/split-football-live-providers` 开发分支；尚未发布 main。

### JSON 索引导入实现补充

- 赛事线路管理现已改为专用 JSON 索引导入，不再在界面提供单个 manifest URL 或本地 JS/插件包直接安装入口。
- 默认索引地址为当前隔离开发分支 `https://raw.githubusercontent.com/ericto888/iduanju-sources/feature/split-football-live-providers/football-live-index.json`，用户可更换并持久化自定义索引 URL。
- 刷新时对索引和各 manifest 增加缓存规避参数，验证重复 ID、live 类型、manifest ID 及五项协议能力；单个 Provider manifest 失败不会阻断其他有效 Provider。
- 安装、更新均从索引中的 manifest URL 下载；更新比较 manifest 实际 SemVer，保留已有关联，继续经过原有权限确认和完整性/签名验证。单个 Provider 行不再提供绕过索引的独立 manifest 更新入口。
- 本轮仅完成代码与静态结构检查；仍未运行测试或构建。
