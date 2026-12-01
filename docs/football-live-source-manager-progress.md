# 赛事直播线路管理改造进度

## 开发基线

- 仓库：`ericto888/iDuanJu`
- 专用分支：`feature/live-source-manager`
- 基准分支：`feature/live-match-score-card`
- 不合并 main；不改动基准分支。
- 测试策略：全部开发阶段完成后统一执行完整测试与构建回归。

## 阶段一：独立配置模型与 Provider 准入

状态：已提交，待最终统一测试。

- 独立 UserDefaults 配置、schema 版本、模块开关、Provider 关联、独立启停和排序。
- 关联移除不卸载插件；赛事内启停不改变 PluginStore 全局状态。
- 新 Provider 要求 `type=video`、`detail`、`play` 和 `footballLiveProvider` capability。
- 旧固定足球直播插件 ID 有窄范围兼容迁移。
- 插件卸载或 manifest 升级后不再满足能力要求时，清理失效关联。
- 新增配置管理器单元测试文件，未执行。

## 阶段二：Provider-scoped Bridge、Hub 与详情页聚合

状态：核心代码已提交，待最终统一测试。

### 已实现

1. `FootballLivePluginBridge` 支持显式传入 pluginID；每个 Provider 都用自己的插件身份构造 `HGSeries`，后续仍由现有 `JSVideoProvider.detail/resolve` 处理。
2. 新增 `FootballLiveProviderHub`：从赛事关联配置按顺序读取 Provider，检查安装、全局启用状态和 manifest 能力；单个 Provider 抛错会记录在本轮结果中并继续下一个 Provider。
3. 缓存从单一 match ID 扩展为比赛 ID、Provider ID、插件版本、开赛时间、球队、比分和赛事状态的组合键。
4. 请求失效按比赛 ID 前缀清理该场赛事的所有 Provider 请求 token。
5. 详情页按 Provider 分组展示线路；点击线路时将对应 Provider 的 `HGSeries` 和 `HGSeriesDetail` 传入原有 Catalog/Route 播放流程，避免线路聚合后丢失解析归属。
6. 仍以 ESPN 为唯一赛事事实来源；Provider 不覆盖比分、赛程、球队和联赛信息。
7. 沿用原有开赛前 2 小时自动加载策略、手动加载入口和完场后 1 小时线路请求窗口。

### 相关文件

- `STV/FootballLive/Network/FootballLivePluginBridge.swift`
- `STV/FootballLive/Views/FootballLiveViews.swift`

### 当前限制 / 下一步修正

- Hub 目前按用户顺序串行调度，单源错误隔离已具备；后续需要评估并补充每个 Provider 的明确请求时限与并发调度，避免慢源拖延后续线路。
- 赛事设置管理 UI 尚未完成，因此目前只有旧 Provider 自动迁移入口，尚无完整的手动添加/移除/排序入口。
- 真实 JRS、88 源代码仍需用户提供或从安装包/订阅中取得，不能假设它们已迁移。
- Provider 请求日志和按源诊断面板尚未完成。

## 阶段三：赛事线路管理 UI 与安装入口

- 入口：我的 → 赛事设置 → 直播线路管理。
- 已安装兼容插件列表、关联、启停、排序、移除。
- 文件或 HTTPS manifest/JSON URL 导入必须走现有 PluginStore 安装校验、完整性检查和域名权限授权；安装与赛事关联是两个明确步骤。
- 赛事内移除不得卸载插件；更新入口复用 PluginStore 受控更新流程。
- 提供 Provider 状态和按线路源区分的诊断日志。

## 阶段四：真实源迁移与统一回归

- 获取旧足球直播插件真实 manifest/JS，识别 JRS、88 的真实实现和权限声明。
- 完成多源匹配与解析迁移后，执行 XCTest、UI 测试、iOS 构建和赛事/普通视频播放器回归。
- 未实际运行的测试不得标记通过。
