# 赛事模块全量测试报告

> 分支：`feature/live-match-score-card`  
> 报告日期：2026-12-02  
> 当前状态：静态盘点完成；自动化测试/构建/真机测试尚未执行。

## 1. 执行摘要

已对当前分支的赛事模块入口、ESPN 数据服务、插件桥接、Store、调度器、缓存、已有 XCTest/UI 测试和全量测试工作流进行静态盘点。

**当前结论：不能判定赛事模块测试通过。** 本次只完成源码与测试资产审查，没有执行 XcodeGen、xcodebuild、XCTest、模拟器或 iPhone 真机测试；没有启动 IPA/package workflow。

## 2. 本轮核对范围

### 赛事生产代码

- `STV/FootballLive/FootballLiveModule.swift`
- `STV/FootballLive/Network/ESPNFootballService.swift`
- `STV/FootballLive/Network/ESPNFootballProvider.swift`
- `STV/FootballLive/Network/ESPNFootballDetailService.swift`
- `STV/FootballLive/Network/FootballLivePluginBridge.swift`
- `STV/FootballLive/Store/FootballLiveStore.swift`
- `STV/FootballLive/Scheduler/FootballLiveScheduler.swift`
- `STV/FootballLive/Cache/FootballLiveCache.swift`
- `STV/FootballLive/Views/FootballLiveViews.swift`
- `STV/FootballLive/Views/FootballLiveFullscreenPlayer.swift`
- `STV/FootballLive/Views/FootballOrientationController.swift`
- `STV/Playback/PlaybackCoordinator.swift`

### 已有测试

- `STVTests/FootballLiveMapperTests.swift`
- `STVTests/FootballLivePluginBridgeTests.swift`
- `STVTests/FootballLiveStoreTests.swift`
- `STVUITests/FootballLiveUITests.swift`

### 工作流

- `.github/workflows/feature-baseline-xctest.yml`：`workflow_dispatch` 手动触发，macOS 15 + XcodeGen，执行 STV scheme 下全部 STVTests 与 STVUITests。
- `.github/workflows/player-validation.yml`：当前只在 `codex/player-pip-recovery` 分支 push 或手动触发；不是当前赛事分支的自动验证入口。

## 3. 已确认的测试覆盖

| 领域 | 已有覆盖（静态查看测试源码） | 当前判断 |
|---|---|---|
| ESPN 映射 | 比分/状态/球队/事件/统计/场地、缺失字段、未知状态 | 有基础覆盖 |
| 时间 | ISO8601、偏移、跨日、设备时区、英国夏令时 | 有基础覆盖 |
| 联赛服务 | 多联赛稳定顺序、去重、部分失败、全部失败 | 有基础覆盖 |
| 详情数据 | summary、阵容、阵型、替补、统计、事件 | 有基础覆盖 |
| Store/Cache | 缓存隔离、过期、淘汰、revision、防旧结果覆盖 | 有基础覆盖 |
| Scheduler | 状态刷新间隔、详情刷新策略、空/未知数据轮询 | 有基础覆盖 |
| 插件桥接 | 兼容性、赛事请求策略、Provider 版本/上下文缓存键 | 有基础覆盖 |
| UI | 赛事 Tab、首页 fixture、吸顶/滚动、详情导航/比分头 | 有基础覆盖 |
| 真实 Provider 网络 | 429/Retry-After、备用 Host、超时、真实取消时序 | 尚未确认有完整自动化覆盖 |
| 线路管理 UI | 多 Provider 添加/启停/排序/移除/升级/日志 | 当前测试文件未覆盖 |
| 播放/方向/PiP | 赛事播放器与 AVKit 生命周期真机行为 | 当前赛事测试文件未覆盖 |
| 非赛事回归 | 短剧/TVBox/普通 PiP 完整回归 | 需全量 XCTest + 真机确认 |

说明：表格中的“有基础覆盖”只代表源码中存在对应测试用例，不代表测试已运行或通过。

## 4. 静态审查发现

### F-01：赛事线路仍是固定插件桥接

`FootballLivePluginBridge` 当前使用固定插件 ID `com.eric.idj.footballlive`。现有桥接的多条播放 line 不能等同于多个独立 Provider。此前的 `docs/football-live-source-manager-audit.md` 也指出当前实现仍是单 Provider 模式。

