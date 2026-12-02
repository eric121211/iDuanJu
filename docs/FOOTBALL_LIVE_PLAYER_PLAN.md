# 赛事专用播放器独立化改造方案

> 状态：实施中；PiP 会话保活/恢复、赛事专用全屏 UI、控制栏自动隐藏与赛事方向状态机已提交，仍待构建和设备回归  
> 目标分支：`feature/live-match-score-card`  
> 范围：仅赛事（FootballLive）模块。短剧、TVBox 的播放界面和播放行为保持不变。

## 1. 改造目标

1. 修复赛事详情页内嵌播放器控制按钮长期常驻的问题，采用赛事独立的 3 秒自动隐藏交互。
2. 赛事播放器横竖屏、全屏和画面比例由赛事模块独立管理，避免赛事需求继续向通用播放器增加分支逻辑。
3. 赛事播放支持画中画（PiP）；从 PiP 返回应用时恢复到启动 PiP 时对应的赛事详情页。
4. 继续复用现有底层播放内核和播放会话，不复制或另建一套 AVPlayer / MPV 播放引擎。
5. 不修改短剧和 TVBox 的通用播放器实现。

## 2. 文件与模块边界

### 新增

- `STV/FootballLive/Views/FootballLivePlayerView.swift`
  - 赛事详情页内嵌播放器视图。
  - 赛事专用全屏播放器视图。
  - 赛事专用控制栏、交互状态和 3 秒自动隐藏计时。
  - 赛事专用全屏/方向状态协调。
  - 赛事 PiP 进入、退出和返回详情页状态恢复协调。

### 允许的最小接入

- `STV/FootballLive/Views/FootballLiveViews.swift`
  - 将现有赛事内嵌播放器入口替换为新赛事播放器视图。
  - 不在此文件扩散播放器状态机和 PiP 业务逻辑。

### 明确不修改

- `STV/Views/VerticalPlayerView.swift` 的通用界面与短剧/TVBox行为。
- `STV/Library/Orientation.swift` 的通用方向策略。
- 通用 `PlaybackCoordinator` 的既有短剧/TVBox行为。
- 短剧、TVBox 的页面、控制栏、自动隐藏、方向和 PiP 交互。

如需接入底层 PiP 能力，优先调用现有播放内核/协调器已提供的能力；若发现能力缺口，先评估赛事侧适配器能否解决。只有确实无法复用时，才提出最小公共接口变更并单独审查，不能顺手改变其他模块行为。

## 3. 播放画面与控制栏

### 内嵌播放器

- 视频画面按源宽高比完整显示，使用 aspect-fit 语义，禁止因强制 fill 导致画面裁切或放大。
- 线路/关闭、播放/暂停、静音、全屏等赛事控制元素由赛事视图负责。
- 用户点击画面或控制按钮时显示控制栏并重置隐藏计时。
- 画面左右两侧约 20% 区域支持纵向滑动调节亮度与音量，复用系统播放器的 `PlayerTouchCatcher` + `PlayerAdjuster` 组件，HUD 表现与系统播放器一致；中间区域不响应调节，直播模式禁用长按倍速与边缘返回。
- 连续 3 秒无交互后自动隐藏控制栏。
- 暂停状态下保持必要控制项可见，避免用户无法恢复播放。
- PiP 运行期间不因详情页控制栏隐藏逻辑而中断播放会话。

### 全屏播放器

- 使用独立的 `FootballFullscreenPlayerView`，继续挂载同一个赛事播放会话/渲染 surface。
- 赛事全屏布局、返回按钮、播放控制和状态提示独立实现。
- 横屏全屏时提供沉浸式视频画面与必要播控；退出全屏恢复详情页内嵌布局。
- 方向切换采用赛事视图自己的状态协调，避免重复触发进入/退出全屏。
- 不修改通用播放器的方向监听或 `OrientationGate` 规则。

## 4. 画中画（PiP）与详情页恢复

### 进入 PiP 前保存上下文

在赛事 PiP 真正启动成功时记录一份可恢复上下文，至少包含：

