import SwiftUI

struct FootballLeagueOption: Identifiable, Hashable, Codable, Sendable {
    let slug: String
    let name: String
    let region: String
    let abbreviation: String?
    var id: String { slug }
    var localizedName: String { Self.localizedName(for: slug, fallback: name) }

    static func localizedName(for slug: String?, fallback: String) -> String {
        guard let slug else { return fallback }
        return chineseNames[slug] ?? fallback
    }

    private static let chineseNames: [String: String] = [
        "eng.1": "英超", "eng.2": "英冠", "eng.3": "英甲", "eng.4": "英乙",
        "esp.1": "西甲", "esp.2": "西乙", "ger.1": "德甲", "ger.2": "德乙",
        "ita.1": "意甲", "ita.2": "意乙", "fra.1": "法甲", "fra.2": "法乙",
        "ned.1": "荷甲", "por.1": "葡超", "sco.1": "苏超", "tur.1": "土超",
        "bel.1": "比甲", "usa.1": "美职联", "chn.1": "中超", "jpn.1": "日职联",
        "kor.1": "韩K联", "aus.1": "澳超", "bra.1": "巴甲", "arg.1": "阿甲",
        "mex.1": "墨超", "uefa.champions": "欧冠", "uefa.europa": "欧联杯",
        "uefa.europa.conf": "欧协联", "uefa.euro": "欧洲杯", "fifa.world": "世界杯",
        "fifa.cwc": "世俱杯", "afc.champions": "亚冠", "conmebol.libertadores": "解放者杯",
        "concacaf.champions": "中北美冠军杯"
    ]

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
        .init(slug: "eng.1", name: "英超", region: "欧洲"),
        .init(slug: "esp.1", name: "西甲", region: "欧洲"),
        .init(slug: "ger.1", name: "德甲", region: "欧洲"),
        .init(slug: "ita.1", name: "意甲", region: "欧洲"),
        .init(slug: "fra.1", name: "法甲", region: "欧洲")
    ]

    // ESPN supplies optional competitions; the five fixed leagues are always available offline.
    static let fallback: [FootballLeagueOption] = fixedOptions + [
        .init(slug: "uefa.champions", name: "欧冠", region: "洲际赛事"),
        .init(slug: "uefa.europa", name: "欧联", region: "洲际赛事"),
        .init(slug: "fifa.world", name: "世界杯", region: "国家队"),
        .init(slug: "usa.1", name: "美职联", region: "美洲"),
        .init(slug: "chn.1", name: "中超", region: "亚洲 / 大洋洲")
    ]

    static let defaultEnabled = fixedSlugs + [
        "uefa.champions", "uefa.europa", "fifa.world", "usa.1"
    ]
}

private struct FootballMatchScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

@MainActor
struct FootballLiveHomeView: View {
    @StateObject private var store: FootballLiveStore
    @State private var scheduler: FootballLiveScheduler
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedLeague = "all"
    @State private var selectedMatchFilter: FootballMatchListFilter = .all
    @State private var isMatchHeaderCollapsed = false

    init() {
        let store = FootballLiveStore()
        _store = StateObject(wrappedValue: store)
        _scheduler = State(initialValue: FootballLiveScheduler(store: store))
    }

    /// 五大联赛固定在最前（不随当日有无比赛变化），其余联赛按今日赛程动态补充。
    private static let fixedLeagueNames = ["英超", "西甲", "意甲", "德甲", "法甲"]

    /// 常看联赛优先排序，其余按名称排；筛选值就是 jrs33 的中文联赛名。
    private static let preferredLeagues = [
        "英超", "西甲", "意甲", "德甲", "法甲", "欧冠", "欧联", "中超",
        "亚冠", "日职联", "韩K联", "美职联", "英冠", "荷甲", "葡超", "土超"
    ]