影响：如果验收目标包含“多个独立线路源导入、启停、排序、移除、升级、日志”，当前不能把这一项标记为已实现/已通过。应作为功能缺口单列，不能通过测试文档掩盖。

### F-02：网络边界测试仍需补齐

现有服务实现含并发上限、单联赛失败重试、失败隔离等逻辑；现有测试覆盖部分失败场景。但还需确认真实 URLSession 路径的 HTTP 429 Retry-After、备用 Host、超时、取消和请求竞态均有稳定的 mock URLProtocol/fixture 测试。

### F-03：赛事 UI 自动化覆盖范围有限

现有 UI 测试主要验证赛事 Tab、首页滚动/吸顶、比赛详情导航和比分头；尚未覆盖真实网络、线路选择、播放控件、PiP 和方向变化。

### F-04：赛事 PiP 生命周期未被 XCTest/真机证明

已有 PiP session owner、导航快照恢复和 AVKit 回调时序保护的静态实现，但没有从当前赛事专项测试文件中发现对应自动化用例。必须在 AVPlayer 真机上验证；MPV 的原生 AVKit PiP 当前不支持，需独立记录。

### F-05：非赛事隔离不能仅靠“改动文件少”证明

赛事 PiP 对共享 `PlaybackCoordinator` 有可选回调和赛事专用等待标记。需通过全量测试及真机回归确认未注册赛事 hook 的短剧/TVBox仍保持旧行为。

### F-06：现有全量测试工作流需要人工触发

`feature-baseline-xctest.yml` 只有 `workflow_dispatch`，不会因当前分支 push 自动运行。本轮未触发该工作流。

## 5. 当前测试状态

| 项目 | 状态 |
|---|---|
| 静态源码盘点 | 已完成 |
| 已有测试源码覆盖盘点 | 已完成 |
| XCTest 实际执行 | 未执行 |
| 全量 UI 测试实际执行 | 未执行 |
| Xcode 模拟器编译 | 未执行 |
| iPhone 真机赛事播放 | 未执行 |
| AVPlayer PiP 真机测试 | 未执行 |
| MPV 播放/全屏真机测试 | 未执行 |
| 短剧/TVBox 回归 | 未执行 |
| IPA/package 构建 | 未启动 |

## 6. 下一步执行顺序

1. 先补齐或确认赛事专项缺口测试：网络错误/取消、Provider 生命周期、详情刷新、线路选择和 PiP 状态机可测试部分。
2. 用户明确批准后，手动运行 `feature-baseline-xctest.yml`，先执行全量 STVTests + STVUITests，保存 .xcresult 和日志。
3. 若失败，先区分赛事引入问题、已有基线失败、模拟器环境失败；按失败归属修复，不通过扩大公共播放器改动绕过。
4. XCTest 通过后再做赛事真机播放/PiP/方向测试和短剧/TVBox回归。
5. 所有 P0/P1 问题关闭后才进入合并评审。

## 7. 测试记录追加模板

每次执行追加：
- 日期 / commit SHA：
- 工作流 Run / 本地命令：
- 测试范围：
- 结果（通过/失败/未运行）：
- 失败用例与日志：
- 修复提交：
- 重测结果：
- 真机设备 / iOS 版本（如适用）：
- 尚未验证项：

## 8. 2026-12-02 手动测试失败与编译修复记录

### 8.1 本次手动工作流结果

