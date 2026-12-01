# 赛事直播线路管理改造进度

## 开发基线

- 仓库：`ericto888/iDuanJu`
- 专用分支：`feature/live-source-manager`
- 基准分支：`feature/live-match-score-card`
- 不合并 main；不改动基准分支。
- 测试策略：所有代码阶段完成后，统一执行完整测试与构建回归。

## 阶段一：独立配置模型与 Provider 准入

状态：代码已提交；待最终统一测试。

### 已实现

- 新增 `FootballLiveSourceManager`，用独立 UserDefaults key 保存赛事模块开关和 Provider 关联。
- 配置使用 schema 版本号；启动读取时规范化排序、去重，遇到未知 schema 安全回退到默认配置。
- Provider 关联保存独立启停和顺序，不修改 PluginStore 的全局 enabled 状态。
- 移除关联只修改赛事配置，不删除插件目录、不清除凭证、不调用 PluginStore.uninstall。
- Provider 准入要求 `type=video`、`detail`、`play`，并显式声明 `footballLiveProvider` capability。
- 对已安装的旧足球直播插件 ID 保留窄范围兼容例外，且仍要求满足原 detail/play 契约。
- 提供旧固定 Provider 幂等迁移入口；提供卸载/不兼容更新后的关联清理入口。
- 新增单元测试覆盖能力筛选、关联开关隔离、模块开关、排序持久化、旧插件迁移和关联清理。

### 文件

- `STV/FootballLive/Store/FootballLiveSourceManager.swift`
- `STVTests/FootballLiveSourceManagerTests.swift`

### 本阶段边界

- 现有赛事详情页仍使用旧桥接，尚未切换到多 Provider Hub。
- 管理 UI、文件/URL 导入、JRS/88 源拆分尚未实施。
- 未执行测试或构建；按要求留待全部开发完成后统一执行。

## 阶段二：Provider Hub 与播放线路聚合

实施要求：

1. Hub 只读取赛事独立关联配置，并校验 PluginStore 安装状态、全局 enabled 状态和 manifest 准入能力。
2. 每个 Provider 独立执行，单个 Provider 超时、异常、空线路不阻断其他 Provider。
3. 结果必须保留 Provider 与其 `HGSeries` / `HGSeriesDetail` 的绑定，不能只合并线路数组后丢失解析归属；点击线路时必须使用对应 Provider 的 series/detail。
4. 缓存键包含 ESPN match ID、Provider ID、插件版本、规范化比赛上下文和配置版本。
5. 请求取消和 generation token 覆盖页面离开、配置变化、插件启停/卸载/更新和模块关闭。
6. 保持 ESPN 为唯一赛事事实来源；Provider 仅提供线路和播放解析。
7. 不改普通视频、短剧、TVBox、小说、漫画和播放器核心。

## 阶段三：赛事线路管理 UI 与安装入口

- 入口：我的 → 赛事设置 → 直播线路管理。
- 已安装兼容插件列表、关联、启停、排序、移除。
- 文件或 HTTPS manifest/JSON URL 导入必须走现有 PluginStore 安装校验、完整性检查和域名权限授权；安装与赛事关联是两个明确步骤。
- 赛事内移除不得卸载插件；更新入口复用 PluginStore 受控更新流程。
- 提供 Provider 状态和按线路源区分的诊断日志。

## 阶段四：真实源迁移与统一回归

- 先取得旧足球直播插件真实 manifest/JS，再识别 JRS、88 的真实代码与权限声明。
- 完成多源匹配与解析迁移后，执行 XCTest、UI 测试、iOS 构建和赛事/普通视频播放器回归。
- 未实际运行的测试不得标记通过。
