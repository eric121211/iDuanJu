import SwiftUI

private struct FootballLeagueOption: Identifiable, Hashable {
    let slug: String
    let name: String
    var id: String { slug }
}

@MainActor
struct FootballLiveHomeView: View {
    @StateObject private var store: FootballLiveStore
    @State private var scheduler: FootballLiveScheduler
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedLeague = "all"
    @State private var selectedDate = Calendar.current.startOfDay(for: Date())

    private let leagues: [FootballLeagueOption] = [
        .init(slug: "eng.1", name: "英超"), .init(slug: "esp.1", name: "西甲"),
        .init(slug: "ger.1", name: "德甲"), .init(slug: "ita.1", name: "意甲"),
        .init(slug: "fra.1", name: "法甲"), .init(slug: "uefa.champions", name: "欧冠"),
        .init(slug: "uefa.europa", name: "欧联"), .init(slug: "fifa.world", name: "世界杯"),
        .init(slug: "usa.1", name: "美职联")
    ]

    init() {
        let store = FootballLiveStore()
        _store = StateObject(wrappedValue: store)
        _scheduler = State(initialValue: FootballLiveScheduler(store: store))
    }

    private var selectedSlugs: [String] {
        selectedLeague == "all" ? leagues.map(\.slug) : [selectedLeague]
    }

    private var queryDate: Date {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: selectedDate)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        return utc.date(from: parts) ?? selectedDate
    }

    private var visibleMatches: [FootballLiveMatch] {
        let localDayMatches = FootballLiveStore.matches(onLocalDate: selectedDate, from: store.matches)
        return localDayMatches.sorted {
            let liveA = [.live, .halftime, .extraTime, .penalties].contains($0.state)
            let liveB = [.live, .halftime, .extraTime, .penalties].contains($1.state)
            if liveA != liveB { return liveA }
            switch ($0.kickoffAt, $1.kickoffAt) {
            case let (a?, b?): return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.id < $1.id
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("LIVE FOOTBALL").font(.caption.weight(.bold)).tracking(1.4).foregroundStyle(.secondary)
                        Text("赛事比分").font(.title2.bold())
                        if let receivedAt = store.lastReceivedAt {
                            Text("客户端接收：\(receivedAt.formatted(date: .omitted, time: .shortened))")
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                    Spacer()
                    Label("自动刷新", systemImage: "dot.radiowaves.left.and.right")
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(.thinMaterial, in: Capsule())
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        leagueChip("全部", value: "all")
                        ForEach(leagues) { league in leagueChip(league.name, value: league.slug) }
                    }
                }

                HStack {
                    Button { shiftDate(-1) } label: { Image(systemName: "chevron.left") }
                    Spacer()
                    Text(selectedDate.formatted(.dateTime.year().month().day().weekday(.wide)))
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button { shiftDate(1) } label: { Image(systemName: "chevron.right") }
                        .disabled(Calendar.current.isDateInToday(selectedDate))
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)

                if store.isLoading && store.matches.isEmpty {
                    ProgressView("正在加载赛事…").frame(maxWidth: .infinity).padding(.vertical, 48)
                } else if visibleMatches.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "sportscourt.fill").font(.system(size: 36)).foregroundStyle(.tertiary)
                        Text("当天暂无赛事数据").font(.headline)
                        Text("可以切换联赛或日期查看赛程").font(.footnote).foregroundStyle(.secondary)
                        Button("重新加载") { refresh(force: true) }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 44)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(visibleMatches) { match in
                            NavigationLink {
                                FootballMatchDetailView(match: match, store: store)
                            } label: {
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
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 28)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { refresh(force: true) } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("刷新赛事")
            }
        }
        .onAppear {
            scheduler.configure(leagueSlugs: selectedSlugs, date: queryDate)
            scheduler.setForeground(scenePhase == .active)
            scheduler.setVisible(true)
        }
        .onDisappear { scheduler.stop() }
        .onChange(of: selectedLeague) { _ in reloadSelection() }
        .onChange(of: selectedDate) { _ in reloadSelection() }
        .onChange(of: scenePhase) { scheduler.setForeground($0 == .active) }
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

    private func shiftDate(_ offset: Int) {
        if let date = Calendar.current.date(byAdding: .day, value: offset, to: selectedDate) { selectedDate = date }
    }

    private func reloadSelection() {
        scheduler.configure(leagueSlugs: selectedSlugs, date: queryDate)
    }

    private func refresh(force: Bool) {
        Task { await store.load(leagueSlugs: selectedSlugs, date: queryDate, forceRefresh: force) }
    }
}