- Run：[#46798562904](https://github.com/ericto888/iDuanJu/actions/runs/46798562904)
- 分支：`feature/live-match-score-card`
- 触发方式：用户批准的一次性 push 触发（之后已恢复为仅手动触发）
- 结果：失败，发生在 XCTest 编译阶段；测试用例没有开始执行。
- 编译错误：`Invalid redeclaration of 'FootballLivePluginBridgeTests'`。

### 8.2 根因与修复

确认同一个 XCTest Target 中存在两个同名类声明：

- `STVTests/FootballLivePluginBridgeTests.swift`：保留原类名，负责插件资格、请求策略与缓存键测试。
- `STVTests/FootballLiveStoreTests.swift`：原来也声明了 `FootballLivePluginBridgeTests`，但实际用例测试的是 ESPN match 到插件 series 的转换。

已将第二处类名改为 `FootballLivePluginSeriesBridgeTests`，保留其三个测试用例与断言，不删除测试内容。修复提交：`cf291a4273398a9a50137483168871639439f702`。

同时核对 `project.yml`：`STVTests` 通过单一 `STVTests/**/*.swift` 源目录规则纳入测试文件，没有发现对上述 Swift 文件的第二次显式加入。对当前 `STVTests` 目录的 Swift 测试类声明进行静态扫描后，未发现另一个同名声明。

### 8.3 修复后验证状态

- 重复类名：源码静态扫描已确认原类名只保留一处，重命名后的 series bridge 测试类一处。
- 测试工作流：尚未重跑；本轮遵循资源控制要求，没有启动新的 macOS runner。
- 自动触发：`.github/workflows/feature-baseline-xctest.yml` 保持仅 `workflow_dispatch`，后续 push 不会自动运行。
- 结论：编译错误根因已修复，但必须在用户批准后手动重跑 XCTest，才能确认编译通过及用例结果。
## 9. 2026-12-02 IPA 实测反馈与播放器修复

### 9.1 用户实测现象

用户使用已构建 IPA 反馈：
- 横片竖持时播控可以自动隐藏，但点击画面无法重新唤醒。
- 自动全屏、退出全屏及方向恢复仍复现此前故障。

### 9.2 源码审查确认的问题

- 通用播放器 `PlayerTouchCatcher` 的单击识别被额外设置为等待 `seekPan` 失败；旧基线只要求等待长按失败。移除这条额外依赖，避免单击唤醒被横向拖动识别器阻塞。
- 通用播放器曾按视频宽高比调用 `applyVideoOrientation`，使横片播放时放开设备自动旋转。已移除这两处比例驱动方向调用，普通播放器保持竖屏，只有显式全屏操作才请求横屏。
- `OrientationGate.exitLandscape()` 原先捕获进入全屏前的掩码，却没有恢复该掩码。已恢复“先请求竖屏、等待 UIKit 更新、再恢复进入全屏前方向策略”的流程；普通播放器离开播放页时明确锁回竖屏。
- 赛事内嵌播放器的渐变覆盖层位于视频上方并参与 hit-testing。已关闭渐变层的触摸命中，并增加独立透明点击层；赛事全屏播放器也改为使用独立透明点击层唤醒播控。
- 赛事方向控制器新增“正在返回竖屏”状态，用户主动退出后，在竖屏方向真正恢复前不允许设备仍报告横屏时重新打开全屏；设备旋转导致的自动退出则保留跟随传感器的行为。

### 9.3 本轮修复提交

- `3774eb27c1174b9cf24d87ed5e88b1042d78dd20` — 恢复方向掩码快照与显式横屏流程。
- `086a8cd253b6b7addb21ae0b63d69b62a2bf80ab` — 移除通用播放器比例驱动旋转，并解除单击对 seekPan 的失败依赖。
- `d51e909e62d2d26ca26aba28b859704cfa4eaf9d` — 修复赛事主动退出全屏后的重入状态。
- `9d3bf265876b7dfbe35b701af70736498e3b3587` — 修复赛事全屏点击唤醒播控。
- `8bc0677360633de81298ef2c308f3decbbe1d9aa` — 修复赛事内嵌播放器渐变层遮挡点击。
- `015ef578e3e11becd4aa5194ddc8a0081b1f80d5` — 增加赛事方向状态机 XCTest。

### 9.4 验证状态与边界

- 已完成代码静态复核与方向状态机测试用例编写。
- 尚未执行 XCTest、UI Tests、真机或新 IPA 回归；不能标记为已通过。
- 本轮未启动 GitHub Actions，不触发自动测试；测试工作流继续保持仅 `workflow_dispatch`。
- 未修改短剧/TVBox 播放引擎、未合并 main、未触发 IPA/package 构建。
- 下一步应在用户确认后手动构建 IPA，并优先回归：横片竖持单击唤醒、显式全屏进入、退出回竖屏、再次进入全屏，以及短剧/TVBox 播放隔离。