- 当前赛事唯一标识（优先使用赛事详情模型的稳定 event/match ID）。
- 当前详情页的导航目标/路由参数。
- 当前播放会话标识及线路标识（若线路模型提供稳定 ID）。
- PiP 启动时的播放位置和必要的播放状态。
- 本次 PiP 会话的唯一 token，用于防止旧回调恢复到过期页面。

上下文应由赛事模块持有，不把赛事路由信息塞进通用播放器的全局状态。

### 返回应用时恢复

- 监听系统 PiP 的恢复应用/停止 PiP 生命周期回调。
- 用户通过 PiP 窗口的“返回应用”操作回到应用时，优先恢复到本次 PiP 对应的赛事详情页。
- 若详情页仍在导航栈中，复用现有页面，不重复 push。
- 若页面已被系统或其他导航行为移除，使用保存的赛事 ID 和路由参数重新打开该场比赛详情。
- 保留当前播放会话、播放线路和播放进度；不得为了恢复页面重新创建播放器或重复启动播放。
- 页面恢复完成后，内嵌播放器重新挂载到同一播放会话；PiP 到 inline 的渲染 surface 交接必须避免短暂黑屏、重复音频或播放中断。
- 若用户在 PiP 期间明确主动导航到其他内容，需按导航意图处理：不能在稍后无条件强制跳回旧详情页。只有系统从 PiP 明确发起“返回应用”时，才执行本次赛事详情恢复。
- PiP 会话结束、播放项被替换或恢复上下文失效时清理对应 token，防止后续误恢复。

### 生命周期边界

- 区分“PiP 停止”与“从 PiP 返回应用”：前者不一定要求导航；后者才触发详情页恢复。
- 处理应用前后台切换、PiP 启停回调乱序、重复回调和用户快速切换赛事。
- 若当前系统 PiP delegate/回调由共享播放协调器持有，赛事侧通过窄接口接收事件，不改变短剧/TVBox 的既有回调行为。

## 5. 状态管理原则

- 赛事播放器状态集中在赛事专用视图/协调器内。
- 对全屏进入、退出和 PiP 恢复使用明确状态与幂等保护，避免重复旋转、重复导航或重复挂载。
- 播放内核仍由现有 `PlaybackCoordinator` 管理；赛事视图只负责展示、赛事控制和页面生命周期。
- 不以视频宽高比或独立设备方向监听器擅自覆盖用户/系统方向状态。
- 所有异步回调校验当前赛事 ID 与 PiP session token，过期回调不得修改当前页面。

## 6. 实施顺序

1. [x] 静态审查赛事播放器入口、`PlaybackCoordinator` 的 surface/播放控制/PiP API。
2. [x] 完成赛事详情页导航结构审查，确定 PiP 恢复回调的路由接入点。
3. [ ] 新增赛事播放器视图与赛事专用状态协调器，先接入内嵌播放器和 3 秒自动隐藏。
4. [ ] 接入赛事专用全屏界面与方向状态管理，验证画面比例和横竖屏切换。
5. [ ] 接入 PiP 生命周期与详情页恢复，确保恢复时复用原播放会话。
6. [ ] 删除/替换赛事旧播放器入口中的重复实现，不触碰通用播放器。
7. [ ] 更新本文档的实际实现、文件变更和测试结果。

## 7. 第一阶段静态审查记录（2026-12-02）

已检查目标分支以下文件：

- `STV/FootballLive/Views/FootballLiveViews.swift`
- `STV/Views/VerticalPlayerView.swift`
- `STV/Library/Orientation.swift`
- `STV/Playback/PlaybackCoordinator.swift`

确认的现状与影响：

