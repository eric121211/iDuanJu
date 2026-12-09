import SwiftUI
import UIKit

/// Pure visibility & self-healing rules for the root tab navigation surfaces.
enum RootTabNavVisibility {
    static func shouldShowNav(pathIsEmpty: Bool, atRoot: Bool) -> Bool { pathIsEmpty && atRoot }
    static func shouldHealStalePath(navStackCount: Int, pathIsEmpty: Bool, hasActiveTransition: Bool) -> Bool {
        navStackCount <= 1 && !pathIsEmpty && !hasActiveTransition
    }
}
private struct RootTabActiveKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var rootTabActive: Bool {
        get { self[RootTabActiveKey.self] }
        set { self[RootTabActiveKey.self] = newValue }
    }
}

/// 根页面滚动驱动的 chrome 显隐：上滑时顶部搜索/频道与底部导航同时收起，下滑或回顶恢复。
/// 由各 Tab 根页面的滚动视图通过 `chromeScrollTracking()` 上报连续偏移，二级页不上报。
@MainActor
final class RootChrome: ObservableObject {
    @Published private(set) var hidden = false
    /// 是否已离开顶部：状态栏磨砂只在滚动时出现，静止时保持纯色。
    @Published private(set) var scrolled = false

    private var lastY: CGFloat?
    private var direction: CGFloat = 0
    private var travel: CGFloat = 0
    private var suppressUntil = Date.distantPast

    func reset() {
        lastY = nil
        direction = 0
        travel = 0
        // 保留短抑制窗口：reset 常伴随 inset 级联（底部导航恢复、跨 tab 跳变），
        // 不清零窗口，避免 reset 后首个 delta 被 inset 跳变污染。
        suppressUntil = Date().addingTimeInterval(0.45)
        if hidden { hidden = false }
        if scrolled { scrolled = false }
    }

    /// 连续滚动偏移，顶部为 0。
    func report(_ y: CGFloat) {
        if y <= 4 {
            travel = 0
            // 回顶是确定状态：磨砂与收起都立刻恢复。
            if scrolled {
                scrolled = false
                // 回顶后的 bounce 会把 y 短暂顶回 4 以上；0.35s 内不重新点亮 scrolled，
                // 否则磨砂会随回弹淡出→淡入→淡出闪一下。
                suppressUntil = Date().addingTimeInterval(0.35)
            }
            lastY = y
            if hidden { set(false) }
            return
        }
        if Date() < suppressUntil { lastY = y; return }
        if !scrolled { scrolled = true }
        guard let last = lastY else { lastY = y; return }
        lastY = y
        let dy = y - last
        // 回弹、切页跳变、布局收放造成的突跳直接丢弃。
        guard abs(dy) > 0.4, abs(dy) < 140 else { return }
        let dir: CGFloat = dy > 0 ? 1 : -1
        if dir != direction {
            direction = dir
            travel = 0
        }
        travel += abs(dy)
        if dir > 0, !hidden, travel >= 24, y > 24 {
            set(true)
        } else if dir < 0, hidden, travel >= 16 {
            set(false)
        }
    }

    private func set(_ v: Bool) {
        guard hidden != v else { return }
        // 收起/展开会改变安全区 inset，0.45s 内忽略滚动报告，避免 inset 变化反过来触发误判。
        suppressUntil = Date().addingTimeInterval(0.45)
        travel = 0
        // 动画交给视图层 `.animation(_:value:)`（RootTabView 容器上，遵守 Reduce Motion）。
        hidden = v
    }
}

private struct RootChromeKey: EnvironmentKey { static let defaultValue: RootChrome? = nil }
extension EnvironmentValues {
    var rootChrome: RootChrome? {
        get { self[RootChromeKey.self] }
        set { self[RootChromeKey.self] = newValue }
    }
}

/// `RootChrome.hidden` 的值类型镜像。ObservableObject 放在自定义 EnvironmentKey 里不会被订阅，
/// 子视图读这个 Bool 才会在收起/恢复时重算 body（TVBox 顶栏因此不隐藏）。
private struct RootChromeHiddenKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var rootChromeHidden: Bool {
        get { self[RootChromeHiddenKey.self] }
        set { self[RootChromeHiddenKey.self] = newValue }
    }
}

