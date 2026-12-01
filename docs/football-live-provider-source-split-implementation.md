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


## 2026-12-01：JRS / 88 Provider 第二轮静态审查修复方案

本节记录首版迁移后发现的边界问题及下一轮修复顺序。此阶段先完成文档化和静态核对，再按授权实施代码修改；不提前执行测试、构建或 IPA 打包。

### 一、修复目标与原则

- ESPN 仍是唯一赛事事实来源。JRS / 88 只提供赛事候选匹配、频道和播放地址，不得覆盖 ESPN 的赛程、比分、球队、联赛及比赛状态。
- 单一有效匹配维度可以形成候选，但候选不等于最终匹配成功；多候选、跨年日期冲突、同分或明显冲突必须拒绝自动匹配。
- Provider 服务健康、赛事数量和可播放线路数量是三个不同指标，不得混用。
- 空数组可以是一次成功请求的有效结果，不能仅因列表为空就认定缓存失效或源站故障。
- 旧 `com.eric.idj.footballlive` 保持兼容，直到新 Provider 完成迁移、静态审查和统一验证；不提前删除或发布到 main。

### 二、修复批次

#### 1. JRS：过滤不可播放赛事

**问题：** JRS 索引中可能存在赛事记录，但其 `steamId` 缺失或无效。若 `getMatches` 仍将其返回，`matchEvent` 可能把 ESPN 比赛匹配到该记录，随后 `getChannels` 只能返回空线路。

**处理方案：**
- 在 JRS 赛事索引归一化阶段校验 `steamId`，仅将具有有效 `steamId` 的记录作为可匹配赛事输出。
- 对被过滤记录保留可诊断的计数或原因信息，不将无效记录伪装成可播放候选。
- `getChannels` 仍需对赛事详情请求、频道解析和空频道结果做独立错误处理；不得假设 `getMatches` 返回即代表线路一定可用。

**验收条件：**
- `steamId` 缺失、空白或格式无效的赛事不会进入匹配候选。
- 有效赛事仍能按原流程发现频道并解析播放地址。
- 无效记录不会导致整个 Provider 索引请求失败。

#### 2. JRS：处理源日期缺少年份的跨年歧义

**问题：** JRS 源日期只提供月、日时，不同年份的同月同日可能得到相同日期匹配分数，导致跨年比赛被错误认定。

**处理方案：**
- 明确标记 JRS 日期为“源端无年份”的日期值，不将本地补出的年份当作源端事实。
- 对日期匹配降低可信度；日期只能参与候选评分，不能单独消除跨年歧义。
- 结合 ESPN 的完整开赛日期、时间和球队名称进行候选比较。
- 若存在跨年可能、重复候选或无法证明唯一性，拒绝自动匹配并返回可诊断的歧义原因；不得猜测年份。
- 保留“单一有效维度可形成候选”的总体规则，但最终自动接受仍须满足唯一性/明显领先条件。

**验收条件：**
- 相同月日但不同年份的比赛不会仅凭月日命中而被自动选中。
- 无法区分的候选返回未匹配/歧义，不错误绑定直播线路。
- 有充分球队与时间证据的唯一候选仍可正常匹配。

#### 3. JRS + 88：统一空列表缓存语义

**问题：** 两个 Provider 的索引缓存命中条件依赖缓存数组非空。源站请求成功但返回空列表时，缓存无法命中，重复请求同一索引。

**处理方案：**
- 将“缓存是否存在/是否有效”与“缓存数据数组是否为空”分离。
- 以独立有效标记、缓存对象是否存在或等效方式表示成功缓存；空数组也视为有效缓存值。
- 只有请求失败、缓存过期或明确要求强制刷新时才重新请求。
- 成功空结果与请求失败必须保留不同状态；失败结果不得覆盖最近一次有效缓存。
- JRS 与 88 使用一致的缓存语义，避免两个 Provider 的行为不一致。

