import SwiftUI

// MARK: - 路由值

/// 联赛积分榜页路由值。
struct FootballLeagueRef: Hashable {
    let leagueSlug: String
    let title: String
}

/// 球队页路由值（含该队联赛上下文，用于拉取球队赛程）。
struct FootballTeamRef: Hashable {
    let teamID: String
    let leagueSlug: String
    let title: String
    let logoURL: String?
}

// MARK: - 联赛积分榜

/// 联赛积分榜页：数据来自 site.web.api 的 standings（内存缓存 6h），行点击进入球队页。
struct FootballStandingsView: View {
    let leagueSlug: String
    let title: String

    @Environment(\.appNavigationPath) private var appNavigationPath
    @State private var rows: [ESPNFootballExtras.FootballStandingRow] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var reloadToken = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if rows.isEmpty && isLoading {
                    ProgressView("正在加载积分榜…").frame(maxWidth: .infinity).padding(.vertical, 48)
                } else if let errorText, rows.isEmpty {
                    errorCard(errorText)
                } else if !rows.isEmpty {
                    headerRow
                    ForEach(rows) { row in standingRow(row) }
                    footnote
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .background(STVTheme.bg.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(leagueSlug):\(reloadToken)") { await load(force: reloadToken > 0) }
        .refreshable { await load(force: true) }
    }

    private func load(force: Bool) async {
        isLoading = true
        errorText = nil
        do {
            let fetchedRows = try await ESPNFootballExtras.standings(leagueSlug: leagueSlug, forceRefresh: force)
            // 积分榜也走 live 插件的本地球队映射；请求插件时只传 ESPN 原始英文全名/短名和 ID。
            let teams = fetchedRows.map { row in
                FootballLiveTeam(
                    id: row.teamID,
                    name: row.englishName ?? row.name,
                    shortName: row.shortName,
                    abbreviation: nil,
                    logoURL: row.logoURL
                )
            }
            let localizedNames = await FootballLiveJSProvider.localizeTeams(teams)
            var displayRows = fetchedRows
            for index in displayRows.indices {
                let row = displayRows[index]
                displayRows[index].name = localizedNames[row.teamID] ?? row.englishName ?? row.name
            }
            rows = displayRows
        } catch {
            errorText = "积分榜加载失败：\(error.localizedDescription)"
        }
        isLoading = false
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            Text("#").frame(width: 24, alignment: .center)
            Text("球队").frame(maxWidth: .infinity, alignment: .leading)
            statColumns { label in
                Text(label).font(.caption2).foregroundStyle(STVTheme.tertiary)
            }
        }
        .padding(.horizontal, 10)
    }

    /// 排名前三区分色：第一名红色、第二名橙色、第三名琥珀金，其余次级色（与详情页排名徽章一致）。
    private static func rankColor(_ rank: Int) -> Color {
        switch rank {
        case 1: return .red
        case 2: return .orange
        case 3: return Color(red: 0.72, green: 0.53, blue: 0.05)
        default: return STVTheme.secondary
        }
    }