/// 挂在根页面的竖向 ScrollView 上；iOS 16–17 需要内容侧同时加 `compatScrollYContent()`。
/// 只有当前可见的 Tab 才上报：非 active Tab 仍挂载，inset 变化也会触发它的滚动回调，
/// 若不拦截会污染共享的 lastY/direction/travel（竞态）。
private struct ChromeScrollTracking: ViewModifier {
    @Environment(\.rootChrome) private var chrome
    @Environment(\.rootTabActive) private var active
    func body(content: Content) -> some View {
        content.compatOnScrollYContinuous { y in
            guard active else { return }
            chrome?.report(y)
        }
    }
}
extension View {
    func chromeScrollTracking() -> some View { modifier(ChromeScrollTracking()) }
}

/// 四个根页面 + 窄屏底部悬浮玻璃胶囊 / 平板宽屏左侧悬浮玻璃导航轨（系统 TabBar 隐藏）。
/// 导航栏只在根页面显示；进入详情 / 播放器等二级页面时隐藏。
struct RootTabView: View {
    struct TabItem: Identifiable, Equatable {
        let id: Int
        let title: String
        let symbol: String
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var musicPlayer = MusicPlayerEngine.shared
    @ObservedObject private var gate = SourceGate.shared
    @ObservedObject private var theme = AppThemeStore.shared
    @State private var tab: Int
    @State private var previousTab: Int
    @State private var outgoingTab: Int = -1
    @State private var tabDirection: CGFloat = 0
    @State private var mountedTabs: Set<Int>
    @State private var paths = [NavigationPath(), NavigationPath(), NavigationPath(), NavigationPath(), NavigationPath(), NavigationPath(), NavigationPath(), NavigationPath()]
    @State private var atRoot = Array(repeating: true, count: 8)
    @StateObject private var chrome = RootChrome()
    @State private var musicDragProgress: CGFloat = 0
    @Namespace private var musicPlayerNS

    static let tvboxTabId = 1
    static let musicTabId = 3
    static let profileTabId = 4
    static let searchTabId = 5
    static let novelTabId = 6
    static let footballTabId = 7

    static func visibleItems(showTVBox: Bool = false, showFootballLive: Bool = true, showMusic: Bool, showNovel: Bool = true) -> [TabItem] {
        var list: [TabItem] = [
            TabItem(id: 0, title: "首页", symbol: "house.fill"),
        ]
        if showTVBox {
            list.append(TabItem(id: tvboxTabId, title: "TVBox", symbol: "tv.fill"))
        }
        list.append(TabItem(id: 2, title: "找剧", symbol: "square.grid.2x2.fill"))
        if showFootballLive {
            list.append(TabItem(id: footballTabId, title: "赛事", symbol: "sportscourt.fill"))
        }
        if showMusic {
            list.append(TabItem(id: musicTabId, title: "音乐", symbol: "music.note"))
        }
        if showNovel {
            list.append(TabItem(id: novelTabId, title: "小说", symbol: "book.closed.fill"))
        }
        list.append(TabItem(id: profileTabId, title: "我的", symbol: "person.crop.circle.fill"))
        return list
    }