**验收条件：**
- 首次成功返回空数组后，在缓存有效期内重复调用不会重复请求源站。
- 缓存过期或主动刷新后会重新请求。
- 网络失败不会被记录成“成功的空列表”，也不会破坏已有有效缓存。

#### 4. JRS + 88：统一 Provider 健康状态和数量指标

**问题：** `available` 若直接由“可播放赛事数量是否大于零”决定，会把在线但暂无赛事、暂无线路的 Provider 错误显示为服务不可用。88 的 `getMatches` 仅返回赛事候选，线路发现实际发生在 `getChannels`，不能仅凭候选赛事数推断可播放数量。

**处理方案：**
- `available` 表示 Provider 当前服务/索引请求是否成功可用，而不是是否存在可播放比赛。
- 状态与诊断日志分开表达以下信息：
  - 请求健康状态：请求成功、请求失败或超时。
  - 赛事总数：当前成功获取并解析的赛事记录数。
  - 可播放赛事数：仅统计已确认具备必要播放标识的赛事；JRS 可根据有效 `steamId` 统计。
  - 线路状态：在实际执行 `getChannels` 后记录频道数量或空线路结果。
- 88 的候选赛事数与实际有线路赛事数必须区分；后者不能在未调用 `getChannels` 时提前推断。
- 成功返回零条赛事应表示“Provider 在线，暂无赛事”；有赛事但尚无可用线路应表示“Provider 在线，暂无可用线路/线路待检查”；只有请求失败等健康检查失败才表示 Provider 不可用。
- 状态字段应保持与 App 管理页现有展示兼容；如需增加字段，先检查 Swift 侧解码是否允许新增可选字段。

**验收条件：**
- 请求成功且赛事列表为空时，Provider 仍显示在线/可用，并显示零赛事。
- 请求成功且有赛事但尚未发现线路时，不误报 Provider 离线。
- 请求失败、超时与成功空结果能在状态和日志中明确区分。
- 88 不把 `getMatches` 的候选数量冒充为已确认可播放赛事数量。

### 三、实施顺序

1. 先核对 JRS / 88 当前缓存对象、过期时间和状态返回结构，确认实际字段及调用路径。
2. 修复 JRS `steamId` 过滤，确保匹配候选只包含可进入线路发现流程的赛事。
3. 修复 JRS 无年份日期评分与跨年歧义保护。
4. 统一 JRS / 88 空数组缓存有效性与失败回退语义。
5. 统一两 Provider 的健康状态、赛事计数、可播放计数及线路诊断语义，并核对 App 侧状态解码和 UI 展示。
6. 对两个 Provider 做完整静态复审：索引解析、候选匹配、频道解析、URL 编码、媒体域名权限、失败回退、缓存与日志。
7. 静态审查全部通过后，再按既定要求统一执行测试和构建；真实设备播放验证另行记录。

### 四、范围与暂缓事项

- 站源代码目标分支：`ericto888/iduanju-sources` 的 `feature/split-football-live-providers`。
- App 适配目标分支：`ericto888/iDuanJu` 的 `feature/live-source-manager`。
- 本方案记录不代表已修改站源仓库代码，也不代表已完成上述修复。
- 不合并 main，不切换生产索引，不删除旧足球直播插件。
- 在用户明确授权相应仓库的代码修改/提交前，不对站源仓库执行写入或提交。
- 本批修复完成前，不运行 XCTest、UI 测试、iOS build 或 IPA 打包。

### 五、当前状态

- [x] 第二轮静态审查问题已整理并形成修复方案。
- [x] 修复顺序、验收条件和发布边界已记录。
- [ ] JRS 无效 `steamId` 过滤尚待实施。
- [ ] JRS 跨年日期歧义保护尚待实施。
- [ ] JRS / 88 空列表缓存语义统一尚待实施。
- [ ] JRS / 88 健康状态与赛事/线路数量语义统一尚待实施。
- [ ] 修复后完整静态复审尚未完成。
- [ ] 测试、构建、IPA 与真实设备验证均未执行。