private struct FootballMatchCard: View {
    let match: FootballLiveMatch
    private var isLive: Bool { [.live, .halftime, .extraTime, .penalties].contains(match.state) }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 7) {
                if let url = match.competition.logoURL {
                    AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { Image(systemName: "trophy").foregroundStyle(.tertiary) }
                        .frame(width: 18, height: 18)
                } else { Image(systemName: "trophy").foregroundStyle(.tertiary) }
                Text(match.competition.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text(statusText(match)).font(.caption.weight(.semibold))
                    .foregroundStyle(isLive ? Color.red : Color.secondary)
            }
            HStack(spacing: 10) {
                teamColumn(match.homeTeam)
                VStack(spacing: 4) {
                    HStack(spacing: 8) {
                        Text(match.homeScore.map(String.init) ?? "–")
                        Text(":").foregroundStyle(.tertiary)
                        Text(match.awayScore.map(String.init) ?? "–")
                    }
                    .font(.system(size: 27, weight: .bold, design: .rounded).monospacedDigit())
                    Text(match.displayClock ?? match.kickoffAt.map { $0.formatted(date: .omitted, time: .shortened) } ?? "时间待定")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                .frame(minWidth: 78)
                teamColumn(match.awayTeam)
            }
            if let venue = match.venueName {
                HStack { Label(venue, systemImage: "mappin").lineLimit(1); Spacer() }
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.primary.opacity(0.05)))
    }

    private func teamColumn(_ team: FootballLiveTeam) -> some View {
        VStack(spacing: 6) {
            if let url = team.logoURL {
                AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: {
                    Image(systemName: "shield.fill").foregroundStyle(.tertiary)
                }.frame(width: 38, height: 38)
            } else {
                Image(systemName: "shield.fill").font(.system(size: 30)).foregroundStyle(.tertiary).frame(width: 38, height: 38)
            }
            Text(team.shortName ?? team.name).font(.subheadline.weight(.semibold)).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private func statusText(_ match: FootballLiveMatch) -> String {
        switch match.state {
        case .scheduled: "未开始"
        case .live: "进行中"
        case .halftime: "中场"
        case .extraTime: "加时"
        case .penalties: "点球"
        case .suspended: "中断"
        case .postponed: "延期"
        case .cancelled: "取消"
        case .finished: "完场"
        case .unknown: match.rawStatus ?? "状态未知"
        }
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

    init(match: FootballLiveMatch, store: FootballLiveStore) {
        self.match = match
        self.store = store
        _scheduler = State(initialValue: FootballLiveScheduler(store: store))
    }

    private var currentMatch: FootballLiveMatch { store.match(id: match.id) ?? match }
    private var detail: FootballLiveMatchDetail? { store.matchDetails[currentMatch.providerEventID] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                scoreHeader
                liveSourceSection
                if store.detailLoadingIDs.contains(currentMatch.providerEventID) && detail == nil {
                    ProgressView("正在加载比赛详情…").frame(maxWidth: .infinity).padding(.vertical, 24)
                }
                if let error = store.detailErrors[currentMatch.providerEventID] {
                    VStack(spacing: 8) {
                        Label("详情暂不可用", systemImage: "exclamationmark.triangle").font(.headline)
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                        Button("重试") { Task { await loadDetail(force: true) } }
                    }.frame(maxWidth: .infinity).padding(16)
                }
                if let detail {
                    if !detail.events.isEmpty { eventsSection(detail.events) }
                    if !detail.commentary.isEmpty { commentarySection(detail.commentary) }
                    if !detail.teamStatistics.isEmpty { statisticsSection(detail.teamStatistics) }
                    if !detail.players.isEmpty { playersSection(detail.players) }
                    if detail.events.isEmpty && detail.commentary.isEmpty && detail.teamStatistics.isEmpty && detail.players.isEmpty {
                        Text("数据源暂未提供本场详细事件或技术统计").font(.footnote).foregroundStyle(.secondary)
                    }
                    if let venue = detail.venueName {
                        Label(venue, systemImage: "mappin.and.ellipse").font(.footnote).foregroundStyle(.secondary)
                    }
                    if let attendance = detail.attendance {
                        Label("现场观众：\(attendance.formatted())", systemImage: "person.2").font(.footnote).foregroundStyle(.secondary)
                    }
                    if !detail.officials.isEmpty {
                        Label("裁判：\(detail.officials.joined(separator: "、"))", systemImage: "person.fill").font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("详情接收于 \(detail.receivedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(currentMatch.competition.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { Task { await loadDetail(force: true) } } label: { Image(systemName: "arrow.clockwise") }
            }
        }
        .onAppear {
            if let slug = currentMatch.leagueSlug {
                scheduler.configure(leagueSlugs: [slug], date: currentMatch.kickoffAt)
                scheduler.setForeground(scenePhase == .active)
                scheduler.setVisible(true)
            }
        }
        .onDisappear { scheduler.stop(); store.cancelDetail(eventID: currentMatch.providerEventID) }
        .onChange(of: scenePhase) { scheduler.setForeground($0 == .active) }
        .task(id: "\(currentMatch.id):\(currentMatch.state.rawValue):\(scenePhase == .active)") {
            await loadDetail(force: false)
            while !Task.isCancelled, scenePhase == .active,
                  let interval = FootballLiveScheduler.detailRefreshInterval(for: currentMatch.state) {
                do {
                    try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                } catch {
                    break
                }
                guard !Task.isCancelled else { break }
                await loadDetail(force: true)
            }
        }
        .task(id: currentMatch.id) { await loadLiveSources() }
    }

    private var footballPlugin: InstalledPlugin? {
        pluginStore.plugins.first { $0.id == FootballLivePluginBridge.pluginID }
    }

    private var liveSourceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("直播线路").font(.headline)
                Spacer()
                if footballPlugin?.enabled == true {
                    Button { Task { await loadLiveSources() } } label: {
                        Image(systemName: "arrow.clockwise").font(.subheadline.weight(.semibold))
                    }
                    .accessibilityLabel("刷新直播线路")
                    .disabled(liveSourceLoading)
                }
            }
            if footballPlugin == nil {
                Text("请先在插件中心安装「足球直播」插件")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if footballPlugin?.enabled != true {
                Text("足球直播插件已停用，请启用后重试")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if liveSourceLoading {
                ProgressView("正在获取直播线路…").font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if let liveSourceError {
                VStack(alignment: .leading, spacing: 8) {
                    Text(liveSourceError).font(.footnote).foregroundStyle(.secondary)
                    Button("重试") { Task { await loadLiveSources() } }
                        .font(.footnote.weight(.semibold))
                }
            } else if let series = liveSourceSeries, let sourceDetail = liveSourceDetail {
                if sourceDetail.lines.isEmpty {
                    Text("暂未匹配到本场赛事的直播线路")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(sourceDetail.lines, id: \.id) { line in
                        NavigationLink(value: Route.play(series, 0)) {
                            HStack(spacing: 10) {
                                Image(systemName: "play.circle.fill")
                                    .font(.system(size: 22)).foregroundStyle(Color.accentColor)
                                Text(line.name).font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("播放").font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .simultaneousGesture(TapGesture().onEnded {
                            PlayLinePrefs.set(line.id, for: series)
                        })
                    }
                }
            } else {
                Text("暂无可用直播线路")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private func loadLiveSources() async {
        guard currentMatch.providerID == "espn" else {
            liveSourceError = "当前赛事数据源暂不支持直播插件匹配"
            return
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
        liveSourceLoading = true
        liveSourceError = nil
        liveSourceSeries = nil
        liveSourceDetail = nil
        defer { liveSourceLoading = false }
        do {
            let result = try await FootballLivePluginBridge.fetchDetail(for: currentMatch)
            try Task.checkCancellation()
            liveSourceSeries = result.series
            liveSourceDetail = result.detail
        } catch is CancellationError {
            return
        } catch {
            liveSourceError = error.localizedDescription
        }
    }

    private var scoreHeader: some View {
        VStack(spacing: 12) {
            Text(currentMatch.competition.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                teamHeader(currentMatch.homeTeam)
                VStack(spacing: 5) {
                    Text("\(currentMatch.homeScore.map(String.init) ?? "–") : \(currentMatch.awayScore.map(String.init) ?? "–")")
                        .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                    Text(currentMatch.displayClock ?? statusName(currentMatch.state)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                teamHeader(currentMatch.awayTeam)
            }
        }
        .padding(18).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }

    private func teamHeader(_ team: FootballLiveTeam) -> some View {
        VStack(spacing: 8) {
            if let url = team.logoURL {
                AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { Image(systemName: "shield") }
                    .frame(width: 48, height: 48)
            } else { Image(systemName: "shield.fill").font(.largeTitle).foregroundStyle(.tertiary).frame(width: 48, height: 48) }
            Text(team.name).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center).lineLimit(2)
        }.frame(maxWidth: .infinity)
    }

    private func eventsSection(_ events: [FootballLiveEvent]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("比赛事件").font(.headline)
            ForEach(events) { event in
                HStack(alignment: .top, spacing: 12) {
                    Text(event.displayClock ?? event.elapsedSeconds.map { "\($0 / 60)′" } ?? "—")
                        .font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(.secondary).frame(width: 48, alignment: .leading)
                    Image(systemName: eventIcon(event.kind))
                        .foregroundStyle(event.kind == .yellowCard ? Color.yellow : Color.primary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(event.description ?? event.kind.rawValue).font(.subheadline.weight(.medium))
                        if !event.playerNames.isEmpty {
                            Text(event.playerNames.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
            }
        }
        .padding(16).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private func commentarySection(_ items: [FootballLiveCommentary]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("文字直播").font(.headline)
            ForEach(items.prefix(40)) { item in
                HStack(alignment: .top, spacing: 10) {
                    Text(item.clock ?? " ").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 46, alignment: .leading)
                    Text(item.text).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(16).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private func statisticsSection(_ teams: [FootballLiveTeamDetail]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("技术统计").font(.headline)
            ForEach(teams) { team in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(teamName(team.teamID)).font(.subheadline.weight(.semibold))
                        if let formation = team.formation { Text(formation).font(.caption).foregroundStyle(.secondary) }
                    }
                    ForEach(team.statistics) { stat in
                        HStack {
                            Text(stat.name); Spacer()
                            Text(stat.displayValue).fontWeight(.semibold).monospacedDigit()
                        }.font(.footnote)
                    }
                }
            }
        }
        .padding(16).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private func playersSection(_ players: [FootballLivePlayerDetail]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("球员阵容与数据").font(.headline)
            ForEach(players) { player in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(player.name).font(.subheadline.weight(.semibold))
                        if player.isStarter == true { Text("首发").font(.caption2).foregroundStyle(.green) }
                        else if player.isStarter == false { Text("替补").font(.caption2).foregroundStyle(.secondary) }
                        if let position = player.position { Text(position).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        if let jersey = player.jersey { Text("#\(jersey)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                    }
                    if !player.statistics.isEmpty {
                        Text(player.statistics.joined(separator: "  ·  ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if player.id != players.last?.id { Divider() }
            }
        }
        .padding(16).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private func teamName(_ id: String) -> String {
        if id == currentMatch.homeTeam.id { return currentMatch.homeTeam.name }
        if id == currentMatch.awayTeam.id { return currentMatch.awayTeam.name }
        return "球队"
    }

    private func eventIcon(_ kind: FootballLiveEventKind) -> String {
        switch kind {
        case .goal: "sportscourt.fill"
        case .ownGoal: "arrow.uturn.backward"
        case .yellowCard, .redCard: "rectangle.fill"
        case .substitution: "arrow.left.arrow.right"
        case .penalty: "scope"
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
        case .finished: "全场结束"
        case .unknown: "状态未知"
        }
    }

    private func loadDetail(force: Bool) async {
        guard let slug = currentMatch.leagueSlug else { return }
        await store.loadDetail(leagueSlug: slug, eventID: currentMatch.providerEventID, forceRefresh: force)
    }
}