    private var leagues: [FootballLeagueOption] {
        var seen = Set(Self.fixedLeagueNames)
        let fixed = Self.fixedLeagueNames.map { FootballLeagueOption(slug: $0, name: $0, region: "") }
        var extras: [FootballLeagueOption] = []
        for match in store.matches {
            let name = match.competition.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, seen.insert(name).inserted else { continue }
            extras.append(FootballLeagueOption(slug: name, name: name, region: ""))
        }
        extras.sort { lhs, rhs in
            let li = Self.preferredLeagues.firstIndex(of: lhs.name) ?? Int.max
            let ri = Self.preferredLeagues.firstIndex(of: rhs.name) ?? Int.max
            if li != ri { return li < ri }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return fixed + extras
    }

    private var dayMatches: [FootballLiveMatch] { store.matches }

    private var liveMatches: [FootballLiveMatch] {
        store.matches.filter { [.live, .halftime, .extraTime, .penalties].contains($0.state) }
    }

    /// 直播比赛集合变化时才重新预取线路，比分刷新不重复触发。
    private var livePrefetchKey: String {
        liveMatches.map(\.id).joined(separator: ",")
    }

    private var visibleMatches: [FootballLiveMatch] {
        dayMatches
            .filter { selectedLeague == "all" || $0.competition.name == selectedLeague }
            .filter { selectedMatchFilter.includes($0.state) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if isMatchHeaderCollapsed {
                // 收起筛选区后保留轻量状态条，提示当前筛选与实时比赛数量。
                HStack(spacing: 10) {
                    Image(systemName: "sportscourt.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("赛事中心")
                        .font(.subheadline.weight(.bold))
                    Text(selectedLeague == "all"
                         ? "全部赛事"
                         : (leagues.first(where: { $0.slug == selectedLeague })?.localizedName ?? "当前联赛"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    let liveCount = visibleMatches.filter {
                        [.live, .halftime, .extraTime, .penalties].contains($0.state)
                    }.count
                    if liveCount > 0 {
                        HStack(spacing: 4) {
                            Circle().fill(Color.red).frame(width: 6, height: 6)
                            Text("\(liveCount) 场进行中")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.red)
                        }
                    } else {
                        Text("今日")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(Color(uiColor: .systemGroupedBackground))
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityIdentifier("football.home.compactHeader")
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("赛事中心")
                                .font(.system(size: 25, weight: .bold, design: .rounded))
                                .accessibilityIdentifier("football.home.title")
                            Text("实时比分 · 赛程")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            leagueChip("全部", value: "all")
                            ForEach(leagues) { league in
                                leagueChip(league.localizedName, value: league.slug)
                            }
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            matchFilterChip(.all, count: dayMatches.count)
                            matchFilterChip(.live, count: dayMatches.filter {
                                [.live, .halftime, .extraTime, .penalties].contains($0.state)
                            }.count)
                            matchFilterChip(.upcoming, count: dayMatches.filter { $0.state == .scheduled }.count)
                            matchFilterChip(.finished, count: dayMatches.filter { $0.state == .finished }.count)
                        }
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "calendar")
                            .font(.caption.weight(.semibold))
                        Text("今日赛事 · 实时更新")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .background(Color(uiColor: .systemGroupedBackground))
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityIdentifier("football.home.filterHeader")
            }

            Divider()

            // 只有赛事列表滚动；上方模块与筛选栏不参与滚动。
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: FootballMatchScrollOffsetKey.self,
                            value: proxy.frame(in: .named("football-match-list")).minY
                        )
                    }
                    .frame(height: 1)

                    HStack(alignment: .firstTextBaseline) {
                        Text("赛事列表").font(.headline.weight(.bold))
                        Spacer()
                        Text("当前筛选 \(visibleMatches.count) 场")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        let liveCount = visibleMatches.filter {
                            [.live, .halftime, .extraTime, .penalties].contains($0.state)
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

                    if store.isLoading && store.matches.isEmpty {
                        ProgressView("正在加载赛事…").frame(maxWidth: .infinity).padding(.vertical, 48)
                    } else if visibleMatches.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "sportscourt.fill").font(.system(size: 36)).foregroundStyle(.tertiary)
                            Text(selectedMatchFilter == .all ? "暂无赛事数据" : "当前筛选下暂无比赛")
                                .font(.headline)
                            Text(selectedMatchFilter == .all ? "下拉刷新或稍后再试" : "试试切换赛事状态或联赛筛选")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 44)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(visibleMatches) { match in
                                // 使用 value-based 导航，让外层 RootTabView 的 NavigationPath
                                // 能感知详情页 push，从而同步隐藏自定义底部 TabBar。
                                NavigationLink(value: match) {
                                    FootballMatchCard(match: match)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if let error = store.lastError {
                        Text("部分赛事数据暂不可用：\(error)").font(.footnote).foregroundStyle(.secondary)
                    }
                    if store.isStale {
                        Label("当前显示缓存数据，正在尝试更新", systemImage: "clock.arrow.circlepath")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            }
            .coordinateSpace(name: "football-match-list")
            .onPreferenceChange(FootballMatchScrollOffsetKey.self) { offset in
                let shouldCollapse = offset < -12
                guard shouldCollapse != isMatchHeaderCollapsed else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    isMatchHeaderCollapsed = shouldCollapse
                }
            }
            .refreshable {
                await store.load(leagueSlugs: [], date: nil, forceRefresh: true)
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .navigationBar)
        // 注册在 NavigationStack 内容层；value 导航会写入 Stack(path:) 绑定的路径。
        .navigationDestination(for: FootballLiveMatch.self) { match in
            FootballMatchDetailView(match: match, store: store)
        }
        .onAppear {
            scheduler.configure(leagueSlugs: [], date: nil)
            scheduler.setForeground(scenePhase == .active)
            scheduler.setVisible(true)
        }
        .onDisappear { scheduler.stop() }
        .onChange(of: scenePhase) { scheduler.setForeground($0 == .active) }
        // 首页加载完成后，为正在直播的比赛预取线路，进入详情页即可直接展示。
        .task(id: livePrefetchKey) {
            guard scenePhase == .active else { return }
            await FootballLivePluginBridge.prefetchLiveSources(for: liveMatches)
        }
    }

    private func leagueChip(_ title: String, value: String) -> some View {
        let selected = selectedLeague == value
        return Button { selectedLeague = value } label: {
            Text(title).font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Capsule().fill(selected ? Color.accentColor : Color(uiColor: .secondarySystemGroupedBackground)))
        }
        .buttonStyle(.plain)
    }

    private func matchFilterChip(_ filter: FootballMatchListFilter, count: Int) -> some View {
        let selected = selectedMatchFilter == filter
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) { selectedMatchFilter = filter }
        } label: {
            HStack(spacing: 5) {
                if filter == .live {
                    Circle().fill(selected ? Color.white : Color.red).frame(width: 6, height: 6)
                }
                Text(filter.title)
                Text(count.formatted())
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(selected ? Color.white.opacity(0.78) : Color.secondary)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Capsule().fill(selected ? Color.accentColor : Color(uiColor: .tertiarySystemGroupedBackground)))
        }
        .buttonStyle(.plain)
    }

}