    init() {
        let env = ProcessInfo.processInfo.environment
        let initial: Int
        if env["STV_HOME_TAB"] == "music" || env["STV_HOME_SRC"] == "music" {
            initial = Self.musicTabId
        } else if env["STV_HOME_TAB"] == "novel" || env["STV_HOME_SRC"] == "novel" {
            initial = Self.novelTabId
        } else if let raw = env["STV_TAB"], let idx = Int(raw), (0...Self.footballTabId).contains(idx) {
            initial = idx
        } else {
            initial = 0
        }
        _tab = State(initialValue: initial)
        _previousTab = State(initialValue: initial)
        _mountedTabs = State(initialValue: [initial])
    }
    var body: some View {
        GeometryReader { geo in
            let metrics = LayoutMetrics(width: geo.size.width, height: geo.size.height,
                                        safeTop: geo.safeAreaInsets.top, safeBottom: geo.safeAreaInsets.bottom)
            let navItems = Self.visibleItems(showTVBox: gate.showTVBoxTab, showFootballLive: gate.showFootballLiveTab, showMusic: gate.showMusicTab, showNovel: gate.showNovelTab)
            let showNav = RootTabNavVisibility.shouldShowNav(pathIsEmpty: paths[tab].isEmpty, atRoot: atRoot[tab])
            let showRail = showNav && metrics.useRail
            let showBottomBar = showNav && !metrics.useRail && !chrome.hidden
            let rootBg = (tab == Self.musicTabId) ? YMTheme.base(colorScheme) : STVTheme.bg
            let playerExpanded = musicPlayer.showFullPlayer
            let clampedDrag = min(max(musicDragProgress, 0), 1)
            let rootScale: CGFloat = (!playerExpanded || reduceMotion) ? 1.0 : (0.94 + 0.06 * clampedDrag)
            let rootCorner: CGFloat = (!playerExpanded || reduceMotion) ? 0 : (18 * (1 - clampedDrag))
            let rootDim: Double = playerExpanded ? (0.30 * Double(1 - clampedDrag)) : 0
            ZStack {
                ZStack(alignment: .leading) {
                    // Deterministic lazy-mounted tab container: avoids UIKit TabView(.toolbar(.hidden)) selection
                    // desyncs on iOS 18/26 while keeping each visited tab's NavigationStack and scroll state alive.
                    ZStack {
                        let railInset: CGFloat = metrics.useRail ? metrics.railWidth : 0
                        tabSlot(0, reserveBottomBar: !metrics.useRail && !chrome.hidden, leadingRail: railInset) { HomeView() }
                        if gate.showTVBoxTab {
                            tabSlot(Self.tvboxTabId, reserveBottomBar: !metrics.useRail && !chrome.hidden, leadingRail: railInset) { TVBoxHubView() }
                        }
                        tabSlot(2, reserveBottomBar: !metrics.useRail && !chrome.hidden, leadingRail: railInset) { CategoryView() }
                        if gate.showFootballLiveTab {
                            tabSlot(Self.footballTabId, reserveBottomBar: !metrics.useRail && !chrome.hidden, leadingRail: railInset) { FootballLiveModuleView() }
                        }
                        if gate.showMusicTab {
                            tabSlot(Self.musicTabId, reserveBottomBar: !metrics.useRail && !chrome.hidden, leadingRail: railInset) { MusicHomeView(isRootTab: true) }
                        }
                        if gate.showNovelTab {
                            tabSlot(Self.novelTabId, reserveBottomBar: !metrics.useRail && !chrome.hidden, leadingRail: railInset) { NovelHomeView(embedded: false) }
                        }
                        tabSlot(Self.profileTabId, reserveBottomBar: !metrics.useRail && !chrome.hidden, leadingRail: railInset) { ProfileView() }
                        tabSlot(Self.searchTabId, reserveBottomBar: !metrics.useRail && !chrome.hidden, leadingRail: railInset) { SearchView() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(rootBg.ignoresSafeArea())
                    .tint(STVTheme.accent)
                    .environment(\.rootChrome, chrome)
                    .environment(\.rootChromeHidden, chrome.hidden)
                    .overlay(alignment: .top) {
                        // 磨砂只负责"顶栏不在场"的状态栏遮盖：上滑收起后浮现；下滑顶栏一恢复就淡出，
                        // 由顶栏的实底色接管（顶栏底色 ignoresSafeArea 继续盖住底层数据）。
                        // 没有浮层顶栏的 Tab（找剧/我的/小说/搜索）：内容在状态栏下就一直保持磨砂。
                        // ignoresSafeArea 让磨砂自己贴到窗口顶边，不依赖容器的安全区起点。
                        let topBarTab = tab == 0 || tab == Self.tvboxTabId
                        if atRoot[tab] {
                            let frostOn = chrome.scrolled && (!topBarTab || chrome.hidden)
                            StatusBarFrost(height: metrics.safeTop, color: rootBg)
                                .ignoresSafeArea(edges: .top)
                                .opacity(frostOn ? 1 : 0)
                                .animation(.easeOut(duration: 0.2), value: frostOn)
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        ZStack(alignment: .bottom) {
                            // Keep GlassTabBar stably mounted on compact widths instead of tearing down /
                            // re-inserting LiquidGlassGroup mid-swipe-back, which can leave the bar invisible on iOS 18/26.
                            if !metrics.useRail {
                                GlassTabBar(selection: $tab, items: navItems) { i in
                                    if i == tab { paths[i] = NavigationPath() }
                                }
                                .opacity(showBottomBar ? 1 : 0)
                                .offset(y: showBottomBar ? 0 : (reduceMotion ? 0 : 96))
                                .allowsHitTesting(showBottomBar)
                                .accessibilityHidden(!showBottomBar)
                                .animation(DS.motion(DS.select, reduce: reduceMotion), value: showBottomBar)
                            }
                            if !metrics.useRail && musicPlayer.shouldShowGlobalMiniBar && !playerExpanded {
                                MusicMiniPlayerBar(playerNS: musicPlayerNS)
                                    .padding(.horizontal, 14)
                                    .padding(.bottom, showBottomBar ? 64 : 10)
                                    .transition(DS.transition(.move(edge: .bottom).combined(with: .opacity), reduce: reduceMotion))
                                    .animation(DS.motion(DS.select, reduce: reduceMotion), value: showBottomBar)
                            }
                        }
                        .animation(DS.motion(DS.select, reduce: reduceMotion), value: musicPlayer.shouldShowGlobalMiniBar)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if metrics.useRail && musicPlayer.shouldShowGlobalMiniBar && !playerExpanded {
                            MusicMiniPlayerBar(playerNS: musicPlayerNS)
                                .frame(maxWidth: 360)
                                .padding(.trailing, 20)
                                .padding(.bottom, 16)
                                .transition(DS.transition(.move(edge: .bottom).combined(with: .opacity), reduce: reduceMotion))
                        }
                    }
                    .compatOnChange(of: tab) { next in
                        chrome.reset()
                        let oldIdx = navItems.firstIndex(where: { $0.id == previousTab }) ?? previousTab
                        let newIdx = navItems.firstIndex(where: { $0.id == next }) ?? next
                        tabDirection = newIdx >= oldIdx ? 1 : -1
                        outgoingTab = previousTab
                        previousTab = next
                        mountedTabs.insert(next)
                    }
                    .compatOnChange(of: paths[tab].count) { _ in chrome.reset() }
                    // chrome 显隐驱动的所有布局/透明度变化（底部导航 inset、首页顶栏淡出等）
                    // 统一在这层做动画；模型层不再包 withAnimation。
                    .animation(DS.motion(DS.select, reduce: reduceMotion), value: chrome.hidden)
                    .compatOnChange(of: musicPlayer.showFullPlayer) { open in
                        if open { musicDragProgress = 0 }
                    }
                    .compatOnChange(of: gate.showMusicTab) { on in
                        if !on && tab == Self.musicTabId { tab = 0 }
                    }
                    .compatOnChange(of: gate.showNovelTab) { on in
                        if !on && tab == Self.novelTabId { tab = 0 }
                    }
                    .compatOnChange(of: gate.showTVBoxTab) { on in
                        if !on && tab == Self.tvboxTabId { tab = 0 }
                    }
                    .compatOnChange(of: gate.showFootballLiveTab) { on in
                        if !on && tab == Self.footballTabId { tab = 0 }
                    }
                    .compatOnChange(of: colorScheme) { _ in
                        StatusBarGate.shared.refreshAppearance()
                    }
                    if metrics.useRail {
                        GlassNavigationRail(selection: $tab, items: navItems, searchTag: Self.searchTabId) { i in
                            if i == tab { paths[i] = NavigationPath() }
                        }
                        .opacity(showRail ? 1 : 0)
                        .offset(x: showRail ? 0 : (reduceMotion ? 0 : -88))
                        .allowsHitTesting(showRail)
                        .accessibilityHidden(!showRail)
                        .animation(DS.motion(DS.select, reduce: reduceMotion), value: showRail)
                    }
                }
                .clipShape(UnclippedOrRoundedShape(radius: rootCorner))
                .scaleEffect(rootScale)
                .overlay {
                    if rootDim > 0.001 {
                        Color.black.opacity(rootDim)
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                    }
                }
                .animation(DS.motion(DS.continuityExpand, reduce: reduceMotion), value: playerExpanded)

                if playerExpanded {
                    MusicNowPlayingView(
                        playerNS: musicPlayerNS,
                        interactiveDragProgress: $musicDragProgress,
                        onDismiss: {
                            withAnimation(DS.motion(DS.continuityExpand, reduce: reduceMotion)) {
                                musicDragProgress = 1
                                musicPlayer.showFullPlayer = false
                            }
                        }
                    )
                    .transition(.opacity)
                    .zIndex(100)
                }
            }
            .environment(\.layoutMetrics, metrics)
            .animation(DS.motion(DS.continuityExpand, reduce: reduceMotion), value: playerExpanded)
        }
        .onAppear {
            Router.handler = { r in paths[tab].append(r) }
            #if DEBUG
            if ProcessInfo.processInfo.environment["STV_TD_OPEN"] == "1" { Router.push(.tdlib) }
            #endif
        }
        // Cold start: restore a saved TDLib login (no network login, nothing is sent).
        .task { await TDLibService.shared.bootstrap() }
    }

    @ViewBuilder
    private func tabSlot<V: View>(_ idx: Int, reserveBottomBar: Bool, leadingRail: CGFloat, @ViewBuilder content: () -> V) -> some View {
        if mountedTabs.contains(idx) || tab == idx {
            let active = tab == idx
            let slideOffset: CGFloat = (active || reduceMotion) ? 0 : (idx == outgoingTab ? -tabDirection * 18 : tabDirection * 18)
            Stack(
                path: $paths[idx],
                isActive: active,
                reserveBottomBar: reserveBottomBar,
                leadingRail: leadingRail,
                onAtRootChange: { isAtRoot in
                    if atRoot[idx] != isAtRoot { atRoot[idx] = isAtRoot }
                },
                content: content
            )
                .environment(\.rootTabActive, active)
                .opacity(active ? 1 : 0)
                .offset(x: slideOffset)
                .animation(DS.motion(DS.continuityCapsule, reduce: reduceMotion), value: tab)
                .zIndex(active ? 1 : 0)
                .allowsHitTesting(active)
                .accessibilityHidden(!active)
        }
    }
}

private struct UnclippedOrRoundedShape: Shape {
    var radius: CGFloat
    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }
    func path(in rect: CGRect) -> Path {
        if radius > 0.5 {
            return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
        }
        return Path(rect.insetBy(dx: -10000, dy: -10000))
    }
}

private struct Stack<V: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var path: NavigationPath
    var isActive: Bool = true
    var reserveBottomBar: Bool = true
    var leadingRail: CGFloat = 0
    var onAtRootChange: (Bool) -> Void = { _ in }
    @ViewBuilder var content: V
    @Namespace private var ns
    var body: some View {
        NavigationStack(path: $path) {
            content
                .environment(\.railLeadingInset, leadingRail)
                .padding(.leading, leadingRail)
                .toolbar(.hidden, for: .tabBar)
                .toolbarColorScheme(colorScheme, for: .navigationBar)
                .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: reserveBottomBar ? GlassTabBar.clearance : 0) }
                .background(
                    NavRootLifecycleObserver(
                        isActive: isActive,
                        pathIsEmpty: path.isEmpty,
                        onAtRootChange: onAtRootChange,
                        onHealStalePath: {
                            if !path.isEmpty { path = NavigationPath() }
                        }
                    )
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                )
                .routes()
        }.environment(\.zoomNS, ns)
        .environment(\.appNavigationPath, $path)
    }
}

