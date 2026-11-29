import SwiftUI

private struct HomeScrollChromeHiddenKey: EnvironmentKey {
    static let defaultValue = false
}

private struct AppTabBarVisibilitySetterKey: EnvironmentKey {
    static let defaultValue: (Bool) -> Void = { _ in }
}

extension EnvironmentValues {
    var homeScrollChromeHidden: Bool {
        get { self[HomeScrollChromeHiddenKey.self] }
        set { self[HomeScrollChromeHiddenKey.self] = newValue }
    }

    var setAppTabBarHidden: (Bool) -> Void {
        get { self[AppTabBarVisibilitySetterKey.self] }
        set { self[AppTabBarVisibilitySetterKey.self] = newValue }
    }
}

/// 五个可见根 Tab（搜索保留独立导航栈） + 窄屏底部悬浮玻璃胶囊 / 平板宽屏左侧悬浮玻璃导航轨（系统 TabBar 隐藏）。
/// 导航栏只在根页面显示；进入详情 / 播放器等二级页面时隐藏。
struct RootTabView: View {
    @State private var tab = Int(ProcessInfo.processInfo.environment["STV_TAB"] ?? "") ?? 0
    @State private var paths = [NavigationPath(), NavigationPath(), NavigationPath(), NavigationPath(), NavigationPath(), NavigationPath()]
    @State private var tabBarHidden = false
    @State private var playerTabBarHidden = false
    @State private var restoreTask: Task<Void, Never>?
    @AppStorage("stv.home.showFootballLive") private var showFootballLive = true

    static let allItems: [(Int, String, String)] = [
        (0, "首页", "house.fill"),
        (1, "TVBox", "tv.fill"),
        (2, "找剧", "square.grid.2x2.fill"),
        (4, "赛事", "sportscourt.fill"),
        (3, "我的", "person.crop.circle.fill")
    ]
    var body: some View {
        GeometryReader { geo in
            let metrics = LayoutMetrics(width: geo.size.width, height: geo.size.height)
            let navItems = Self.allItems.filter { $0.0 != 4 || showFootballLive }
            let showNav = paths[tab].isEmpty && !playerTabBarHidden
            let showBottomBar = showNav && !metrics.useRail && !tabBarHidden
            HStack(spacing: 0) {
                // The spring belongs to the bars alone: attached to the whole tree (as it was) every push and pop animated
                // the layout of all six navigation stacks.
                Group {
                    if showNav && metrics.useRail {
                        GlassNavigationRail(selection: $tab, items: navItems) { i in
                            if i == tab { paths[i] = NavigationPath() }
                        }
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                }
                .animation(DS.select, value: showNav && metrics.useRail)
                TabView(selection: $tab) {
                    Stack(path: $paths[0], reserveBottomBar: false) { HomeView() }.tag(0)
                    Stack(path: $paths[1]) { TVBoxHubView() }.tag(1)
                    Stack(path: $paths[2]) { CategoryView() }.tag(2)
                    Stack(path: $paths[3]) { ProfileView() }.tag(3)
                    Stack(path: $paths[4]) {
                        FootballLiveHomeView()
                            .navigationBarBackButtonHidden(true)
                            .navigationBarHidden(true)
                            .toolbar(.hidden, for: .navigationBar)
                    }.tag(4)
                    Stack(path: $paths[5]) { SearchView() }.tag(5)
                }
                .tint(STVTheme.accent)
                .environment(\.homeScrollChromeHidden, tabBarHidden)
                .environment(\.setAppTabBarHidden) { hidden in
                    playerTabBarHidden = hidden
                    if hidden {
                        restoreTask?.cancel()
                        tabBarHidden = false
                    }
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { value in
                            guard showNav && !metrics.useRail else { return }
                            let dy = value.translation.height
                            let dx = value.translation.width
                            guard abs(dy) > abs(dx) * 1.2 else { return }
                            if dy < -14 {
                                restoreTask?.cancel()
                                if !tabBarHidden { tabBarHidden = true }
                            } else if dy > 14 {
                                restoreTask?.cancel()
                                if tabBarHidden { tabBarHidden = false }
                            }
                        }
                        .onEnded { _ in
                            guard tabBarHidden else { return }
                            restoreTask?.cancel()
                            restoreTask = Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 450_000_000)
                                guard !Task.isCancelled else { return }
                                tabBarHidden = false
                            }
                        }
                )
                .overlay(alignment: .bottom) {
                    Group {
                        if showBottomBar {
                            GlassTabBar(selection: $tab, items: navItems) { i in
                                if i == tab { paths[i] = NavigationPath() }
                            }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .animation(DS.select, value: showBottomBar)
                }
                .compatOnChange(of: tab) { _ in
                    restoreTask?.cancel()
                    tabBarHidden = false
                }
                .compatOnChange(of: showFootballLive) { enabled in
                    if !enabled && tab == 4 {
                        tab = 0
                    }
                }
                .compatOnChange(of: showNav) { visible in
                    if !visible {
                        restoreTask?.cancel()
                        tabBarHidden = false
                    }
                }
            }
            .environment(\.layoutMetrics, metrics)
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
}

private struct Stack<V: View>: View {
    @Binding var path: NavigationPath
    var reserveBottomBar: Bool = true
    var hideNavigationBar: Bool = false
    @ViewBuilder var content: V
    @Namespace private var ns
    var body: some View {
        NavigationStack(path: $path) {
            content
                .toolbar(.hidden, for: .tabBar)
                .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: reserveBottomBar ? GlassTabBar.clearance : 0) }
                .routes()
        }
        .modifier(RootNavigationBarVisibility(hidden: hideNavigationBar))
        .environment(\.zoomNS, ns)
    }
}

private struct RootNavigationBarVisibility: ViewModifier {
    let hidden: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if hidden {
            content.toolbar(.hidden, for: .navigationBar)
        } else {
            content
        }
    }
}