1. 当前赛事内嵌播放器仍在 `FootballLiveViews.swift` 中实现为 `FootballInlineLivePlayer`，通过 `PlayerLayerView(coordinator:fill:true)` 渲染，存在强制填充裁切风险。
2. 赛事全屏当前调用通用 `PlayerScreen`，虽然共享同一 `PlaybackCoordinator`，但不符合“赛事拥有独立全屏 UI”的隔离目标。后续要替换为赛事自己的全屏视图，不能继续将赛事标记/分支塞入通用播放器。
3. 当前内嵌赛事控制栏直接常驻，没有赛事自己的交互计时和 3 秒自动隐藏机制。
4. `PlaybackCoordinator` 已实现 `AVPictureInPictureControllerDelegate`，并提供 `pipActive`、`pipPossible`、`restoringPiP`、`togglePiP()` 和 PiP 恢复回调。底层 PiP 不应另造一套。
5. 现有 `handlePiPRestoreUI` 只设置恢复状态并在播放协调器仍活动时返回 Bool；当前可见实现没有赛事详情路由恢复回调。因此需要增加一个可选、默认 nil 的窄回调/代理接口，让赛事模块在系统要求恢复 UI 时恢复自己的详情路由。非赛事播放器不设置此回调，原行为保持不变。
6. `PlaybackCoordinator.teardown()` 会停止 PiP 并释放播放内核；因此赛事详情视图在 PiP 活跃期间不能按普通离场流程 teardown。必须在赛事视图中区分普通离场、全屏覆盖和 PiP 挂起，并在正确生命周期结束时清理。
7. 当前赛事全屏与方向状态调用 `OrientationGate`；通用方向文件保持不改。赛事侧需要以单一状态机防止重复进入/退出，且不能让 PiP 恢复触发额外旋转。
8. 赛事首页在 `NavigationStack(path:)` 的共享路径中追加 `FootballLiveMatch`，并通过 `.navigationDestination(for: FootballLiveMatch.self)` 创建 `FootballMatchDetailView`。详情页本身也持有同一 `appNavigationPath` 环境绑定，因此赛事专用恢复闭包可以在详情页层检查当前可见状态，并在详情页不再位于当前导航目标时恢复该比赛路由；不得从播放器子视图随意重建另一套 NavigationStack。
9. 线路选择使用独立的 `FootballLiveLineSelectionRoute`，而正在播放的内嵌播放器位于 `FootballMatchDetailView.detailPinnedHeader` 内。PiP 恢复目标应是比赛详情页（`FootballLiveMatch` 路由），不是线路选择页，也不是通用播放器页。
10. PiP 生命周期与播放器视图生命周期可能分离：若详情路由在 PiP 活跃时被移除，不能让视图销毁导致 coordinator 被释放或 `teardown()` 停止 PiP。实施时需由赛事专用 PiP session owner 在 PiP 活跃期间强持有 coordinator 和恢复上下文；恢复到详情页并重新挂载同一 surface 后再移交所有权。普通短剧/TVBox coordinator 不注册此 owner，也不受影响。

审查结论：可以复用现有播放内核和 PiP controller，但赛事 UI、控制栏、全屏层与 PiP 路由恢复必须独立。PiP 恢复需要一个可选回调桥接；这是唯一预计可能触及共享协调器的窄接口，默认 nil，不改变短剧/TVBox行为。赛事 PiP 活跃期间还必须有独立 session owner 保活 coordinator，避免详情视图离场时 teardown 误停 PiP。

## 8. 第二阶段导航审查记录（2026-12-02）

已确认赛事导航链路：

- 首页点击比赛卡片时向共享 `appNavigationPath` 追加 `FootballLiveMatch`。
- `FootballLiveHomeView` 注册 `FootballMatchDetailView` 作为该类型的 destination。
- 详情页在 `detailPinnedHeader` 中创建内嵌播放器，播放器关闭时清空 `inlineLine` / `inlineSource`。
- 线路选择页使用 `FootballLiveLineSelectionRoute`，但 PiP 返回目标应为对应比赛详情页。

路由恢复实施规则：详情页仍可见时不重复 push；详情页已不在当前导航目标时，才使用保存的 `FootballLiveMatch` 重新进入详情。必须使用当前共享导航路径，不创建独立 NavigationStack。PiP session owner 在 PiP 活跃时保留 coordinator，等同一详情页播放器 surface 重新挂载后再释放保活引用。


## 11. 实施记录（2026-12-02）