private struct FootballLeagueManagerView: View {
    let options: [FootballLeagueOption]
    @Binding var enabledSlugs: String
    let onRefreshCatalog: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isRefreshingCatalog = false
    @State private var searchText = ""
    @State private var isRunningLanguageDiagnostic = false
    @State private var showLanguageDiagnostic = false
    @State private var languageDiagnosticResult = ""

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
                    Text("目录来自 ESPN 足球联赛索引，地区按联赛代码归类。只有启用的联赛会显示在首页导航，并参与赛程和比分请求。")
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
                    Button {
                        Task {
                            isRunningLanguageDiagnostic = true
                            languageDiagnosticResult = await ESPNFootballProvider().diagnoseChineseLanguage()
                            isRunningLanguageDiagnostic = false
                            showLanguageDiagnostic = true
                        }
                    } label: {
                        HStack {
                            if isRunningLanguageDiagnostic {
                                ProgressView().padding(.trailing, 4)
                                Text("正在测试 ESPN 中文参数…")
                            } else {
                                Label("测试 ESPN 原生中文支持", systemImage: "character.bubble")
                            }
                        }
                    }
                    .disabled(isRunningLanguageDiagnostic)
                    Text("仅在你主动点击时请求 5 次 ESPN 比分接口，不影响正常比分刷新。")
                        .font(.caption).foregroundStyle(.secondary)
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
            .alert("ESPN 中文参数测试结果", isPresented: $showLanguageDiagnostic) {
                Button("确定", role: .cancel) { }
            } message: {
                Text(languageDiagnosticResult)
            }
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