struct GlassTabBar: View {
    static let clearance: CGFloat = 72
    @Binding var selection: Int
    let items: [(Int, String, String)]
    var searchTag: Int? = nil
    var onReselect: (Int) -> Void = { _ in }
    @Namespace private var ns
    var body: some View {
        LiquidGlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    ForEach(items.indices, id: \.self) { i in
                        NavBarItem(title: items[i].1, symbol: items[i].2, on: items[i].0 == selection, height: 48, ns: ns) { pick(items[i].0) }
                            .accessibilityIdentifier("tab.\(items[i].0)")
                    }
                }
                .padding(6)
                .liquidGlassCapsule(interactive: true)

                if let searchTag {
                    NavSearchButton(on: selection == searchTag, size: 60) { pick(searchTag) }
                }
            }
        }
        .frame(maxWidth: 420)
        .padding(.horizontal, 16)
        .padding(.bottom, -8)
    }

    private func pick(_ i: Int) {
        if i == selection { onReselect(i) } else { withAnimation(DS.select) { selection = i } }
    }
}

/// One destination of the tab bar / rail; the selection thumb slides between neighbours.
private struct NavBarItem: View {
    let title: String
    let symbol: String
    let on: Bool
    let height: CGFloat
    let ns: Namespace.ID
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 17, weight: on ? .semibold : .regular)).frame(height: 20)
                Text(title).font(.system(size: 11, weight: on ? .semibold : .medium))
            }
            .foregroundStyle(on ? STVTheme.accent : STVTheme.secondary)
            .frame(maxWidth: .infinity).frame(height: height)
            .background {
                if on {
                    Capsule(style: .continuous).fill(STVTheme.glassBorder).matchedGeometryEffect(id: "pill", in: ns)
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
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 19, weight: on ? .bold : .semibold))
                .foregroundStyle(on ? STVTheme.accent : STVTheme.text)
                .frame(width: size, height: size)
                .liquidGlass(Circle(), interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(PressScale(scale: 0.94))
        .accessibilityLabel("搜索")
        .accessibilityIdentifier("tab.search")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Vertical floating glass navigation rail for Expanded iPad / Stage Manager widths (>= 840pt).
struct GlassNavigationRail: View {
    @Binding var selection: Int
    let items: [(Int, String, String)]
    var searchTag: Int? = nil
    var onReselect: (Int) -> Void = { _ in }
    @Namespace private var ns
    var body: some View {
        LiquidGlassGroup(spacing: 12) {
            VStack(spacing: 12) {
                if let searchTag {
                    NavSearchButton(on: selection == searchTag, size: 56) { pick(searchTag) }
                }
                VStack(spacing: 6) {
                    ForEach(items.indices, id: \.self) { i in
                        NavBarItem(title: items[i].1, symbol: items[i].2, on: items[i].0 == selection, height: 56, ns: ns) { pick(items[i].0) }
                            .accessibilityIdentifier("tab.\(items[i].0)")
                    }
                }
                .padding(6)
                .liquidGlass(corner: 34, interactive: true)
                Spacer()
            }
        }
        .frame(width: 84)
        .padding(.vertical, 16)
        .padding(.leading, 8)
    }

    private func pick(_ i: Int) {
        if i == selection { onReselect(i) } else { withAnimation(DS.select) { selection = i } }
    }
}