### 已完成：共享 PiP 恢复扩展点（提交 `429816f`）

文件：`STV/Playback/PlaybackCoordinator.swift`

- 新增可选 `onPiPRestoreUI` 回调，供赛事模块在系统要求恢复 PiP UI 时恢复赛事导航。
- 新增可选 `onPiPDidStop` 生命周期通知，供赛事专用 session owner 清理保活引用。
- 两个回调默认均为 `nil`；未注册回调的短剧/TVBox 仍走原 observer 恢复逻辑。
- PiP 启动失败时也会通知可选生命周期回调，避免赛事侧保活状态悬挂。

本提交只增加可选扩展点，尚未完成赛事 owner 注册、路由恢复或播放器 UI 替换；未运行 Xcode 构建/测试，未触发 IPA workflow。


### 已完成：赛事 PiP Session Owner 第一版（提交 `911e101`；Coordinator hook 扩展 `287392f`）

涉及文件：
- `STV/Playback/PlaybackCoordinator.swift`
- `STV/FootballLive/Views/FootballLiveViews.swift`

实现内容：
- Coordinator 在 PiP 正式启动时触发可选 `onPiPWillStart`。
- 新增赛事专用 `FootballPiPSessionOwner`，强持有当前比赛的 Coordinator，并保存比赛路由恢复闭包。
- PiP 请求恢复 UI 时，若导航栈已丢失详情路由则重新 append 原比赛；若详情路由仍在栈中则不重复 push。
- 详情页播放器消失时，若 PiP 正在活动或正在恢复，不调用 `teardown()`。
- 详情播放器重新创建时，优先从赛事 owner 取回同一 Coordinator；正常路径仍由原播放器持有。
- PiP 停止后，owner 在短暂宽限期后释放未被重新认领的会话。
- 内嵌播放器改为 `fill: false`，避免画面按填充模式裁切。
- 重新进入详情页时不再无条件 `select(0)`，已有播放项不会被强制重置到第一条。

尚未完成：赛事全屏 UI 替换、控制栏 3 秒自动隐藏、独立方向状态机，以及 PiP 恢复与多线路/刷新场景的设备验证。当前仅完成静态代码核对；未运行 Xcode 构建、单元测试或 IPA workflow。


### 已完成：赛事专用全屏 UI 与控制栏自动隐藏（提交 `790766b`、`9b0d9fd`、`caab8e7`）

新增文件：`STV/FootballLive/Views/FootballLiveFullscreenPlayer.swift`

- 全屏赛事画面不再调用通用 `PlayerScreen`，改用赛事专用全屏视图。
- 全屏视图仅挂载同一个 `PlaybackCoordinator` 的 `PlayerLayerView`，不创建第二个播放内核。
- 全屏与内嵌画面均使用 `fill: false`，保留完整画面比例。
- 全屏控制栏静置 3 秒自动隐藏；暂停时控制栏保持显示；点击画面可重新显示。
- 内嵌控制栏也加入 3 秒自动隐藏，暂停时常驻；点击视频画面或按钮可唤出。
- 全屏退出继续通过原有快照与 surface 交接流程，避免同一 engine surface 同时挂载。

当前仍需检查：编译兼容性、不同引擎（AVPlayer/MPV）的 surface 展示、PiP 恢复后全屏/内嵌切换，以及方向旋转状态。尚未运行构建或设备测试。


### 补充修正：PiP 恢复时保留赛事线路选择（提交 `64ac894`）

- Session Owner 现在同时保存原赛事 `Source` 与选中的 `HGPlayLine`，不只保存 Coordinator 和比赛路由。
- `FootballMatchDetailView` 初始化时从 owner 恢复线路状态，确保导航路由重建后内嵌播放器仍能重新挂载。
- Coordinator 已有当前播放项时，不再重新执行 preferred-line 选择；仅全新会话采用默认线路并启动首个频道。
- 该修正避免 PiP 返回时虽然恢复了详情路由，却因详情页 `inlineSource` 状态丢失而看不到播放器的情况。
## 9. 回归与验收清单

### 赛事模块

