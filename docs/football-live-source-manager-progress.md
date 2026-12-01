# 赛事直播线路管理改造进度

## 开发基线

- 仓库：`ericto888/iDuanJu`
- 专用分支：`feature/live-source-manager`
- 基准分支：`feature/live-match-score-card`
- 不合并 main；不改动基准分支。
- 测试策略：全部开发阶段完成后统一执行完整测试与构建回归。

## 阶段一：独立配置模型与 Provider 准入

状态：代码已提交，待最终统一测试。

- 独立 UserDefaults 配置、schema 版本、模块开关、Provider 关联、独立启停和排序。
- 关联移除不卸载插件；赛事内启停不改变 PluginStore 全局状态。
- 新 Provider 要求 `type=video`、`detail`、`play` 和 `footballLiveProvider` capability。
- 旧固定足球直播插件 ID 有窄范围兼容迁移。
- 插件卸载或 manifest 升级后不再满足能力要求时，清理失效关联。
- 配置、迁移、启停、排序、能力筛选、请求策略和缓存隔离的测试已编写，未执行。

## 阶段二：Provider-scoped Bridge、Hub 与详情页聚合

状态：核心代码已提交，待最终统一测试。

- Bridge 支持显式传入 pluginID；每个 Provider 使用自己的插件身份构造 `HGSeries`，由现有 `JSVideoProvider.detail/resolve` 执行。
- `FootballLiveProviderHub` 按赛事关联顺序读取 Provider，检查安装、全局启用状态和 manifest 能力；单源异常不会终止后续源。
- 缓存键包含比赛 ID、Provider ID、插件版本、开赛时间、球队、比分和比赛状态。
- 详情页按 Provider 分组展示线路；点击线路时保留其对应的 `series` 和 `detail`，继续走原有 Catalog/Route 播放流程。
- ESPN 仍是唯一赛事事实来源；沿用开赛前 2 小时自动加载、手动加载和完场后 1 小时请求窗口。
- Provider 请求开始、成功、空线路和异常已写入对应插件的诊断日志。
- 当前调度为按排序串行执行；PluginRuntime 本身有脚本执行限制和网络请求限制。并发调度尚未实施，需在统一回归前评估慢源对总等待时间的影响。

## 阶段三：赛事线路管理 UI 与安装入口

状态：已提交，待最终统一测试。

### 入口与功能

- 「我的 → 赛事设置 → 直播线路管理」。
- 模块总开关：关闭后隐藏赛事 Tab，并停止 Hub 请求；不删除配置、缓存或插件。
- 已关联 Provider：赛事内独立启停、上移/下移排序、移除关联、查看和清空插件诊断日志。
- 已安装且满足准入能力的插件可直接关联。
- HTTPS manifest / .idjplugin URL 通过现有 `PluginInstaller.prepare` 安装预检。
- 文件支持 .idjplugin / JSON 插件包；也支持同时选择 JS 文件和对应 manifest.json。
- 安装使用现有 `PluginConsentSheet`，由用户确认后调用 `PluginStore.commit`；安装完成后才建立赛事关联。
- URL 下载仍强制 HTTPS 公网域名、443 端口、禁止内网解析，并使用原有完整性、签名和权限校验。
- 移除赛事关联不会调用 PluginStore.uninstall；赛事启停不会调用 PluginStore.setEnabled。

### 相关文件

- `STV/FootballLive/Views/FootballLiveSourceManagerView.swift`
- `STV/Views/SharedViews.swift`
- `STV/Views/ProfileView.swift`
- `STV/Views/RootTabView.swift`

## 阶段四：真实源迁移与统一回归

仍待完成：

1. 获取旧足球直播插件真实 manifest/JS，核对其赛事匹配逻辑、域名权限和线路解析方式。
2. 获取 JRS、88 的真实源代码或受控安装包，分别声明 `footballLiveProvider` 能力并验证 ESPN 匹配。
3. 补齐 provider 导入、启停、移除、排序、缓存隔离、单源失败隔离、日志与播放器归属测试。
4. 最后一次性执行 XCTest、UI 测试、iOS 构建和赛事/普通短剧/TVBox 播放器回归。
5. 未实际运行的测试不得标记通过。

## 尚未声称完成的事项

- JRS / 88 尚未迁移，仓库中未发现它们的独立源代码。
- 尚未运行任何本轮新增测试或构建。
- 尚未合并基准分支或 main，也未触发 IPA 发布构建。