    private func standingRow(_ row: ESPNFootballExtras.FootballStandingRow) -> some View {
        Button {
            appNavigationPath.wrappedValue.append(FootballTeamRef(
                teamID: row.teamID, leagueSlug: leagueSlug, title: row.name, logoURL: row.logoURL?.absoluteString
            ))
        } label: {
            HStack(spacing: 0) {
                Text("\(row.rank)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(Self.rankColor(row.rank))
                    .frame(width: 24, alignment: .center)
                HStack(spacing: 8) {
                    FootballLogoView(url: row.logoURL, size: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(STVTheme.text)
                            .lineLimit(1)
                        if let english = row.englishName, english != row.name {
                            Text(english)
                                .font(.system(size: 10))
                                .foregroundStyle(STVTheme.tertiary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                statColumns { value in
                    Text(row.statValue(value))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(value == "积分" ? STVTheme.text : STVTheme.secondary)
                        .fontWeight(value == "积分" ? .bold : .regular)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(STVTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func statColumns<Content: View>(@ViewBuilder content: @escaping (String) -> Content) -> some View {
        HStack(spacing: 0) {
            ForEach(["赛", "胜", "平", "负", "进", "失", "积分"], id: \.self) { label in
                content(label)
                    .frame(width: label == "积分" ? 34 : 26, alignment: .center)
            }
        }
    }

    private var footnote: some View {
        Text("点击球队查看赛程 · 下拉刷新")
            .font(.caption2)
            .foregroundStyle(STVTheme.tertiary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 6)
    }

    private func errorCard(_ text: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 30)).foregroundStyle(STVTheme.tertiary)
            Text(text).font(.footnote).foregroundStyle(STVTheme.secondary).multilineTextAlignment(.center)
            Button("重试") { reloadToken += 1 }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18).padding(.vertical, 8)
                .background(STVTheme.accentSoft, in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .background(STVTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private extension ESPNFootballExtras.FootballStandingRow {
    /// 按表头中文取值。
    func statValue(_ label: String) -> String {
        let value: Int?
        switch label {
        case "赛": value = played
        case "胜": value = wins
        case "平": value = draws
        case "负": value = losses
        case "进": value = goalsFor
        case "失": value = goalsAgainst
        case "积分": value = points
        default: value = nil
        }
        return value.map(String.init) ?? "–"
    }
}

// MARK: - 球队页

/// 球队页：队徽/队名 + 该队同联赛整季赛程（复用首页比赛卡片，点击回比赛详情）。
struct FootballTeamView: View {
    let ref: FootballTeamRef

    @Environment(\.appNavigationPath) private var appNavigationPath
    @State private var matches: [FootballLiveMatch] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var reloadToken = 0
    /// 记录已完成首次定位的球队；刷新赛程时不重复滚动，保留用户当前浏览位置。
    @State private var positionedTeamID: String?
    /// 球队归属联赛（ESPN defaultLeague）：nil 时回退显示入口联赛名。
    @State private var teamLeague: ESPNFootballExtras.TeamLeagueInfo?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    teamHeader
                    if matches.isEmpty && isLoading {
                        ProgressView("正在加载球队赛程…").frame(maxWidth: .infinity).padding(.vertical, 48)
                    } else if let errorText, matches.isEmpty {
                        errorCard(errorText)
                    } else if !matches.isEmpty {
                        scheduleSection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .background(STVTheme.bg.ignoresSafeArea())
            .navigationTitle(ref.title)
            .navigationBarTitleDisplayMode(.inline)
            .task(id: "\(ref.teamID):\(ref.leagueSlug):\(reloadToken)") {
                await load(force: reloadToken > 0)
                guard positionedTeamID != ref.teamID,
                      let targetID = initialScheduleAnchorID else { return }
                // 等待 ForEach 将本次赛程卡片布局完成，再滚动到当前时间附近的比赛。
                await Task.yield()
                proxy.scrollTo(targetID, anchor: .center)
                positionedTeamID = ref.teamID
            }
            .refreshable { await load(force: true) }
        }
    }

    /// 副标题联赛名：优先 ESPN defaultLeague（球队真实归属联赛），
    /// 命中中文名映射用中文；小球队 ESPN 仅挂杯赛；无数据回退入口联赛名。
    private var leagueLine: String {
        if let teamLeague {
            let zh = FootballLeagueOption.localizedName(for: teamLeague.slug, fallback: "")
            if !zh.isEmpty { return zh }
            return teamLeague.name
        }
        return FootballLeagueOption.localizedName(for: ref.leagueSlug, fallback: ref.leagueSlug)
    }

    private var teamHeader: some View {
        HStack(spacing: 14) {
            FootballLogoView(url: ref.logoURL.flatMap { URL(string: $0) }, size: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(ref.title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(STVTheme.text)
                    .lineLimit(2)
                Text(leagueLine)
                    .font(.caption)
                    .foregroundStyle(STVTheme.secondary)
            }
            Spacer(minLength: 4)
        }
        .padding(16)
        .background(STVTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// 首次进入时优先定位正在进行的比赛；否则定位开球时间最接近当前时刻的一场。
    /// matches 已按开球时间升序排列，因此目标上方是历史、下方是未来。
    private var initialScheduleAnchorID: String? {
        if let liveMatch = matches.first(where: {
            [.live, .halftime, .extraTime, .penalties].contains($0.displayState())
        }) {
            return liveMatch.id
        }
        let now = Date()
        return matches
            .filter { $0.kickoffAt != nil && ![.postponed, .cancelled].contains($0.state) }
            .min {
                abs(($0.kickoffAt ?? .distantPast).timeIntervalSince(now))
                    < abs(($1.kickoffAt ?? .distantPast).timeIntervalSince(now))
            }?
            .id
    }

    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("赛程（\(matches.count) 场）")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(STVTheme.text)
            ForEach(matches) { match in
                Button {
                    appNavigationPath.wrappedValue.append(match)
                } label: {
                    FootballMatchCard(match: match)
                }
                .buttonStyle(.plain)
                .id(match.id)
            }
            footnote
        }
    }

    private var footnote: some View {
        Text("点击比赛进入详情 · 下拉刷新")
            .font(.caption2)
            .foregroundStyle(STVTheme.tertiary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 4)
    }

    private func load(force: Bool) async {
        isLoading = true
        errorText = nil
        // 联赛归属与赛程并行加载；归属失败只影响副标题回退，不阻塞赛程。
        async let league: Void = {
            teamLeague = await ESPNFootballExtras.teamDefaultLeague(teamID: ref.teamID, forceRefresh: force)
        }()
        async let schedule: Void = {
            do {
                let fetchedMatches = try await ESPNFootballExtras.teamSchedule(
                    leagueSlug: ref.leagueSlug, teamID: ref.teamID, forceRefresh: force
                )
                // 球队赛程是独立 ESPN 请求，不经过首页 Store 的批量本地化入口，需在这里补齐相同映射。
                let teams = fetchedMatches.flatMap { [$0.homeTeam, $0.awayTeam] }
                let localizedNames = await FootballLiveJSProvider.localizeTeams(teams)
                let localizedMatches = fetchedMatches.map { original -> FootballLiveMatch in
                    var match = original
                    if let chinese = localizedNames[match.homeTeam.id] {
                        match.homeTeam.pluginChineseName = chinese
                    }
                    if let chinese = localizedNames[match.awayTeam.id] {
                        match.awayTeam.pluginChineseName = chinese
                    }
                    return match
                }
                matches = localizedMatches.sorted {
                    ($0.kickoffAt ?? .distantPast) < ($1.kickoffAt ?? .distantPast)
                }
            } catch {
                errorText = "球队赛程加载失败：\(error.localizedDescription)"
            }
        }()
        _ = await (league, schedule)
        isLoading = false
    }

    private func errorCard(_ text: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 30)).foregroundStyle(STVTheme.tertiary)
            Text(text).font(.footnote).foregroundStyle(STVTheme.secondary).multilineTextAlignment(.center)
            Button("重试") { reloadToken += 1 }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18).padding(.vertical, 8)
                .background(STVTheme.accentSoft, in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .background(STVTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
