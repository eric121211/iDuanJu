import SwiftUI
import UIKit

struct FootballLeagueOption: Identifiable, Hashable, Codable, Sendable {
    let slug: String
    let name: String
    let region: String
    let abbreviation: String?
    var id: String { slug }
    var localizedName: String { Self.localizedName(for: slug, fallback: name) }

    static func localizedName(for slug: String?, fallback: String) -> String {
        guard let slug else { return fallback }
        return FootballLeagueLocalization.shared.name(for: slug) ?? fallback
    }

    func applyingPluginMetadata(_ metadata: FootballLeaguePluginMetadata?) -> FootballLeagueOption {
        guard let metadata else { return self }
        return FootballLeagueOption(
            slug: slug,
            name: metadata.name,
            region: metadata.region,
            abbreviation: metadata.abbreviation.isEmpty ? abbreviation : metadata.abbreviation
        )
    }

    init(slug: String, name: String, region: String, abbreviation: String? = nil) {
        self.slug = slug
        self.name = name
        self.region = region
        self.abbreviation = abbreviation
    }
}

private enum FootballLeagueCatalog {
    // These five domestic top divisions are permanent home filters. Their order is intentional
    // and must not depend on ESPN's directory response or the user's optional league settings.
    static let fixedSlugs = ["eng.1", "esp.1", "ger.1", "ita.1", "fra.1"]
    static let fixedOptions: [FootballLeagueOption] = [
        .init(slug: "eng.1", name: "English Premier League", region: "Other"),
        .init(slug: "esp.1", name: "La Liga", region: "Other"),
        .init(slug: "ger.1", name: "Bundesliga", region: "Other"),
        .init(slug: "ita.1", name: "Serie A", region: "Other"),
        .init(slug: "fra.1", name: "Ligue 1", region: "Other")
    ]

    // ESPN supplies optional competitions; the five fixed leagues are always available offline.
    static let fallback: [FootballLeagueOption] = fixedOptions + [
        .init(slug: "uefa.champions", name: "UEFA Champions League", region: "Other"),
        .init(slug: "uefa.europa", name: "UEFA Europa League", region: "Other"),
        .init(slug: "fifa.world", name: "FIFA World Cup", region: "Other"),
        .init(slug: "usa.1", name: "Major League Soccer", region: "Other"),
        .init(slug: "chn.1", name: "Chinese Super League", region: "Other")
    ]

    static let defaultEnabled = fixedSlugs + [
        "uefa.champions", "uefa.europa", "fifa.world", "usa.1"
    ]
}

/// 赛事直播状态红点：详情页与紧凑比分条共用同一套轻量闪烁动画。
private struct FootballLivePulseDot: View {
    @State private var isPulsing = false

    var size: CGFloat = 6

    var body: some View {
        Circle()
            .fill(Color.red)
            .frame(width: size, height: size)
            // 固定布局尺寸，只闪烁透明度，避免缩放造成红点视觉位置左右漂移。
            .opacity(isPulsing ? 0.38 : 1)
            .animation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true), value: isPulsing)
            .onAppear { isPulsing = true }
            .accessibilityHidden(true)
    }
}

/// 圆形玻璃图标按钮：首页筛选/日历、详情刷新等统一使用，和全局悬浮控件一致。
private struct FootballGlassIconButton: View {
    let icon: String
    var size: CGFloat = 40
    let label: String
    let identifier: String
    var hint: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size >= 44 ? 17 : 15, weight: .semibold))
                .foregroundStyle(STVTheme.secondary)
                .frame(width: size, height: size)
                .liquidGlass(Circle(), interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(PressScale(scale: 0.94))
        .accessibilityLabel(label)
        .accessibilityHint(hint ?? "")
        .accessibilityIdentifier(identifier)
    }
}

/// 详情页顶部暖色顶光：与首页 AmbientGlow 使用同一套颜色。
private struct FootballWarmTopGlow: View {
    var body: some View {
        let colors = STVTheme.ambientWarm
        RadialGradient(
            stops: [
                .init(color: colors[0], location: 0),
                .init(color: colors[1], location: 0.36),
                .init(color: colors[1].opacity(0), location: 0.72)
            ],
            center: UnitPoint(x: 0.25, y: -0.08),
            startRadius: 0,
            endRadius: 380
        )
        .allowsHitTesting(false)
    }
}

/// 收集日期条中每个日期按钮的布局，用于按住拖动时按位置选择日期。
private struct FootballDateChipFrameKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}


/// 首页赛事分组：把「正在直播 / 即将开始 / 已结束 / 其他」表达成数据，
/// 让每组的视图身份保持稳定，比赛换组时必然重建卡片。
private struct FootballMatchSection: Identifiable {
    let id: String
    let title: String
    let isLive: Bool
    let matches: [FootballLiveMatch]
}