- [ ] 详情页内嵌视频完整显示，不裁切、不拉伸。
- [ ] 控制栏交互后显示，静置 3 秒自动隐藏。
- [ ] 暂停时控制栏保持可操作。
- [ ] 进入全屏、退出全屏和横竖屏切换稳定，无方向循环或重复跳转。
- [ ] PiP 可正常启动，播放不中断。
- [ ] 从 PiP 点“返回应用”恢复到启动 PiP 的同一场赛事详情页。
- [ ] 恢复后线路、播放位置和播放状态正确，无重复音频/黑屏。
- [ ] PiP 期间切换到其他页面时，不发生过期回调强制跳页。
- [ ] 结束 PiP 后上下文正确清理。

### 隔离回归

- [ ] 短剧播放、暂停、进度、控制栏自动隐藏正常。
- [ ] TVBox 播放、暂停、进度、控制栏自动隐藏正常。
- [ ] 短剧/TVBox 的横竖屏和全屏行为与改造前一致。
- [ ] 短剧/TVBox PiP 行为与改造前一致。
- [ ] 赛事改造未改变通用播放器的既有界面和默认 PiP 行为。

## 10. 本阶段范围

本阶段完成方案文档与静态审查记录；尚未实施播放器代码改造，未触发 IPA 构建。后续继续在 `feature/live-match-score-card` 分支开发，不提前合并 main。


### 已完成：赛事专用方向状态机（本次提交）

新增文件：`STV/FootballLive/Views/FootballOrientationController.swift`

- 赛事方向策略从 `FootballInlineLivePlayer` 的零散布尔状态中抽离，使用 `inline`、`fullscreenFollowingDevice`、`fullscreenLocked`、`suspendedForPiP`、`ended` 状态。
- 横屏设备旋转触发全屏；由设备旋转进入的全屏在回到竖屏时退出。
- 用户主动点击全屏进入时锁定横屏，不因设备方向短暂变化自动退出；主动退出或系统关闭全屏层时幂等恢复。
- PiP 启动不重置方向状态；详情视图离场时由播放器生命周期保护跳过方向清理，若路由重建则新详情页控制器重新接管。
- 仅赛事控制器调用现有 `OrientationGate` 作为系统适配层；没有修改 `STV/Library/Orientation.swift`，短剧/TVBox 不注册赛事方向策略。
- 全屏按钮退出和 `fullScreenCover` 的 `onDismiss` 可能连续触发，状态机只执行一次方向恢复，避免重复旋转请求。

本次仅完成静态代码修改与源码级核对；未运行 Xcode 构建、单元测试或设备验证，未触发 IPA workflow。


### 本轮深审修正：PiP 当前线路与会话释放窗口

- PiP 启动时不再直接保存播放器创建时传入的初始线路参数，而是优先从 `coordinator.lines[coordinator.lineIndex]` 读取当前实际线路，覆盖用户手动切换和自动切线后的状态。
- PiP 停止若处于 UI 恢复流程，Session Owner 的兜底释放窗口延长到 12 秒；普通关闭或启动失败仍为 3 秒。详情页若提前重建，会立即 claim Coordinator 并清除 owner 持有。
- 导航恢复仍采用 `NavigationPath.count` 与进入 PiP 时的栈深度作判断。SwiftUI 的 `NavigationPath` 是不透明容器，当前实现无法可靠枚举并比较其中的具体 route；同深度替换 route 是已知边界，不能通过盲目 append 来修复，否则会在详情页仍存在时制造重复页面。
- 当前 MPV 引擎的 `makePiPController()` 返回 nil，原生 AVKit PiP 仅适用于支持 PiP 的 AVPlayer 路径；MPV 仍需验证普通播放、全屏 surface 交接和退场，不应宣称已支持原生 PiP。
- 本轮仍未运行 Xcode 构建或设备测试。

### PiP 返回路径加固（2026-12-02）

本轮针对“从详情页/全屏上滑进入 PiP，切回 App 后回到原比赛继续播放”补充实现：