/// Keeps each tab's navigation visibility synchronized with UIKit and repairs stale SwiftUI paths.
private struct NavRootLifecycleObserver: UIViewControllerRepresentable {
    let isActive: Bool
    let pathIsEmpty: Bool
    let onAtRootChange: (Bool) -> Void
    let onHealStalePath: () -> Void

    func makeUIViewController(context: Context) -> ObserverVC {
        let vc = ObserverVC()
        vc.pathIsEmpty = pathIsEmpty
        vc.onAtRootChange = onAtRootChange
        vc.onHealStalePath = onHealStalePath
        return vc
    }

    func updateUIViewController(_ vc: ObserverVC, context: Context) {
        let becameActive = !vc.wasActive && isActive
        vc.wasActive = isActive
        vc.pathIsEmpty = pathIsEmpty
        vc.onAtRootChange = onAtRootChange
        vc.onHealStalePath = onHealStalePath
        if becameActive || (isActive && !pathIsEmpty) {
            DispatchQueue.main.async { [weak vc] in vc?.syncDepth(allowHeal: becameActive) }
        }
    }

    final class ObserverVC: UIViewController {
        var wasActive = false
        var pathIsEmpty = true
        var onAtRootChange: ((Bool) -> Void)?
        var onHealStalePath: (() -> Void)?
        private var fgObserver: NSObjectProtocol?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isHidden = true
            view.isUserInteractionEnabled = false
            fgObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.syncDepth(allowHeal: true)
            }
        }

        deinit { if let fgObserver { NotificationCenter.default.removeObserver(fgObserver) } }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            if let coord = navigationController?.transitionCoordinator {
                coord.animate(alongsideTransition: nil) { [weak self] ctx in
                    // Extract `isCancelled` synchronously: UIKit's `_UIViewControllerTransitionCoordinator`
                    // holds an unretained `_mainContext` that is deallocated once the completion returns,
                    // so capturing `ctx` into `DispatchQueue.main.async` crashes with SIGSEGV in objc_msgSend.
                    let allowHeal = !ctx.isCancelled
                    DispatchQueue.main.async {
                        self?.syncDepth(allowHeal: allowHeal)
                    }
                }
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.syncDepth(allowHeal: false)
                }
            }
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            DispatchQueue.main.async { [weak self] in
                self?.syncDepth(allowHeal: true)
            }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            let count = navigationController?.viewControllers.count ?? 1
            if count > 1 {
                DispatchQueue.main.async { [weak self] in
                    self?.syncDepth(allowHeal: false)
                }
            }
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            DispatchQueue.main.async { [weak self] in
                self?.syncDepth(allowHeal: false)
            }
        }

        func syncDepth(allowHeal: Bool) {
            guard let nav = navigationController else { return }
            let count = nav.viewControllers.count
            let hasTransition = nav.transitionCoordinator != nil
            onAtRootChange?(count <= 1)
            if allowHeal && RootTabNavVisibility.shouldHealStalePath(navStackCount: count, pathIsEmpty: pathIsEmpty, hasActiveTransition: hasTransition) {
                onHealStalePath?()
            }
        }
    }
}