    func includes(_ state: FootballLiveMatchState) -> Bool {
        switch self {
        case .all: true
        case .live: [.live, .halftime, .extraTime, .penalties].contains(state)
        case .upcoming: state == .scheduled
        case .finished: state == .finished
        }
    }
}

private struct FootballMatchCard: View {
    let match: FootballLiveMatch
    @State private var liveDotVisible = true

    private var isLive: Bool {
        [.live, .halftime, .extraTime, .penalties].contains(match.state)
    }

    private var statusColor: Color {
        if isLive { return .red }
        switch match.state {
        case .finished: return .secondary
        case .scheduled: return .accentColor
        case .postponed, .cancelled, .suspended: return .orange
        default: return .secondary
        }
    }

    private func redCardCount(for team: FootballLiveTeam) -> Int {
        match.events.filter { $0.kind == .redCard && $0.teamID == team.id }.count
    }

    private var kickoffLabel: String {
        FootballLiveDateFormatter.string(
            from: match.kickoffAt,
            pattern: "MM-dd HH:mm",
            timeZone: .autoupdatingCurrent
        ) ?? "开赛时间待定"
    }

    var body: some View {
        VStack(spacing: 12) {
            competitionHeader

            HStack(alignment: .center, spacing: 8) {
                teamColumn(match.homeTeam)

                VStack(spacing: 6) {
                    if match.state == .scheduled {
                        Text("VS")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.tertiary)
                        Text(FootballLiveDateFormatter.string(
                            from: match.kickoffAt,
                            pattern: "HH:mm",
                            timeZone: .autoupdatingCurrent
                        ) ?? "待定")
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 8) {
                            Text(match.homeScore.map(String.init) ?? "–")
                            Text(":").foregroundStyle(.tertiary)
                            Text(match.awayScore.map(String.init) ?? "–")
                        }
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                        Text(statusText(match))
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(statusColor)
                    }
                }
                .frame(minWidth: 82)

                teamColumn(match.awayTeam)
            }
            .padding(.vertical, 2)

            HStack(spacing: 5) {
                Image(systemName: "clock")
                Text(kickoffLabel)
                if let venue = match.venueName, !venue.isEmpty {
                    Text("·")
                    Image(systemName: "mappin")
                    Text([venue, match.venueCity].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 14)
        .background {
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
                .overlay(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 19, style: .continuous)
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
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .strokeBorder(isLive ? Color.red.opacity(0.24) : Color.primary.opacity(0.06), lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("football.matchCard.\(match.id)")
        .onAppear {
            if isLive { liveDotVisible = false }
        }
        .onChange(of: isLive) { active in
            if active { liveDotVisible = false }
            else { liveDotVisible = true }
        }
    }

    private var competitionHeader: some View {
        HStack(spacing: 7) {
            competitionLogo
            Text(FootballLeagueOption.localizedName(for: match.leagueSlug, fallback: match.competition.name))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                if isLive {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 6, height: 6)
                        .opacity(liveDotVisible ? 1 : 0.25)
                        .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: liveDotVisible)
                }
                Text(competitionStatusText(match))
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
            }
            .foregroundStyle(statusColor)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(statusColor.opacity(0.10), in: Capsule())
        }
    }