- 移除基于 `NavigationPath.count` 的深度推断。PiP 启动时保存原始 `NavigationPath` 值快照；只有 AVKit 明确请求恢复 UI 时，才将共享导航路径恢复到该快照。这样不会因同深度替换 route 而误判，也不会通过 append 制造重复详情页。
- Session Owner 同时保存 PiP 启动时的内嵌/全屏状态，以及全屏是否由用户主动锁定横屏。
- 详情页重建时先从 owner 读取线路和显示形态，再由播放器视图 claim 原 Coordinator；已有播放项不会重新 select 或重启。
- 如果详情页视图没有销毁，App 从后台回到前台时也会从 owner 同步线路和显示形态；若原来是全屏，恢复全屏层。
- 如果详情页路由仍在原位置，恢复快照是幂等赋值，不再重复 append 比赛详情。
- 普通 App 前后台切换不主动强制导航；用户通过 PiP 的“返回应用”触发 AVKit restore 回调时，才按保存的导航快照回到 PiP 对应的赛事页面。

静态审查范围：`FootballPiPSessionOwner`、`FootballMatchDetailView`、`FootballInlineLivePlayer`、`FootballOrientationController`。本轮未运行 Xcode 编译、自动化测试或真机验证。AVPlayer 原生 PiP 与 MPV 不支持原生 AVKit PiP 的边界保持不变。

### PiP 前后台回调时序审查（2026-12-02）

本轮发现并修正恢复时序风险：

- 原 `didBecomeActive()` 在固定 400ms 后，可能在 AVKit 的 `pictureInPictureControllerDidStopPictureInPicture` 尚未到达时提前清除 `restoringPiP`。这会让稍后到达的 DidStop 被误判为用户主动关闭 PiP，触发 `setPaused(true)`。
- 赛事 PiP Owner 现在在接管会话时启用 `waitsForPiPRestoreCompletion`。赛事 PiP 返回前台时，Coordinator 不在 `didBecomeActive` 立即恢复，也不启动 400ms 兜底恢复任务；由 AVKit DidStop 回调统一结束恢复状态并恢复播放，随后保留原有 250ms 一次的引擎状态复核。
- 该等待标记在 PiP DidStop、启动失败和 Coordinator teardown 时清理。
- 不匹配当前 Coordinator 的过期 restore callback 现在会直接返回 false，不再污染当前会话的 `restoringPiP` 状态。
- 等待标记只由赛事 PiP Owner 开启。未注册赛事 PiP 生命周期的短剧/TVBox仍走 Coordinator 原有 400ms 前后台恢复路径，不改变其既有策略。

静态审查通过后，仍需真机验证 AVKit 不同返回路径下 DidStop 回调是否按预期到达，以及无 PiP 的普通后台恢复没有回归。本轮未运行 Xcode 编译、自动化测试或设备测试。

### 内嵌播放器手势与交互修复（2026-12-02）

本轮按用户验证过的版本（5573792 / 03384c4）对齐内嵌播放与首页交互，并恢复亮度/音量手势：

- 内嵌播放器接入 `PlayerTouchCatcher` + `PlayerAdjuster`：左右侧纵向滑动调节亮度/音量，带 HUD 与屏幕外 MPVolumeView 音量桥，关闭播放器时 `restoreBrightness()` 恢复进入前亮度；直播模式禁用长按倍速与边缘返回，点击画面的显隐播控行为保持不变。
- 横竖屏判定改为详情页实际布局尺寸驱动（`compatOnSize` 采集根布局宽高），修复转回竖屏时 `verticalSizeClass` 时序异常导致的“播放器占满屏幕无法关闭”；`scenePhase` 恢复增加 `inlineLine == nil` 守卫，已关闭的播放器不再随前后台切换复活。
- 切换线路恢复 `.id("\(source.pluginID)#\(line.id)")` 销毁重建机制：新 coordinator 的 task 采纳新偏好线路并从首个频道开播，保证流与 UI 同步；顶部线路名直接显示 `line.name`，与列表高亮一致。
- 横屏铺满时按 `safeAreaInsets` 补偿 frame/offset，黑色背景与画面延伸进安全区，不再露出详情页内容。
- 比分卡缩放恢复全连续驱动：视觉 opacity/scale 与布局高度都随滚动 progress 补间，移除滞回布尔与 onChanged 高频翻转（闪烁根因）；播放器打开期间比分卡固定为收缩态，关闭后回到跟随滚动。
- 首页日期切换恢复 `FootballListPanBridge`（UIScrollView pan 与滚动并存识别、global 屏幕坐标），移除坐标系混用的 `dateSwipeGesture`。
- 首页吸顶遮罩贴顶判定改为实测状态栏高度（`value <= statusBarTop + 2`），延伸量改用实测 `statusBarTop`，未贴顶时完全透明。