struct GlassTabBar: View {
    static let clearance: CGFloat = 72
    @Binding var selection: Int
    let items: [RootTabView.TabItem]
    var searchTag: Int? = nil
    var onReselect: (Int) -> Void = { _ in }
    @Namespace private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appVisualTheme) private var visualTheme
    @State private var capsuleStretching = false
    @State private var stretchToken = 0

    private var barContent: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(items) { item in
                    NavBarItem(
                        id: item.id,
                        title: item.title,
                        symbol: item.symbol,
                        on: item.id == selection,
                        height: 50,
                        ns: ns,
                        stretching: capsuleStretching,
                        vertical: false
                    ) { pick(item.id) }
                        .accessibilityIdentifier("tab.\(item.id)")
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .ymDockSurface(Capsule(style: .continuous))
            .animation(DS.geometryMotion(DS.continuityCapsule, reduce: reduceMotion), value: selection)

            if let searchTag {
                NavSearchButton(on: selection == searchTag, size: 60) { pick(searchTag) }
            }
        }
    }

    var body: some View {
        Group {
            if visualTheme == .liquidGlass {
                LiquidGlassGroup(spacing: 10) { barContent }
            } else {
                barContent
            }
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, 16)
        .padding(.bottom, -6)
    }

    private func pick(_ i: Int) {
        if i == selection {
            onReselect(i)
        } else {
            withAnimation(DS.motion(DS.continuityCapsule, reduce: reduceMotion)) {
                selection = i
            }
            triggerCapsuleStretch()
        }
    }

    private func triggerCapsuleStretch() {
        guard !reduceMotion else { return }
        stretchToken &+= 1
        let token = stretchToken
        withAnimation(.easeOut(duration: 0.14)) { capsuleStretching = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            guard stretchToken == token else { return }
            withAnimation(DS.continuityCapsule) { capsuleStretching = false }
        }
    }
}