    @ViewBuilder
    private var competitionLogo: some View {
        if let url = match.competition.logoURL {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Image(systemName: "trophy").foregroundStyle(.tertiary)
            }
            .frame(width: 18, height: 18)
        } else {
            Image(systemName: "trophy")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private func teamColumn(_ team: FootballLiveTeam) -> some View {
        VStack(spacing: 7) {
            if let url = team.logoURL {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Image(systemName: "shield.fill").foregroundStyle(.tertiary)
                }
                .frame(width: 42, height: 42)
            } else {
                Image(systemName: "shield.fill")
                    .font(.system(size: 31))
                    .foregroundStyle(.tertiary)
                    .frame(width: 42, height: 42)
            }
            HStack(spacing: 4) {
                Text(team.shortName ?? team.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .foregroundStyle(.primary)
                if redCardCount(for: team) > 0 {
                    HStack(spacing: 2) {
                        Image(systemName: "rectangle.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.red)
                        if redCardCount(for: team) > 1 {
                            Text("\(redCardCount(for: team))")
                                .font(.system(size: 9, weight: .bold).monospacedDigit())
                                .foregroundStyle(.red)
                        }
                    }
                    .accessibilityLabel("\(redCardCount(for: team)) 张红牌")
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func competitionStatusText(_ match: FootballLiveMatch) -> String {
        switch match.state {
        // 卡片右上角固定显示比赛状态，进行分钟保留在比分下方的中央位置。
        case .live: "直播中"
        case .halftime: "中场休息"
        case .extraTime: "加时赛"
        case .penalties: "点球大战"
        default: statusText(match)
        }
    }

    private func statusText(_ match: FootballLiveMatch) -> String {
        switch match.state {
        case .scheduled: "未开始"
        case .live: match.displayClock ?? "进行中"
        case .halftime: "中场"
        case .extraTime: match.displayClock ?? "加时"
        case .penalties: "点球"
        case .suspended: "比赛中断"
        case .postponed: "比赛延期"
        case .cancelled: "比赛取消"
        case .finished: "完场"
        case .unknown: match.rawStatus ?? "状态未知"
        }
    }
}


private struct FootballDetailTopScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

@MainActor
struct FootballMatchDetailView: View {
    let match: FootballLiveMatch
    @ObservedObject var store: FootballLiveStore
    @State private var scheduler: FootballLiveScheduler
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var pluginStore = PluginStore.shared
    @State private var liveSourceSeries: HGSeries?
    @State private var liveSourceDetail: HGSeriesDetail?
    @State private var liveSourceLoading = false
    @State private var liveSourceError: String?
    @State private var isScoreHeaderCompact = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appNavigationPath) private var appNavigationPath

    init(match: FootballLiveMatch, store: FootballLiveStore) {
        self.match = match
        self.store = store
        _scheduler = State(initialValue: FootballLiveScheduler(store: store))
    }

    private var currentMatch: FootballLiveMatch { store.match(id: match.id) ?? match }


    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: FootballDetailTopScrollOffsetKey.self,
                        value: proxy.frame(in: .named("football.detail.scroll")).minY
                    )
                }
                .frame(height: 1)
                scoreHeader
                matchInfoPanel
                liveSourceSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .coordinateSpace(name: "football.detail.scroll")
        .onPreferenceChange(FootballDetailTopScrollOffsetKey.self) { offset in
            let shouldCompact = offset < -92
            guard shouldCompact != isScoreHeaderCompact else { return }
            withAnimation(.snappy(duration: 0.22)) {
                isScoreHeaderCompact = shouldCompact
            }
        }
        .overlay(alignment: .top) {
            if isScoreHeaderCompact {
                compactScoreHeader
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .background(.ultraThinMaterial)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(1)
                }
        }
        .scrollIndicators(.hidden)
        .background(Color(uiColor: .systemGroupedBackground))
        // 详情页只保留一个自定义返回：系统导航栏在整条修饰链最后隐藏。
        .toolbarBackground(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 12) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回赛事中心")
                .accessibilityIdentifier("football.detail.back")

                Text(FootballLeagueOption.localizedName(for: currentMatch.leagueSlug, fallback: currentMatch.competition.name))
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(.ultraThinMaterial)
        }
        .toolbar(.hidden, for: .navigationBar)
        .refreshable { await loadLiveSources(force: true) }
        .onAppear {
            scheduler.configure(leagueSlugs: [], date: nil)
            scheduler.setForeground(scenePhase == .active)
            scheduler.setVisible(true)
        }
        .onDisappear { scheduler.stop(); store.cancelDetail(eventID: currentMatch.providerEventID) }
        .onChange(of: scenePhase) { scheduler.setForeground($0 == .active) }
        .task(id: "\(currentMatch.id):\(currentMatch.state.rawValue):\(currentMatch.kickoffAt?.timeIntervalSince1970 ?? -1):\(scenePhase == .active)") {
            guard scenePhase == .active else { return }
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

    private var footballPlugin: InstalledPlugin? {
        pluginStore.plugins.first { $0.id == FootballLivePluginBridge.pluginID }
    }

    private var liveSourceAvailability: FootballLiveSourceRequestAvailability {
        FootballLiveSourceRequestPolicy.availability(for: currentMatch)
    }

    /// 当前线路来源：`jrs:` 前缀为 jrs 直连，其余为 88 看球回退。
    private var liveSourceProviderLabel: String? {
        guard let series = liveSourceSeries else { return nil }
        return series.seriesId.hasPrefix("jrs:") ? "jrs 直连" : "88 看球"
    }

    /// jrs33 数据面板：比分、半场、角球与进行时间（ESPN 统计在 jrs33 不可用）。
    private var matchInfoPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("比赛信息", systemImage: "info.circle").font(.headline)
            infoRow("联赛", currentMatch.competition.name)
            infoRow("开赛", FootballLiveDateFormatter.string(from: currentMatch.kickoffAt,
                                                         dateStyle: .none,
                                                         timeStyle: .short) ?? "待定")
            infoRow("状态", currentMatch.displayClock?.isEmpty == false
                    ? "\(statusName(currentMatch.state)) \(currentMatch.displayClock ?? "")"
                    : statusName(currentMatch.state))
            if let home = currentMatch.homeHalfScore, let away = currentMatch.awayHalfScore {
                infoRow("半场", "\(home) - \(away)")
            }
            if let home = currentMatch.homeCorners, let away = currentMatch.awayCorners {
                infoRow("角球", "\(home) - \(away)")
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.primary.opacity(0.04)))
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).font(.footnote).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).font(.footnote.weight(.semibold)).multilineTextAlignment(.trailing)
        }
    }

    private var liveSourceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("直播线路", systemImage: "dot.radiowaves.left.and.right").font(.headline)
                if let sourceDetail = liveSourceDetail {
                    Text("\(sourceDetail.lines.count) 条")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: Capsule())
                }
                if let provider = liveSourceProviderLabel {
                    Text(provider)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                        .accessibilityIdentifier("football.liveLinesProvider")
                }
                Spacer()
                if liveSourceAvailability == .allowed {
                    Button {
                        Task { await loadLiveSources(force: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 32, height: 32)
                            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(liveSourceLoading)
                    .accessibilityLabel("重试加载直播线路")
                    .accessibilityIdentifier("football.liveLinesRetry")
                }
            }
            if liveSourceAvailability == .notStarted {
                Text("未开始，开赛前 2 小时开放线路")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if liveSourceAvailability == .kickoffUnknown {
                Text("开赛时间待确认，暂不请求线路")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if footballPlugin == nil {
                Text("请先在插件中心安装「足球直播」插件")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if footballPlugin?.enabled != true {
                Text("足球直播插件已停用，请启用后重试")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if let series = liveSourceSeries, let sourceDetail = liveSourceDetail, !sourceDetail.lines.isEmpty {
                // 线路可能很多（88 常见 10 条以上），保持原胶囊样式并按行自动换行。
                ChipWrap(spacing: 8) {
                    ForEach(sourceDetail.lines, id: \.id) { line in
                        Button {
                            PlayLinePrefs.set(line.id, for: series)
                            appNavigationPath.wrappedValue.append(Route.play(series, 0))
                        } label: {
                            Text(line.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 13)
                                .frame(height: 38)
                                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.06)))
                        }
                        .buttonStyle(PressScale(scale: 0.97))
                        .accessibilityIdentifier("football.liveLine.\(line.id)")
                    }
                }
                .accessibilityIdentifier("football.liveLinesRow")
            } else if liveSourceLoading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在获取直播线路…").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
            } else if let liveSourceError {
                Text(liveSourceError).font(.footnote).foregroundStyle(.secondary)
            } else if liveSourceDetail != nil {
                Text("暂未匹配到本场赛事的直播线路")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                // 首次进入时先显示加载态，避免闪现「暂无可用直播线路」再出现线路。
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在获取直播线路…").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.primary.opacity(0.04)))
    }



    private func loadLiveSources(force: Bool = false) async {
        guard !liveSourceLoading else { return }
        switch liveSourceAvailability {
        case .notStarted, .kickoffUnknown:
            liveSourceError = nil
            liveSourceDetail = nil
            liveSourceSeries = nil
            return
        case .allowed:
            break
        }
        guard let plugin = PluginStore.snapshot(FootballLivePluginBridge.pluginID) else {
            liveSourceError = nil
            liveSourceDetail = nil
            liveSourceSeries = nil
            return
        }
        guard plugin.enabled else {
            liveSourceError = nil
            liveSourceDetail = nil
            liveSourceSeries = nil
            return
        }
        // 缓存优先：从播放器返回或重新进入详情页时先展示已有线路，不再清空重载。
        if !force, let cached = FootballLivePluginBridge.cachedSource(for: currentMatch) {
            liveSourceSeries = cached.series
            liveSourceDetail = cached.detail
            liveSourceError = nil
            if Date().timeIntervalSince(cached.savedAt) < FootballLivePluginBridge.cacheLifetime { return }
        }
        liveSourceLoading = true
        liveSourceError = nil
        defer { liveSourceLoading = false }
        do {
            let result = try await FootballLivePluginBridge.fetchDetail(for: currentMatch, forceRefresh: force)
            try Task.checkCancellation()
            liveSourceSeries = result.series
            liveSourceDetail = result.detail
            // 播放器会走 Catalog.detail，写入后点线路不再重复请求插件。
            Catalog.primeDetail(result.detail, for: result.series)
        } catch is CancellationError {
            return
        } catch {
            liveSourceError = error.localizedDescription
        }
    }

    private var scoreHeader: some View {
        expandedScoreHeader
    }

    private var compactScoreHeader: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(currentMatch.homeTeam.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(currentMatch.awayTeam.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(spacing: 3) {
                Text(currentMatch.state == .scheduled
                     ? "VS"
                     : "\(currentMatch.homeScore.map(String.init) ?? "–") : \(currentMatch.awayScore.map(String.init) ?? "–")")
                    .font(.system(size: 21, weight: .bold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                HStack(spacing: 4) {
                    if [.live, .extraTime, .penalties].contains(currentMatch.state) {
                        Circle().fill(Color.red).frame(width: 5, height: 5)
                    }
                    Text(currentMatch.displayClock ?? statusName(currentMatch.state))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle([.live, .halftime, .extraTime, .penalties].contains(currentMatch.state) ? Color.red : Color.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                teamCompactLogo(currentMatch.homeTeam)
                teamCompactLogo(currentMatch.awayTeam)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
        .accessibilityIdentifier("football.scoreHeader.compact")
    }

    @ViewBuilder
    private func teamCompactLogo(_ team: FootballLiveTeam) -> some View {
        if let url = team.logoURL {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Image(systemName: "shield.fill").foregroundStyle(.tertiary)
            }
            .frame(width: 27, height: 27)
        } else {
            Image(systemName: "shield.fill")
                .font(.system(size: 22))
                .foregroundStyle(.tertiary)
                .frame(width: 27, height: 27)
        }
    }

    private var expandedScoreHeader: some View {
        VStack(spacing: 15) {
            HStack(spacing: 7) {
                if let url = currentMatch.competition.logoURL {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        Image(systemName: "trophy").foregroundStyle(.tertiary)
                    }
                    .frame(width: 18, height: 18)
                } else {
                    Image(systemName: "trophy").foregroundStyle(.tertiary)
                }
                Text(FootballLeagueOption.localizedName(for: currentMatch.leagueSlug, fallback: currentMatch.competition.name))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                HStack(spacing: 5) {
                    if [.live, .extraTime, .penalties].contains(currentMatch.state) {
                        Circle().fill(Color.red).frame(width: 6, height: 6)
                    }
                    Text(statusName(currentMatch.state))
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle([.live, .halftime, .extraTime, .penalties].contains(currentMatch.state) ? Color.red : Color.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    ([.live, .halftime, .extraTime, .penalties].contains(currentMatch.state) ? Color.red : Color.secondary).opacity(0.10),
                    in: Capsule()
                )
            }

            HStack(alignment: .center, spacing: 8) {
                teamHeader(currentMatch.homeTeam)
                VStack(spacing: 7) {
                    if currentMatch.state == .scheduled {
                        Text("VS")
                            .font(.system(size: 23, weight: .bold, design: .rounded))
                            .foregroundStyle(.tertiary)
                    } else {
                        Text("\(currentMatch.homeScore.map(String.init) ?? "–") : \(currentMatch.awayScore.map(String.init) ?? "–")")
                            .font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                            .minimumScaleFactor(0.8)
                            .lineLimit(1)
                    }
                    Text(currentMatch.displayClock ?? statusName(currentMatch.state))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle([.live, .halftime, .extraTime, .penalties].contains(currentMatch.state) ? Color.red : Color.secondary)
                    if let kickoff = FootballLiveDateFormatter.string(
                        from: currentMatch.kickoffAt,
                        pattern: "yyyy-MM-dd HH:mm",
                        timeZone: .autoupdatingCurrent
                    ) {
                        Text(kickoff)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                teamHeader(currentMatch.awayTeam)
            }

            if let venue = currentMatch.venueName, !venue.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "mappin.and.ellipse")
                    Text([venue, currentMatch.venueCity].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    [.live, .halftime, .extraTime, .penalties].contains(currentMatch.state)
                        ? Color.red.opacity(0.20)
                        : Color.primary.opacity(0.06),
                    lineWidth: 1
                )
        }
        .accessibilityIdentifier("football.scoreHeader")
    }

    private func teamHeader(_ team: FootballLiveTeam) -> some View {
        VStack(spacing: 8) {
            if let url = team.logoURL {
                AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: {
                    Image(systemName: "shield.fill").foregroundStyle(.tertiary)
                }
                .frame(width: 54, height: 54)
            } else {
                Image(systemName: "shield.fill").font(.largeTitle).foregroundStyle(.tertiary).frame(width: 48, height: 48)
            }
            Text(team.name)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity)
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
        case .finished: "全场结束"
        case .unknown: "状态未知"
        }
    }

}