静态审查通过；本轮未运行 Xcode 编译、自动化测试或设备测试。

### 真机回归问题记录（2026-12-02，提交 `5710995` 构建实测）

上一轮修复经真机构建验证后，确认全屏铺满已生效，但以下问题仍存在或为新发现：

1. **首页左右滑动切日期失效**：日期切换依赖 `FootballListPanBridge`（把 UIPanGestureRecognizer 探测挂载到底层 UIScrollView 的桥接方案）。代码与历史可用版本（`50e7f89`）逐字一致，但仍不工作——UIKit 探测挂载时机与 SwiftUI 层级关系是黑盒，无法静态定位失效点。
2. **首页上滑吸顶背景遮罩不出现**：贴顶判定依赖 pinned section header 内的 `FootballStickyHeaderTopKey` preference 实时值（`value <= statusBarTop + 2`）。pinned header 在吸顶后 preference 不再可靠更新，判定可能永不成立，遮罩从未显示。
3. **详情页播放器打开时比分卡被遮挡、播放器位置不对**（与上一版截图一致）：内嵌播放器竖屏位置与尺寸依赖 `FootballInlinePlayerFrameKey` preference 测量（测量点位于 pinned header 内，同样存在不可靠问题）。测量失效时 fallback 位置为 (0, 0)——播放器盖住状态栏与比分卡区域。
4. **全屏铺满后画面被放大/裁切**：`PlayerLayerView(coordinator:fill:isFullscreen)` 的 `fill` 参数在横屏铺满时为 true（aspect-FILL 铺满裁切语义），直播流被放大裁切；直播应始终 aspect-fit 完整显示。
5. **直播/概览/事件三个 Tab 上滑无法收起比分卡且一直抖动**；阵容/数据/文字直播正常。根因：比分卡布局高度随滚动逐帧连续变化（`headerProgress` 直接驱动 frame 高度），与 ScrollView 视口高度形成布局反馈；且直播/概览/事件三个 Tab 内容不足一屏，ScrollView 产生回弹（bounce），滚动量 y 在 0 附近振荡导致 progress 振荡，比分卡高度随之振荡。内容较长的 Tab 滚动量大、progress 稳定到 1，因此不抖。

修复实施（同日完成，待构建验证）：
- 首页日期切换已改为纯 SwiftUI `simultaneousGesture`（onEnded 判定，横向 >56pt 且 >1.5 倍纵向），删除 PanBridge 桥与 `FootballDateStripTracker`/`FootballDateStripBottomKey`。
- 吸顶判定已改为滚动距离阈值：未贴顶时首次采样筛选头顶边（`FootballStickyHeaderTopKey`），阈值 = 采样值 − 实测状态栏高度；滚动达到阈值即铺底并延伸状态栏。
- 内嵌播放器竖屏位置已改为固定计算值（状态栏下缘 + 58pt 收缩条，宽 = 详情宽、高 = 16:9），删除 `FootballInlinePlayerFrameKey` 测量链。
- `fill` 已改为 false，直播画面始终 aspect-fit，横屏铺满不再裁切放大。
- 比分卡布局高度已改两档滞回状态机：滚动进度 > 0.6 收起并锁存，仅在顶部下拉 overscroll（y < -10）时展开；视觉 opacity/scale 仍随滚动连续过渡（0.18s easeInOut 只作用于视觉，高度瞬切）；播放器打开期间固定收缩态。