/// One destination of the Yimeng-faithful tab bar / rail: hand-drawn double-pass crayon glyph + sliding obsidian/cream pill.
private struct NavBarItem: View {
    let id: Int
    let title: String
    let symbol: String
    let on: Bool
    let height: CGFloat
    let ns: Namespace.ID
    var stretching: Bool = false
    var vertical: Bool = false
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appVisualTheme) private var visualTheme

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                if let glyph = YMTabGlyph(rawValue: id) {
                    YMTabIcon(glyph: glyph, size: 21, active: on)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 17, weight: on ? .semibold : .regular))
                        .frame(height: 21)
                }
                Text(title).font(.system(size: 10, weight: on ? .bold : .medium))
            }
            .foregroundStyle(on ? YMTheme.accent(scheme) : YMTheme.fg(scheme).opacity(0.72))
            .frame(maxWidth: .infinity).frame(height: height)
            .background {
                if on {
                    let stretchX: CGFloat = (stretching && !reduceMotion) ? (vertical ? 0.85 : 1.15) : 1.0
                    let stretchY: CGFloat = (stretching && !reduceMotion) ? (vertical ? 1.15 : 0.85) : 1.0
                    let pill = Capsule(style: .continuous)
                        .fill(
                            visualTheme == .liquidGlass
                                ? (scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08))
                                : (scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.07))
                        )
                    if reduceMotion {
                        pill.transaction { $0.animation = nil }
                    } else {
                        pill
                            .scaleEffect(x: stretchX, y: stretchY)
                            .matchedGeometryEffect(id: "pill", in: ns)
                    }
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressScale(scale: 0.94))
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct NavSearchButton: View {
    let on: Bool
    let size: CGFloat
    var accessibilityID: String = "tab.search"
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            YMTabIcon(glyph: .search, size: 20, active: on)
                .frame(width: size, height: size)
                .ymDockSurface(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressScale(scale: 0.94))
        .accessibilityLabel("搜索")
        .accessibilityIdentifier(accessibilityID)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Vertical floating 72pt Yimeng-styled navigation rail for Expanded iPad / Stage Manager widths (>= 840pt).
struct GlassNavigationRail: View {
    @Binding var selection: Int
    let items: [RootTabView.TabItem]
    var searchTag: Int? = nil
    var onReselect: (Int) -> Void = { _ in }
    @Namespace private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appVisualTheme) private var visualTheme
    @State private var capsuleStretching = false
    @State private var stretchToken = 0

    private var railContent: some View {
        VStack(spacing: 12) {
            if let searchTag {
                NavSearchButton(on: selection == searchTag, size: 48, accessibilityID: "home.search") { pick(searchTag) }
            }
            Spacer(minLength: 8)
            VStack(spacing: 6) {
                ForEach(items) { item in
                    NavBarItem(
                        id: item.id,
                        title: item.title,
                        symbol: item.symbol,
                        on: item.id == selection,
                        height: 52,
                        ns: ns,
                        stretching: capsuleStretching,
                        vertical: true
                    ) { pick(item.id) }
                        .accessibilityIdentifier("tab.\(item.id)")
                }
            }
            .frame(width: 56)
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .ymDockSurface(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .animation(DS.geometryMotion(DS.continuityCapsule, reduce: reduceMotion), value: selection)
            Spacer(minLength: 8)
            if searchTag != nil {
                Color.clear.frame(height: 48)
            }
        }
    }

    var body: some View {
        Group {
            if visualTheme == .liquidGlass {
                LiquidGlassGroup(spacing: 12) { railContent }
            } else {
                railContent
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(width: 72, alignment: .leading)
        .padding(.vertical, 14)
    }

    private func pick(_ i: Int) {
        if i == selection {
            onReselect(i)
        } else {
            withAnimation(DS.motion(DS.continuityCapsule, reduce: reduceMotion)) {
                selection = i
            }
            triggerCapsuleStretch()
        }
    }

    private func triggerCapsuleStretch() {
        guard !reduceMotion else { return }
        stretchToken &+= 1
        let token = stretchToken
        withAnimation(.easeOut(duration: 0.14)) { capsuleStretching = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            guard stretchToken == token else { return }
            withAnimation(DS.continuityCapsule) { capsuleStretching = false }
        }
    }
}