@MainActor
struct FootballLiveHomeView: View {
    /// 日期条星期固定用中文：`weekday(.wide)` 会跟随设备区域设置输出英文。
    private static let weekdayCN = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    @StateObject private var store: FootballLiveStore
    @State private var scheduler: FootballLiveScheduler
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.rootTabActive) private var rootTabActive
    @Environment(\.appNavigationPath) private var appNavigationPath
    @State private var selectedLeague = "all"
    @State private var selectedMatchFilter: FootballMatchListFilter = .all
    /// 固定头仅保留标题行；联赛/分类/日期行随内容正常滚动，无收起状态。
    /// 左右滑切日期时排除的手势起点区域（联赛/分类/日期条三行，global→滚动坐标系）。
    @State private var swipeExclusionRows: [String: CGRect] = [:]
    @State private var selectedDate = Calendar.current.startOfDay(for: Date())
    /// Keep the home date pinned to "today" across local midnight and timezone changes.
    @State private var selectedDateFollowsToday = true
    @State private var observedTimeZoneIdentifier = TimeZone.autoupdatingCurrent.identifier
    /// Time-driven display state and clock interpolation. Network polling stays independent.
    @State private var displayNow = Date()
    @State private var datePickerDraft = Calendar.current.startOfDay(for: Date())
    /// 日期条固定的五天窗口基准；按住拖动选择时不随选中日期跳动。
    @State private var dateStripAnchor = Calendar.current.startOfDay(for: Date())
    @State private var dateChipFrames: [Int: CGRect] = [:]
    /// 标题行实测高度：滚动内容以其为顶部内边距。初值为估算，compatOnSize 首帧校正。
    @State private var headerHeight: CGFloat = 62
    /// 足球图标旋转角：仅用户主动加载期间由 Task 步进（每 225ms 90°，0.9s/圈）。
    @State private var ballSpinAngle: Double = 0
    @State private var didScrubDateStrip = false
    /// 滑动赛事列表时暂时屏蔽比赛卡片点击，避免松手误进详情页。
    @State private var isSwipingList = false
    @State private var isDatePickerPresented = false
    @State private var isLeagueManagerPresented = false
    @State private var leagueOptions = FootballLeagueCatalog.fallback
    @State private var hasLoadedLeagueCatalog = false
    @AppStorage("football.live.enabledLeagueSlugs")
    private var enabledLeagueSlugs = FootballLeagueCatalog.defaultEnabled.joined(separator: ",")

    private var leagues: [FootballLeagueOption] {
        let enabled = Set(enabledLeagueSlugs.split(separator: ",").map(String.init))
        let fixed = FootballLeagueCatalog.fixedOptions
        let fixedSlugs = Set(FootballLeagueCatalog.fixedSlugs)
        let optional = leagueOptions.filter {
            !fixedSlugs.contains($0.slug) && enabled.contains($0.slug)
        }
        return fixed + optional
    }

    init() {
        let store = FootballLiveStore.shared
        _store = StateObject(wrappedValue: store)
        _scheduler = State(initialValue: FootballLiveScheduler(store: store))
    }

    /// Query identity is always the full enabled set for the selected date.
    /// League tabs only filter the already-loaded day snapshot: switching tabs must not
    /// issue ESPN requests or change the cache key. The set must also not depend on
    /// whether the league directory has finished loading, otherwise restart changes it.
    private var selectedSlugs: [String] {
        let fixed = FootballLeagueCatalog.fixedSlugs
        let fixedSet = Set(fixed)
        let enabled = Set(enabledLeagueSlugs.split(separator: ",").map(String.init))
        let optional = enabled.subtracting(fixedSet).sorted()
        return (fixed + optional).filter { ESPNFootballProvider.isValidLeagueSlug($0) }
    }

    private var queryDate: Date {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: selectedDate)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        return utc.date(from: parts) ?? selectedDate
    }

    private var dayMatches: [FootballLiveMatch] {
        let matches = FootballLiveStore.matches(onLocalDate: selectedDate, from: store.matches)
        // 缺少开球时间的比赛只归入“今天”，避免切到任意日期都重复出现。
        guard !Calendar.current.isDateInToday(selectedDate) else { return matches }
        return matches.filter { $0.kickoffAt != nil }
    }

    /// League tabs are a local filter over the day snapshot loaded for all enabled leagues.
    private var leagueMatches: [FootballLiveMatch] {
        guard selectedLeague != "all" else { return dayMatches }
        return dayMatches.filter { $0.leagueSlug == selectedLeague }
    }

    private var visibleMatches: [FootballLiveMatch] {
        leagueMatches.filter { selectedMatchFilter.includes($0, now: displayNow) }.sorted {
            let liveA = [.live, .halftime, .extraTime, .penalties].contains($0.displayState(now: displayNow))
            let liveB = [.live, .halftime, .extraTime, .penalties].contains($1.displayState(now: displayNow))
            if liveA != liveB { return liveA }
            switch ($0.kickoffAt, $1.kickoffAt) {
            case let (a?, b?): return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.id < $1.id
            }
        }
    }

    private var liveMatches: [FootballLiveMatch] {
        visibleMatches.filter { $0.isLiveWindow(now: displayNow) }
    }

    private var upcomingMatches: [FootballLiveMatch] {
        visibleMatches.filter { $0.isUpcomingWindow(now: displayNow) }
    }

    private var finishedMatches: [FootballLiveMatch] {
        visibleMatches.filter { $0.displayState(now: displayNow) == .finished }
    }

    private var otherMatches: [FootballLiveMatch] {
        visibleMatches.filter {
            let state = $0.displayState(now: displayNow)
            return ![.scheduled, .finished].contains(state)
                && !$0.isLiveWindow(now: displayNow)
                && !$0.isUpcomingWindow(now: displayNow)
        }
    }

    /// 分组是数据，不是视图条件：每组的身份是常量 id，比赛换组等于从某个列表移入另一个列表，
    /// 永远以新数据重建卡片。若把分组写成 `if !xxx.isEmpty { ... }`，条件块一消失一出现，
    /// SwiftUI 只能按位置复用旧视图，就会出现“已开球仍显示未开始”。
    private var matchSections: [FootballMatchSection] {
        [
            FootballMatchSection(id: "live", title: "正在直播", isLive: true, matches: liveMatches),
            FootballMatchSection(id: "upcoming", title: "即将开始", isLive: false, matches: upcomingMatches),
            FootballMatchSection(id: "finished", title: "已结束", isLive: false, matches: finishedMatches),
            FootballMatchSection(id: "other", title: "其他赛事", isLive: false, matches: otherMatches),
        ].filter { !$0.matches.isEmpty }
    }

    @ViewBuilder
    private func matchSectionTitle(_ title: String, count: Int, live: Bool = false) -> some View {
        HStack(spacing: 8) {
            if live {
                Circle().fill(Color.red).frame(width: 7, height: 7)
            } else {
                RoundedRectangle(cornerRadius: 2).fill(STVTheme.accentLine).frame(width: 4, height: 15)
            }
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(STVTheme.text)
            Text(count.formatted())
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(STVTheme.tertiary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(STVTheme.glass, in: Capsule())
            Spacer()
        }
        .padding(.top, 5)
        .padding(.bottom, 1)
    }

    @ViewBuilder
    private func matchLink(_ match: FootballLiveMatch) -> some View {
        // 用带守卫的按钮代替 NavigationLink：横向滑动切换日期松手时不会误触发进入详情页。
        Button {
            guard !isSwipingList else { return }
            appNavigationPath.wrappedValue.append(match)
        } label: {
            FootballMatchCard(match: match, now: displayNow)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!isSwipingList)
    }

    /// 固定悬浮头部：仅「赛事中心」标题行。

    /// 固定悬浮头部：仅保留「赛事中心」标题行；联赛行、比赛分类、日期条随内容正常滚动。
    /// 分类行区域测量键：列表左右滑切日期时，排除手势起点落在联赛/分类/日期条三行内的滑动。
    private struct FootballHomeRowFrameKey: PreferenceKey {
        static var defaultValue: [String: CGRect] { [:] }
        static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
            value.merge(nextValue()) { $1 }
        }
    }

    private var homeFixedHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "soccerball")
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(STVTheme.accent)
                    // 仅用户主动刷新/重试时旋转（步进角度+线性动画链，不用 repeatForever，
                    // 规避其被状态打断后残留旋转的问题）；后台轮询不点亮图标。
                    .rotationEffect(.degrees(ballSpinAngle))
                    .animation(.linear(duration: 0.225), value: ballSpinAngle)
                    .task(id: store.isUserLoading) {
                        guard store.isUserLoading else {
                            // 结束旋转时补完当前整圈：直接停会留在 90/180/270，
                            // 让图标一直歪着显示。
                            if ballSpinAngle.truncatingRemainder(dividingBy: 360) != 0 {
                                ballSpinAngle = (ballSpinAngle / 360).rounded(.up) * 360
                            }
                            return
                        }
                        while !Task.isCancelled, store.isUserLoading {
                            ballSpinAngle += 90
                            try? await Task.sleep(nanoseconds: 225_000_000)
                        }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text("赛事中心")
                        .font(.system(size: 25, weight: .bold, design: .rounded))
                        .foregroundStyle(STVTheme.text)
                        .accessibilityIdentifier("football.home.title")
                    Text("MATCH CENTER")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(1.6)
                        .foregroundStyle(STVTheme.tertiary)
                }
                Spacer(minLength: 8)
                FootballGlassIconButton(
                    icon: "slider.horizontal.3",
                    label: "联赛管理",
                    identifier: "football.home.leagueButton"
                ) { isLeagueManagerPresented = true }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background { LiquidEdgeFade() }
        .compatOnSize { size in
            guard size.height > 0, abs(size.height - headerHeight) > 0.5 else { return }
            headerHeight = size.height
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("football.home.header")
    }

    var body: some View {
        // 只固定「赛事中心」标题行；联赛分类、比赛分类与日期条随内容正常滚动，
        // 与比赛卡片保持同一滚动节奏，无收起/展开的状态切换。
        ZStack(alignment: .top) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 12) {
                        // 联赛行：随内容滚动。
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                leagueChip("全部", value: "all")
                                ForEach(leagues) { league in
                                    leagueChip(league.localizedName, value: league.slug)
                                }
                            }
                        }
                        .accessibilityIdentifier("football.home.leagueFilters")
                        .background {
                            GeometryReader { geo in
                                Color.clear.preference(
                                    key: FootballHomeRowFrameKey.self,
                                    value: ["league": geo.frame(in: .named("football.home.scroll"))]
                                )
                            }
                        }

                        // 比赛分类行：随内容滚动。
                        HStack(alignment: .center, spacing: 8) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    matchFilterChip(.all, count: leagueMatches.count)
                                    matchFilterChip(.live, count: leagueMatches.filter {
                                        $0.isLiveWindow(now: displayNow)
                                    }.count)
                                    matchFilterChip(.upcoming, count: leagueMatches.filter { $0.isUpcomingWindow(now: displayNow) }.count)
                                    matchFilterChip(.finished, count: leagueMatches.filter { $0.displayState(now: displayNow) == .finished }.count)
                                }
                            }
                            .accessibilityIdentifier("football.home.statusFilters")
                        }
                        .background {
                            GeometryReader { geo in
                                Color.clear.preference(
                                    key: FootballHomeRowFrameKey.self,
                                    value: ["status": geo.frame(in: .named("football.home.scroll"))]
                                )
                            }
                        }

                        // 日期条：随内容滚动。
                        HStack(spacing: 6) {
                            ForEach(-2...2, id: \.self) { offset in
                                if let day = Calendar.current.date(byAdding: .day, value: offset, to: dateStripAnchor) {
                                    dateChip(day: day, offset: offset)
                                }
                            }
                            FootballGlassIconButton(
                                icon: "calendar",
                                size: 44,
                                label: "选择比赛日期",
                                identifier: "football.home.dateButton",
                                hint: "打开日历选择其他比赛日期"
                            ) {
                                datePickerDraft = selectedDate
                                isDatePickerPresented = true
                            }
                        }
                        .coordinateSpace(name: "football.dateStrip")
                        .onPreferenceChange(FootballDateChipFrameKey.self) { dateChipFrames = $0 }
                        .simultaneousGesture(dateStripScrubGesture)
                        .accessibilityIdentifier("football.home.dateSelector")
                        .background {
                            GeometryReader { geo in
                                Color.clear.preference(
                                    key: FootballHomeRowFrameKey.self,
                                    value: ["dateStrip": geo.frame(in: .named("football.home.scroll"))]
                                )
                            }
                        }

                        HStack(alignment: .firstTextBaseline) {
                            Text("赛事列表").font(.system(size: 18, weight: .bold)).foregroundStyle(STVTheme.text)
                            Spacer()
                            Text("当前筛选 \(visibleMatches.count) 场")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(STVTheme.tertiary)
                            let liveCount = visibleMatches.filter {
                                [.live, .halftime, .extraTime, .penalties].contains($0.displayState(now: displayNow))
                            }.count
                            if liveCount > 0 {
                                HStack(spacing: 4) {
                                    Circle().fill(Color.red).frame(width: 6, height: 6)
                                    Text("\(liveCount) 场进行中")
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.red)
                                }
                            }
                        }
                        .padding(.top, 12)

                        // 最近一次刷新失败且手里还有旧数据时明确告知，
                        // 否则失败是静默的，用户会以为“下拉也不更新”而只能重启 App。
                        // 点击立即强制重试；后台退避轮询照常进行，成功后提示自动消失。
                        if store.isStale {
                            Button {
                                Task { await store.reconcile(leagueSlugs: selectedSlugs, date: queryDate) }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "wifi.exclamationmark")
                                        .font(.caption2.weight(.semibold))
                                    Text("实时数据刷新失败，点击重试")
                                        .font(.caption2)
                                }
                                .foregroundStyle(Color.red.opacity(0.7))
                            }
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .accessibilityIdentifier("football.home.staleHint")
                        }

                        if store.isLoading && store.matches.isEmpty {
                            ProgressView("正在加载赛事…").frame(maxWidth: .infinity).padding(.vertical, 48)
                        } else if visibleMatches.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "sportscourt.fill").font(.system(size: 36)).foregroundStyle(STVTheme.tertiary)
                                Text(selectedMatchFilter == .all ? "当天暂无赛事数据" : "当前筛选下暂无比赛")
                                    .font(.headline)
                                    .foregroundStyle(STVTheme.text)
                                Text(selectedMatchFilter == .all ? "可以切换联赛或日期查看赛程" : "试试切换赛事状态或联赛筛选")
                                    .font(.footnote).foregroundStyle(STVTheme.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 44)
                            .background(STVTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .strokeBorder(STVTheme.cardBorder, lineWidth: 1)
                            }
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(matchSections) { section in
                                    matchSectionTitle(section.title, count: section.matches.count, live: section.isLive)
                                    ForEach(section.matches) { match in
                                        // Rebuild the card when ESPN advances its state so a
                                        // moved fixture cannot keep rendering the old "未开始"
                                        // snapshot after it has become live.
                                        matchLink(match).id("\(match.id)|\(match.state.rawValue)")
                                    }
                                }
                            }
                        }

                        if let error = store.lastError {
                            Text("部分赛事数据暂不可用：\(error)").font(.footnote).foregroundStyle(STVTheme.tertiary)
                        }
                        if store.isStale {
                            Label("当前显示缓存数据，正在尝试更新", systemImage: "clock.arrow.circlepath")
                                .font(.footnote).foregroundStyle(STVTheme.tertiary)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 28)
                }
                // 顶部让出标题行高度：内容初始位于标题下方。
                .padding(.top, headerHeight + 8)
            }
            .accessibilityIdentifier("football.home.scrollView")
            .coordinateSpace(name: "football.home.scroll")
            .onPreferenceChange(FootballHomeRowFrameKey.self) { swipeExclusionRows = $0 }
            // 横向滑动：滑切日期（排除联赛/分类/日期条三行）+ 卡片误触屏蔽。
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        if abs(value.translation.width) > 16,
                           abs(value.translation.width) > abs(value.translation.height) * 1.2 {
                            noteListHorizontalIntent()
                        }
                    }
                    .onEnded { value in
                        finishListPan(horizontal: value.translation.width, vertical: value.translation.height)
                        swipeToDateIfEligible(
                            start: value.startLocation,
                            horizontal: value.translation.width,
                            vertical: value.translation.height
                        )
                    }
            )
            .refreshable {
                // Authoritative reconciliation: cancel older single writes, replace the
                // full day, then hard-check every non-terminal fixture.
                await store.reconcile(leagueSlugs: selectedSlugs, date: queryDate)
            }

            homeFixedHeader
        }
        // 与 App 首页完全同源的暖橙环境光（含状态栏安全区）。
        .dsAmbient(cool: false)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .navigationBar)
        // 注册在 NavigationStack 内容层；value 导航会写入 Stack(path:) 绑定的路径。
        .navigationDestination(for: FootballLiveMatch.self) { match in
            FootballMatchDetailView(match: match, store: store)
        }
        .navigationDestination(for: FootballLeagueRef.self) { ref in
            FootballStandingsView(leagueSlug: ref.leagueSlug, title: ref.title)
        }
        .navigationDestination(for: FootballTeamRef.self) { ref in
            FootballTeamView(ref: ref)
        }
        .navigationDestination(for: FootballLiveLineSelectionRoute.self) { route in
            if let source = FootballLivePluginBridge.cachedSource(for: route.match) {
                FootballLiveLineSelectionView(match: route.match, source: source, matchDetail: route.detail)
            } else {
                FootballLiveLineSelectionUnavailableView(match: route.match)
            }
        }
        .navigationDestination(for: FootballPlayRoute.self) { route in
            VerticalPlayerView(
                series: route.series,
                startIndex: route.startIndex,
                footballMatch: route.match,
                footballDetail: route.detail,
                footballIsReplay: route.isReplay
            )
        }
        .sheet(isPresented: $isDatePickerPresented) {
            NavigationView {
                DatePicker(
                    "比赛日期",
                    selection: $datePickerDraft,
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                .labelsHidden()
                .padding(.horizontal, 12)
                .environment(\.calendar, Calendar.current)
                .environment(\.timeZone, TimeZone.autoupdatingCurrent)
                .navigationTitle("选择比赛日期")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { isDatePickerPresented = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("确定") {
                            selectDate(datePickerDraft, recenterStrip: true)
                            isDatePickerPresented = false
                        }
                    }
                    ToolbarItem(placement: .bottomBar) {
                        Button("今天") {
                            datePickerDraft = Calendar.current.startOfDay(for: Date())
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $isLeagueManagerPresented) {
            FootballLeagueManagerView(
                options: leagueOptions,
                enabledSlugs: $enabledLeagueSlugs,
                onRefreshCatalog: { await loadLeagueCatalog(forceRefresh: true) }
            )
        }
        .task { await loadLeagueCatalog() }
        .task {
            // Smooth kickoff transitions and locally interpolated match clocks without
            // tying them to network responses.
            while !Task.isCancelled {
                let now = Date()
                let timeZoneIdentifier = TimeZone.autoupdatingCurrent.identifier
                let timeZoneChanged = timeZoneIdentifier != observedTimeZoneIdentifier
                let localDayChanged = selectedDateFollowsToday
                    && !Calendar.current.isDate(selectedDate, inSameDayAs: now)
                if scenePhase == .active { displayNow = now }
                if timeZoneChanged { observedTimeZoneIdentifier = timeZoneIdentifier }
                if selectedDateFollowsToday, timeZoneChanged || localDayChanged {
                    let today = Calendar.current.startOfDay(for: now)
                    selectedDate = today
                    dateStripAnchor = today
                    datePickerDraft = today
                    reloadSelection()
                }
                do {
                    try await Task.sleep(nanoseconds: 10_000_000_000)
                } catch {
                    break
                }
            }
        }
        .onAppear {
            scheduler.configure(leagueSlugs: selectedSlugs, date: queryDate)
            scheduler.setForeground(scenePhase == .active)
            // 根容器会保留已访问过的 Tab；只有当前可见 Tab 才应发起轮询。
            scheduler.setVisible(rootTabActive)
        }
        .onDisappear {
            // 进入详情/播放器等二级页面时保持首页轮询，返回时不再重新加载整份赛程；
            // 只有离开赛事 Tab（导航栈为空）才停止。
            if appNavigationPath.wrappedValue.isEmpty {
                scheduler.stop()
            }
        }
        // League tabs filter the already-loaded day snapshot locally; no ESPN request.
        .onChange(of: selectedDate) { date in
            selectedDateFollowsToday = Calendar.current.isDateInToday(date)
            reloadSelection()
        }
        .onChange(of: enabledLeagueSlugs) { _ in
            if selectedLeague != "all", !leagues.contains(where: { $0.slug == selectedLeague }) {
                selectedLeague = "all"
            } else {
                reloadSelection()
            }
        }
        .onChange(of: scenePhase) { scheduler.setForeground($0 == .active) }
        .onChange(of: rootTabActive) { active in
            // 切到其他根 Tab 时暂停轮询；回到赛事页时立即校准当天缓存比分与状态。
            scheduler.setVisible(active)
        }
    }

    private func leagueChip(_ title: String, value: String) -> some View {
        let selected = selectedLeague == value
        return Button { selectedLeague = value } label: {
            Text(title).font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? STVTheme.onAccent : STVTheme.text)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Capsule().fill(selected ? STVTheme.accent : STVTheme.glass))
                .overlay(Capsule().strokeBorder(selected ? .clear : STVTheme.glassBorder, lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func matchFilterChip(_ filter: FootballMatchListFilter, count: Int) -> some View {
        let selected = selectedMatchFilter == filter
        return Button {
            withAnimation(DS.select) { selectedMatchFilter = filter }
        } label: {
            HStack(spacing: 5) {
                if filter == .live {
                    Circle().fill(selected ? STVTheme.onAccent : Color.red).frame(width: 6, height: 6)
                }
                Text(filter.title)
                Text(count.formatted())
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(selected ? STVTheme.onAccent.opacity(0.75) : STVTheme.tertiary)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(selected ? STVTheme.onAccent : STVTheme.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Capsule().fill(selected ? STVTheme.accent : STVTheme.glass))
            .overlay(Capsule().strokeBorder(selected ? .clear : STVTheme.glassBorder, lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 选中某一天。日期条默认保持当前五天窗口不动，只有选中日超出窗口时才整体平移一格，
    /// 避免点击某个星期后整条日期重新居中、导致下一次点击落到错误的日期上。
    private func selectDate(_ date: Date, recenterStrip: Bool) {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        if recenterStrip {
            dateStripAnchor = start
        } else if let delta = calendar.dateComponents([.day], from: dateStripAnchor, to: start).day {
            if delta < -2 {
                dateStripAnchor = calendar.date(byAdding: .day, value: delta + 2, to: dateStripAnchor) ?? start
            } else if delta > 2 {
                dateStripAnchor = calendar.date(byAdding: .day, value: delta - 2, to: dateStripAnchor) ?? start
            }
        }
        if start != selectedDate { selectedDate = start }
    }

    /// 单个星期按钮；选中态使用 iOS 原生玻璃质感。
    private func dateChip(day: Date, offset: Int) -> some View {
        let isSelected = Calendar.current.isDate(day, inSameDayAs: selectedDate)
        return Button {
            // 日期条按住拖动时松手也会触发按钮点击，这里跳过，避免刚拖到的日期被弹回起点。
            guard !didScrubDateStrip else { return }
            withAnimation(DS.select) {
                selectDate(day, recenterStrip: false)
            }
        } label: {
            VStack(spacing: 4) {
                Text(Calendar.current.isDateInToday(day) ? "今天" : Self.weekdayCN[Calendar.current.component(.weekday, from: day) - 1])
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(isSelected ? STVTheme.onAccent.opacity(0.82) : STVTheme.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(day.formatted(.dateTime.month(.twoDigits).day(.twoDigits)))
                    .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(isSelected ? STVTheme.onAccent : STVTheme.text)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background {
                if isSelected {
                    Capsule(style: .continuous)
                        .fill(Color.clear)
                        .liquidGlassCapsule(tone: .tinted(STVTheme.accent), interactive: true)
                }
            }
            .contentShape(Capsule())
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: FootballDateChipFrameKey.self,
                        value: [offset: proxy.frame(in: .named("football.dateStrip"))]
                    )
                }
            }
        }
        .buttonStyle(.plain)
    }

    /// 按住日期条（尤其是蓝色选中按钮）左右滑动，按手指位置选择日期。
    private var dateStripScrubGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let dx = abs(value.translation.width)
                let dy = abs(value.translation.height)
                // 纵向滚动优先，避免在日期条上滑动时误切换日期。
                if dy > 12, dy > dx { return }
                if dx > 8 { didScrubDateStrip = true }
                guard let day = dateForScrub(at: value.location.x) else { return }
                let start = Calendar.current.startOfDay(for: day)
                if start != selectedDate {
                    withAnimation(.spring(response: 0.14, dampingFraction: 0.85)) { selectedDate = start }
                }
            }
            .onEnded { _ in
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    didScrubDateStrip = false
                }
            }
    }

    private func dateForScrub(at x: CGFloat) -> Date? {
        guard !dateChipFrames.isEmpty else { return nil }
        // 只响应日期按钮范围，避免在日历按钮上拖动时误选日期。
        let minX = dateChipFrames.values.map(\.minX).min() ?? 0
        let maxX = dateChipFrames.values.map(\.maxX).max() ?? 0
        guard x >= minX - 8, x <= maxX + 8 else { return nil }
        if let hit = dateChipFrames.first(where: { $0.value.minX <= x && x <= $0.value.maxX }) {
            return Calendar.current.date(byAdding: .day, value: hit.key, to: dateStripAnchor)
        }
        guard let nearest = dateChipFrames.min(by: { abs($0.value.midX - x) < abs($1.value.midX - x) }) else {
            return nil
        }
        return Calendar.current.date(byAdding: .day, value: nearest.key, to: dateStripAnchor)
    }

    /// 横向意图明确后临时屏蔽比赛卡片点击，避免滑动松手误触发进入详情页。
    private func noteListHorizontalIntent() {
        if !isSwipingList { isSwipingList = true }
    }

    /// 列表手势结束：仅复位误触屏蔽；日期切换不再由列表横滑触发（统一走日期条）。
    private func finishListPan(horizontal: CGFloat, vertical: CGFloat) {
        // 日期条上的按住拖动可能尚未复位，保持其状态清理。
        if didScrubDateStrip {
            didScrubDateStrip = false
        }
        // 延迟复位，确保同一次松手不会在复位后再次触发卡片点击。
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            isSwipingList = false
        }
    }

    /// 列表左右滑切换日期：向左滑 = 后一天，向右滑 = 前一天。
    /// 手势起点落在联赛分类 / 比赛分类 / 日期条三行内时不切换——这些行有自己的横向滚动
    /// 与拖动语义（滑联赛 chips / 滑状态 chips / 日期条 scrub），避免误触与双切换。
    private func swipeToDateIfEligible(start: CGPoint, horizontal: CGFloat, vertical: CGFloat) {
        guard !didScrubDateStrip,
              abs(horizontal) > 70,
              abs(horizontal) > abs(vertical) * 2.0 else { return }
        for frame in swipeExclusionRows.values where frame.contains(start) { return }
        DS.tick()
        let direction = horizontal < 0 ? 1 : -1
        if let next = Calendar.current.date(byAdding: .day, value: direction, to: selectedDate) {
            selectDate(next, recenterStrip: false)
        }
    }

    private func reloadSelection() {
        let slugs = selectedSlugs
        // 切换日期/联赛时先同步换上已请求过的内存快照，避免出现“暂无赛事”的空档。
        store.activate(leagueSlugs: slugs, date: queryDate)
        scheduler.configure(leagueSlugs: slugs, date: queryDate)
        if slugs.isEmpty {
            // Clearing every league must also clear the previous query's visible snapshot.
            Task { await store.load(leagueSlugs: [], date: queryDate) }
        }
    }

    private func loadLeagueCatalog(forceRefresh: Bool = false) async {
        guard forceRefresh || !hasLoadedLeagueCatalog else { return }
        hasLoadedLeagueCatalog = true

        // 联赛中文名称、简称和地区由直播插件提供；插件读取失败不影响 ESPN 赛程。
        let pluginCatalog = await FootballLiveJSProvider.leagueCatalog()
        FootballLeagueLocalization.shared.update(pluginCatalog)

        let fixedSlugs = Set(FootballLeagueCatalog.fixedSlugs)
        let fixed = FootballLeagueCatalog.fixedOptions.map {
            $0.applyingPluginMetadata(pluginCatalog[$0.slug])
        }
        leagueOptions = fixed + FootballLeagueCatalog.fallback
            .filter { !fixedSlugs.contains($0.slug) }
            .map { $0.applyingPluginMetadata(pluginCatalog[$0.slug]) }

        do {
            let loaded = try await ESPNFootballProvider().fetchLeagueCatalog(forceRefresh: forceRefresh)
            guard !loaded.isEmpty else { return }

            let mapped = loaded.map { $0.applyingPluginMetadata(pluginCatalog[$0.slug]) }
            leagueOptions = fixed + mapped.filter { !fixedSlugs.contains($0.slug) }

            let known = Set(leagueOptions.map(\.slug))
            let saved = Set(enabledLeagueSlugs.split(separator: ",").map(String.init))
            // Only seed defaults when nothing has been saved. Rewriting a non-empty
            // saved set from the catalog would change the cache key on every restart
            // (before vs. after the directory loads) and invalidate day snapshots.
            if saved.isEmpty {
                let defaults = Set(FootballLeagueCatalog.defaultEnabled)
                    .union(FootballLeagueCatalog.fixedSlugs)
                    .intersection(known)
                enabledLeagueSlugs = leagueOptions
                    .map(\.slug)
                    .filter { defaults.contains($0) }
                    .joined(separator: ",")
            }

            if selectedLeague != "all", !known.contains(selectedLeague) { selectedLeague = "all" }
            scheduler.configure(leagueSlugs: selectedSlugs, date: queryDate)
        } catch {
            // 允许下次出现时重试；已取得的插件目录仍用于固定联赛中文显示。
            hasLoadedLeagueCatalog = false
        }
    }

}


private struct FootballLeagueManagerView: View {
    let options: [FootballLeagueOption]
    @Binding var enabledSlugs: String
    let onRefreshCatalog: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isRefreshingCatalog = false
    @State private var searchText = ""

    private var enabled: Set<String> {
        Set(enabledSlugs.split(separator: ",").map(String.init))
            .union(FootballLeagueCatalog.fixedSlugs)
    }

    private var enabledCatalogCount: Int {
        enabled.intersection(Set(options.map(\.slug))).count
    }

    private var regions: [String] {
        let order = ["欧洲", "亚洲", "非洲", "北美洲", "南美洲", "大洋洲", "洲际赛事 / 国家队", "其他地区"]
        return Array(Set(filteredOptions.map(\.region))).sorted {
            let a = order.firstIndex(of: $0) ?? order.count
            let b = order.firstIndex(of: $1) ?? order.count
            return a == b ? $0.localizedCompare($1) == .orderedAscending : a < b
        }
    }

    private var filteredOptions: [FootballLeagueOption] {
        guard !searchText.isEmpty else { return options }
        return options.filter {
            $0.localizedName.localizedCaseInsensitiveContains(searchText) ||
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.slug.localizedCaseInsensitiveContains(searchText) ||
            ($0.abbreviation?.localizedCaseInsensitiveContains(searchText) ?? false) ||
            $0.region.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("ESPN 足球联赛目录").font(.headline)
                        Text("共 \(options.count) 个联赛 · 已启用 \(enabledCatalogCount) 个")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 18) {
                        Button("全部启用") { set(leagues: filteredOptions, enabled: true) }
                        Button("全部关闭") { set(leagues: filteredOptions, enabled: false) }
                    }
                    .font(.subheadline)
                    Text("目录来自 ESPN 足球联赛索引；联赛中文名称、简称和地区由直播插件提供。只有启用的联赛会显示在首页导航，并参与赛程和比分请求。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        Task {
                            isRefreshingCatalog = true
                            await onRefreshCatalog()
                            isRefreshingCatalog = false
                        }
                    } label: {
                        HStack {
                            if isRefreshingCatalog {
                                ProgressView().padding(.trailing, 4)
                                Text("正在更新联赛目录…")
                            } else {
                                Label("刷新 ESPN 联赛目录", systemImage: "arrow.clockwise")
                            }
                        }
                    }
                    .disabled(isRefreshingCatalog)
                }

                ForEach(regions, id: \.self) { region in
                    let leagues = filteredOptions.filter { $0.region == region }
                    if !leagues.isEmpty {
                        Section {
                            ForEach(leagues) { league in
                                Toggle(isOn: binding(for: league)) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(league.localizedName)
                                        Text(
                                            FootballLeagueCatalog.fixedSlugs.contains(league.slug)
                                                ? "\(league.slug) · 固定联赛"
                                                : [league.slug, league.abbreviation].compactMap { $0 }.joined(separator: " · ")
                                        )
                                        .font(.caption2.monospaced()).foregroundStyle(.tertiary)
                                    }
                                }
                                .disabled(FootballLeagueCatalog.fixedSlugs.contains(league.slug))
                            }
                        } header: {
                            HStack {
                                Text("\(region) · \(leagues.count)")
                                Spacer()
                                let allEnabled = Set(leagues.map(\.slug)).isSubset(of: enabled)
                                Button(allEnabled ? "全部关闭" : "全部启用") {
                                    set(leagues: leagues, enabled: !allEnabled)
                                }
                                .font(.caption)
                                .textCase(nil)
                            }
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "搜索地区、联赛名称或代码")
            .navigationTitle("联赛管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func set(leagues: [FootballLeagueOption], enabled shouldEnable: Bool) {
        var updated = enabled
        for league in leagues {
            if shouldEnable { updated.insert(league.slug) }
            else { updated.remove(league.slug) }
        }
        updated.formUnion(FootballLeagueCatalog.fixedSlugs)
        enabledSlugs = options.map(\.slug).filter { updated.contains($0) }.joined(separator: ",")
    }

    private func binding(for league: FootballLeagueOption) -> Binding<Bool> {
        Binding(
            get: { enabled.contains(league.slug) },
            set: { shouldEnable in
                var updated = enabled
                guard !FootballLeagueCatalog.fixedSlugs.contains(league.slug) else { return }
                if shouldEnable { updated.insert(league.slug) }
                else { updated.remove(league.slug) }
                updated.formUnion(FootballLeagueCatalog.fixedSlugs)
                enabledSlugs = options.map(\.slug).filter { updated.contains($0) }.joined(separator: ",")
            }
        )
    }
}

private enum FootballMatchListFilter: String, CaseIterable {
    case all
    case live
    case upcoming
    case finished

    var title: String {
        switch self {
        case .all: "全部"
        case .live: "进行中"
        case .upcoming: "未开始"
        case .finished: "已结束"
        }
    }

    func includes(_ match: FootballLiveMatch, now: Date) -> Bool {
        switch self {
        case .all: return true
        case .live: return match.isLiveWindow(now: now)
        case .upcoming: return match.isUpcomingWindow(now: now)
        case .finished: return match.displayState(now: now) == .finished
        }
    }
}

struct FootballMatchCard: View {
    let match: FootballLiveMatch
    let now: Date

    init(match: FootballLiveMatch, now: Date = Date()) {
        self.match = match
        self.now = now
    }

    private var displayState: FootballLiveMatchState { match.displayState(now: now) }

    private var isLive: Bool {
        [.live, .halftime, .extraTime, .penalties].contains(displayState)
    }

    private var statusColor: Color {
        if isLive { return .red }
        switch displayState {
        case .finished: return STVTheme.secondary
        case .scheduled: return STVTheme.secondary
        case .postponed, .cancelled, .suspended: return .orange
        default: return STVTheme.secondary
        }
    }

    private func redCardCount(for team: FootballLiveTeam) -> Int {
        match.events.filter { $0.kind == .redCard && $0.teamID == team.id }.count
    }

    var body: some View {
        VStack(spacing: 10) {
            competitionHeader

            HStack(alignment: .center, spacing: 8) {
                teamColumn(match.homeTeam)

                VStack(spacing: 6) {
                    if displayState == .scheduled {
                        Text("VS")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(STVTheme.tertiary)
                        Text(kickoffDisplayText(match))
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(STVTheme.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    } else {
                        HStack(spacing: 8) {
                            Text(match.homeScore.map(String.init) ?? "–")
                            Text(":").foregroundStyle(STVTheme.tertiary)
                            Text(match.awayScore.map(String.init) ?? "–")
                        }
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(STVTheme.text)
                        if let clock = footballLiveClockText(match, now: now) {
                            FootballLiveMinuteLabel(
                                text: clock,
                                isRunning: isLive && displayState != .halftime,
                                font: .caption.weight(.semibold),
                                color: statusColor
                            )
                        }
                        if let shootout = match.shootoutScore {
                            let winnerName = shootout.home == shootout.away
                                ? nil
                                : (shootout.home > shootout.away ? match.homeTeam.displayName : match.awayTeam.displayName)
                            let label = displayState == .finished
                                ? winnerName.map { "点球 \(shootout.displayText) · \($0)胜" } ?? "点球 \(shootout.displayText)"
                                : "点球 \(shootout.displayText)"
                            Text(label)
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(STVTheme.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        // 无进行中时钟时（中场休息/中断/已完赛等）回显比赛日期与时间，保持卡片视觉平衡。
                        if footballLiveClockText(match, now: now) == nil, let dateText = matchDateText(match) {
                            Text(dateText)
                                .font(.caption2.weight(.medium).monospacedDigit())
                                .foregroundStyle(STVTheme.tertiary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                }
                .frame(minWidth: 82)

                teamColumn(match.awayTeam)
            }
            .padding(.vertical, 2)

        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(STVTheme.card.shadow(.drop(color: STVTheme.shadowSoft, radius: 12, y: 7)))
                .overlay(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [statusColor.opacity(isLive ? 0.10 : 0.045), .clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(isLive ? Color.red.opacity(0.24) : STVTheme.cardBorder, lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("football.matchCard.\(match.id)")
    }

    private var competitionHeader: some View {
        HStack(spacing: 7) {
            competitionLogo
            let englishLeagueName = match.competitionDisplayName ?? match.competition.name
            let chineseLeagueName = FootballLeagueOption.localizedName(
                for: match.leagueSlug, fallback: englishLeagueName
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(chineseLeagueName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(STVTheme.secondary)
                    .lineLimit(1)
                if chineseLeagueName != englishLeagueName {
                    Text(englishLeagueName)
                        .font(.caption2)
                        .foregroundStyle(STVTheme.tertiary)
                        .lineLimit(1)
                }
            }
            if let season = match.seasonLabel {
                Text(season)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(STVTheme.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                // 固定预留红点槽位：非直播时只隐藏，不移除，避免日期切换/状态变化时文字与红点横向跳动。
                ZStack {
                    if isLive {
                        FootballLivePulseDot(size: 6)
                    }
                }
                .frame(width: 6, height: 6)

                Text(scoreStatusText(match))
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            // 状态胶囊内部宽度固定，右侧始终贴齐卡片边缘，红点位置不受状态文案长度影响。
            .frame(width: 60, alignment: .leading)
            .foregroundStyle(statusColor)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(statusColor.opacity(0.10), in: Capsule())
        }
    }

    @ViewBuilder
    private var competitionLogo: some View {
        FootballLogoView(url: match.competition.logoURL, size: 18, placeholder: "trophy")
    }

    private func teamColumn(_ team: FootballLiveTeam) -> some View {
        VStack(spacing: 6) {
            FootballLogoView(url: team.logoURL, size: 38)
                // 红牌角标叠在队徽右下角，不再单独占一行高度。
                .overlay(alignment: .bottomTrailing) {
                    redCardBadge(for: team)
                        .offset(x: 7, y: 4)
                }
            VStack(spacing: 1) {
                Text(team.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .foregroundStyle(STVTheme.text)
                if let english = team.displayEnglishName {
                    Text(english)
                        .font(.system(size: 10))
                        .foregroundStyle(STVTheme.tertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func redCardBadge(for team: FootballLiveTeam) -> some View {
        let count = redCardCount(for: team)
        if count > 0 {
            HStack(spacing: 2) {
                Image(systemName: "rectangle.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.red)
                if count > 1 {
                    Text("\(count)")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 3)
            .padding(.vertical, 1.5)
            .background(STVTheme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(STVTheme.cardBorder, lineWidth: 0.6))
            .accessibilityLabel("\(count) 张红牌")
        }
    }

    /// 未开始比赛的开球时间，显示在 VS 下方。
    private func kickoffDisplayText(_ match: FootballLiveMatch) -> String {
        guard let kickoff = match.kickoffAt else { return "时间待定" }
        let calendar = Calendar.current
        let time = FootballLiveDateFormatter.string(
            from: kickoff,
            pattern: "HH:mm",
            timeZone: .autoupdatingCurrent
        ) ?? ""
        if calendar.isDateInToday(kickoff) { return "今天 \(time)" }
        if calendar.isDateInTomorrow(kickoff) { return "明天 \(time)" }
        let day = FootballLiveDateFormatter.string(
            from: kickoff,
            pattern: "MM-dd",
            timeZone: .autoupdatingCurrent
        ) ?? ""
        return "\(day) \(time)"
    }

    /// 无进行中时钟时卡片展示的比赛日期与时间（中场休息、中断、已完赛等）。
    private func matchDateText(_ match: FootballLiveMatch) -> String? {
        FootballLiveDateFormatter.string(
            from: match.kickoffAt,
            pattern: "MM-dd HH:mm",
            timeZone: .autoupdatingCurrent
        )
    }

    private func scoreStatusText(_ match: FootballLiveMatch) -> String {
        return switch displayState {
        case .live: "直播中"
        case .halftime: "中场休息"
        case .extraTime: "加时赛"
        case .penalties: "点球大战"
        case .finished: "完场"
        default: statusText(match)
        }
    }

    private func statusText(_ match: FootballLiveMatch) -> String {
        if match.isKickoffDelayed { return "延迟开球" }
        return switch displayState {
        case .scheduled: "未开始"
        case .live: match.interpolatedClock(now: now) ?? "进行中"
        case .halftime: "中场"
        case .extraTime: match.interpolatedClock(now: now) ?? "加时"
        case .penalties: "点球"
        case .suspended: "比赛中断"
        case .postponed: "比赛延期"
        case .cancelled: "比赛取消"
        case .finished: "完场"
        case .unknown: match.rawStatus ?? "状态未知"
        }
    }
}

/// 线路选择页只承接插件已经匹配出的线路，不重新执行赛事匹配。
private struct FootballLiveLineSelectionRoute: Hashable {
    let match: FootballLiveMatch
    let detail: FootballLiveMatchDetail?
}

/// 赛事播放路由：播放器沿用共享播放器，但比赛上下文留在赛事模块内，
/// 因此不需要在主程序的 `Route` 里新增赛事专用分支。
private struct FootballPlayRoute: Hashable {
    let series: HGSeries
    let startIndex: Int
    let match: FootballLiveMatch
    let detail: FootballLiveMatchDetail?
    let isReplay: Bool
}

/// 比分下方只显示进行中的比赛时钟；状态统一放在右上角徽标里，
/// 避免「中场休息」「完场」等在同一张比分卡上重复出现。
private func footballLiveClockText(_ match: FootballLiveMatch, now: Date = Date()) -> String? {
    switch match.displayState(now: now) {
    case .live, .extraTime, .penalties:
        return match.interpolatedClock(now: now)
    default:
        return nil
    }
}

/// Live minute label whose apostrophe pulses while the match is actually running.
/// The minutes are static; only the trailing minute mark animates, so the score and
/// clock remain readable while the card still signals "in progress".
private struct FootballLiveMinuteLabel: View {
    let text: String
    let isRunning: Bool
    let font: Font
    let color: Color

    var body: some View {
        if isRunning, let parts = Self.split(text) {
            HStack(spacing: 0) {
                Text(parts.minutes)
                    .font(font)
                    .foregroundStyle(color)
                TimelineView(.periodic(from: .now, by: 0.85)) { context in
                    let phase = Int(context.date.timeIntervalSinceReferenceDate / 0.85)
                    Text(parts.mark)
                        .font(font)
                        .foregroundStyle(color)
                        .opacity(phase.isMultiple(of: 2) ? 1 : 0.15)
                }
            }
            .monospacedDigit()
        } else {
            Text(text)
                .font(font)
                .foregroundStyle(color)
                .monospacedDigit()
        }
    }

    private static func split(_ value: String) -> (minutes: String, mark: String)? {
        let marks: [Character] = ["′", "'", "’"]
        guard let last = value.last, marks.contains(last) else { return nil }
        let minutes = String(value.dropLast())
        guard !minutes.isEmpty else { return nil }
        return (minutes, String(last))
    }
}

private struct FootballMatchScoreHero: View {
    let match: FootballLiveMatch
    let attendance: Int?
    let accessibilityID: String
    /// 详情页在卡片左上角叠加融合式返回控件，联赛行相应右移避免遮挡。
    let leadingInset: CGFloat
    /// 详情页顶部使用无圆角、无描边的平铺样式，与下方选项卡直接相接。
    let isFullBleed: Bool
    /// 详情页使用浅色表面：背景、文字和图标都按浅色风格绘制。
    let isLightSurface: Bool
    /// 两队当前联赛排名（来自 summary 自带积分榜快照），nil 不显示徽章。
    let homeRank: Int?
    let awayRank: Int?
    let detailEvents: [FootballLiveEvent]?
    private var shootoutScore: FootballLiveShootoutScore? {
        // 官方 shootoutScore 最可靠，优先于事件统计（细则可能只包含命中）。
        if let home = match.homeShootoutScore, let away = match.awayShootoutScore {
            return FootballLiveShootoutScore(home: home, away: away)
        }
        let scoreboardAttempts = match.events.filter(\.isShootoutAttempt)
        let detailAttempts = (detailEvents ?? []).filter(\.isShootoutAttempt)
        // Detail may return an empty/partial event list; do not let it hide richer scoreboard events.
        let preferredEvents = detailAttempts.count > scoreboardAttempts.count
            ? (detailEvents ?? [])
            : match.events
        return FootballLiveShootoutScore.make(
            events: preferredEvents,
            homeTeamID: match.homeTeam.id,
            awayTeamID: match.awayTeam.id
        )
    }
    /// 排名徽章点击 → 完整积分榜页。
    var onOpenStandings: (() -> Void)? = nil
    /// 队徽/队名点击 → 球队页。
    var onOpenTeam: ((FootballLiveTeam) -> Void)? = nil
    @State private var displayNow = Date()

    init(
        match: FootballLiveMatch,
        attendance: Int? = nil,
        accessibilityID: String = "football.scoreHeader",
        leadingInset: CGFloat = 0,
        isFullBleed: Bool = false,
        isLightSurface: Bool = false,
        homeRank: Int? = nil,
        awayRank: Int? = nil,
        detailEvents: [FootballLiveEvent]? = nil,
        onOpenStandings: (() -> Void)? = nil,
        onOpenTeam: ((FootballLiveTeam) -> Void)? = nil
    ) {
        self.match = match
        self.attendance = attendance
        self.accessibilityID = accessibilityID
        self.leadingInset = leadingInset
        self.isFullBleed = isFullBleed
        self.isLightSurface = isLightSurface
        self.homeRank = homeRank
        self.awayRank = awayRank
        self.detailEvents = detailEvents
        self.onOpenStandings = onOpenStandings
        self.onOpenTeam = onOpenTeam
    }

    private var onSurfacePrimary: Color { isLightSurface ? .primary : .white }
    private var onSurfaceSecondary: Color { isLightSurface ? .secondary : .white.opacity(0.82) }
    private var onSurfaceTertiary: Color { isLightSurface ? .secondary.opacity(0.85) : .white.opacity(0.68) }
    private var onSurfaceFaint: Color { isLightSurface ? .secondary.opacity(0.75) : .white.opacity(0.62) }

    /// 展示态：开球已过但接口仍是“未开始”时按进行中展示，与首页分组/计数保持同一判定。
    private var displayState: FootballLiveMatchState { match.displayState(now: displayNow) }

    private var isLive: Bool {
        [.live, .halftime, .extraTime, .penalties].contains(displayState)
    }

    private func redCardCount(for team: FootballLiveTeam) -> Int {
        match.events.filter { $0.kind == .redCard && $0.teamID == team.id }.count
    }

    @ViewBuilder
    private func redCardBadge(for team: FootballLiveTeam) -> some View {
        let count = redCardCount(for: team)
        if count > 0 {
            HStack(spacing: 2) {
                Image(systemName: "rectangle.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.red)
                if count > 1 {
                    Text("\(count)")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 3)
            .padding(.vertical, 1.5)
            .background(isLightSurface ? Color.white : Color.black.opacity(0.75), in: Capsule())
            .overlay(Capsule().strokeBorder(onSurfaceFaint.opacity(0.45), lineWidth: 0.6))
            .accessibilityLabel("\(count) 张红牌")
        }
    }

    private var topStatus: String {
        switch displayState {
        case .live: "直播中"
        case .halftime: "中场"
        case .extraTime: "加时"
        case .penalties: "点球"
        default: statusName
        }
    }

    private var statusName: String {
        if match.isKickoffDelayed { return "延迟开球" }
        return switch displayState {
        case .scheduled: "未开始"
        case .live: "进行中"
        case .halftime: "中场休息"
        case .extraTime: "加时赛"
        case .penalties: "点球大战"
        case .suspended: "比赛中断"
        case .postponed: "比赛延期"
        case .cancelled: "比赛取消"
        case .finished: "完场"
        case .unknown: "状态未知"
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 7) {
                FootballLogoView(
                    url: match.competition.logoURL,
                    size: 18,
                    placeholder: "trophy",
                    placeholderColor: onSurfaceSecondary
                )
                VStack(alignment: .leading, spacing: 2) {
                    let leagueName = FootballLeagueOption.localizedName(
                        for: match.leagueSlug, fallback: match.competition.name
                    )
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(leagueName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(onSurfacePrimary)
                            .lineLimit(1)
                            .accessibilityIdentifier("football.detail.navigationTitle")
                    }
                    if leagueName != match.competition.name {
                        Text(match.competition.name)
                            .font(.system(size: 10))
                            .foregroundStyle(onSurfaceTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    // 轮次数据不可靠，详情页仅显示赛季信息。
                    if let season = match.seasonLabel {
                        Text("\(season) 赛季")
                            .font(.system(size: 10))
                            .foregroundStyle(onSurfaceTertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                HStack(spacing: 5) {
                    if isLive { FootballLivePulseDot(size: 6) }
                    Text(topStatus).font(.caption.weight(.bold)).monospacedDigit()
                }
                .foregroundStyle(isLive ? Color.red : onSurfaceSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    (isLive ? Color.red : (isLightSurface ? Color.primary : Color.white))
                        .opacity(isLive ? 0.12 : (isLightSurface ? 0.07 : 0.14)),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        (isLive ? Color.red : (isLightSurface ? Color.primary : Color.white))
                            .opacity(isLive ? 0.26 : (isLightSurface ? 0.12 : 0.22)),
                        lineWidth: 0.8
                    )
                )
            }
            .padding(.leading, leadingInset)

            HStack(alignment: .center, spacing: 8) {
                team(match.homeTeam)
                VStack(spacing: 8) {
                    if displayState == .scheduled {
                        Text("VS")
                            .font(.system(size: 25, weight: .bold, design: .rounded))
                            .foregroundStyle(onSurfaceSecondary)
                    } else {
                        Text("\(match.homeScore.map(String.init) ?? "–") : \(match.awayScore.map(String.init) ?? "–")")
                            .font(.system(size: 39, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(onSurfacePrimary)
                            .minimumScaleFactor(0.8)
                            .lineLimit(1)
                    }
                    if let shootout = shootoutScore {
                        let winnerName = shootout.home == shootout.away
                            ? nil
                            : (shootout.home > shootout.away ? match.homeTeam.displayName : match.awayTeam.displayName)
                        let label = displayState == .finished
                            ? winnerName.map { "点球 \(shootout.displayText) · \($0)胜" } ?? "点球 \(shootout.displayText)"
                            : "点球 \(shootout.displayText)"
                        Text(label)
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(onSurfaceTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    if let clock = footballLiveClockText(match, now: displayNow) {
                        FootballLiveMinuteLabel(
                            text: clock,
                            isRunning: isLive && displayState != .halftime,
                            font: .caption.weight(.semibold),
                            color: isLive ? Color.red : onSurfaceSecondary
                        )
                    }
                    if let kickoff = FootballLiveDateFormatter.string(
                        from: match.kickoffAt,
                        pattern: "yyyy-MM-dd HH:mm",
                        timeZone: .autoupdatingCurrent
                    ) {
                        Text(kickoff)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(onSurfaceTertiary)
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                team(match.awayTeam)
            }

            if !(match.venueName?.isEmpty ?? true) || attendance != nil {
                HStack(spacing: 10) {
                    if let venue = match.venueName, !venue.isEmpty {
                        Label(
                            [venue, match.venueCity].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                            systemImage: "mappin.and.ellipse"
                        )
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Spacer(minLength: 4)
                    if let attendance {
                        Label("现场观众：\(attendance.formatted())", systemImage: "person.2")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .font(.caption2)
                .foregroundStyle(onSurfaceFaint)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 20)
        .background {
            if isLightSurface {
                if isFullBleed {
                    // 详情页由固定头统一绘制背景（状态栏 + 比分头 + 紧凑条共用一层），
                    // 这里保持透明，避免两层渐变在状态栏与比分卡之间产生接缝。
                    Color.clear
                } else {
                    ZStack {
                        LinearGradient(colors: [STVTheme.bg, STVTheme.surface], startPoint: .top, endPoint: .bottom)
                        if isLive {
                            LinearGradient(
                                colors: [Color.red.opacity(0.08), .clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        } else {
                            FootballWarmTopGlow()
                        }
                    }
                }
            } else {
                stadiumBackdrop
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: isFullBleed ? 0 : 26, style: .continuous))
        .overlay {
            if !isFullBleed {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            }
        }
        .shadow(
            color: Color.black.opacity(isFullBleed ? 0 : 0.13),
            radius: isFullBleed ? 0 : 16,
            x: 0,
            y: isFullBleed ? 0 : 8
        )
        .accessibilityIdentifier(accessibilityID)
        .task {
            while !Task.isCancelled {
                displayNow = Date()
                do {
                    try await Task.sleep(nanoseconds: 10_000_000_000)
                } catch {
                    break
                }
            }
        }
    }

    private func team(_ team: FootballLiveTeam) -> some View {
        VStack(spacing: 8) {
            FootballLogoView(
                url: team.logoURL,
                size: 58,
                placeholderColor: isLightSurface ? Color.primary.opacity(0.3) : Color.white.opacity(0.55)
            )
            .overlay(alignment: .bottomTrailing) {
                redCardBadge(for: team)
                    .offset(x: 5, y: 3)
            }
            VStack(spacing: 2) {
                Text(team.displayName)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(onSurfacePrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                if let english = team.displayEnglishName {
                    Text(english)
                        .font(.system(size: 9))
                        .foregroundStyle(onSurfaceTertiary)
                        .multilineTextAlignment(.center)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .frame(maxWidth: .infinity)
            // 详情页预留独立排名行；徽章作为覆盖层，不参与球队名称宽度计算。
            .padding(.bottom, onOpenStandings == nil ? 0 : 20)
            .overlay(alignment: .bottom) {
                rankBadge(for: team)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { onOpenTeam?(team) }
        .accessibilityElement(children: .contain)
    }

    /// 联赛当前排名徽章；点击进入完整积分榜页。无排名数据时不显示。
    /// 排名徽章颜色：前三名区分色（第一名红色、第二名橙色、第三名琥珀金），其余用次级色。
    private func rankTint(_ rank: Int) -> Color {
        switch rank {
        case 1: return .red
        case 2: return .orange
        case 3: return Color(red: 0.72, green: 0.53, blue: 0.05)
        default: return onSurfaceSecondary
        }
    }

    @ViewBuilder
    private func rankBadge(for team: FootballLiveTeam) -> some View {
        if let rank = (team.id == match.homeTeam.id ? homeRank : awayRank), rank > 0 {
            Button {
                onOpenStandings?()
            } label: {
                let tint = rankTint(rank)
                Text("联赛第\(rank)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(tint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(tint.opacity(0.12), in: Capsule())
                    .overlay(Capsule().strokeBorder(tint.opacity(0.45), lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("football.detail.rankBadge.\(team.id == match.homeTeam.id ? "home" : "away")")
        }
    }

    private var stadiumBackdrop: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.025, green: 0.075, blue: 0.16),
                        Color(red: 0.045, green: 0.13, blue: 0.23),
                        Color(red: 0.025, green: 0.085, blue: 0.15)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                RadialGradient(
                    colors: [Color.blue.opacity(0.28), .clear],
                    center: .center,
                    startRadius: 8,
                    endRadius: max(width * 0.58, 180)
                )
                .frame(width: width * 1.25, height: height * 1.2)
                .position(x: width * 0.5, y: height * 0.18)
                Ellipse()
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
                    .frame(width: width * 1.42, height: height * 0.86)
                    .position(x: width * 0.5, y: height * 0.17)
                Ellipse()
                    .stroke(Color.white.opacity(0.07), lineWidth: 1)
                    .frame(width: width * 1.12, height: height * 0.68)
                    .position(x: width * 0.5, y: height * 0.2)
                HStack(spacing: 18) {
                    ForEach(0..<9, id: \.self) { _ in
                        Circle()
                            .fill(Color.white.opacity(0.8))
                            .frame(width: 2.5, height: 2.5)
                            .shadow(color: .white.opacity(0.85), radius: 5)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 9)
                VStack {
                    Spacer()
                    LinearGradient(
                        colors: [.clear, Color.green.opacity(0.13), Color.green.opacity(0.24)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: height * 0.34)
                }
                Rectangle()
                    .fill(Color.white.opacity(0.10))
                    .frame(height: 0.7)
                    .position(x: width * 0.5, y: height * 0.83)
            }
            .frame(width: width, height: height)
            .clipped()
        }
    }
}

private struct FootballLiveLineSelectionView: View {
    let match: FootballLiveMatch
    let source: FootballLivePluginBridge.Source
    let matchDetail: FootballLiveMatchDetail?
    @Environment(\.appNavigationPath) private var appNavigationPath
    @State private var selectedLineID: String?
    @State private var isStartingPlayback = false

    private var selectedLine: HGPlayLine? {
        source.detail.lines.first { $0.id == selectedLineID }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    if !appNavigationPath.wrappedValue.isEmpty {
                        appNavigationPath.wrappedValue.removeLast()
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回比赛详情")
                VStack(alignment: .leading, spacing: 2) {
                    Text("选择直播线路").font(.headline)
                    Text("确认信号源后开始播放").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    matchSummary
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("可用线路").font(.headline)
                            Spacer()
                            Text("\(source.detail.lines.count) 条")
                                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        if source.detail.lines.isEmpty {
                            VStack(spacing: 9) {
                                Image(systemName: "antenna.radiowaves.left.and.right.slash")
                                    .font(.system(size: 30))
                                    .foregroundStyle(.tertiary)
                                Text("暂无可用直播线路")
                                    .font(.subheadline.weight(.semibold))
                                Text("返回比赛详情刷新线路，或稍后重试")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 30)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                        } else {
                            ForEach(source.detail.lines, id: \.id) { line in
                                Button {
                                    selectedLineID = line.id
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: selectedLineID == line.id ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 25, weight: .medium))
                                            .foregroundStyle(selectedLineID == line.id ? Color.accentColor : Color.secondary)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(line.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                        }
                                        Spacer()
                                        if selectedLineID == line.id {
                                            Text("已选择")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 15)
                                    .background {
                                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                                            .fill(Color(uiColor: .secondarySystemGroupedBackground))
                                            .overlay {
                                                if selectedLineID == line.id {
                                                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                                                        .fill(Color.accentColor.opacity(0.075))
                                                }
                                            }
                                    }
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                                            .strokeBorder(
                                                selectedLineID == line.id ? Color.accentColor : Color.primary.opacity(0.055),
                                                lineWidth: selectedLineID == line.id ? 1.5 : 1
                                            )
                                    }
                                }
                                .buttonStyle(PressScale(scale: 0.985))
                                .accessibilityIdentifier("football.selectLine.\(line.id)")
                                .accessibilityValue(selectedLineID == line.id ? "已选择" : "未选择")
                            }
                        }
                    }
                }
                .padding(16)
                .padding(.bottom, 20)
            }
            .background(Color(uiColor: .systemGroupedBackground))

            VStack(spacing: 8) {
                Button {
                    guard let line = selectedLine, !isStartingPlayback else { return }
                    isStartingPlayback = true
                    PlayLinePrefs.set(line.id, for: source.series)
                    // Replace the temporary line-picker route with the player route.
                    // The shared player's back action then returns directly to match detail.
                    appNavigationPath.wrappedValue.removeLast()
                    appNavigationPath.wrappedValue.append(FootballPlayRoute(
                        series: source.series, startIndex: 0, match: match,
                        detail: matchDetail, isReplay: source.isReplay))
                } label: {
                    HStack(spacing: 8) {
                        if isStartingPlayback { ProgressView().tint(.white) }
                        Text("进入播放")
                        Image(systemName: "play.fill").font(.caption)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(selectedLine == nil ? Color.secondary.opacity(0.45) : Color.accentColor,
                                in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(PressScale(scale: 0.98))
                .disabled(selectedLine == nil || isStartingPlayback)
                .accessibilityIdentifier("football.confirmPlay")
                Text("播放将使用应用现有播放器")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .background {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            if selectedLineID == nil {
                let preferred = PlayLinePrefs.preferred(source.series)
                selectedLineID = source.detail.lines.first {
                    $0.id == preferred || $0.name == preferred
                }?.id ?? source.detail.lines.first?.id
            }
        }
        .accessibilityIdentifier("football.lineSelection")
    }

    private var matchSummary: some View {
        FootballMatchScoreHero(match: match, accessibilityID: "football.lineSelection.matchSummary")
    }

}

private struct FootballLiveLineSelectionUnavailableView: View {
    let match: FootballLiveMatch
    @Environment(\.appNavigationPath) private var appNavigationPath

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.largeTitle).foregroundStyle(.secondary)
            Text("线路数据已失效").font(.headline)
            Text("请返回比赛详情重新获取线路")
                .font(.footnote).foregroundStyle(.secondary)
            Button("返回比赛详情") {
                if !appNavigationPath.wrappedValue.isEmpty {
                    appNavigationPath.wrappedValue.removeLast()
                }
            }
            .font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityIdentifier("football.lineSelectionUnavailable")
    }
}

private enum FootballDetailTab: String, CaseIterable {
    case live = "直播"
    case overview = "概览"
    case events = "事件"
    case lineup = "阵容"
    case statistics = "数据"
    case commentary = "文字直播"
}

/// 收缩比分卡时不挂载系统下拉刷新，避免恢复大卡手势显示刷新指示器。
/// 展开态及播放器打开时保留下拉刷新能力。
private struct FootballDetailRefreshModifier: ViewModifier {
    let isEnabled: Bool
    let action: () async -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.refreshable(action: action)
        } else {
            content
        }
    }
}

/// 详情页收缩比分卡停在顶部时关闭 UIScrollView 的弹性回弹，
/// 避免下拉恢复比分卡时，固定 Tab 与详情内容之间被 ScrollView 的 bounce 拉开。
/// 只调整 bounce，不移除 pan gesture，因此外层恢复手势仍可正常识别。
private struct FootballDetailScrollBounceConfigurator: UIViewRepresentable {
    let isBounceEnabled: Bool

    func makeUIView(context: Context) -> BounceProbeView {
        let view = BounceProbeView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.isBounceEnabled = isBounceEnabled
        return view
    }

    func updateUIView(_ uiView: BounceProbeView, context: Context) {
        uiView.isBounceEnabled = isBounceEnabled
        uiView.applyToAncestorScrollView()
    }

    final class BounceProbeView: UIView {
        var isBounceEnabled = true {
            didSet {
                applyToAncestorScrollView()
            }
        }

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            applyToAncestorScrollView()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyToAncestorScrollView()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            applyToAncestorScrollView()
        }

        func applyToAncestorScrollView() {
            var ancestor = superview
            var depth = 0
            while let view = ancestor, depth < 16 {
                if let scrollView = view as? UIScrollView {
                    if scrollView.bounces != isBounceEnabled {
                        scrollView.bounces = isBounceEnabled
                    }
                    return
                }
                ancestor = view.superview
                depth += 1
            }
        }
    }
}

/// 详情页比分卡实测高度：供吸顶头布局使用。
private struct FootballDetailHeaderHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

@MainActor
struct FootballMatchDetailView: View {
    let match: FootballLiveMatch
    @ObservedObject var store: FootballLiveStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var pluginStore = PluginStore.shared
    /// 直播顶部淡红氛围的呼吸动画状态；只驱动背景透明度，不影响内容布局。
    @State private var liveBackgroundBreath = false
    @State private var liveProviderSources: [FootballLivePluginBridge.Source] = []
    /// 完赛宽限期结束后独立获取回放；与旧直播线路分开保存，避免互相覆盖。
    @State private var replayProviderSources: [FootballLivePluginBridge.Source] = []
    /// 线路列表最近一次成功刷新时间：线路区显示"更新于 HH:mm"，与失败/重试提示形成刷新闭环。
    @State private var lastSourcesUpdatedAt: Date?
    @State private var liveSourceLoading = false
    @State private var liveSourceRequestID: UUID?
    /// 当前线路加载任务；刷新、切换页面或离场时显式取消，避免旧 Provider 请求继续占用资源。
    @State private var liveSourceLoadTask: Task<Void, Never>?
    @State private var liveSourceError: String?
    @State private var selectedDetailTab: FootballDetailTab = .overview
    /// 0 = 比分卡完全展开，1 = 完全收缩为紧凑条；视觉随滚动连续变化，布局高度两档切换。
    @State private var headerProgress: CGFloat = 0
    /// 比分卡布局两档状态：长内容滚动或用户主动上滑时收缩；仅在顶部主动下拉才展开。
    @State private var headerLayoutCollapsed = false
    /// 打开播放器前的比分卡状态快照：关闭播放器时恢复原状态，不覆盖用户此前的收缩选择。
    @State private var headerStateBeforePlayer: (progress: CGFloat, isCollapsed: Bool)?
    /// 关闭播放器时暂时锁住刷新能力，直到比分卡恢复动画结束。
    @State private var isClosingInlinePlayer = false
    /// 收缩比分卡后的恢复手势/动画期间保持刷新关闭，防止同一手势重新挂载 refreshable。
    @State private var isRestoringHeader = false
    /// 比分卡/播放器布局过渡解锁任务；新状态变化会取消旧任务，避免旧延时误解锁。
    @State private var headerTransitionUnlockTask: Task<Void, Never>?
    /// 最近一次详情滚动偏移；短内容没有可滚动距离时，用于确认下拉手势发生在顶部。
    @State private var detailScrollOffsetY: CGFloat = 0
    /// 收缩比分卡时的下拉优先用于恢复；拦截同一次手势触发的详情刷新请求。
    @State private var suppressNextDetailRefresh = false
    /// 点击线路后在吸顶头下方内嵌播放的线路；非空即展开 16:9 播放器。
    @State private var inlineLine: HGPlayLine?
    /// 当前内嵌线路所属的 Provider；与线路一起决定播放内核与选中态。
    @State private var inlineSource: FootballLivePluginBridge.Source?
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.layoutMetrics) private var layoutMetrics
    /// 详情页根布局的实际尺寸：转屏时布局尺寸必然随窗口更新，
    /// 以宽高关系判定横竖屏，避免依赖 verticalSizeClass 单点判定在转屏时序异常时卡在横屏铺满无法恢复。
    @State private var detailRootSize: CGSize = .zero
    private var isDetailLandscape: Bool {
        if detailRootSize.width > 10, detailRootSize.height > 10 {
            return detailRootSize.width > detailRootSize.height
        }
        return verticalSizeClass == .compact || (layoutMetrics.isPad && layoutMetrics.isLandscape)
    }

    /// 一次滑动手势只切换一个 Tab，避免连续触发。
    @State private var didSwipeDetailTab = false
    @State private var detailHeaderExpandedHeight: CGFloat = 220
    @Environment(\.appNavigationPath) private var appNavigationPath

    init(match: FootballLiveMatch, store: FootballLiveStore) {
        self.match = match
        self.store = store
        let restored = FootballPiPSessionOwner.shared.selection(for: match.id)
        _inlineLine = State(initialValue: restored?.line)
        _inlineSource = State(initialValue: restored?.source)
        _headerProgress = State(initialValue: restored?.line == nil ? 0 : 1)
        _headerLayoutCollapsed = State(initialValue: restored?.line != nil)
    }

    private var currentMatch: FootballLiveMatch { store.match(id: match.id) ?? match }
    private var detail: FootballLiveMatchDetail? { store.matchDetails[currentMatch.providerEventID] }
    private var isLiveMatch: Bool {
        [.live, .halftime, .extraTime, .penalties].contains(currentMatch.displayState())
    }

    var body: some View {
        VStack(spacing: 0) {
            // 比分卡真实高度参与外层布局动画；Tab 固定紧贴比分卡下边缘。
            // 收缩/恢复时，比分卡、Tab 与详情视口整体同步移动，不会出现视觉缩放但布局脱节。
            VStack(spacing: 0) {
                detailPinnedHeader
                detailPinnedTabBar
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        Color.clear
                            .frame(height: 1)
                            .id("football.detail.contentTop")
                        matchDataPanel
                            .padding(.bottom, 28)
                    }
                    .compatScrollYContent()
                    .background {
                        // 收缩且停在详情顶部时禁止弹性下拉；展开、滚动中或播放器打开时恢复。
                        FootballDetailScrollBounceConfigurator(
                            isBounceEnabled: inlineLine != nil
                                || !headerLayoutCollapsed
                                || detailScrollOffsetY > 2
                                || isRestoringHeader
                                || isClosingInlinePlayer
                        )
                        .frame(width: 1, height: 1)
                        .opacity(0)
                    }
                }
                .accessibilityIdentifier("football.detail.scrollView")
                // 这里只跟踪详情内容的滚动偏移；固定 Tab 不参与滚动坐标。
                .compatOnScrollYContinuous { y in
                    guard y.isFinite else { return }
                    detailScrollOffsetY = y
                    let p = min(max(y / 110, 0), 1)
                    if abs(p - headerProgress) > 0.001 { headerProgress = p }
                    if !headerLayoutCollapsed, p > 0.6 {
                        headerLayoutCollapsed = true
                    }
                    // 不在滚动偏移回调中自动展开：普通回弹也可能产生负向偏移。
                    // 展开统一由下方明确的主动下拉手势完成，并校验播放器已关闭。
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10)
                        .onChanged { value in
                            let horizontal = value.translation.width
                            let vertical = value.translation.height
                            // 播放器打开时比分卡的收缩是强制布局，不代表普通收缩态：
                            // 下拉必须交给 refreshable 刷新当前 Tab，绝不标记为比分卡恢复手势。
                            if inlineLine != nil {
                                suppressNextDetailRefresh = false
                            } else if headerLayoutCollapsed,
                                      detailScrollOffsetY <= 2,
                                      vertical > 18,
                                      vertical > abs(horizontal) * 1.2 {
                                suppressNextDetailRefresh = true
                            } else if !headerLayoutCollapsed,
                                      vertical > 18,
                                      vertical > abs(horizontal) * 1.2 {
                                suppressNextDetailRefresh = false
                            }
                        }
                        .onEnded { value in
                            let horizontal = value.translation.width
                            let vertical = value.translation.height
                            // 明确的横向手势只切换一个 Tab。
                            if !didSwipeDetailTab,
                               abs(horizontal) > 70,
                               abs(horizontal) > abs(vertical) * 2.0 {
                                didSwipeDetailTab = true
                                DS.tick()
                                shiftDetailTab(horizontal < 0 ? 1 : -1)
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 220_000_000)
                                    didSwipeDetailTab = false
                                }
                                return
                            }
                            // 短内容没有足够滚动距离时，详情顶部明确上滑仍可收缩比分卡。
                            if inlineLine == nil,
                               !headerLayoutCollapsed,
                               detailScrollOffsetY <= 2,
                               vertical < -65,
                               abs(vertical) > abs(horizontal) * 2.0 {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
                                    headerProgress = 1
                                    headerLayoutCollapsed = true
                                }
                                return
                            }

                            // 收缩态且详情内容位于顶部时，下拉只恢复比分卡。
                            // refreshable 在收缩态卸载；恢复动画期间继续保持卸载，
                            // 确保这一次手势不会同时触发刷新。
                            if inlineLine == nil,
                               headerLayoutCollapsed,
                               detailScrollOffsetY <= 2,
                               vertical > 65,
                               vertical > abs(horizontal) * 2.0 {
                                headerTransitionUnlockTask?.cancel()
                                isRestoringHeader = true
                                suppressNextDetailRefresh = true
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
                                    headerProgress = 0
                                    headerLayoutCollapsed = false
                                }
                                scheduleHeaderTransitionUnlock()
                            }
                        }
                )
                .scrollIndicators(.hidden)
                .modifier(FootballDetailRefreshModifier(
                    // 只在直播 Tab 已无有效完赛缓存时关闭下拉刷新；概览、事件、阵容、数据等 Tab 不受影响。
                    isEnabled: !(selectedDetailTab == .live && isFinishedLiveSourceUnavailable) && (
                        inlineLine != nil ||
                        (!headerLayoutCollapsed && !isClosingInlinePlayer && !isRestoringHeader)
                    )
                ) {
                    // 播放器打开时保留当前 Tab 的刷新职责，不因播放器存在而混合数据源。
                    if inlineLine != nil {
                        suppressNextDetailRefresh = false
                        await refreshCurrentTab()
                        return
                    }
                    // 防御系统刷新回调与恢复动画交界处的竞态。
                    if isRestoringHeader || suppressNextDetailRefresh {
                        suppressNextDetailRefresh = false
                        return
                    }
                    await refreshCurrentTab()
                })
                .onChange(of: selectedDetailTab) { _ in
                    // Tab 固定；切换后只把详情内容滚动到顶部，不移动 Tab。
                    withAnimation(.easeInOut(duration: 0.22)) {
                        proxy.scrollTo("football.detail.contentTop", anchor: .top)
                    }
                }
            }
        }
        .coordinateSpace(name: "football.detail.root")
        .compatOnSize { detailRootSize = $0 }
        // 播放器常驻详情页顶层：竖屏定位到比分卡下方，横屏直接铺满，不重建、不换页面。
        .overlay {
            GeometryReader { geometry in
                if let line = inlineLine, let source = inlineSource {
                    FootballInlineLivePlayer(
                        match: currentMatch,
                        source: source,
                        line: line,
                        isFullscreen: isDetailLandscape,
                        chromeInsets: geometry.safeAreaInsets,
                        onClose: {
                            // 统一走关闭流程，恢复打开播放器前保存的比分卡展开/收缩状态。
                            closeInlinePlayer()
                        }
                    )
                    // 切换线路时销毁重建播放器（5573792 验证过的机制）：
                    // 新 coordinator 的 task 会采纳新偏好线路并从首个频道开播，保证流与 UI 同步。
                    .id("\(source.pluginID)#\(source.isReplay ? "replay:" : "live:")\(line.id)")
                    .frame(
                        width: isDetailLandscape
                            ? geometry.size.width + geometry.safeAreaInsets.leading + geometry.safeAreaInsets.trailing
                            : geometry.size.width,
                        height: isDetailLandscape
                            ? geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom
                            : geometry.size.width * 9.0 / 16.0
                    )
                    .offset(
                        // 横屏铺满时把黑底与画面一起延伸进安全区，避免边缘露出详情页；
                        // 竖屏 y=58：overlay 与吸顶头在同一容器坐标系（原点相同），
                        // 收缩比分条高 58，播放器由此精确落在比分条与 Tab 条之间的 16:9 占位区，
                        // 宽高也与占位区一致。不得叠加状态栏高度——overlay 原点已在状态栏下缘，
                        // 再加一次会让播放器整体下移约一倍状态栏高度，盖住下方 Tab 条。
                        x: isDetailLandscape ? -geometry.safeAreaInsets.leading : 0,
                        y: isDetailLandscape ? -geometry.safeAreaInsets.top : 58
                    )
                }
            }
        }
        .background {
            ZStack(alignment: .top) {
                LinearGradient(
                    colors: [STVTheme.bg, STVTheme.surface],
                    startPoint: .top,
                    endPoint: .bottom
                )
                if isLiveMatch {
                    // 整个详情页共用同一张纵向衰减的氛围层，避免固定 Tab 与滚动内容之间出现色带。
                    LinearGradient(
                        stops: [
                            .init(color: Color.red.opacity(liveBackgroundBreath ? 0.075 : 0.025), location: 0),
                            .init(color: Color.red.opacity(liveBackgroundBreath ? 0.035 : 0.012), location: 0.38),
                            .init(color: Color.red.opacity(liveBackgroundBreath ? 0.010 : 0.003), location: 0.72),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                } else {
                    FootballWarmTopGlow()
                }
            }
            .task(id: "\(isLiveMatch):\(reduceMotion)") {
                guard isLiveMatch, !reduceMotion else {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        liveBackgroundBreath = false
                    }
                    return
                }
                liveBackgroundBreath = false
                withAnimation(.easeInOut(duration: 3.0).repeatForever(autoreverses: true)) {
                    liveBackgroundBreath = true
                }
            }
            .ignoresSafeArea(edges: [.top, .bottom])
            .allowsHitTesting(false)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onDisappear {
            headerTransitionUnlockTask?.cancel()
            cancelLiveSourceRequest()
            store.cancelDetail(eventID: currentMatch.providerEventID)
            // 离开赛事详情页才恢复 App 默认竖屏；播放器子视图重建/切线路不再抢写方向状态。
            if inlineLine != nil || inlineSource != nil {
                OrientationGate.lockPortrait()
            }
        }
        .onChange(of: scenePhase) {
            if $0 != .active {
                cancelLiveSourceRequest()
            } else if inlineLine == nil,
                      let restored = FootballPiPSessionOwner.shared.selection(for: match.id) {
                // If the same detail view survived backgrounding, refresh its presentation
                // from the retained PiP session instead of relying on route reconstruction.
                // 已被用户主动关闭的播放器不再随前后台切换复活。
                inlineLine = restored.line
                inlineSource = restored.source
            }
        }
        // 线路刷新后若当前内嵌线路确实已不存在，则关闭播放器；
        // 比赛完赛时不因线路列表变化而中断正在播放的直播。
        .compatOnChange(of: liveLineSignature) { _ in
            guard currentMatch.state != .finished,
                  let line = inlineLine,
                  let source = inlineSource else { return }
            if !liveLineSignature.contains("\(source.pluginID)#\(line.id)") {
                closeInlinePlayer()
            }
        }
        .compatOnChange(of: currentMatch.state) { state in
            guard state == .finished else { return }
            // 完赛只切换生命周期，不清除刚才的直播线路；保留正在播放的会话和可重新进入的入口。
            if liveProviderSources.isEmpty {
                liveProviderSources = FootballLivePluginBridge.cachedLiveSources(for: currentMatch)
            }
            liveSourceError = nil
            cancelLiveSourceRequest()
        }
        .task(id: "\(currentMatch.id):\(currentMatch.state.rawValue):\(scenePhase == .active)") {
            guard scenePhase == .active, currentMatch.state == .finished else { return }

            // 比赛刚转为完赛、详情页重新进入或 App 从后台恢复时，立即尝试恢复赛后直播。
            // 不等待 3 小时计时器；请求策略会在宽限期内走 liveFallback，过期后走 replay。
            await loadLiveSources()
            guard !Task.isCancelled, scenePhase == .active else { return }

            let finishTime = FootballLiveSourceRequestPolicy.effectiveFinishedAt(for: currentMatch)
            let remaining = finishTime.addingTimeInterval(FootballLiveSourceRequestPolicy.postMatchGrace).timeIntervalSinceNow
            // 若首次进入时宽限期已过，上面的请求已经查询回放，不再重复请求。
            guard remaining > 0 else { return }
            do {
                try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            } catch {
                return
            }
            guard !Task.isCancelled, scenePhase == .active else { return }
            // 宽限期结束后仅触发一次回放查询；不做连续轮询。
            await loadLiveSources()
        }
        .task(id: "\(currentMatch.id):\(currentMatch.displayState().rawValue):\(currentMatch.finishedAt?.timeIntervalSince1970 ?? -1):\(scenePhase == .active):\(shouldStopFinishedDetailRefresh)") {
            // 完场超过直播线路宽限期后仍需加载一次详情赛果；只停止周期性刷新。
            async let initialDetail: Void = loadDetail(force: false)
            if shouldStopFinishedDetailRefresh {
                await initialDetail
            } else {
                async let initialMatch: Void = refreshCurrentMatch()
                _ = await (initialDetail, initialMatch)
            }
            while !Task.isCancelled, scenePhase == .active,
                  !shouldStopFinishedDetailRefresh,
                  let interval = detailRefreshInterval {
                do {
                    try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                } catch {
                    break
                }
                guard !Task.isCancelled, !shouldStopFinishedDetailRefresh else { break }
                // 详情/事件/文字直播自动更新，同时刷新比分头，保持与首页比分和进行时间一致。
                async let detailRefresh: Void = loadDetail(force: true)
                async let matchRefresh: Void = refreshCurrentMatch()
                _ = await (detailRefresh, matchRefresh)
            }
        }
        .task(id: "\(currentMatch.id):\(currentMatch.state.rawValue):\(currentMatch.kickoffAt?.timeIntervalSince1970 ?? -1)") {
            guard scenePhase == .active else { return }
            // 完赛赛事由独立的 3 小时宽限任务触发回放查询；这里仅负责未完赛线路加载。
            guard currentMatch.state != .finished else { return }
            await loadLiveSources()
            guard !Task.isCancelled,
                  case .notStarted = FootballLiveSourceRequestPolicy.availability(for: currentMatch),
                  let kickoff = currentMatch.kickoffAt else { return }
            let delay = kickoff.addingTimeInterval(-FootballLiveSourceRequestPolicy.leadTime).timeIntervalSinceNow
            guard delay > 0 else { return }
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            } catch {
                return
            }
            guard !Task.isCancelled, scenePhase == .active else { return }
            await loadLiveSources()
        }

    }

    /// 当前唯一赛事直播插件；线路提供方由插件内部聚合，不再由 App 单独管理。
    private var configuredLiveProviders: [InstalledPlugin] {
        guard let plugin = PluginStore.snapshot(FootballLivePluginBridge.pluginID),
              plugin.enabled,
              FootballLiveProviderCapability.isCompatible(plugin) else { return [] }
        return [plugin]
    }

    /// 调试用模拟线路作为一个独立 Provider，与真实 Provider 共用列表和播放器逻辑。
    private var mockLiveSource: FootballLivePluginBridge.Source? {
        guard FootballLiveMockLines.isEnabled, currentMatch.state != .finished else { return nil }
        return FootballLiveMockLines.source(for: currentMatch)
    }

    /// 当前详情页实际展示的直播源：模拟源优先，否则使用已启用 Provider 的缓存/请求结果。
    private var effectiveLiveSources: [FootballLivePluginBridge.Source] {
        if let mockLiveSource { return [mockLiveSource] }
        guard !configuredLiveProviders.isEmpty else { return [] }
        let enabled = Set(configuredLiveProviders.map(\.id))
        if currentMatch.state == .finished {
            let sources = liveSourceAvailability == .allowed ? liveProviderSources : replayProviderSources
            return sources.filter { enabled.contains($0.pluginID) }
        }
        return liveProviderSources.filter { enabled.contains($0.pluginID) }
    }

    /// 3 小时后回放优先，但旧直播线路仍保留为可手动尝试的「赛后直播」。
    private var retainedFinishedLiveSources: [FootballLivePluginBridge.Source] {
        guard currentMatch.state == .finished,
              liveSourceAvailability == .postMatchExpired else { return [] }
        let enabled = Set(configuredLiveProviders.map(\.id))
        return liveProviderSources.filter { enabled.contains($0.pluginID) }
    }

    /// 只有回放和保留的赛后直播线路都为空时，才锁定直播 Tab 的下拉刷新。
    private var isFinishedLiveSourceUnavailable: Bool {
        currentMatch.state == .finished &&
        liveSourceAvailability == .postMatchExpired &&
        effectiveLiveSources.isEmpty &&
        retainedFinishedLiveSources.isEmpty
    }

    private var liveSourceAvailability: FootballLiveSourceRequestAvailability {
        FootballLiveSourceRequestPolicy.availability(for: currentMatch)
    }

    /// 当前可用的直播线路：汇总所有 Provider，供「N 条线路」标签使用。
    private var availableLiveLines: [HGPlayLine] {
        (effectiveLiveSources + retainedFinishedLiveSources).flatMap { $0.detail.lines }
    }

    /// 复用直播线路策略中的完场时间与 3 小时宽限期。
    private var shouldStopFinishedDetailRefresh: Bool {
        guard currentMatch.state == .finished else { return false }
        return FootballLiveSourceRequestPolicy.availability(for: currentMatch) == .postMatchExpired
    }

    /// 完场后宽限期内每 5 分钟补充一次详情；超过 1 小时后停止。
    private var detailRefreshInterval: TimeInterval? {
        if currentMatch.state == .finished {
            return shouldStopFinishedDetailRefresh ? nil : 300
        }
        return FootballLiveScheduler.detailRefreshInterval(for: currentMatch.displayState())
    }

    /// 线路刷新后用于判断当前内嵌线路是否仍存在（Provider ID + 线路 ID）。
    private var liveLineSignature: [String] {
        (effectiveLiveSources + retainedFinishedLiveSources).flatMap { source in
            source.detail.lines.map { "\(source.pluginID)#\($0.id)" }
        }
    }

    private func providerDisplayName(_ source: FootballLivePluginBridge.Source) -> String {
        if source.pluginID == FootballLiveMockLines.pluginID { return "模拟直播源" }
        return pluginStore.plugins.first(where: { $0.id == source.pluginID })?.manifest.name ?? source.pluginID
    }

    private var liveSourceSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 直播区不再放独立刷新按钮，下拉详细内容即可刷新；长按线路数量胶囊可切换调试模拟线路。
            if !availableLiveLines.isEmpty {
                liveLineCountPill
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 1.2)
                            .onEnded { _ in toggleMockLiveLines() }
                    )
                    .padding(.top, 4)
                    .padding(.bottom, 8)
            }

            if !effectiveLiveSources.isEmpty || !retainedFinishedLiveSources.isEmpty {
                if currentMatch.state == .finished, liveSourceAvailability == .allowed {
                    liveProviderGroups(sources: effectiveLiveSources, heading: "赛后直播 · 颁奖及采访")
                } else if currentMatch.state == .finished {
                    if !effectiveLiveSources.isEmpty {
                        liveProviderGroups(sources: effectiveLiveSources, heading: "比赛回放")
                    } else {
                        liveEmptyState(
                            icon: "film",
                            title: "暂无可用回放线路",
                            message: "回放可能尚未生成，可下拉刷新重试"
                        )
                    }
                    if !retainedFinishedLiveSources.isEmpty {
                        liveProviderGroups(sources: retainedFinishedLiveSources, heading: "原直播线路 · 仍可尝试")
                    }
                } else {
                    liveProviderGroups(sources: effectiveLiveSources)
                }
                if liveSourceLoading, currentMatch.state == .finished, liveSourceAvailability == .postMatchExpired {
                    Text("正在查找比赛回放…")
                        .font(.caption2)
                        .foregroundStyle(STVTheme.tertiary)
                        .padding(.bottom, 6)
                }
                if !liveSourceLoading, let lastUpdated = lastSourcesUpdatedAt {
                    Text("线路更新于 \(lastUpdated.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(STVTheme.tertiary)
                        .padding(.bottom, 6)
                }
                if let liveSourceError {
                    Button {
                        Task { await loadLiveSources(force: true, manual: true) }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                            Text(liveSourceError)
                                .font(.caption2)
                                .foregroundStyle(STVTheme.tertiary)
                                .multilineTextAlignment(.leading)
                            Text("重试")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(STVTheme.accent)
                        }
                        .padding(.bottom, 15)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("football.liveSource.retry")
                }
            } else if liveSourceLoading {
                liveLoadingRow
            } else if liveSourceAvailability == .postMatchExpired {
                liveEmptyState(
                    icon: currentMatch.state == .finished ? "flag.checkered" : "clock",
                    title: currentMatch.state == .finished ? "暂无可用回放线路" : "直播线路已停止更新",
                    message: currentMatch.state == .finished
                        ? "回放可能尚未生成，可下拉刷新重试"
                        : "比赛结束后 3 小时内保留赛后直播线路"
                )
            } else if liveSourceAvailability == .notPlayable {
                liveEmptyState(
                    icon: "xmark.circle",
                    title: currentMatch.state == .cancelled ? "比赛已取消" : "比赛已延期",
                    message: "本场比赛不提供直播线路\n可继续查看比赛数据与事件"
                )
            } else if liveSourceAvailability == .kickoffUnknown {
                liveEmptyState(
                    icon: "info.circle",
                    title: "开赛时间待确认",
                    message: "确认开赛时间后会自动加载线路"
                )
            } else if configuredLiveProviders.isEmpty && mockLiveSource == nil {
                liveEmptyState(
                    icon: "puzzlepiece.extension",
                    title: "尚未添加直播源",
                    message: "请先在插件中心安装并启用赛事直播插件"
                )
            } else if liveSourceLoading {
                liveLoadingRow
            } else if let liveSourceError {
                Text(liveSourceError)
                    .font(.footnote)
                    .foregroundStyle(STVTheme.secondary)
                    .padding(.bottom, 15)
            } else if liveSourceAvailability == .notStarted {
                manualLiveLoadRow
            } else {
                liveEmptyState(
                    icon: "antenna.radiowaves.left.and.right.slash",
                    title: currentMatch.state == .finished ? "暂未发现赛后直播线路" : "暂无可用直播线路",
                    message: currentMatch.state == .finished
                        ? "3 小时宽限期结束后将自动查询比赛回放"
                        : "下拉刷新重试"
                )
            }
        }
        .accessibilityIdentifier("football.liveSourcePanel")
    }

    /// 按 Provider 分组展示线路，保留每个 Provider 的名称与失败隔离。
    private func liveProviderGroups(
        sources: [FootballLivePluginBridge.Source],
        heading: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let heading {
                Text(heading)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(STVTheme.secondary)
                    .padding(.top, 3)
            }
            ForEach(sources) { source in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Text(providerDisplayName(source))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(STVTheme.secondary)
                        if source.pluginID == FootballLiveMockLines.pluginID {
                            Text("模拟")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(STVTheme.onAccent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(STVTheme.accentWarm, in: Capsule())
                        }
                    }
                    liveLinesList(source: source)
                }
            }
        }
    }

    private var liveLineCountPill: some View {
        HStack(spacing: 5) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 11, weight: .semibold))
            Text(FootballLiveMockLines.isEnabled
                 ? "\(availableLiveLines.count) 条线路 · 模拟"
                 : "\(availableLiveLines.count) 条线路")
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(STVTheme.accent)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(STVTheme.accentSoft, in: Capsule())
        .accessibilityIdentifier("football.liveLineCount")
        .accessibilityLabel("\(availableLiveLines.count) 条线路")
    }

    /// 无线路/不可用时的空状态：图标 + 标题 + 说明，填充直播区的视觉空白。
    private func liveEmptyState(icon: String, title: String, message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 26))
                .foregroundStyle(STVTheme.tertiary)
                .padding(.bottom, 2)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(STVTheme.text)
            Text(message)
                .font(.caption)
                .foregroundStyle(STVTheme.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 22)
        .background(STVTheme.glass, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(STVTheme.glassBorder, lineWidth: 0.6)
        }
        .padding(.bottom, 15)
        .accessibilityIdentifier("football.liveEmptyState")
        // 无线路时保留隐藏调试入口：长按空状态开启/关闭模拟线路。
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 1.2)
                .onEnded { _ in toggleMockLiveLines() }
        )
    }

    /// Provider 匹配出的直播/回放线路，点击直接在详情页内嵌播放。
    /// 线路卡使用轻量独立底色；只调整线路卡片，不触碰比分头与原有 Tab 导航样式。
    private func liveLinesList(source: FootballLivePluginBridge.Source) -> some View {
        VStack(spacing: 10) {
            ForEach(source.detail.lines) { line in
                let isActive = inlineSource?.pluginID == source.pluginID
                    && inlineSource?.isReplay == source.isReplay
                    && inlineLine?.id == line.id
                let status = FootballLiveLineStatusStore.shared.status(
                    eventID: currentMatch.providerEventID,
                    lineID: "\(source.pluginID)#\(source.isReplay ? "replay:" : "live:")\(line.id)"
                ) ?? .normal
                let isReplay = source.isReplay
                let isLive = !isReplay && isActive && status == .normal
                Button {
                    playLiveLine(line, source: source)
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(isActive ? STVTheme.accent.opacity(0.12) : STVTheme.accent)
                                .frame(width: 38, height: 38)
                            Image(systemName: isActive ? "waveform" : "play.fill")
                                .font(.system(size: isActive ? 17 : 13, weight: .bold))
                                .foregroundStyle(isActive ? STVTheme.accent : .white)
                                .offset(x: isActive ? 0 : 1)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(line.name.isEmpty ? (isReplay ? "回放线路" : "直播线路") : line.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(STVTheme.text)
                                .lineLimit(1)
                            HStack(spacing: 7) {
                                if isLive {
                                    FootballLivePulseDot(size: 5)
                                }
                                Text(isReplay ? (isActive ? "正在播放回放" : "点击播放回放") : (isLive ? "正在直播" : "点击进入直播"))
                                    .font(.system(size: 11, weight: isLive ? .semibold : .regular))
                                    .foregroundStyle(isLive ? STVTheme.accent : STVTheme.tertiary)
                                Text(status.rawValue)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(status == .abnormal ? Color.red : Color.green)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(
                                        (status == .abnormal ? Color.red : Color.green).opacity(0.10),
                                        in: Capsule()
                                    )
                            }
                        }
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isActive ? STVTheme.accent.opacity(0.8) : STVTheme.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 13)
                    .frame(minHeight: 72)
                    .background {
                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                            .fill(isActive ? STVTheme.accentSoft : STVTheme.surface)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                            .strokeBorder(
                                isActive ? STVTheme.accent.opacity(0.42) : STVTheme.hairline,
                                lineWidth: isActive ? 1 : 0.7
                            )
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                }
                .buttonStyle(PressScale(scale: 0.985))
                .accessibilityIdentifier("football.liveLine.\(line.id)")
            }
        }
        .padding(.bottom, 15)
    }

    private func playLiveLine(_ line: HGPlayLine, source: FootballLivePluginBridge.Source) {
        // 完赛后仍可播放保留的赛后直播或新发现的回放；取消/延期赛事仍禁止起播。
        guard !didSwipeDetailTab,
              currentMatch.state != .cancelled,
              currentMatch.state != .postponed else { return }
        guard !line.episodes.isEmpty else { return }
        // 点击打开或切换内嵌播放器；线路健康状态只在起播成功或失败时更新。
        PlayLinePrefs.set(line.id, for: source.series)
        Catalog.primeDetail(source.detail, for: source.series)
        // 仅在首次打开播放器时记录进入前状态；切换线路不覆盖快照。
        if inlineLine == nil && inlineSource == nil {
            headerStateBeforePlayer = (headerProgress, headerLayoutCollapsed)
        }
        headerTransitionUnlockTask?.cancel()
        headerTransitionUnlockTask = nil
        // 打开/切换赛事直播线路后默认跟随设备方向：横持自动铺满，竖持保持内嵌。
        OrientationGate.followDeviceRotation()
        isClosingInlinePlayer = false
        isRestoringHeader = false
        suppressNextDetailRefresh = false
        withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
            // 播放器期间比分卡固定收缩；关闭时恢复打开前的状态。
            headerProgress = 1
            headerLayoutCollapsed = true
            inlineSource = source
            inlineLine = line
        }
    }

    private func closeInlinePlayer() {
        guard inlineLine != nil || inlineSource != nil else { return }
        let previousHeaderState = headerStateBeforePlayer
        // 真正关闭赛事播放器才恢复 App 默认竖屏；退出全屏按钮不会走这里。
        OrientationGate.lockPortrait()
        isClosingInlinePlayer = true
        suppressNextDetailRefresh = false
        withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
            inlineLine = nil
            inlineSource = nil
            // 普通播放恢复打开前的状态；由 PiP 重建且没有快照时，回到默认大卡片。
            headerProgress = previousHeaderState?.progress ?? 0
            headerLayoutCollapsed = previousHeaderState?.isCollapsed ?? false
        }
        headerStateBeforePlayer = nil
        // 由可取消的过渡任务解锁；快速重新打开播放器时，旧任务不会覆盖新状态。
        scheduleHeaderTransitionUnlock()
    }

    /// 比分卡收缩/恢复、播放器关闭共用的动画解锁窗口。
    /// 新一轮状态变化会先取消旧任务，避免旧延时误清除新状态。
    private func scheduleHeaderTransitionUnlock() {
        headerTransitionUnlockTask?.cancel()
        headerTransitionUnlockTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 380_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            if inlineLine == nil {
                isRestoringHeader = false
                isClosingInlinePlayer = false
                suppressNextDetailRefresh = false
            }
            headerTransitionUnlockTask = nil
        }
    }

    /// 比分卡实际缩放进度：布局收起（含播放器打开）时固定为完全收缩，否则跟随滚动。
    private var headerProgressEffective: CGFloat {
        (headerLayoutCollapsed || inlineLine != nil) ? 1 : headerProgress
    }

    /// 展开态比分卡的布局高度（测量值兜底）。
    private var detailHeaderExpanded: CGFloat {
        max(detailHeaderExpandedHeight, 120)
    }

    /// 隐藏调试开关：长按刷新按钮切换模拟线路，用于没有真实直播源时验证 3 条线路与播放。
    private func toggleMockLiveLines() {
        closeInlinePlayer()
        FootballLiveMockLines.isEnabled.toggle()
        Task { await loadLiveSources(force: true, manual: true) }
    }

    /// 未开赛时允许手动加载线路，不再等待开赛前 2 小时。
    private var manualLiveLoadRow: some View {
        Button {
            Task { await loadLiveSources(force: true, manual: true) }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "arrow.down.circle")
                Text("加载直播线路")
                Spacer()
                Text("未开赛可手动加载")
                    .font(.caption2)
                    .foregroundStyle(STVTheme.tertiary)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(STVTheme.accent)
            .padding(.bottom, 15)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(liveSourceLoading)
        .accessibilityIdentifier("football.manualLoadLines")
        // 未开赛手动加载入口也保留隐藏调试开关。
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 1.2)
                .onEnded { _ in toggleMockLiveLines() }
        )
    }

    private var liveLoadingRow: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(
                currentMatch.state == .finished && liveSourceAvailability == .postMatchExpired
                    ? "正在查找比赛回放…"
                    : "正在获取直播线路…"
            )
            .font(.footnote)
            .foregroundStyle(STVTheme.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 15)
    }


    private func availableDetailTabs(for detail: FootballLiveMatchDetail) -> [FootballDetailTab] {
        let hasEvents = detail.events.contains(where: { $0.kind != .other })
        let hasStatistics = detail.teamStatistics.contains(where: { !$0.statistics.isEmpty })
        let hasCommentary = detail.commentary.contains {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let hasFormation = detail.teamStatistics.contains {
            !($0.formation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        let hasLineup = !detail.players.isEmpty || hasFormation

        var tabs: [FootballDetailTab] = [.live]
        // “概览”只承载事件/阵容/文字直播；统计数据已由“数据”Tab 完整展示，避免赛前两个 Tab 内容完全一样。
        if hasEvents || hasCommentary || hasLineup {
            tabs.append(.overview)
        }
        if hasEvents { tabs.append(.events) }
        if hasLineup { tabs.append(.lineup) }
        if hasStatistics { tabs.append(.statistics) }
        if hasCommentary { tabs.append(.commentary) }
        return tabs
    }

    private var matchDataPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 20) {
                switch detailActiveTab {
                case .live:
                    VStack(alignment: .leading, spacing: 14) {
                        liveSourceSection
                        if detail == nil {
                            detailFallbackContent
                        }
                    }
                case .overview:
                    if let detail { overviewSection(detail) } else { detailFallbackContent }
                case .events:
                    if let detail {
                        eventsSection(detail.events.filter { $0.kind != .other })
                    } else {
                        detailFallbackContent
                    }
                case .lineup:
                    if let detail {
                        playersSection(detail.players, teams: detail.teamStatistics)
                    } else {
                        detailFallbackContent
                    }
                case .statistics:
                    if let detail {
                        statisticsSection(detail.teamStatistics)
                    } else {
                        detailFallbackContent
                    }
                case .commentary:
                    if let detail {
                        commentarySection(detail.commentary.filter {
                            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        })
                    } else {
                        detailFallbackContent
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
            .accessibilityIdentifier("football.matchDataScroll")

            if let detail {
                if !detail.officials.isEmpty {
                    Label("裁判：\(detail.officials.joined(separator: "、"))", systemImage: "person.fill")
                        .font(.footnote).foregroundStyle(STVTheme.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        // 让页面统一背景连续透出；各内容卡片仍保留自身 surface / glass 层级。
        .background(Color.clear)
        .accessibilityIdentifier("football.matchDataPanel")
    }

    @ViewBuilder
    private var detailFallbackContent: some View {
        if store.detailLoadingIDs.contains(currentMatch.providerEventID) {
            ProgressView("正在加载比赛详情…")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        } else if let error = store.detailErrors[currentMatch.providerEventID] {
            VStack(spacing: 10) {
                Label("详情暂不可用", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                    .foregroundStyle(STVTheme.text)
                Text(error).font(.footnote).foregroundStyle(STVTheme.secondary)
                Button("重试") { Task { await loadDetail(force: true) } }
                    .font(.footnote.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        } else {
            emptyDetailCard("暂无比赛数据", subtitle: "正在等待赛事数据")
        }
    }

    private func shiftDetailTab(_ offset: Int) {
        let tabs = detailTabs
        guard let index = tabs.firstIndex(of: detailActiveTab) else { return }
        let next = min(max(index + offset, 0), tabs.count - 1)
        guard next != index else { return }
        withAnimation(.spring(response: 0.2, dampingFraction: 0.85)) {
            selectedDetailTab = tabs[next]
        }
    }

    private func detailTabBar(tabs: [FootballDetailTab], active: FootballDetailTab) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 24) {
                ForEach(tabs, id: \.self) { tab in
                    Button {
                        withAnimation(.spring(response: 0.2, dampingFraction: 0.85)) {
                            selectedDetailTab = tab
                        }
                    } label: {
                        VStack(spacing: 7) {
                            Text(tab == .live && currentMatch.state == .finished ? "回放" : tab.rawValue)
                                .font(.subheadline.weight(tab == active ? .bold : .regular))
                                .foregroundStyle(tab == active ? STVTheme.text : STVTheme.secondary)
                                .frame(minWidth: 28)
                            Capsule()
                                .fill(STVTheme.accent)
                                .frame(width: 26, height: 2.5)
                                .opacity(tab == active ? 1 : 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScale(scale: 0.96))
                    .accessibilityIdentifier("football.detailTab.\(tab.rawValue)")
                    .accessibilityAddTraits(tab == active ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
            .frame(height: detailTabBarHeight)
        }
        .accessibilityIdentifier("football.detailTabs")
    }

    private func emptyDetailCard(_ title: String, subtitle: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.bar.xaxis").font(.title2).foregroundStyle(STVTheme.tertiary)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(STVTheme.text)
            Text(subtitle).font(.caption).foregroundStyle(STVTheme.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36).padding(.horizontal, 16)
    }

    /// 串行化线路加载：新的加载会取消上一次，页面离场/后台时也会取消。
    private func loadLiveSources(force: Bool = false, manual: Bool = false) async {
        liveSourceLoadTask?.cancel()
        liveSourceRequestID = nil
        let task = Task { await performLoadLiveSources(force: force, manual: manual) }
        liveSourceLoadTask = task
        await task.value
    }

    private func performLoadLiveSources(force: Bool = false, manual: Bool = false) async {
        guard !Task.isCancelled else { return }
        let isFinished = currentMatch.state == .finished
        let isPostMatchLiveLookup = isFinished && liveSourceAvailability == .allowed
        let isReplayLookup = isFinished && liveSourceAvailability == .postMatchExpired

        // 宽限期内先恢复旧直播缓存；冷启动没有内存缓存时，仍向插件请求重新发现
        // JRS/88 等赛后仍在播的线路，而不是直接 return 或误查 VOD 回放。
        if isPostMatchLiveLookup, liveProviderSources.isEmpty {
            liveProviderSources = FootballLivePluginBridge.cachedLiveSources(for: currentMatch)
        }

        // 模拟线路优先：包装成独立 Provider，与真实 Provider 共用展示和播放逻辑。
        if FootballLiveMockLines.isEnabled,
           !isReplayLookup,
           FootballLiveMockLines.source(for: currentMatch) != nil {
            liveSourceRequestID = nil
            liveSourceLoading = false
            liveSourceError = nil
            liveProviderSources = []
            return
        }

        // 缓存必须先于请求策略读取：直播和回放使用不同缓存，且分别保留。
        if !force, !manual {
            let cached = isPostMatchLiveLookup
                ? FootballLivePluginBridge.cachedLiveSources(for: currentMatch)
                : FootballLivePluginBridge.cachedSources(for: currentMatch)
            if !cached.isEmpty {
                if isReplayLookup {
                    replayProviderSources = cached
                } else {
                    liveProviderSources = cached
                }
                for source in cached { Catalog.primeDetail(source.detail, for: source.series) }
                if cached.allSatisfy({ Date().timeIntervalSince($0.savedAt) < FootballLivePluginBridge.cacheLifetime }) { return }
            }
        }

        if !isReplayLookup {
            switch liveSourceAvailability {
            case .notStarted:
                // 自动请求仍按开赛前 2 小时；用户手动加载不受该限制；已命中的缓存继续展示。
                guard manual else { return }
            case .kickoffUnknown, .postMatchExpired, .notPlayable:
                liveSourceError = nil
                return
            case .allowed:
                break
            }
        } else if liveSourceAvailability != .postMatchExpired {
            return
        }

        guard currentMatch.providerID == "espn" else {
            liveSourceError = "当前赛事数据源暂不支持线路匹配"
            return
        }

        guard let installed = PluginStore.snapshot(FootballLivePluginBridge.pluginID) else {
            liveSourceError = "赛事直播插件尚未安装"
            return
        }
        guard installed.enabled else {
            liveSourceError = "赛事直播插件已在插件中心停用"
            return
        }
        guard FootballLiveProviderCapability.isCompatible(installed) else {
            liveSourceError = "赛事直播插件版本不兼容，请更新插件"
            return
        }

        let requestID = UUID()
        liveSourceRequestID = requestID
        liveSourceLoading = true
        liveSourceError = nil
        defer {
            if liveSourceRequestID == requestID {
                liveSourceRequestID = nil
                liveSourceLoading = false
            }
        }

        let result = try? await FootballLivePluginBridge.withTimeout(30) {
            await FootballLiveProviderHub.fetchSources(
                for: currentMatch,
                forceRefresh: force || manual,
                allowPostMatchLive: isPostMatchLiveLookup
            ) { source in
                guard liveSourceRequestID == requestID else { return }
                if isReplayLookup {
                    if let index = replayProviderSources.firstIndex(where: { $0.pluginID == source.pluginID }) {
                        replayProviderSources[index] = source
                    } else {
                        replayProviderSources.append(source)
                    }
                } else {
                    if let index = liveProviderSources.firstIndex(where: { $0.pluginID == source.pluginID }) {
                        liveProviderSources[index] = source
                    } else {
                        liveProviderSources.append(source)
                    }
                }
                Catalog.primeDetail(source.detail, for: source.series)
                lastSourcesUpdatedAt = Date()
            }
        }
        guard !Task.isCancelled, liveSourceRequestID == requestID else { return }
        if let result {
            // 全部 Provider 失败时保留已有线路（含流式命中的），不把旧直播/回放缓存清空。
            if !result.sources.isEmpty {
                if isReplayLookup {
                    replayProviderSources = result.sources
                } else {
                    liveProviderSources = result.sources
                }
                for source in result.sources {
                    Catalog.primeDetail(source.detail, for: source.series)
                }
                lastSourcesUpdatedAt = Date()
            }
            let currentSources = isReplayLookup ? replayProviderSources : liveProviderSources
            if !result.sources.isEmpty {
                liveSourceError = result.errors.isEmpty ? nil : result.errors.joined(separator: "；")
            } else if !result.errors.isEmpty {
                liveSourceError = currentSources.isEmpty
                    ? result.errors.joined(separator: "；")
                    : "线路刷新失败，已保留当前线路：\(result.errors.joined(separator: "；"))"
            } else if currentSources.isEmpty {
                liveSourceError = isReplayLookup ? "暂无回放线路可用" : "暂无直播线路可用"
            }
        } else {
            let currentSources = isReplayLookup ? replayProviderSources : liveProviderSources
            liveSourceError = currentSources.isEmpty
                ? "线路加载超时，请重试"
                : "线路加载超时，已保留当前线路，可点击重试"
        }
    }

    private func cancelLiveSourceRequest() {
        liveSourceLoadTask?.cancel()
        liveSourceLoadTask = nil
        liveSourceRequestID = nil
        liveSourceLoading = false
        FootballLivePluginBridge.invalidatePendingRequest(for: currentMatch)
    }

    private var scoreHeader: some View {
        expandedScoreHeader    }

    private var detailTabBarHeight: CGFloat { 46 }

    private var detailTabs: [FootballDetailTab] {
        detail.map { availableDetailTabs(for: $0) } ?? [.live]
    }

    private var detailActiveTab: FootballDetailTab {
        detailTabs.contains(selectedDetailTab) ? selectedDetailTab : (detailTabs.first ?? .live)
    }

    /// 固定在顶部的比分卡：展开时平铺整个顶部，滚过卡片后收缩为紧凑比分条。
    @ViewBuilder
    private var detailPinnedHeader: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                // 展开态与紧凑态常驻同一容器；滚动时视觉连续跟手，
                // 收缩/恢复状态切换时，视觉与顶部容器高度使用同一弹性过渡。
                scoreHeader
                    // 按比分卡真实内容高度布局，避免排名徽章出现后被固定头容器裁切。
                    .fixedSize(horizontal: false, vertical: true)
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: FootballDetailHeaderHeightKey.self,
                                value: proxy.size.height
                            )
                        }
                    }
                    .opacity(1 - Double(headerProgressEffective))
                    .scaleEffect(1 - 0.06 * headerProgressEffective, anchor: .top)
                    .allowsHitTesting(headerProgressEffective < 0.5)
                    .accessibilityHidden(headerProgressEffective >= 0.5)

                compactDetailBar
                    .opacity(Double(headerProgressEffective))
                    .offset(y: -8 * (1 - headerProgressEffective))
                    .allowsHitTesting(headerProgressEffective >= 0.5)
                    .accessibilityHidden(headerProgressEffective < 0.5)
            }
            .frame(
                height: (headerLayoutCollapsed || inlineLine != nil)
                    ? 58
                    : detailHeaderExpanded,
                alignment: .top
            )
            .clipped()
            // 将比分卡交叉淡入淡出与顶部高度变化放在同一动画事务中。
            // 仅在收缩/展开状态切换时触发，不影响手指滚动时的连续跟手效果。
            .animation(
                .spring(response: 0.32, dampingFraction: 0.88),
                value: headerLayoutCollapsed || inlineLine != nil
            )

            if inlineLine != nil, inlineSource != nil, !isDetailLandscape {
                // 占位：真正播放器由详情页顶层 overlay 承载，位置固定在收缩条下方 16:9 区域。
                Color.clear
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
            }

        }
        .onPreferenceChange(FootballDetailHeaderHeightKey.self) { height in
            guard height > 0, abs(height - detailHeaderExpandedHeight) > 0.5 else { return }
            detailHeaderExpandedHeight = height
        }
    }

    private var detailPinnedTabBar: some View {
        detailTabBar(tabs: detailTabs, active: detailActiveTab)
            .frame(height: detailTabBarHeight)
            // 透明背景，让固定头的统一渐变贯穿状态栏、比分卡与选项卡。
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(STVTheme.hairline)
                    .frame(height: 0.5)
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(STVTheme.hairline)
                    .frame(height: 0.5)
            }
    }

    /// 上滑后固定在顶部的紧凑比分条，与展开态在同一容器内交叉淡入。
    private var compactDetailBar: some View {
        compactScoreHeader
            .padding(.horizontal, 26)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .leading) {
                // 返回键去掉玻璃圆底、叠在最左；左右内边距对称让比分卡居中。
                detailBackButton(iconColor: STVTheme.text, accessibilityID: "football.detail.backCompact", size: 32, showsGlass: false)
                    // 更贴近屏幕左缘，仅移动按钮本身，不影响比分卡居中。
                    .offset(x: -10)
            }
            .padding(.horizontal, 16)
            .frame(height: 58)
            .contentShape(Rectangle())
    }

    private func detailBackButton(iconColor: Color, accessibilityID: String, size: CGFloat = 36, showsGlass: Bool = true) -> some View {
        let icon = Image(systemName: "chevron.left")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(iconColor)
            .frame(width: size, height: size)
        return Button {
            appNavigationPath.wrappedValue = NavigationPath()
        } label: {
            if showsGlass {
                icon
                    .liquidGlass(Circle(), interactive: true)
                    .contentShape(Circle())
            } else {
                icon
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(PressScale(scale: 0.94))
        .accessibilityLabel("返回赛事首页")
        .accessibilityIdentifier(accessibilityID)
    }

    private var compactScoreHeader: some View {
        HStack(spacing: 8) {
            FootballLogoView(url: currentMatch.homeTeam.logoURL, size: 26)
                .overlay(alignment: .bottomTrailing) {
                    detailRedCardBadge(for: currentMatch.homeTeam)
                        .offset(x: 3, y: 2)
                }
            compactTeamName(currentMatch.homeTeam, isAway: false)
                .frame(maxWidth: .infinity, alignment: .leading)
            compactScore
            compactTeamName(currentMatch.awayTeam, isAway: true)
                .frame(maxWidth: .infinity, alignment: .trailing)
            FootballLogoView(url: currentMatch.awayTeam.logoURL, size: 26)
                .overlay(alignment: .bottomTrailing) {
                    detailRedCardBadge(for: currentMatch.awayTeam)
                        .offset(x: 3, y: 2)
                }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("football.scoreHeader.compact")
    }

    /// 紧凑比分条：顶部恢复小号联赛名，比分与球队名称保持视觉主次。
    private var compactScore: some View {
        VStack(spacing: 1) {
            Text(FootballLeagueOption.localizedName(
                for: currentMatch.leagueSlug, fallback: currentMatch.competition.name
            ))
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(STVTheme.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .frame(width: 92)
            Text(currentMatch.displayState() == .scheduled
                 ? "VS"
                 : "\(currentMatch.homeScore.map(String.init) ?? "–") : \(currentMatch.awayScore.map(String.init) ?? "–")")
                .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(STVTheme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            TimelineView(.periodic(from: .now, by: 10)) { context in
                let state = currentMatch.displayState(now: context.date)
                let isRunning = [.live, .extraTime, .penalties].contains(state)
                let clock = isRunning
                    ? currentMatch.interpolatedClock(now: context.date)
                    : currentMatch.displayClock
                HStack(spacing: 0) {
                    if let clock {
                        FootballLiveMinuteLabel(
                            text: clock,
                            isRunning: isRunning,
                            font: .caption2.weight(.semibold),
                            color: isRunning ? Color.red : STVTheme.secondary
                        )
                    } else {
                        Text(statusName(state))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(STVTheme.secondary)
                    }
                    if let season = currentMatch.seasonLabel {
                        Text(" · \(season)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(STVTheme.secondary)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .layoutPriority(1)
    }

    @ViewBuilder
    private func detailRedCardBadge(for team: FootballLiveTeam) -> some View {
        let count = currentMatch.events.filter { $0.kind == .redCard && $0.teamID == team.id }.count
        if count > 0 {
            HStack(spacing: 2) {
                Image(systemName: "rectangle.fill")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.red)
                if count > 1 {
                    Text("\(count)")
                        .font(.system(size: 8, weight: .bold).monospacedDigit())
                        .foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 2.5)
            .padding(.vertical, 1)
            .background(STVTheme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(STVTheme.cardBorder, lineWidth: 0.6))
            .accessibilityLabel("\(count) 张红牌")
        }
    }

    /// 紧凑比分条里的球队：中文主名 + 下方小字英文原名，主队在前、客队在后。
    @ViewBuilder
    private func compactTeamName(_ team: FootballLiveTeam, isAway: Bool) -> some View {
        VStack(alignment: isAway ? .trailing : .leading, spacing: 0) {
            Text(team.displayName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(STVTheme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let english = team.displayEnglishName {
                Text(english)
                    .font(.system(size: 8.5))
                    .foregroundStyle(STVTheme.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }

    private var expandedScoreHeader: some View {
        FootballMatchScoreHero(
            match: currentMatch,
            attendance: detail?.attendance,
            leadingInset: 38,
            isFullBleed: true,
            isLightSurface: true,
            homeRank: detail?.teamRanks[currentMatch.homeTeam.id],
            awayRank: detail?.teamRanks[currentMatch.awayTeam.id],
            detailEvents: detail?.events,
            onOpenStandings: { openStandings() },
            onOpenTeam: { team in openTeamPage(team) }
        )
        .overlay(alignment: .topLeading) {
            detailBackButton(iconColor: STVTheme.text, accessibilityID: "football.detail.back")
                .padding(.leading, 16)
                .padding(.top, 14)
        }
    }

    // MARK: 积分榜 / 球队页导航

    private func openStandings() {
        guard let slug = currentMatch.leagueSlug else { return }
        let title = FootballLeagueOption.localizedName(for: slug, fallback: currentMatch.competition.name)
        appNavigationPath.wrappedValue.append(FootballLeagueRef(leagueSlug: slug, title: title))
    }

    private func openTeamPage(_ team: FootballLiveTeam) {
        guard let slug = currentMatch.leagueSlug else { return }
        appNavigationPath.wrappedValue.append(FootballTeamRef(
            teamID: team.id, leagueSlug: slug, title: team.displayName, logoURL: team.logoURL?.absoluteString
        ))
    }

    private func overviewSection(_ detail: FootballLiveMatchDetail) -> some View {
        let allEvents = detail.events.filter { $0.kind != .other }

        // 概览必须完整保留决定比赛结果/人数的关键事件，不能被普通事件数量上限截断。
        // 点球事件同时覆盖命中与未命中；进球、乌龙球、红牌（含两黄变一红）全部优先。
        let keyEvents = allEvents.filter {
            $0.kind == .goal || $0.kind == .ownGoal ||
            $0.kind == .redCard || $0.kind == .penalty
        }
        let supportingEvents = allEvents.filter {
            $0.kind != .goal && $0.kind != .ownGoal &&
            $0.kind != .redCard && $0.kind != .penalty
        }
        // 普通黄牌/换人等仅用于补足首屏；若关键事件已超过 4 条，则全部关键事件仍完整显示。
        let selectedEvents = keyEvents + Array(supportingEvents.prefix(max(0, 4 - keyEvents.count)))
        // 关键事件与补充事件合并后按比赛时间排序，时间缺失时维持原始相对顺序。
        let events = selectedEvents.enumerated().sorted { lhs, rhs in
            let left = lhs.element.elapsedSeconds
            let right = rhs.element.elapsedSeconds
            if let left, let right, left != right { return left < right }
            if left != nil, right == nil { return true }
            if left == nil, right != nil { return false }
            return lhs.offset < rhs.offset
        }.map(\.element)

        let hasLineup = !detail.players.isEmpty || detail.teamStatistics.contains {
            !($0.formation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }

        return VStack(alignment: .leading, spacing: 16) {
            overviewSummary(detail)
            if !events.isEmpty {
                eventsSection(events)
            }
            if events.isEmpty && hasLineup {
                playersSection(detail.players, teams: detail.teamStatistics)
            }
            if events.isEmpty && !hasLineup {
                commentarySection(detail.commentary.filter {
                    !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }.prefix(6).map { $0 })
            }
        }
    }

    /// 概览首屏摘要：双方前三项技术统计，用细线分栏平铺，避免首屏大片留白。
    @ViewBuilder
    private func overviewSummary(_ detail: FootballLiveMatchDetail) -> some View {
        let home = detail.teamStatistics.first { $0.teamID == currentMatch.homeTeam.id }?.statistics ?? []
        let away = detail.teamStatistics.first { $0.teamID == currentMatch.awayTeam.id }?.statistics ?? []
        var seen = Set<String>()
        let names = (home + away).map(\.name).filter { !$0.isEmpty && seen.insert($0).inserted }
        let picks = Array(names.prefix(3))

        if !picks.isEmpty {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(currentMatch.homeTeam.displayName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(STVTheme.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("比赛摘要")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(STVTheme.tertiary)
                    Text(currentMatch.awayTeam.displayName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(STVTheme.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.bottom, 6)

                ForEach(picks, id: \.self) { name in
                    Hairline()
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(home.first { $0.name == name }?.displayValue ?? "—")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(STVTheme.accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(FootballStatNames.chinese(name))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(STVTheme.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text(away.first { $0.name == name }?.displayValue ?? "—")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(Color.red)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(.vertical, 9)
                }
                Hairline()
            }
        }
    }

    private func eventsSection(_ events: [FootballLiveEvent]) -> some View {
        // 保留数据层对同一分钟事件的原始顺序；仅按可用比赛秒数排序，
        // 缺少时间的事件排在末尾并维持原顺序，避免同分钟事件按 ID 被重新洗牌。
        let sortedEvents = events.enumerated()
            .filter { $0.element.kind != .other }
            .sorted { lhs, rhs in
                switch (lhs.element.elapsedSeconds, rhs.element.elapsedSeconds) {
                case let (left?, right?) where left != right: return left < right
                case (_?, nil): return true
                case (nil, _?): return false
                default: return lhs.offset < rhs.offset
                }
            }
            .map(\.element)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("比赛事件").font(.system(size: 17, weight: .bold)).foregroundStyle(STVTheme.text)
                    Text("按比赛时间排列 · 主队在左，客队在右")
                        .font(.caption2)
                        .foregroundStyle(STVTheme.tertiary)
                }
                Spacer()
                Text("\(sortedEvents.count) 项")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(STVTheme.tertiary)
            }

            VStack(spacing: 0) {
                ForEach(Array(sortedEvents.enumerated()), id: \.element.id) { _, event in
                    HStack(alignment: .center, spacing: 7) {
                        if event.teamID == currentMatch.homeTeam.id {
                            eventCard(event, alignment: .trailing, textAlignment: .trailing)
                            eventTimelineMarker(event)
                            Color.clear.frame(maxWidth: .infinity)
                        } else if event.teamID == currentMatch.awayTeam.id {
                            Color.clear.frame(maxWidth: .infinity)
                            eventTimelineMarker(event)
                            eventCard(event, alignment: .leading, textAlignment: .leading)
                        } else {
                            // 无法归属主客队的事件采用独立居中布局：时间节点仍落在中轴，
                            // 事件卡片放在节点下方并横跨内容区，避免被挤到中轴左侧。
                            VStack(spacing: 6) {
                                eventTimelineMarker(event)
                                eventCard(event, alignment: .center, textAlignment: .center)
                                    .frame(maxWidth: .infinity)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 6)
                    .background(alignment: .center) {
                        // 仅在可归属主客队的侧向事件行绘制连接线。
                        // 中立事件的卡片位于时间节点下方，若继续贯穿整行会把轴线画进卡片。
                        if event.teamID == currentMatch.homeTeam.id ||
                            event.teamID == currentMatch.awayTeam.id {
                            Rectangle()
                                .fill(STVTheme.glassBorder)
                                .frame(width: 2)
                        }
                    }
                }
            }
        }
    }

    private func eventTimelineMarker(_ event: FootballLiveEvent) -> some View {
        VStack(spacing: 5) {
            Text(eventClockText(event))
                .font(.caption2.weight(.bold).monospacedDigit())
                .foregroundStyle(STVTheme.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 3)
                .padding(.vertical, 3)

            ZStack {
                Circle()
                    .fill(STVTheme.surface)
                Circle()
                    .fill(eventColor(event.kind).opacity(0.14))
                Image(systemName: eventIcon(event.kind))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(eventColor(event.kind))
            }
            .frame(width: 30, height: 30)
            .overlay(Circle().strokeBorder(eventColor(event.kind).opacity(0.32), lineWidth: 1))
        }
        .frame(width: 52)
        .accessibilityElement(children: .combine)
    }

    private func eventClockText(_ event: FootballLiveEvent) -> String {
        if event.isShootoutAttempt { return "第\(event.shootoutRound ?? 1)轮" }
        let extraTimeOffset = event.periodNumber == 3 ? 90 : (event.periodNumber == 4 ? 105 : 0)
        if extraTimeOffset > 0, let clock = event.displayClock,
           let minute = Int(clock.prefix(while: \.isNumber)), minute < 90,
           let range = clock.range(of: String(minute)) {
            return clock.replacingCharacters(in: range, with: String(minute + extraTimeOffset))
        }
        if extraTimeOffset > 0, let seconds = event.elapsedSeconds, seconds < 90 * 60 {
            return "\(seconds / 60 + extraTimeOffset)′"
        }
        return event.displayClock ?? event.elapsedSeconds.map { "\($0 / 60)′" } ?? "—"
    }

    private func eventCard(
        _ event: FootballLiveEvent,
        alignment: HorizontalAlignment,
        textAlignment: TextAlignment
    ) -> some View {
        VStack(alignment: alignment, spacing: 5) {
            HStack(spacing: 5) {
                Text(isSecondYellowRedCard(event) ? "两黄变一红" : eventFallback(event.kind))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(eventColor(event.kind))
                if let teamID = event.teamID {
                    Text(teamName(teamID))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(STVTheme.secondary)
                        .lineLimit(1)
                }
                if let period = event.periodNumber, (3...4).contains(period), !event.isShootoutAttempt {
                    Text("加时赛")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(STVTheme.tertiary)
                }
            }

            ForEach(Array(eventDetailLines(event).enumerated()), id: \.offset) { line in
                Text(line.element)
                    .font(.caption2)
                    .foregroundStyle(STVTheme.secondary)
                    .multilineTextAlignment(textAlignment)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment == .trailing ? .trailing : alignment == .center ? .center : .leading)
        .padding(.vertical, 4)
        .padding(.horizontal, 2)
    }

    /// 事件卡正文按类型精简：红黄牌/乌龙只看人名，换人标换上/换下，进球标进球/助攻，其余保留原文摘要。
    private func eventDetailLines(_ event: FootballLiveEvent) -> [String] {
        let names = event.playerNames
        let subtitleFallback = [eventSubtitle(event)].compactMap { $0 }
        if event.isShootoutAttempt {
            let result = event.shootoutScored.map { $0 ? "点球命中" : "点球未进" } ?? "点球结果待确认"
            return ["第\(event.shootoutRound ?? 1)轮 · \(result)"] +
                (names.isEmpty ? subtitleFallback : [names.joined(separator: " · ")])
        }
        switch event.kind {
        case .goal:
            if names.count >= 2 { return ["进球 \(names[0])", "助攻 \(names[1])"] }
            return names.isEmpty ? subtitleFallback : ["进球 \(names[0])"]
        case .penalty:
            // 未进的点球不能标"进球"，保留点球未进的结论。
            if (event.description ?? "").lowercased().contains("miss") {
                return names.isEmpty ? subtitleFallback : ["点球未进 \(names[0])"]
            }
            if names.count >= 2 { return ["进球 \(names[0])", "助攻 \(names[1])"] }
            return names.isEmpty ? subtitleFallback : ["进球 \(names[0])"]
        case .ownGoal, .yellowCard, .redCard:
            if isSecondYellowRedCard(event) {
                return ["第二张黄牌，罚下"] + (names.isEmpty ? [] : [names.joined(separator: " · ")])
            }
            return names.isEmpty ? subtitleFallback : [names.joined(separator: " · ")]
        case .substitution:
            if let pair = substitutionNames(event) {
                return ["换上 \(pair.replacingIn)", "换下 \(pair.leavingOut)"]
            }
            if names.count >= 2 { return ["换上 \(names[0])", "换下 \(names[1])"] }
            return names.isEmpty ? subtitleFallback : ["换上 \(names[0])"]
        case .stoppageTime, .other:
            return subtitleFallback
        }
    }

    /// ESPN 换人文案通常为 "X replaces Y"，据此解析换上/换下，比参与球员的先后顺序更可靠。
    private func substitutionNames(_ event: FootballLiveEvent) -> (replacingIn: String, leavingOut: String)? {
        guard let text = event.description,
              let range = text.range(of: " replaces ", options: [.caseInsensitive, .diacriticInsensitive]) else {
            return nil
        }
        var incoming = String(text[..<range.lowerBound])
        let outgoing = String(text[range.upperBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // 引导语（如 "Substitution - substitution for Team."）去掉，只留最后一句中的球员名
        if let lastSentence = incoming.split(separator: ".").last {
            incoming = String(lastSentence)
        }
        incoming = incoming
            .replacingOccurrences(of: "substitution", with: "", options: [.caseInsensitive])
            .trimmingCharacters(in: CharacterSet(charactersIn: " -,:"))
        guard !incoming.isEmpty, !outgoing.isEmpty, incoming.count <= 32, outgoing.count <= 32 else { return nil }
        return (incoming, outgoing)
    }

    private func eventSubtitle(_ event: FootballLiveEvent) -> String? {
        guard var value = event.description?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }

        let normalized = value.lowercased()
        let prefixes = [
            "goal - ", "goal: ", "yellow card - ", "red card - ",
            "substitution - ", "penalty - "
        ]
        for prefix in prefixes where normalized.hasPrefix(prefix) {
            value = String(value.dropFirst(prefix.count))
            break
        }

        let detail = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !detail.isEmpty else { return nil }
        let key = detail.lowercased()
        let genericLabels: Set<String> = [
            "goal", "yellow card", "red card", "substitution",
            "added time", "stoppage time", "penalty", "penalty kick"
        ]
        guard !genericLabels.contains(key) else { return nil }

        switch key {
        case "header": return "头球"
        case "own goal": return "乌龙球"
        case "penalty missed", "missed penalty": return "点球未进"
        case "penalty scored", "penalty goal": return "点球命中"
        case "free kick": return "任意球"
        case "left-footed shot": return "左脚射门"
        case "right-footed shot": return "右脚射门"
        default: return detail
        }
    }

    private func isSecondYellowRedCard(_ event: FootballLiveEvent) -> Bool {
        guard event.kind == .redCard, let description = event.description else { return false }
        let normalized = description.lowercased()
        return normalized.contains("second yellow") ||
            normalized.contains("second booking") ||
            normalized.contains("second caution")
    }

    private func eventColor(_ kind: FootballLiveEventKind) -> Color {
        switch kind {
        case .goal, .ownGoal, .penalty: .green
        case .yellowCard: .yellow
        case .redCard: .red
        case .substitution: .blue
        case .stoppageTime: .orange
        case .other: .secondary
        }
    }

    private func eventFallback(_ kind: FootballLiveEventKind) -> String {
        switch kind {
        case .goal: "进球"
        case .ownGoal: "乌龙球"
        case .penalty: "点球"
        case .yellowCard: "黄牌"
        case .redCard: "红牌"
        case .substitution: "换人"
        case .stoppageTime: "补时"
        case .other: "比赛事件"
        }
    }

    private func commentarySection(_ items: [FootballLiveCommentary]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("文字直播").font(.system(size: 17, weight: .bold)).foregroundStyle(STVTheme.text)
            ForEach(items.prefix(40)) { item in
                VStack(spacing: 0) {
                    Hairline()
                    HStack(alignment: .top, spacing: 10) {
                        Text(item.clock ?? " ")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(STVTheme.tertiary)
                            .frame(width: 46, alignment: .leading)
                        Text(item.text)
                            .font(.footnote)
                            .foregroundStyle(STVTheme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 9)
                }
            }
        }
    }

    /// 数据页技术统计白名单：仅展示这几项并按此顺序排列；键为归一化英文名，label 兜底数据源直接给中文的情况。
    private static let retainedStatGroups: [(label: String, keys: Set<String>)] = [
        ("射正", ["shotsontarget"]),
        ("射偏", ["shotsofftarget", "shotsoffgoal"]),
        ("总射门", ["totalshots"]),
        ("角球", ["corners", "woncorners"]),
        ("控球率", ["ballpossession", "possession", "possessionpct", "possessionpercentage"]),
        ("进攻", ["attacks"]),
        ("危险进攻", ["dangerousattacks"]),
        ("犯规", ["foulscommitted"]),
        ("越位", ["offsides"]),
        ("黄牌", ["yellowcards"]),
        ("红牌", ["redcards"]),
        ("点球", ["penaltykickshots", "penaltykickgoals", "penalties", "penaltykicks"]),
        ("传球成功率", ["passpct"]),
        ("扑救", ["saves"])
    ]

    private func statisticsSection(_ teams: [FootballLiveTeamDetail]) -> some View {
        let homeStats = teams.first { $0.teamID == currentMatch.homeTeam.id }?.statistics ?? []
        let awayStats = teams.first { $0.teamID == currentMatch.awayTeam.id }?.statistics ?? []
        // 数据页只保留白名单内的统计项，并按固定顺序展示（缺失项自动跳过）。
        var seenNames = Set<String>()
        let candidates = (homeStats + awayStats).compactMap { stat -> String? in
            seenNames.insert(stat.name).inserted ? stat.name : nil
        }
        let statNames = Self.retainedStatGroups.compactMap { group -> String? in
            candidates.first(where: { stat in
                group.keys.contains(FootballTeamNameMap.normalize(stat)) ||
                FootballStatNames.chinese(stat) == group.label
            })
        }

        return VStack(alignment: .leading, spacing: 12) {
            Text("技术统计").font(.system(size: 17, weight: .bold)).foregroundStyle(STVTheme.text)
            HStack(spacing: 8) {
                teamStatHeader(currentMatch.homeTeam, isHome: true)
                Spacer(minLength: 4)
                teamStatHeader(currentMatch.awayTeam, isHome: false)
            }

            if statNames.isEmpty {
                Text("暂无双方可展示的统计数据")
                    .font(.caption)
                    .foregroundStyle(STVTheme.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
            } else {
                VStack(spacing: 0) {
                    ForEach(statNames, id: \.self) { name in
                        Hairline()
                        statisticComparisonRow(
                            name,
                            home: homeStats.first { $0.name == name },
                            away: awayStats.first { $0.name == name }
                        )
                        .padding(.vertical, 10)
                    }
                    Hairline()
                }
            }
        }
    }

    private func teamStatHeader(_ team: FootballLiveTeam, isHome: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(isHome ? STVTheme.accent : Color.red)
                .frame(width: 7, height: 7)
            Text(team.displayName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(STVTheme.text)
                .lineLimit(1)
        }
    }

    private func statisticComparisonRow(
        _ name: String,
        home: FootballLiveStatistic?,
        away: FootballLiveStatistic?
    ) -> some View {
        let homeValue = home?.displayValue ?? "—"
        let awayValue = away?.displayValue ?? "—"
        return VStack(spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(homeValue)
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(home == nil ? STVTheme.secondary : STVTheme.accent)
                    .frame(minWidth: 44, alignment: .leading)
                Spacer(minLength: 3)
                Text(FootballStatNames.chinese(name))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(STVTheme.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(maxWidth: 116)
                Spacer(minLength: 3)
                Text(awayValue)
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(away == nil ? STVTheme.secondary : Color.red)
                    .frame(minWidth: 44, alignment: .trailing)
            }

            if let left = home.map({ FootballLiveStatisticValue.number($0.displayValue) }).flatMap({ $0 }),
               let right = away.map({ FootballLiveStatisticValue.number($0.displayValue) }).flatMap({ $0 }),
               max(left, right) > 0 {
                GeometryReader { proxy in
                    let halfWidth = max(0, (proxy.size.width - 3) * 0.5)
                    let total = max(left, right)
                    HStack(spacing: 3) {
                        HStack {
                            Spacer(minLength: 0)
                            Capsule()
                                .fill(STVTheme.accent.opacity(0.9))
                                .frame(width: halfWidth * left / total)
                        }
                        .frame(width: halfWidth)
                        HStack {
                            Capsule()
                                .fill(Color.red.opacity(0.82))
                                .frame(width: halfWidth * right / total)
                            Spacer(minLength: 0)
                        }
                        .frame(width: halfWidth)
                    }
                }
                .frame(height: 5)
                .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func playersSection(_ players: [FootballLivePlayerDetail], teams: [FootballLiveTeamDetail]) -> some View {
        let homePlayers = players.filter { $0.teamID == currentMatch.homeTeam.id }
            .sorted { playerStatusRank($0) < playerStatusRank($1) }
        let awayPlayers = players.filter { $0.teamID == currentMatch.awayTeam.id }
            .sorted { playerStatusRank($0) < playerStatusRank($1) }
        let unassigned = players.filter { $0.teamID != currentMatch.homeTeam.id && $0.teamID != currentMatch.awayTeam.id }
        let homeFormation = teams.first { $0.teamID == currentMatch.homeTeam.id }?.formation
        let awayFormation = teams.first { $0.teamID == currentMatch.awayTeam.id }?.formation
        let homeStarters = homePlayers.filter { $0.isStarter == true }
        let awayStarters = awayPlayers.filter { $0.isStarter == true }
        let homeUnmapped = homeStarters.filter { !canLocateInFormation($0) }.count
        let awayUnmapped = awayStarters.filter { !canLocateInFormation($0) }.count
        let hasFormation = !(homeFormation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) ||
            !(awayFormation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        return VStack(alignment: .leading, spacing: 12) {
            Text("阵容与球员").font(.system(size: 17, weight: .bold)).foregroundStyle(STVTheme.text)

            if !homeStarters.isEmpty && !awayStarters.isEmpty &&
                isValidFormation(homeFormation) && isValidFormation(awayFormation) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("首发阵型").font(.subheadline.weight(.semibold)).foregroundStyle(STVTheme.text)
                        Spacer()
                        Text("阵型及位置以 ESPN 返回数据为准")
                            .font(.caption2).foregroundStyle(STVTheme.tertiary)
                    }
                    formationPitch(
                        homePlayers: homeStarters,
                        awayPlayers: awayStarters,
                        homeFormation: homeFormation,
                        awayFormation: awayFormation
                    )
                    if homeUnmapped + awayUnmapped > 0 {
                        Label("有\(homeUnmapped + awayUnmapped) 名首发球员的位置暂缺，未在球场图中定位；完整名单仍保留在下方。", systemImage: "info.circle")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if !homeStarters.isEmpty || !awayStarters.isEmpty || hasFormation {
                let homeHasStarters = !homeStarters.isEmpty
                let awayHasStarters = !awayStarters.isEmpty
                VStack(alignment: .leading, spacing: 8) {
                    Text("阵容信息").font(.subheadline.weight(.semibold))
                    HStack(alignment: .top, spacing: 12) {
                        formationInfoColumn(currentMatch.homeTeam, formation: homeFormation)
                        formationInfoColumn(currentMatch.awayTeam, formation: awayFormation)
                    }
                    if homeHasStarters && awayHasStarters {
                        Text("双方首发名单已返回，但至少一方阵型信息缺失或无效；暂不绘制球场站位，完整名单仍按位置展示。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if homeHasStarters != awayHasStarters {
                        Text(homeHasStarters
                             ? "目前仅收到主队首发名单，客队首发暂缺；完整名单请查看下方。"
                             : "目前仅收到客队首发名单，主队首发暂缺；完整名单请查看下方。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("已收到部分阵型信息，但首发名单不完整；暂不绘制球场站位。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            if !homePlayers.isEmpty || !awayPlayers.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    playerTeamColumn(currentMatch.homeTeam, players: homePlayers)
                    playerTeamColumn(currentMatch.awayTeam, players: awayPlayers)
                }
            } else {
                Text("暂无球员名单")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 22)
                    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if !unassigned.isEmpty {
                Text("其他球员").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(unassigned) { playerRow($0) }
            }
        }
    }

    private func isValidFormation(_ formation: String?) -> Bool {
        FootballLiveFormation.lineCounts(formation) != nil
    }

    private func canLocateInFormation(_ player: FootballLivePlayerDetail) -> Bool {
        if let place = player.formationPlace, (1...11).contains(place) { return true }
        return formationRole(player.position) != nil
    }

    private func formationInfoColumn(_ team: FootballLiveTeam, formation: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(team.displayName)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            Text((formation ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                 ? "阵型未提供"
                 : (formation ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func formationPitch(
        homePlayers: [FootballLivePlayerDetail],
        awayPlayers: [FootballLivePlayerDetail],
        homeFormation: String?,
        awayFormation: String?
    ) -> some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(red: 0.10, green: 0.39, blue: 0.25))
                ForEach(0..<8, id: \.self) { stripe in
                    Rectangle()
                        .fill(Color.white.opacity(stripe.isMultiple(of: 2) ? 0.045 : 0.015))
                        .frame(width: size.width / 8, height: size.height)
                        .position(
                            x: size.width * (CGFloat(stripe) + 0.5) / 8,
                            y: size.height / 2
                        )
                }
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.5), lineWidth: 1)
                    .padding(8)

                // 竖屏全场：中线、中圈与两端禁区。
                Rectangle()
                    .fill(Color.white.opacity(0.42))
                    .frame(height: 1)
                    .position(x: size.width / 2, y: size.height / 2)
                Circle()
                    .stroke(Color.white.opacity(0.42), lineWidth: 1)
                    .frame(width: min(size.width * 0.26, 92), height: min(size.width * 0.26, 92))
                    .position(x: size.width / 2, y: size.height / 2)
                Circle()
                    .fill(Color.white.opacity(0.55))
                    .frame(width: 3, height: 3)
                    .position(x: size.width / 2, y: size.height / 2)
                pitchBox(width: size.width * 0.62, height: size.height * 0.15)
                    .position(x: size.width / 2, y: size.height * 0.075)
                pitchBox(width: size.width * 0.30, height: size.height * 0.06)
                    .position(x: size.width / 2, y: size.height * 0.030)
                pitchBox(width: size.width * 0.62, height: size.height * 0.15)
                    .position(x: size.width / 2, y: size.height * 0.925)
                pitchBox(width: size.width * 0.30, height: size.height * 0.06)
                    .position(x: size.width / 2, y: size.height * 0.970)

                ForEach(Array(formationCoordinates(homePlayers, formation: homeFormation, isHome: true, size: size).enumerated()), id: \.offset) { item in
                    formationPlayerMarker(item.element.player)
                        .position(item.element.point)
                }
                ForEach(Array(formationCoordinates(awayPlayers, formation: awayFormation, isHome: false, size: size).enumerated()), id: \.offset) { item in
                    formationPlayerMarker(item.element.player)
                        .position(item.element.point)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .frame(height: 540)
        .overlay(alignment: .topLeading) {
            formationTeamLabel(currentMatch.homeTeam, formation: homeFormation)
                .padding(.leading, 12)
                .padding(.top, 10)
        }
        .overlay(alignment: .bottomLeading) {
            formationTeamLabel(currentMatch.awayTeam, formation: awayFormation)
                .padding(.leading, 12)
                .padding(.bottom, 10)
        }
    }

    private func pitchBox(width: CGFloat, height: CGFloat) -> some View {
        Rectangle()
            .stroke(Color.white.opacity(0.38), lineWidth: 1)
            .frame(width: width, height: height)
    }

    private func formationTeamLabel(_ team: FootballLiveTeam, formation: String?) -> some View {
        let isHome = team.id == currentMatch.homeTeam.id
        return HStack(spacing: 6) {
            if !isHome {
                teamFormationColorDot(isHome: false)
            }
            VStack(alignment: isHome ? .leading : .trailing, spacing: 2) {
                Text(team.displayName)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                Text((formation ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                     ? "阵型未提供"
                     : (formation ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.8))
            }
            if isHome {
                teamFormationColorDot(isHome: true)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: 130, alignment: isHome ? .leading : .trailing)
    }

    private func teamFormationColorDot(isHome: Bool) -> some View {
        Circle()
            .fill(isHome ? STVTheme.accent : Color.red)
            .frame(width: 7, height: 7)
            .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 0.8))
    }

    private func formationCoordinates(
        _ players: [FootballLivePlayerDetail],
        formation: String?,
        isHome: Bool,
        size: CGSize
    ) -> [(player: FootballLivePlayerDetail, point: CGPoint)] {
        // ESPN formationPlace 是 Opta 的阵型槽位编号：1 为门将，
        // 后续编号按 formation 中各条线的球员数量连续分配。
        guard let counts = FootballLiveFormation.lineCounts(formation) else {
            return []
        }

        func lineIndex(for player: FootballLivePlayerDetail) -> Int? {
            guard let place = player.formationPlace, (1...11).contains(place) else {
                return nil
            }
            if place == 1 { return 0 }
            var upperBound = 1
            for (index, count) in counts.enumerated() {
                upperBound += count
                if place <= upperBound { return index + 1 }
            }
            return nil
        }

        func fallbackLine(for player: FootballLivePlayerDetail) -> Int? {
            guard let role = formationRole(player.position) else { return nil }
            switch role {
            case 0: return 0
            case 1: return 1
            case 2: return min(2, counts.count)
            default: return counts.count
            }
        }

        let lineTotal = counts.count + 1
        // 竖屏全场：主队从上方进攻、客队从下方镜像，双方在中线附近相接。
        let yStart: CGFloat = isHome ? 0.065 : 0.935
        let yEnd: CGFloat = isHome ? 0.455 : 0.545
        let xMargin: CGFloat = 0.10
        var result: [(player: FootballLivePlayerDetail, point: CGPoint)] = []

        for line in 0..<lineTotal {
            let members = players.filter {
                (lineIndex(for: $0) ?? fallbackLine(for: $0)) == line
            }.sorted {
                switch ($0.formationPlace, $1.formationPlace) {
                case let (left?, right?) where left != right: return left < right
                case (_?, nil): return true
                case (nil, _?): return false
                default: return $0.name.localizedCompare($1.name) == .orderedAscending
                }
            }
            guard !members.isEmpty else { continue }

            let yFraction = lineTotal == 1 ? 0 : CGFloat(line) / CGFloat(max(lineTotal - 1, 1))
            let y = size.height * (yStart + (yEnd - yStart) * yFraction)
            for (index, player) in members.enumerated() {
                let xFraction: CGFloat
                if members.count == 1 {
                    xFraction = 0.5
                } else {
                    xFraction = xMargin + (1 - 2 * xMargin) * CGFloat(index) / CGFloat(members.count - 1)
                }
                result.append((player, CGPoint(x: size.width * xFraction, y: y)))
            }
        }
        return result
    }

    private func formationRole(_ position: String?) -> Int? {
        guard let value = position?.lowercased(), !value.isEmpty else { return nil }
        if value.contains("goalkeeper") || value.contains("goalie") ||
            ["keeper", "gk", "g"].contains(value) { return 0 }
        if value.contains("defender") || value.contains("defence") || value.contains("defense") ||
            value.contains("back") || ["df", "d", "cb", "lb", "rb", "lwb", "rwb", "fb", "wb"].contains(value) {
            return 1
        }
        if value.contains("midfielder") || value.contains("midfield") ||
            ["mf", "m", "dm", "cm", "am", "lm", "rm"].contains(value) { return 2 }
        if value.contains("forward") || value.contains("striker") || value.contains("attacker") ||
            value.contains("winger") || value.contains("att") ||
            ["fw", "f", "st", "cf", "lw", "rw", "ss"].contains(value) { return 3 }
        return nil
    }

    private func formationPlayerMarker(_ player: FootballLivePlayerDetail) -> some View {
        let markerColor = player.teamID == currentMatch.homeTeam.id ? STVTheme.accent : Color.red
        return VStack(spacing: 3) {
            Text(player.jersey ?? "•")
                .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(markerColor, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.2))
                .shadow(color: .black.opacity(0.25), radius: 2, x: 0, y: 1)
            Text(player.name)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: 60)
                .shadow(color: .black.opacity(0.85), radius: 2, x: 0, y: 1)
        }
    }

    private func playerStatusRank(_ player: FootballLivePlayerDetail) -> Int {
        switch player.isStarter {
        case true: 0
        case false: 1
        case nil: 2
        }
    }

    private func playerTeamColumn(_ team: FootballLiveTeam, players: [FootballLivePlayerDetail]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(team.displayName)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if players.isEmpty {
                Text("暂无阵容").font(.caption).foregroundStyle(.tertiary)
            } else {
                let starters = players.filter { $0.isStarter == true }
                let substitutes = players.filter { $0.isStarter == false }
                let unconfirmed = players.filter { $0.isStarter == nil }
                if !starters.isEmpty {
                    Text("首发").font(.caption2.weight(.bold)).foregroundStyle(.green)
                    ForEach(starters) { playerRow($0) }
                }
                if !substitutes.isEmpty {
                    Text("替补").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    ForEach(substitutes) { playerRow($0) }
                }
                if !unconfirmed.isEmpty {
                    Text("名单（身份未确认）").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    ForEach(unconfirmed) { playerRow($0) }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func playerRow(_ player: FootballLivePlayerDetail) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let jersey = player.jersey {
                    Text("#\(jersey)").font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                }
                Text(player.name).font(.caption.weight(.semibold)).lineLimit(2)
            }
            HStack(spacing: 6) {
                if let position = player.position, !position.isEmpty {
                    Text(position).font(.caption2).foregroundStyle(.secondary)
                }
                if player.subbedOut == true {
                    Text("已换下").font(.caption2.weight(.medium)).foregroundStyle(.orange)
                } else if player.subbedIn == true {
                    Text("已换入").font(.caption2.weight(.medium)).foregroundStyle(.blue)
                }
            }
            if !player.statistics.isEmpty {
                Text(player.statistics.joined(separator: " · "))
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5) }
    }

    private func teamName(_ id: String) -> String {
        if id == currentMatch.homeTeam.id { return currentMatch.homeTeam.displayName }
        if id == currentMatch.awayTeam.id { return currentMatch.awayTeam.displayName }
        return "球队"
    }

    private func eventIcon(_ kind: FootballLiveEventKind) -> String {
        switch kind {
        case .goal: "soccerball"
        case .ownGoal: "arrow.uturn.backward"
        case .yellowCard, .redCard: "rectangle.fill"
        case .substitution: "arrow.left.arrow.right"
        case .penalty: "scope"
        case .stoppageTime: "clock"
        case .other: "circle"
        }
    }

    private func statusName(_ state: FootballLiveMatchState) -> String {
        switch state {
        case .scheduled: "未开始"
        case .live: "进行中"
        case .halftime: "中场休息"
        case .extraTime: "加时赛"
        case .penalties: "点球大战"
        case .suspended: "比赛中断"
        case .postponed: "比赛延期"
        case .cancelled: "比赛取消"
        case .finished: "完场"
        case .unknown: "状态未知"
        }
    }

    private func loadDetail(force: Bool) async {
        guard let slug = currentMatch.leagueSlug else { return }
        // Finished matches still need one initial detail request after the line-refresh
        // grace period; only forced periodic refreshes should be suppressed.
        guard !(force && shouldStopFinishedDetailRefresh) else { return }
        await store.loadDetail(leagueSlug: slug, eventID: currentMatch.providerEventID, forceRefresh: force)
    }

    /// 下拉刷新按当前 Tab 的数据职责分流，避免把直播 Provider 与 ESPN 请求绑成一个刷新任务。
    private func refreshCurrentTab() async {
        switch detailActiveTab {
        case .live:
            // 直播 Tab 只刷新 Provider 线路列表；线路状态/错误由 liveSourceLoading、
            // liveSourceError 与 lastSourcesUpdatedAt 独立管理。比分仍由 ESPN 比赛刷新周期维护。
            await refreshLiveSources()
        default:
            guard !shouldStopFinishedDetailRefresh else { return }
            // ESPN 比赛状态与 ESPN 详情属于同一数据域，但各自请求、各自更新数据。
            async let matchRefresh: Void = refreshCurrentMatch(force: true)
            async let detailRefresh: Void = loadDetail(force: true)
            _ = await (matchRefresh, detailRefresh)
        }
    }

    /// 只刷新直播 Provider 线路，不触发 ESPN 比分或详情请求。
    private func refreshLiveSources() async {
        // 完赛后刷新的是回放线路，允许手动刷新；周期性自动刷新仍由宽限期策略停止。
        await loadLiveSources(force: true, manual: true)
    }

    /// 下拉刷新时一并刷新当前这一场：比分、状态、比赛时间都会同步到顶部比分卡。
    /// 是否复用首页刚刷新的整批结果由 store.refreshMatch 统一判断，避免两处各写一套规则。
    private func refreshCurrentMatch(force: Bool = false) async {
        guard !shouldStopFinishedDetailRefresh,
              let slug = currentMatch.leagueSlug else { return }
        await store.refreshMatch(
            leagueSlug: slug,
            eventID: currentMatch.providerEventID,
            date: currentMatch.kickoffAt,
            force: force
        )
    }
}

/// Holds the football playback coordinator while the detail route is temporarily removed for PiP.
@MainActor
private final class FootballPiPSessionOwner {
    static let shared = FootballPiPSessionOwner()

    private var retainedCoordinator: PlaybackCoordinator?
    private var retainedMatchID: String?
    private var retainedSource: FootballLivePluginBridge.Source?
    private var retainedLine: HGPlayLine?
    private var retainedFullscreen = false
    private var retainedFullscreenLocked = true
    private var restoreRoute: (() -> Void)?

    func selection(for matchID: String) -> (
        source: FootballLivePluginBridge.Source,
        line: HGPlayLine,
        fullscreen: Bool,
        fullscreenLocked: Bool
    )? {
        guard retainedMatchID == matchID, let source = retainedSource, let line = retainedLine else { return nil }
        return (source, line, retainedFullscreen, retainedFullscreenLocked)
    }

    func retain(
        _ coordinator: PlaybackCoordinator,
        match: FootballLiveMatch,
        source: FootballLivePluginBridge.Source,
        line: HGPlayLine,
        fullscreen: Bool,
        fullscreenLocked: Bool,
        path: Binding<NavigationPath>
    ) {
        retainedCoordinator = coordinator
        retainedMatchID = match.id
        retainedSource = source
        retainedLine = line
        retainedFullscreen = fullscreen
        retainedFullscreenLocked = fullscreenLocked
        coordinator.waitsForPiPRestoreCompletion = true
        // NavigationPath is opaque: its count cannot prove which route is present.
        // Keep the exact stack snapshot and restore it only when AVKit explicitly asks
        // to bring this PiP session back into the app. Assigning the snapshot is idempotent
        // and cannot append a duplicate match detail route.
        let originalPath = path.wrappedValue
        restoreRoute = {
            path.wrappedValue = originalPath
        }
        coordinator.onPiPRestoreUI = { [weak self] in
            guard let self, self.retainedMatchID == match.id else { return false }
            self.restoreRoute?()
            return true
        }
        coordinator.onPiPDidStop = { [weak self, weak coordinator] in
            self?.scheduleRelease(coordinator)
        }
    }

    func claimCoordinator(for matchID: String) -> PlaybackCoordinator? {
        guard retainedMatchID == matchID, let coordinator = retainedCoordinator else { return nil }
        retainedCoordinator = nil
        retainedMatchID = nil
        retainedSource = nil
        retainedLine = nil
        retainedFullscreen = false
        retainedFullscreenLocked = true
        restoreRoute = nil
        coordinator.onPiPRestoreUI = nil
        coordinator.onPiPWillStart = nil
        coordinator.onPiPDidStop = nil
        return coordinator
    }

    private func scheduleRelease(_ coordinator: PlaybackCoordinator?) {
        guard let coordinator else { return }
        // A user-initiated PiP restore can take longer than a normal PiP dismissal:
        // keep the owner alive while SwiftUI rebuilds the detail route and claims the session.
        let releaseDelay: Duration = coordinator.restoringPiP ? .seconds(12) : .seconds(3)
        Task { @MainActor [weak self, weak coordinator] in
            try? await Task.sleep(for: releaseDelay)
            guard let self, let coordinator,
                  self.retainedCoordinator === coordinator,
                  !coordinator.pipActive, !coordinator.restoringPiP else { return }
            self.retainedCoordinator = nil
            self.retainedMatchID = nil
            self.retainedSource = nil
            self.retainedLine = nil
            self.retainedFullscreen = false
            self.retainedFullscreenLocked = true
            self.restoreRoute = nil
            coordinator.onPiPRestoreUI = nil
            coordinator.onPiPWillStart = nil
            coordinator.onPiPDidStop = nil
        }
    }
}

/// 内嵌直播播放器的加载/错误状态层（复用短剧播放器语义：readyIndex=未就绪，errors=失败文案）。
/// 加载层不拦截触摸（仍可呼出播控）；错误层接管触摸，仅重试可点。
private struct FootballPlayerStatusOverlay: View {
    let isLoading: Bool
    var isReplay: Bool = false
    let errorText: String?
    var onRetry: (() -> Void)?

    var body: some View {
        ZStack {
            if let errorText {
                VStack(spacing: 14) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    if let onRetry {
                        Button {
                            onRetry()
                        } label: {
                            Text("重试")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.black.opacity(0.85))
                                .padding(.horizontal, 22)
                                .padding(.vertical, 8)
                                .background(Color.white.opacity(0.92), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("football.inlinePlayer.retry")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.55))
            } else if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                        .scaleEffect(1.15)
                        .tint(.white)
                    Text(isReplay ? "正在加载回放…" : "正在连接直播线路…")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.8))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .allowsHitTesting(errorText != nil)
        .animation(.easeOut(duration: 0.18), value: errorText == nil)
        .accessibilityIdentifier("football.inlinePlayer.statusOverlay")
    }
}

/// 详情页吸顶头内的 16:9 直播播放器：复用全局播放内核，支持暂停、静音、全屏与关闭。
/// 全屏使用同一个播放内核，退出全屏/返回后继续在详情页内播放，不会重新加载。
@MainActor
private struct FootballInlineLivePlayer: View {
    let match: FootballLiveMatch
    let source: FootballLivePluginBridge.Source
    let line: HGPlayLine
    /// 横屏铺满状态由详情页布局决定；不再打开新的全屏播放器页面。
    let isFullscreen: Bool
    /// 详情页 overlay 传出的安全区 insets：全屏铺满后播控据此抬高内边距，避免贴到物理屏幕边缘。
    let chromeInsets: EdgeInsets
    var onClose: () -> Void

    private var detail: HGSeriesDetail { source.detail }

    /// 当前播放索引的错误文案（nil = 无错误）；重试走 coordinator 统一自愈阶梯。
    private var coordinatorError: String? {
        guard let e = coordinator.errors[coordinator.current ?? 0], !e.isEmpty else { return nil }
        return e
    }

    @StateObject private var coordinator: PlaybackCoordinator
    /// 亮度/音量手势调节（与系统播放器共用 PlayerAdjuster 组件）。
    @StateObject private var adjuster = PlayerAdjuster()
    @State private var controlsVisible = true
    @State private var isReplayScrubbing = false
    @State private var replayScrubFraction = 0.0
    /// 首帧出现后保持加载层关闭，避免自动故障转移重置 readyIndex 时让连接提示闪烁。
    @State private var didRenderFirstFrame = false
    @State private var controlsHideTask: Task<Void, Never>?
    @Environment(\.appNavigationPath) private var appNavigationPath

    init(
        match: FootballLiveMatch,
        source: FootballLivePluginBridge.Source,
        line: HGPlayLine,
        isFullscreen: Bool,
        chromeInsets: EdgeInsets,
        onClose: @escaping () -> Void
    ) {
        self.match = match
        self.source = source
        self.line = line
        self.isFullscreen = isFullscreen
        self.chromeInsets = chromeInsets
        self.onClose = onClose
        let coordinator = FootballPiPSessionOwner.shared.claimCoordinator(for: match.id)
            ?? (source.pluginID == FootballLiveMockLines.pluginID
                ? FootballLiveMockLines.makeCoordinator(series: source.series, line: line)
                : PlaybackCoordinator(series: source.series, isFootballReplay: source.isReplay))
        // The selected source lifecycle, not the match scoreboard state, determines VOD controls.
        coordinator.isFootballReplay = source.isReplay
        _coordinator = StateObject(wrappedValue: coordinator)
    }

    /// 播控内边距：竖屏内嵌 10pt 贴边；全屏铺满后画面延伸进安全区，改用安全区感知内边距
    /// （数值与短剧横屏播控 footballLandscapeControls 对齐），避免按钮贴到物理屏幕边缘。
    private var chromePadding: EdgeInsets {
        let h = max(max(chromeInsets.leading, chromeInsets.trailing), 24)
        return isFullscreen
            ? EdgeInsets(
                top: max(chromeInsets.top, 12) + 4,
                leading: h,
                bottom: max(chromeInsets.bottom, 14) + 4,
                trailing: h
            )
            : EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
    }

    var body: some View {
        ZStack {
            Color.black
            PlayerLayerView(coordinator: coordinator, fill: false, engine: coordinator.engineKind)
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .center)
                .allowsHitTesting(false)
            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                .allowsHitTesting(false)
            // Tap target above decorative gradients and below the control buttons;
            // the catcher also owns the brightness/volume strips (outer 20% vertical pans).
            PlayerTouchCatcher(
                playbackReady: coordinator.readyIndex != nil,
                edgeBackWidth: 0,
                speedMode: false,
                speedEnabled: false,
                onTap: { toggleControls() },
                onSpeedBegan: {},
                onSpeedChanged: { _ in },
                onSpeedEnded: {},
                landscape: isFullscreen,
                onAdjustBegan: { adjuster.begin($0) },
                onAdjustChanged: { adjuster.change($0, fraction: $1) },
                onAdjustEnded: { adjuster.end() }
            )
            // 加载/错误状态层：resolve 与起播期间显示连接中；起播失败显示错误卡+重试
            // （重试走统一自愈：重解析→换画质→换线路）。加载层不拦截触摸。
            FootballPlayerStatusOverlay(
                isLoading: !didRenderFirstFrame && coordinatorError == nil,
                isReplay: source.isReplay,
                errorText: coordinatorError,
                onRetry: coordinatorError == nil ? nil : {
                    didRenderFirstFrame = false
                    coordinator.retry(coordinator.current ?? 0)
                }
            )
            VStack(spacing: 0) {
                HStack(spacing: 7) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 11, weight: .semibold))
                    Text(line.name.isEmpty ? (source.isReplay ? "回放线路" : "直播线路") : line.name)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .accessibilityIdentifier("football.inlinePlayer.lineName")
                    Spacer(minLength: 0)
                    controlButton("xmark", identifier: "football.inlinePlayer.close") {
                        onClose()
                    }
                }
                Spacer(minLength: 0)
                if source.isReplay {
                    TimelineView(.periodic(from: Date(), by: 0.25)) { _ in
                        VStack(spacing: 2) {
                            if coordinator.duration > 0 {
                                Slider(
                                    value: Binding(
                                        get: {
                                            isReplayScrubbing
                                                ? replayScrubFraction
                                                : min(1, max(0, coordinator.time / coordinator.duration))
                                        },
                                        set: { replayScrubFraction = $0 }
                                    ),
                                    in: 0...1,
                                    onEditingChanged: { editing in
                                        isReplayScrubbing = editing
                                        if editing {
                                            replayScrubFraction = min(1, max(0, coordinator.time / max(0.001, coordinator.duration)))
                                        } else {
                                            coordinator.seek(fraction: replayScrubFraction)
                                            scheduleControlsHide()
                                        }
                                    }
                                )
                                .tint(.white)
                                HStack {
                                    Text(replayTimeLabel(isReplayScrubbing ? replayScrubFraction * coordinator.duration : coordinator.time))
                                    Spacer()
                                    Text(replayTimeLabel(coordinator.duration))
                                }
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.9))
                            }
                            // 加载状态统一由中央加载层表达；时长未解析出时进度区不放
                            // 任何指示器，只保留等高空白避免按钮行跳动。
                        }
                    }
                    .frame(minHeight: 44)
                    .padding(.horizontal, 2)
                }
                HStack(spacing: 10) {
                    controlButton(
                        coordinator.paused ? "play.fill" : "pause.fill",
                        identifier: "football.inlinePlayer.playPause"
                    ) {
                        coordinator.togglePause()
                    }
                    controlButton(
                        coordinator.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        identifier: "football.inlinePlayer.mute"
                    ) {
                        coordinator.setMuted(!coordinator.muted)
                    }
                    if source.isReplay {
                        Button(action: cycleReplayRate) {
                            Text(PlaybackCoordinator.formatRate(coordinator.playbackRate).replacingOccurrences(of: "x", with: "×"))
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .frame(minWidth: 38, minHeight: 30)
                                .padding(.horizontal, 4)
                                .background(Color.black.opacity(0.35), in: Capsule())
                                .overlay { Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.6) }
                        }
                        .buttonStyle(PressScale(scale: 0.92))
                        .accessibilityLabel("播放倍速")
                        .accessibilityIdentifier("football.inlinePlayer.replayRate")
                    }
                    Spacer(minLength: 0)
                    controlButton("pip.enter", identifier: "football.inlinePlayer.pip") {
                        coordinator.togglePiP()
                    }
                    controlButton(
                        isFullscreen
                            ? "arrow.down.right.and.arrow.up.left"
                            : "arrow.up.left.and.arrow.down.right",
                        identifier: "football.inlinePlayer.fullscreen"
                    ) {
                        // 全屏 = 当前详情播放器转横屏铺满，不再打开新的播放器页面。
                        if isFullscreen {
                            // 先请求回到竖屏内嵌布局，转屏完成后重新开放设备方向跟随。
                            OrientationGate.exitLandscape(reunlockAfter: true)
                        } else {
                            OrientationGate.lockLandscapeForUser()
                        }
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(chromePadding)
            .opacity(controlsVisible || coordinator.paused ? 1 : 0)
            .allowsHitTesting(controlsVisible || coordinator.paused)
        }
        .background(Color.black)
        .clipped()
        // 亮度/音量调节 HUD：顶部居中，位于线路名 chrome 行下方。
        .overlay(alignment: .top) {
            if let h = adjuster.hud {
                PlayerAdjustHUD(side: h.side, value: h.value)
                    .padding(.top, 46)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        // 屏幕外的 MPVolumeView 桥：iOS 写系统音量的唯一受支持方式。
        .background {
            HiddenVolumeView(adjuster: adjuster)
                .frame(width: 160, height: 36)
                .offset(x: -3000, y: -3000)
                .allowsHitTesting(false)
        }
        .accessibilityIdentifier("football.inlinePlayer")
        .task {
            coordinator.start()
            didRenderFirstFrame = coordinator.hasFirstFrame
            coordinator.detail = detail
            // Recreated views keep the retained live line and current episode; only a fresh
            // coordinator adopts the preferred line and starts at its first channel.
            if coordinator.current == nil {
                coordinator.adoptPreferredLine()
                if !coordinator.episodes.isEmpty { coordinator.select(0) }
            } else if !coordinator.restoringPiP, coordinator.readyIndex == nil,
                      let idx = coordinator.current {
                // claimCoordinator 取回的会话已死（PiP 归还窗口内被停止、地址过期且不会再发失败信号）：
                // 重试当前频道，走统一的地址失效自愈（重解析→换画质→换线路）。正在 PiP 恢复中的会话不动。
                coordinator.retry(idx)
            }
            coordinator.onPiPWillStart = { [weak coordinator] in
                guard let coordinator else { return }
                // Persist the line actually active in the coordinator, not the initial
                // line argument captured when this SwiftUI view was first created.
                let activeLine = coordinator.lines.indices.contains(coordinator.lineIndex)
                    ? coordinator.lines[coordinator.lineIndex]
                    : line
                FootballPiPSessionOwner.shared.retain(
                    coordinator,
                    match: match,
                    source: source,
                    line: activeLine,
                    fullscreen: isFullscreen,
                    fullscreenLocked: false,
                    path: appNavigationPath
                )
            }
            scheduleControlsHide()
        }
        .compatOnChange(of: coordinator.hasFirstFrame) { hasFrame in
            if hasFrame { didRenderFirstFrame = true }
        }
        // 切换到另一条线路后，新的线路尚未显示首帧，应重新显示连接状态。
        .compatOnChange(of: coordinator.lineIndex) { _ in
            didRenderFirstFrame = false
        }
        .compatOnChange(of: coordinator.paused) { paused in
            if paused {
                controlsHideTask?.cancel()
                controlsVisible = true
            } else {
                scheduleControlsHide()
            }
        }
        // 线路健康状态与当前播放状态分离：成功起播标记正常，播放器报错标记异常。
        // 自愈成功后 readyIndex 再次回调，会把线路从异常恢复为正常。
        .compatOnChange(of: coordinator.readyIndex) { ready in
            if ready != nil {
                FootballLiveLineStatusStore.shared.set(
                    .normal,
                    eventID: match.providerEventID,
                    lineID: "\(source.pluginID)#\(source.isReplay ? "replay:" : "live:")\(line.id)"
                )
            }
        }
        .compatOnChange(of: coordinator.errors) { errors in
            if coordinator.readyIndex == nil, errors.values.contains(where: { !$0.isEmpty }) {
                FootballLiveLineStatusStore.shared.set(
                    .abnormal,
                    eventID: match.providerEventID,
                    lineID: "\(source.pluginID)#\(source.isReplay ? "replay:" : "live:")\(line.id)"
                )
            }
        }
        .onDisappear {
            controlsHideTask?.cancel()
            // 关闭/离开播放器时恢复进入前的屏幕亮度。
            adjuster.restoreBrightness()
            if coordinator.pipActive || coordinator.restoringPiP {
                // PiP 保留播放内核，不销毁引擎。
                return
            }
            coordinator.teardown()
        }
    }

    private func replayTimeLabel(_ seconds: Double) -> String {
        let value = seconds.isFinite ? max(0, Int(seconds)) : 0
        let hours = value / 3600
        let minutes = (value % 3600) / 60
        let remaining = value % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, remaining)
            : String(format: "%02d:%02d", minutes, remaining)
    }

    private func cycleReplayRate() {
        let steps = PlaybackCoordinator.rateSteps.filter { $0 <= coordinator.engine.maxRate + 0.001 }
        guard !steps.isEmpty else { return }
        let current = coordinator.playbackRate
        let index = steps.firstIndex(where: { abs($0 - current) < 0.01 }) ?? 0
        coordinator.lockRate(steps[(index + 1) % steps.count])
        controlsVisible = true
        scheduleControlsHide()
    }

    /// 轻触切换播控显隐（与短剧共用播放器一致）：显示时点一下立刻隐藏，
    /// 藏着时点一下显示并重新计时 3 秒自动隐藏；暂停时播控必须可见，留着播放按钮。
    private func toggleControls() {
        guard !coordinator.paused else {
            withAnimation(.easeOut(duration: 0.16)) { controlsVisible = true }
            return
        }
        if controlsVisible {
            controlsHideTask?.cancel()
            withAnimation(.easeOut(duration: 0.16)) { controlsVisible = false }
        } else {
            withAnimation(.easeOut(duration: 0.16)) { controlsVisible = true }
            scheduleControlsHide()
        }
    }

    private func scheduleControlsHide() {
        controlsHideTask?.cancel()
        guard !coordinator.paused else { controlsVisible = true; return }
        controlsVisible = true
        controlsHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, !coordinator.paused else { return }
            withAnimation(.easeOut(duration: 0.2)) { controlsVisible = false }
        }
    }

    private func controlButton(
        _ icon: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            controlsVisible = true
            scheduleControlsHide()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Color.black.opacity(0.35), in: Circle())
                .overlay {
                    Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.6)
                }
        }
        .buttonStyle(PressScale(scale: 0.92))
        .accessibilityIdentifier(identifier)
    }
}
