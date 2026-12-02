import SwiftUI
import AVFoundation
import AVKit
import UIKit

/// Route entry. Hosts one `PlayerScreen` per series so switching season (多季) rebuilds the coordinator cleanly.
struct VerticalPlayerView: View {
    let series: HGSeries
    let startIndex: Int?
    let footballMatch: FootballLiveMatch?
    let footballDetail: FootballLiveMatchDetail?
    @State private var switched: HGSeries?

    init(
        series: HGSeries,
        startIndex: Int?,
        footballMatch: FootballLiveMatch? = nil,
        footballDetail: FootballLiveMatchDetail? = nil
    ) {
        self.series = series
        self.startIndex = startIndex
        self.footballMatch = footballMatch
        self.footballDetail = footballDetail
    }

    var body: some View {
        let s = switched ?? series
        PlayerScreen(
            series: s,
            startIndex: switched == nil ? startIndex : nil,
            footballMatchData: switched == nil ? footballMatch : nil,
            footballMatchDetail: switched == nil ? footballDetail : nil
        ) { next in switched = next }
        .id(s.id)
    }
}

struct PlayerScreen: View {
    let series: HGSeries
    let startIndex: Int?
    let footballMatchData: FootballLiveMatch?
    let footballMatchDetail: FootballLiveMatchDetail?
    private let suppliedDetail: HGSeriesDetail?
    private let sharedCoordinator: PlaybackCoordinator?
    var onSharedExit: (() -> Void)? = nil
    var onSwitchSeries: (HGSeries) -> Void = { _ in }
    @StateObject private var co: PlaybackCoordinator
    @State private var seasons: [HGSeries] = []
    @ObservedObject private var danmaku = DanmakuSettings.shared
    @ObservedObject private var footballStore = FootballLiveStore.shared
    @Environment(\.scenePhase) private var scenePhase
    /// 画面铺满 (aspectFill) vs 完整自适应 (aspect) — hongguo-open-player fitMode.
    @AppStorage("stv.player.fill") private var fillScreen = false
    /// Technical info strip (⋯ → 技术信息).
    @AppStorage("stv.player.tech") private var showTech = true
    @AppStorage("stv.player.hideLandscapeCompactProgress") private var hideLandscapeCompactProgress = false
    @AppStorage("stv.player.skipIntroEnabled") private var skipIntroEnabled = true
    @State private var muted = false
    @State private var osd: String?
    @State private var verifyTarget: VerifyTarget?
    @StateObject private var adjuster = PlayerAdjuster()
    @State private var loadError: Error?
    @State private var showChrome = true
    @State private var lastInteraction = Date()
    /// PR10 7cda81c: suppress centre transport until an explicit reveal after an episode change.
    @State private var centerSuppressed = false
    @State private var scrubbing = false
    /// Horizontal gesture seek preview; the engine is seeked only once when the gesture ends.
    @State private var gestureSeekPreview: Double?
    @State private var locked = false
    @State private var altSources: [HGSeries] = []
    /// nil = not searched yet, false = searching, true = done.
    @State private var altSearched: Bool?
    @State private var noAutoHide = false
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var panel: PlayerPanel?
    @State private var stableSafeTop: CGFloat = 0
    @State private var speedMode = false
    @State private var previewRate: Double = 1.0
    @State private var pendingLock = false
    @State private var pendingCancel = false
    @State private var speedBaseIndex = 0
    @State private var lastStepOffset = 0
    @State private var padDrawerOpen = true
    @State private var nextDramaPick: NextDramaPick?
    @State private var favoriteTick = 0
    /// Feed content offset: the shared video layer rides along with the page. Held as a plain reference so a scrolling
    /// feed moves the video layer only and never re-evaluates this page.
    @State private var feed = FeedOffset()
    /// Running double-tap seek (+10/+20/… s) and which side it is on; drives the side bubble.
    @State private var seekRun: (total: Int, at: Date)?
    @Environment(\.verticalSizeClass) private var vClass
    @Environment(\.layoutMetrics) private var layoutMetrics
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var library = LibraryStore.shared

    private var landscape: Bool { vClass == .compact || (layoutMetrics.isPad && layoutMetrics.isLandscape) }

    /// Football streams reuse the native player, but retain match context in its glass HUD.
    private var footballMatch: LiveMatchInfo? { series.liveMatch }
    /// Keep the match-specific chrome isolated from dramas, TVBox and other live channels.
    private var isFootballLive: Bool { footballMatch != nil && co.isLive && suppliedDetail == nil }

    private var footballIsCurrentlyLive: Bool {
        guard let snapshot = footballMatchData else { return footballMatch?.status == "live" }
        let state = footballStore.match(id: snapshot.id)?.state ?? snapshot.state
        return [.live, .extraTime, .penalties, .suspended].contains(state)
    }

    private var footballClock: String? {
        guard let snapshot = footballMatchData else { return footballMatch?.elapsedTime }
        return footballStore.match(id: snapshot.id)?.displayClock ?? snapshot.displayClock
    }

    private var footballScoreline: String {
        if let snapshot = footballMatchData {
            let latest = footballStore.match(id: snapshot.id) ?? snapshot
            let score = latest.homeScore.map(String.init).flatMap { home in latest.awayScore.map { "\(home) : \($0)" } } ?? "VS"
            return "\(latest.homeTeam.name)  \(score)  \(latest.awayTeam.name)"
        }
        guard let match = footballMatch else { return series.title }
        let score = match.homeScore.map(String.init).flatMap { home in match.awayScore.map { "\(home) : \($0)" } } ?? "VS"
        return "\(match.home.name)  \(score)  \(match.away.name)"
    }

    @ViewBuilder
    private var footballPlayerContext: some View {
        if let match = footballMatch {
            VStack(alignment: .center, spacing: 2) {
                Text(match.league ?? "赛事直播")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(footballScoreline)
                        .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.62)
                    if footballIsCurrentlyLive {
                        Text("LIVE")
                            .font(.system(size: 8, weight: .heavy, design: .rounded))
                            .tracking(0.4)
                            .foregroundStyle(Color.green)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.16), in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity)
                if let clock = footballClock, !clock.isEmpty, footballIsCurrentlyLive {
                    Text(clock.hasSuffix("'") ? clock : "\(clock)'")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.green.opacity(0.95))
                } else if let status = match.statusText, !status.isEmpty {
                    Text(status)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: 180, alignment: .center)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("player.football.scoreboard")
        }
    }
    private var canShowPadSplit: Bool {
        layoutMetrics.isPad && layoutMetrics.isLandscape && layoutMetrics.width >= 840 && aspect < 1.0 && !co.pipActive && !co.episodes.isEmpty
    }

    init(
        series: HGSeries,
        startIndex: Int?,
        detail: HGSeriesDetail? = nil,
        footballMatchData: FootballLiveMatch? = nil,
        footballMatchDetail: FootballLiveMatchDetail? = nil,
        resolve: ((Int) async throws -> PlaybackCoordinator.Source)? = nil,
        sharedCoordinator: PlaybackCoordinator? = nil,
        onSharedExit: (() -> Void)? = nil,
        onSwitchSeries: @escaping (HGSeries) -> Void = { _ in }
    ) {
        self.series = series
        self.startIndex = startIndex
        self.footballMatchData = footballMatchData
        self.footballMatchDetail = footballMatchDetail
        self.sharedCoordinator = sharedCoordinator
        self.onSharedExit = onSharedExit
        self.onSwitchSeries = onSwitchSeries
        suppliedDetail = detail
        _co = StateObject(wrappedValue: sharedCoordinator ?? PlaybackCoordinator(series: series, resolve: resolve))
    }

    // MARK: Geometry

    /// Video aspect (w/h): the item's presentation size once known, else a guess from the series.
    private var aspect: CGFloat {
        if co.videoSize.width > 0, co.videoSize.height > 0 { return co.videoSize.width / co.videoSize.height }
        return series.orientation == "portrait" || (!series.source.isLongVideo && series.orientation != "landscape") ? 9.0 / 16 : 16.0 / 9
    }

    /// 横屏格式的普通内容（短剧横片；排除足球与直播，长视频维持「按钮进全屏」的既有行为）。
    /// 竖持播放时解锁传感器旋转——旋转设备即可进入/退出横屏全屏；竖片维持竖屏锁定。
    private var isLandscapeFormatContent: Bool {
        footballMatchData == nil && !series.source.isLongVideo && !co.isLive && aspect > 1.0
    }

    /// Immutable render viewport. Expanded/compact controls are independent overlays, never an inset.
    private func videoArea(_ full: CGSize) -> CGRect {
        return CGRect(origin: .zero, size: full)
    }

    private func videoRect(_ area: CGRect) -> CGRect {
        if fillScreen { return area }
        let a = aspect
        var w = area.width, h = w / a
        if h > area.height { h = area.height; w = h * a }
        return CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
    }

    var body: some View {
        HStack(spacing: 0) {
            playerViewport
            if canShowPadSplit && padDrawerOpen {
                padSplitDrawer
                    .frame(width: 340)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        // Scope dark appearance to football playback in both portrait and landscape.
        .modifier(PlayerColorSchemeScope(forceDark: isFootballLive))
        .background(Color.black.ignoresSafeArea())
        .background(InteractivePopEnabler())
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .statusBarHidden(landscape || !controlsVisible || panel == .danmaku)
        .persistentSystemOverlays(.hidden)
        .task(id: co.current) {
            guard !series.source.isLongVideo, suppliedDetail == nil, co.autoNextDrama,
                  let cur = co.current, let d = co.detail, !co.episodes.isEmpty,
                  cur >= co.episodes.count - 2, nextDramaPick == nil else { return }
            let watched = Set(library.continueWatching.map(\.series.seriesId))
            nextDramaPick = await NextDramaRecommender.shared.pickNextDrama(current: d, seasons: seasons, watched: watched)
        }
        .task {
            // Portrait videos lock portrait. Landscape-format dramas (竖持横片) follow the device:
            // rotating the phone rotates them into the landscape shell; rotating back restores.
            // 竖持横片此前因全局竖屏锁死无法旋转全屏，这里按内容方向解锁。
            co.start()
            if co.current == nil { await load() }
            if isLandscapeFormatContent { OrientationGate.allowDeviceRotation() }
        }
        .task(id: "football-player:\(footballMatchData?.id ?? "none"):\(scenePhase == .active)") {
            guard let initial = footballMatchData, let slug = initial.leagueSlug, scenePhase == .active else { return }
            let eventID = initial.providerEventID
            let date: Date? = {
                guard let kickoff = initial.kickoffAt else { return nil }
                let parts = Calendar.current.dateComponents([.year, .month, .day], from: kickoff)
                var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(secondsFromGMT: 0)!
                return utc.date(from: parts)
            }()
            await footballStore.loadDetail(leagueSlug: slug, eventID: eventID)
            var secondsSinceDetailRefresh = 0
            while !Task.isCancelled, scenePhase == .active {
                let latestState = footballStore.match(id: initial.id)?.state ?? initial.state
                if [.finished, .postponed, .cancelled].contains(latestState) { break }
                do { try await Task.sleep(nanoseconds: 20_000_000_000) } catch { break }
                guard !Task.isCancelled, scenePhase == .active else { break }
                await footballStore.refreshMatch(leagueSlug: slug, eventID: eventID, date: date)
                secondsSinceDetailRefresh += 20
                let refreshedState = footballStore.match(id: initial.id)?.state ?? latestState
                if let interval = FootballLiveScheduler.detailRefreshInterval(for: refreshedState), secondsSinceDetailRefresh >= Int(interval) {
                    await footballStore.loadDetail(leagueSlug: slug, eventID: eventID, forceRefresh: true)
                    secondsSinceDetailRefresh = 0
                }
            }
        }
        .task { await screenshotHooks() }
        .task(id: lastInteraction) {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard !noAutoHide, !co.paused || locked || isFootballLive else { return }
            withAnimation(.easeOut(duration: 0.2)) { showChrome = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            co.didEnterBackground()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            co.willEnterForeground()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            co.didBecomeActive()
            flashChrome()
        }
        .dsDialog("画中画暂不可用", isPresented: Binding(get: { co.pipError != nil }, set: { if !$0 { co.pipError = nil } }), message: co.pipError) {
            [.primary("好") { co.pipError = nil }]
        }
        .onAppear {
            StatusBarGate.shared.setHidden(landscape || !controlsVisible || panel == .danmaku, animated: false)
        }
        .compatOnChange(of: landscape || !controlsVisible || panel == .danmaku) { hideBar in
            StatusBarGate.shared.setHidden(hideBar)
        }
        .onDisappear {
            StatusBarGate.shared.setHidden(false)
            if sharedCoordinator == nil {
                co.teardown()
                OrientationGate.lockPortrait()
            } else {
                // 全屏层只是详情页内播放器的临时外壳：保留播放内核，回到详情页继续播放。
                // 方向完全由详情页内的内嵌播放器管理，这里不再改动全局方向，
                // 避免与详情页退出时的 lockPortrait 交错竞态。
                onSharedExit?()
            }
            adjuster.restoreBrightness()
        }
        .compatOnChange(of: co.notice) { text in
            guard let text else { return }
            showOSD(text)
            co.notice = nil
        }
        .compatOnChange(of: co.current) { new in
            scrubbing = false
            if let new, co.channelList, co.episodes.indices.contains(new) {
                LiveHooks.remember(co.episodes[new], in: series)
                showOSD("\(new + 1)  \(co.episodes[new].title)")
                return
            }
            if new != nil {
                centerSuppressed = true
                if co.lastAdvanceWasAuto {
                    withAnimation(.easeOut(duration: 0.2)) { showChrome = false }
                } else if showChrome {
                    rearmAutoHide()
                }
            }
        }
        .compatOnChange(of: co.readyIndex) { index in
            guard index != nil else { return }
            showLoadingSpinner = false
            if showChrome && !co.lastAdvanceWasAuto { rearmAutoHide() }
        }
        .task(id: co.readyIndex) {
            guard let idx = co.readyIndex else {
                revealedIndex = nil
                return
            }
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled, co.readyIndex == idx else { return }
            revealedIndex = idx
            releaseHeldIfSettled()
        }
        .task(id: "\(co.current ?? -1)|\(co.readyIndex ?? -1)|\(co.current.flatMap { co.errors[$0] } != nil)") {
            guard let cur = co.current, co.readyIndex != cur, co.errors[cur] == nil else {
                showLoadingSpinner = false
                return
            }
            showLoadingSpinner = false
            try? await Task.sleep(for: .milliseconds(280))
            if !Task.isCancelled, co.current == cur, co.readyIndex != cur, co.errors[cur] == nil {
                showLoadingSpinner = true
            }
        }
        
        .compatOnChange(of: landscape) { l in if !l { locked = false }; panel = nil }
        // 真实分辨率到手/集数切换后校准方向策略：横片解锁传感器旋转；
        // 竖片（混合方向剧集）在竖持状态下回收锁定。全屏壳内 allowDeviceRotation
        // 有 fullscreenSnapshot 防护，不会与按钮进全屏互相覆盖。
        .compatOnChange(of: isLandscapeFormatContent) { landscapeVideo in
            if landscapeVideo {
                OrientationGate.allowDeviceRotation()
            } else if !landscape, footballMatchData == nil {
                OrientationGate.lockPortrait()
            }
        }
        .sheet(item: $verifyTarget) { t in SiteVerifySheet(target: t) { if let c = co.current { co.activate(c) } } }
        
    }

    private var playerViewport: some View {
        GeometryReader { outer in
            let ins = outer.safeAreaInsets
            GeometryReader { geo in
                let full = geo.size
                let area = videoArea(full)
                let rect = videoRect(area)
                ZStack(alignment: .topLeading) {
                    Color.black
                    // A single in-window layer remains the PiP source across paging, rotation and buffering.
                    FeedDrift(feed: feed, index: co.current ?? 0, page: full.height) {
                        videoLayer.frame(width: area.width, height: area.height)
                    }
                    .offset(x: area.minX, y: area.minY)
                    .allowsHitTesting(false)
                    if let held = co.heldFrame {
                        // Previous episode's last frame, riding with the swipe until the next one is on screen.
                        FeedDrift(feed: feed, index: held.index, page: full.height) {
                            Image(uiImage: held.image).resizable().frame(width: area.width, height: area.height)
                        }
                        .offset(x: area.minX, y: area.minY)
                        .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    Group {
                        if co.current != nil {
                            episodeFeed
                        } else if let loadError {
                            ErrorStateView(error: loadError) { Task { await load() } }
                        } else {
                            Group { if series.cover.isEmpty { Color.black } else { PosterBackdrop(url: series.cover) } }
                                .overlay(PlayerLoading())
                        }
                    }
                    .frame(width: full.width, height: full.height)
                    let inPiP = co.pipActive && !co.restoringPiP
                    if !inPiP {
                        PlayerSubtitleOverlay(telemetry: co.telemetry, landscape: landscape, bottom: (landscape ? 70 : 200) + ins.bottom)
                            .frame(width: full.width, height: full.height)
                    }
                    let previewDanmaku = panel == .danmaku
                    if danmakuAvailable, !inPiP, !speedMode,
                       (previewDanmaku || (danmaku.enabled && co.current != nil && co.readyIndex == co.current)) {
                        danmakuLayer(co.current ?? 0, full: full, ins: ins, previewActive: previewDanmaku)
                    }
                    // Expanded controls alone need contrast scrims. Compact always-on chrome is transparent.
                    if !inPiP, controlsVisible && !locked && !previewDanmaku {
                        gradients(full)
                    }
                    if panel != nil {
                        Color.black.opacity(previewDanmaku ? 0.001 : 0.32).frame(width: full.width, height: full.height)
                            .contentShape(Rectangle()).onTapGesture { closePanel() }
                            .accessibilityIdentifier("player.scrim")
                    }
                    if co.finaleEnded, let pick = nextDramaPick, !inPiP {
                        NextDramaOverlayCard(
                            pick: pick,
                            paused: panel != nil,
                            onPlayNow: {
                                co.clearFinale()
                                onSwitchSeries(pick.series)
                            },
                            onShuffle: {
                                Task {
                                    await NextDramaRecommender.shared.skip(pick.series.seriesId)
                                    let watched = Set(library.continueWatching.map(\.series.seriesId))
                                    if let d = co.detail {
                                        nextDramaPick = await NextDramaRecommender.shared.pickNextDrama(current: d, seasons: seasons, watched: watched)
                                    }
                                    if nextDramaPick == nil { co.clearFinale() }
                                }
                            },
                            onCancel: { co.clearFinale() }
                        )
                        .position(x: full.width / 2, y: full.height / 2)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                    if inPiP {
                        Button { co.togglePiP() } label: { PlayerGlassPill(title: "返回播放器", symbol: "pip.exit", height: 46) }
                        .buttonStyle(PressScale())
                        .position(x: full.width / 2, y: full.height / 2)
                    } else {
                        if locked {
                            if controlsVisible { lockOnly(full, ins: ins).transition(.opacity) }
                        } else if co.manuallyPaused, co.current != nil, co.readyIndex == co.current,
                                  feedSettled, !centerSuppressed, panel == nil, !inPiP, (!isFootballLive || controlsVisible) {
                            Button {
                                co.togglePause()
                                flashChrome()
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 30, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .offset(x: 3)
                                    .frame(width: 76, height: 76)
                                    .background(.black.opacity(0.48), in: Circle())
                                    .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1))
                            }
                            .buttonStyle(PressScale())
                            .accessibilityLabel("播放")
                            .accessibilityIdentifier("player.centerPlay")
                            .position(x: landscape ? full.width / 2 : rect.midX, y: landscape ? full.height / 2 : rect.midY)
                            .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        } else if co.isLive, !isFootballLive, controlsVisible, !centerSuppressed, co.current != nil, co.readyIndex == co.current, !scrubbing, panel == nil {
                            PlayerCenterControls(co: co, onInteract: flashChrome, spacing: landscape ? 72 : 44)
                                .position(x: landscape ? full.width / 2 : rect.midX, y: landscape ? full.height / 2 : rect.midY)
                                .transition(.opacity)
                        }
                        // Minimal 2 pt bottom progress bar when hidden; top area stays clean over portrait dramas.
                        if !previewDanmaku {
                            controls(full, ins: ins, chrome: controlsVisible && !locked, interactive: !locked && !speedMode)
                        }
                    }
                    if let p = panel, !locked {
                        popover(p, full: full, ins: ins)
                    }
                    if let run = seekRun {
                        Label("\(run.total > 0 ? "+" : "−")\(abs(run.total)) 秒", systemImage: run.total > 0 ? "forward.fill" : "backward.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .liquidGlassCapsule(tone: .clear, onMedia: true)
                            .position(x: run.total > 0 ? full.width * 0.75 : full.width * 0.25, y: landscape ? full.height / 2 - 70 : rect.midY - 70)
                            .transition(.opacity).allowsHitTesting(false)
                            .accessibilityIdentifier("player.seekRun")
                    }
                    if let preview = gestureSeekPreview {
                        let current = max(0, min(co.duration, preview))
                        let elapsed = Int(current)
                        let total = Int(max(0, co.duration))
                        Text(String(format: "%02d:%02d / %02d:%02d", elapsed / 60, elapsed % 60, total / 60, total % 60))
                            .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(.black.opacity(0.68), in: Capsule())
                            .position(x: full.width / 2, y: landscape ? full.height / 2 - 58 : rect.midY - 58)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("player.gestureSeekPreview")
                    }
                    if let osd {
                        Text(osd).font(.subheadline.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .liquidGlass(corner: 20, tone: .panel, onMedia: true)
                            .padding(.horizontal, 24)
                            .position(x: full.width / 2, y: landscape ? full.height / 2 : rect.midY - 70)
                            .transition(.opacity).allowsHitTesting(false).accessibilityIdentifier("player.osd")
                    }
                    if let h = adjuster.hud, !speedMode {
                        PlayerAdjustHUD(side: h.side, value: h.value)
                            .position(x: full.width / 2, y: (landscape ? 24 : ins.top + 10) + 18)
                            .transition(.opacity).allowsHitTesting(false)
                    }
                    HiddenVolumeView(adjuster: adjuster)
                        .frame(width: 160, height: 36)
                        .offset(x: -3000, y: -3000)
                        .allowsHitTesting(false)
                    if speedMode {
                        PlayerSpeedHUD(rate: previewRate, pendingLock: pendingLock, pendingCancel: pendingCancel,
                                       hasLockedRate: co.lockedRate != nil)
                            .position(x: full.width / 2, y: (landscape ? 20 : ins.top + 10) + 18)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                            .allowsHitTesting(false)
                    }
                    if canShowPadSplit && !padDrawerOpen && controlsVisible {
                        Button { withAnimation(.compatSnappy) { padDrawerOpen = true } } label: {
                            PlayerGlassPill(title: "展开选集", symbol: "sidebar.trailing")
                        }
                        .buttonStyle(PressScale())
                        .position(x: full.width - 58 - ins.trailing, y: ins.top + 32)
                    }
                }
                .frame(width: full.width, height: full.height)
            }
            // GeometryReader can receive an unspecified width from the iPad drawer HStack.
            // Keep the player viewport at the available width when the drawer is absent.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(.all)
        }
    }

    // MARK: Layers

    private func gradients(_ full: CGSize) -> some View {
        VStack(spacing: 0) {
            LinearGradient(stops: [.init(color: .black.opacity(landscape ? 0.62 : 0.45), location: 0), .init(color: .black.opacity(landscape ? 0.30 : 0.16), location: 0.5), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: landscape ? 104 : 110)
            Spacer(minLength: 0)
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(landscape ? 0.34 : 0.16), location: 0.5),
                                   .init(color: .black.opacity(landscape ? 0.62 : 0.45), location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: landscape ? 128 : 150)
        }
        .frame(width: full.width, height: full.height)
        .allowsHitTesting(false)
    }

    /// Danmaku is laid out on the SCREEN (not the letterboxed video): full width, lanes from just under the
    /// top bar / cutout, `DanmakuRegion` decides how many fit above the bottom controls & subtitle guard.
    private func danmakuLayer(_ i: Int, full: CGSize, ins: EdgeInsets, previewActive: Bool = false) -> some View {
        let topSafe = max(stableSafeTop, ins.top)
        let r = DanmakuRegion.compute(
            screen: full,
            safeTop: topSafe,
            safeBottom: ins.bottom,
            landscape: landscape,
            showTech: showTech,
            area: danmaku.area.fraction,
            laneHeight: DanmakuOverlay.laneHeight(danmaku),
            avoidSubtitle: danmaku.avoidSubtitle
        )
        let ep = co.episodes.indices.contains(i) ? co.episodes[i] : nil
        let vid = ep?.vid ?? ""
        let ctx = PluginDanmaku.Context(
            seriesTitle: co.detail?.title ?? series.title,
            episodeTitle: ep?.title ?? "",
            epNumber: ep?.ep ?? (i + 1),
            line: ep?.page ?? lineName,
            streamURL: co.chosen[i]?.url ?? ""
        )
        return DanmakuOverlay(co: co, seriesId: series.seriesId, vid: vid, source: co.danmakuURL[i], pluginID: series.source.pluginID, pluginContext: ctx, landscape: landscape, laneTop: r.top, laneCount: r.rows, previewActive: previewActive)
            .onAppear { if ins.top > stableSafeTop { stableSafeTop = ins.top } }
            .compatOnChange(of: ins.top) { newTop in if newTop > stableSafeTop { stableSafeTop = newTop } }
            .frame(width: full.width, height: full.height)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 14 / max(1, full.width)),
                                         .init(color: .black, location: 1 - 14 / max(1, full.width)), .init(color: .clear, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
            .allowsHitTesting(false)
            .overlay(alignment: .topLeading) {
                // Invisible marker so UI tests can check the lane region (top / rows / bottom limit).
                Color.clear.frame(width: full.width, height: max(1, CGFloat(r.rows) * DanmakuOverlay.laneHeight(danmaku)))
                    .offset(y: r.top - DanmakuOverlay.laneHeight(danmaku) / 2)
                    .accessibilityElement().accessibilityIdentifier("player.danmaku.region")
                    .accessibilityValue("top=\(Int(r.top)) rows=\(r.rows) limit=\(Int(r.bottomLimit))")
                    .allowsHitTesting(false)
            }
    }

    // MARK: Episode feed

    @ViewBuilder
    private var episodeFeed: some View {
        let isScrollDisabled = locked || speedMode || scrubbing || co.pipActive || panel != nil || adjuster.hud != nil
        if #available(iOS 18.0, *) {
            GeometryReader { _ in
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            ForEach(co.episodes.indices, id: \.self) { i in
                                stage(i).containerRelativeFrame([.horizontal, .vertical]).id(i)
                            }
                        }.scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollIndicators(.hidden)
                    .scrollPosition(id: Binding(get: { co.current }, set: { co.select($0) }), anchor: .center)
                    .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, y in feed.y = y }
                    .compatOnChange(of: co.readyIndex) { releaseHeldIfSettled() }
                    .onScrollPhaseChange { _, phase in feedSettled = phase == .idle; releaseHeldIfSettled() }
                    .accessibilityIdentifier("player.feed")
                    .accessibilityValue(feedSettled ? "idle" : "scrolling")
                    .scrollDisabled(isScrollDisabled)
                    .onAppear {
                        // Allow the lazy stack to establish page layout before positioning the viewport.
                        guard let index = co.current else { return }
                        Task { @MainActor in
                            await Task.yield()
                            guard co.current == index else { return }
                            var transaction = Transaction()
                            transaction.disablesAnimations = true
                            withTransaction(transaction) {
                                proxy.scrollTo(index, anchor: .center)
                            }
                        }
                    }
                    .compatOnChange(of: co.current) { index in
                        // Picker selection should reposition an idle feed; during a swipe paging owns it.
                        guard let index, feedSettled else { return }
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) {
                            proxy.scrollTo(index, anchor: .center)
                        }
                    }
                }
            }
        } else {
            GeometryReader { geo in
                let pageH = max(1, geo.size.height)
                ZStack {
                    if let cur = co.current, co.episodes.indices.contains(cur) {
                        stage(cur)
                            .frame(width: geo.size.width, height: pageH)
                    }
                }
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 24)
                        .onChanged { val in
                            guard !isScrollDisabled,
                                  PlayerAdjuster.zone(x: val.startLocation.x, width: geo.size.width, landscape: landscape, edge: edgeBackWidth) == nil,
                                  abs(val.translation.height) > abs(val.translation.width) else { return }
                            feedSettled = false
                            feed.y = CGFloat(co.current ?? 0) * pageH - val.translation.height
                        }
                        .onEnded { val in
                            guard !isScrollDisabled else { return }
                            let cur = co.current ?? 0
                            let threshold = min(90, pageH * 0.18)
                            var next = cur
                            if val.translation.height < -threshold, cur + 1 < co.episodes.count {
                                next = cur + 1
                            } else if val.translation.height > threshold, cur > 0 {
                                next = cur - 1
                            }
                            if next != cur { co.select(next) }
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                feed.y = CGFloat(next) * pageH
                            }
                            feedSettled = true
                            releaseHeldIfSettled()
                        }
                )
                .compatOnChange(of: co.current) { new in
                    if let new {
                        feed.y = CGFloat(new) * pageH
                        if co.episodes.indices.contains(new), !co.isLive { showOSD("第\(co.episodes[new].ep)集") }
                    }
                }
                .compatOnChange(of: co.readyIndex) { releaseHeldIfSettled() }
                .accessibilityIdentifier("player.feed")
                .accessibilityValue(feedSettled ? "idle" : "scrolling")
            }
        }
    }

    /// Right-hand persistent drawer for 9:16 short dramas on landscape iPad (Design 03).
    private var padSplitDrawer: some View {
        let ranges = EpisodeGroups.ranges(total: co.episodes.count)
        let curIdx = co.current ?? 0
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(co.detail?.title ?? series.title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer()
                Button { withAnimation(.compatSnappy) { padDrawerOpen = false } } label: {
                    Text("收起")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(STVTheme.accent)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(STVTheme.accentSoft, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScale())
            }
            EpisodePickerSheet(episodes: co.episodes, ranges: ranges, current: curIdx) { i in
                co.select(i)
            }
            .frame(maxHeight: .infinity)
            PlayerDecodeSummary(telemetry: co.telemetry, engine: co.engineKind)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 18)
        .background(Color(red: 0.082, green: 0.094, blue: 0.122).ignoresSafeArea())
        .overlay(alignment: .leading) { Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1) }
    }

    /// Drop the previous episode's still once the new one has rendered frame 0 and the page has stopped moving.
    private func releaseHeldIfSettled() {
        guard co.heldFrame != nil, let r = revealedIndex, r == co.current, feedSettled else { return }
        co.releaseHeldFrame()
    }
    @State private var feedSettled = true
    @State private var showLoadingSpinner = false
    /// Trails `co.readyIndex` by ~90 ms so MPVMetalLayer / AVPlayerLayer presents frame 0 before
    /// the pre-decoded `firstFrames[i]` cover lifts, preventing any 1-frame black flash.
    @State private var revealedIndex: Int?

    /// The single in-window video layer: PiP source across paging, rotation and buffering.
    @ViewBuilder private var videoLayer: some View {
        let layer = PlayerLayerView(coordinator: co, fill: fillScreen, engine: co.engineKind).accessibilityElement(children: .contain)
        if suppliedDetail == nil {
            layer.accessibilityIdentifier("player.video").accessibilityValue(fillScreen ? "fill" : "fit")
        } else {
            layer.accessibilityIdentifier("novel.media.status").modifier(PlayerClockValue(clock: co.clock))
        }
    }

    private var danmakuAvailable: Bool {
        if series.source == .hongguo { return true }
        if co.current.flatMap { co.danmakuURL[$0] } != nil { return true }
        if let p = series.source.pluginID {
            let vid = co.current.flatMap { co.episodes.indices.contains($0) ? co.episodes[$0].vid : nil } ?? ""
            if PluginDanmaku.isCapable(pluginID: p, seriesId: series.seriesId, vid: vid) { return true }
        }
        return false
    }

    private func stage(_ i: Int) -> some View {
        ZStack {
            if revealedIndex != i {
                if let frame = co.firstFrames[i], co.errors[i] == nil {
                    // Douyin-style: show the pre-decoded first video frame of episode `i` while swiping in
                    // and during the ~90 ms render handoff, so switching never flashes a poster cover or black.
                    Color.black
                    Image(uiImage: frame)
                        .resizable()
                        .aspectRatio(contentMode: fillScreen ? .fill : .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        .allowsHitTesting(false)
                } else if (i == co.heldFrame?.index || i == co.current) && co.errors[i] == nil {
                    Color.clear
                } else if !series.source.isLongVideo {
                    Color.black.allowsHitTesting(false)
                } else {
                    PosterBackdrop(url: series.cover).allowsHitTesting(false)
                }
            }
            PlayerTouchCatcher(
                playbackReady: co.readyIndex == i, edgeBackWidth: edgeBackWidth, speedMode: speedMode, locked: locked,
                speedEnabled: !co.isLive,
                onTap: handleTap,
                onDoubleTap: handleDoubleTap,
                seekStartTime: co.time,
                seekDuration: co.duration,
                onSeekBegan: { gestureSeekPreview = co.time },
                onSeekChanged: { gestureSeekPreview = $0 },
                onSeekEnded: { target, commit in
                    defer { gestureSeekPreview = nil }
                    if commit, let target, co.duration > 0 {
                        co.seek(fraction: max(0, min(1, target / co.duration)))
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    flashChrome()
                },
                onSpeedBegan: enterSpeedMode,
                onSpeedChanged: handleSpeedTranslation,
                onSpeedEnded: endSpeedMode,
                landscape: landscape,
                onAdjustBegan: { adjuster.begin($0) },
                onAdjustChanged: { adjuster.change($0, fraction: $1) },
                onAdjustEnded: { adjuster.end() },
                onPinchFill: { fill in
                    guard fill != fillScreen else { return }
                    withAnimation(.easeInOut(duration: 0.25)) { fillScreen = fill }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showOSD(fill ? "画面：铺满全屏" : "画面：完整自适应")
                }
            )
            if co.readyIndex != i {
                if let error = co.errors[i] {
                    PlayerErrorCard(message: error, canVerify: co.verifyTargets[i] != nil,
                                    hasLines: co.lines.count > 1 || (co.streams[i]?.count ?? 0) > 1,
                                    onVerify: { verifyTarget = co.verifyTargets[i] },
                                    onLines: { toggle(.quality) },
                                    onRetry: { co.retry(i) })
                } else if i == co.current, showLoadingSpinner {
                    PlayerLoading(text: co.isLive ? "正在连接" : "正在载入分集").allowsHitTesting(false).accessibilityIdentifier("player.loading")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Keep transport and playback information visible when a landscape video is viewed
    /// in the portrait player layout; hiding the chrome would otherwise leave too little context.
    private var keepsChromeVisible: Bool {
        // 横屏视频竖持时普通视频需要常驻控制栏；直播播放器仍按正常规则自动隐藏，
        // 避免中央暂停按钮在竖屏直播画面上长期遮挡比赛。
        !co.isLive && !landscape && aspect > 1.0
    }

    private var controlsVisible: Bool {
        !speedMode && (keepsChromeVisible || showChrome || scrubbing || panel != nil || voiceOver)
    }

    // MARK: Chrome

    /// Dim factor for everything but the progress bar while scrubbing (design: 28 %).
    private var dim: Double { scrubbing ? 0.28 : 1 }

    /// `chrome`: auto-hiding controls (top bar, meta row, icon row) are shown.
    /// `interactive`: the expanded scrubber accepts scrubbing; compact progress never intercepts gestures.
    @ViewBuilder private func controls(_ full: CGSize, ins: EdgeInsets, chrome: Bool, interactive: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            if landscape { landscapeControls(full, ins: ins, chrome: chrome, interactive: interactive) }
            else { portraitControls(full, ins: ins, chrome: chrome, interactive: interactive) }
            if !chrome { compactChrome(full, ins: ins) }
        }
    }

    /// Unobtrusive bottom-only 2 pt progress while controls are hidden (no top title over portrait dramas).
    private func compactChrome(_ full: CGSize, ins: EdgeInsets) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if !co.isLive && !(landscape && hideLandscapeCompactProgress) { PlayerCompactProgress(clock: co.clock) }
        }
        .frame(width: full.width, height: full.height)
        .allowsHitTesting(false)
    }

    private func exitPlayer() {
        StatusBarGate.shared.setHidden(false)
        if sharedCoordinator == nil {
            co.teardown()
            OrientationGate.lockPortrait()
        } else {
            // 共享播放内核：只关闭全屏外壳，通知内嵌播放器冻结最后一帧并恢复画面。
            // 方向仍由详情页管理，避免关闭全屏时覆盖详情页的方向状态。
            onSharedExit?()
        }
        adjuster.restoreBrightness()
        dismiss()
    }

    /// Football-only portrait chrome: score is the visual anchor; controls stay below the video.
    private func footballPortraitControls(_ full: CGSize, ins: EdgeInsets, chrome: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                PlayerIconButton(symbol: "chevron.left", label: "返回赛事详情") { exitPlayer() }
                    .accessibilityIdentifier("player.back")
                Spacer(minLength: 4)
                footballPlayerContext
                Spacer(minLength: 4)
                PlayerIconCluster {
                    PlayerClusterIcon(symbol: "pip.enter", label: "画中画") { co.togglePiP() }
                        .disabled(!co.pipPossible).opacity(co.pipPossible ? 1 : 0.5)
                        .accessibilityIdentifier("player.pip")
                    PlayerClusterIcon(symbol: "ellipsis", label: "更多") { toggle(.more) }
                        .accessibilityIdentifier("player.more")
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, max(ins.top, 12) + 8)
            .modifier(ChromeFade(on: chrome))

            // Match identity and score now live in the top HUD, matching the reference player header.
            // Keep the video unobstructed instead of placing a second oversized scoreboard in its center.
            Spacer(minLength: 0)

            HStack(spacing: 12) {
                Button { co.togglePause(); flashChrome() } label: {
                    Image(systemName: co.paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(.white.opacity(0.16), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(co.paused ? "继续播放" : "暂停直播")
                .accessibilityIdentifier("player.football.playPause")

                if let index = co.current, co.episodes.indices.contains(index) {
                    PlayerLiveBadge(replay: co.replay != nil)
                    Text(mainTitle(index))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Button { toggle(.quality); flashChrome() } label: {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(.white.opacity(0.16), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(co.lines.count > 1 ? "切换线路" : "线路与画质")
                .accessibilityIdentifier("player.football.quality")

                Button { OrientationGate.enterLandscape(); flashChrome() } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("全屏")
                .accessibilityIdentifier("player.football.fullscreen")
            }
            .padding(.horizontal, 18)
            .padding(.bottom, max(ins.bottom, 14) + 8)
            .modifier(ChromeFade(on: chrome))
        }
        .foregroundStyle(.white)
        .frame(width: full.width, height: full.height)
    }

    /// Landscape live playback uses a restrained, system-player-like overlay rather than the drama glass dock.
    private func footballLandscapeControls(_ full: CGSize, ins: EdgeInsets, chrome: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                PlayerIconButton(symbol: "chevron.left", label: "返回赛事详情") { exitPlayer() }
                    .accessibilityIdentifier("player.back")
                Spacer(minLength: 8)
                if let match = footballMatch {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(match.league ?? "赛事直播")
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                        Text(footballScoreline)
                            .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                }
                Button { OrientationGate.exitLandscape(); flashChrome() } label: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("退出全屏")
                .accessibilityIdentifier("player.football.exitFullscreen")
            }
            .padding(.horizontal, max(ins.leading, 24))
            .padding(.top, max(ins.top, 12) + 4)
            Spacer(minLength: 0)
            HStack(spacing: 24) {
                Button { toggle(.quality); flashChrome() } label: {
                    Label("线路", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("player.football.quality")
                Button { co.togglePause(); flashChrome() } label: {
                    Image(systemName: co.paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: 52, height: 52)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(co.paused ? "继续播放" : "暂停直播")
                .accessibilityIdentifier("player.football.playPause")
                if let match = footballMatch {
                    Text(footballClockLabel)
                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(match.status == "live" ? Color.red : Color.white.opacity(0.7))
                }
            }
            .padding(.bottom, max(ins.bottom, 14) + 4)
        }
        .foregroundStyle(.white)
        .frame(width: full.width, height: full.height)
        .background {
            LinearGradient(colors: [.black.opacity(0.42), .clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
        .modifier(ChromeFade(on: chrome))
    }

    private var footballClockLabel: String {
        guard let match = footballMatch else { return "直播中" }
        if match.status == "live", let clock = match.elapsedTime, !clock.isEmpty {
            return clock.hasSuffix("'") ? clock : "\(clock)′"
        }
        return match.statusText ?? "赛事直播"
    }

    private func portraitControls(_ full: CGSize, ins: EdgeInsets, chrome: Bool, interactive: Bool) -> some View {
        VStack(spacing: 0) {
            LiquidGlassGroup(spacing: 12) {
                HStack(spacing: 12) {
                    PlayerIconButton(symbol: "chevron.left", label: "返回") { exitPlayer() }
                        .accessibilityIdentifier("player.back")
                    footballPlayerContext
                    Spacer(minLength: 4)
                    PlayerIconCluster {
                        PlayerClusterIcon(symbol: "pip.enter", label: "画中画") { co.togglePiP() }
                            .disabled(!co.pipPossible).opacity(co.pipPossible ? 1 : 0.5)
                            .accessibilityIdentifier("player.pip")
                        if suppliedDetail == nil { favoriteIcon }
                        PlayerClusterIcon(symbol: "ellipsis", label: "更多", tint: panel == .more ? PlayerPalette.signal : .white) { toggle(.more) }
                            .accessibilityIdentifier("player.more")
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, ins.top)
            .opacity(dim)
            .modifier(ChromeFade(on: chrome))
            if showTech {
                PlayerTechStrip(telemetry: co.telemetry).padding(.top, 14).opacity(dim).modifier(ChromeFade(on: chrome))
            }
            Spacer(minLength: 0)
            if let i = co.current, co.episodes.indices.contains(i) {
                let e = co.episodes[i]
                let epBadge = co.episodes.count > 1 ? "第 \(e.ep)/\(co.episodes.count) 集" : "选集"
                VStack(alignment: .leading, spacing: 8) {
                    // Single airy title + inline skip-intro row (no redundant stacked metadata bars crowding the bottom)
                    HStack(alignment: .bottom, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(mainTitle(i))
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(PlayerPalette.ivory)
                                .lineLimit(1)
                                .shadow(color: .black.opacity(chrome ? 0.35 : 0.7), radius: 3)
                                .accessibilityIdentifier("player.title")
                                .accessibilityValue("第\(e.ep)集")
                            Text(portraitSubline(i))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.66))
                                .lineLimit(1)
                                .accessibilityIdentifier("player.episodeInfo")
                                .accessibilityValue("第\(e.ep)集")
                        }
                        Spacer(minLength: 8)
                        if co.channelList { PlayerLiveBadge(replay: co.replay != nil) }
                        else { skipIntroButton }
                    }
                    .opacity(scrubbing ? 0 : (panel != nil ? 0.35 : 1))
                    .modifier(ChromeFade(on: chrome, keepAccessible: true))

                    if co.isLive {
                        PlayerProgramLine(series: series, channel: e)
                            .frame(height: 26)
                            .opacity(panel != nil ? 0.35 : 1)
                            .allowsHitTesting(interactive)
                    } else {
                        PlayerTimelineV3(co: co, scrubbing: $scrubbing, onInteract: flashChrome).id(i)
                            .opacity(panel != nil ? 0.35 : 1)
                            .shadow(color: .black.opacity(chrome ? 0 : 0.6), radius: 2)
                            .allowsHitTesting(interactive && co.readyIndex == i)
                    }

                    PlayerPortraitDock(
                        paused: co.paused,
                        episodeBadge: epBadge,
                        episodesActive: panel == .episodes,
                        rateLabel: SpeedPopover.shortLabel(co.playbackRate),
                        rateAccented: abs(co.playbackRate - 1.0) >= 0.01,
                        rateActive: panel == .rates,
                        danmakuAvailable: danmakuAvailable,
                        danmakuEnabled: danmaku.enabled,
                        isLive: co.isLive,
                        liveChannelsTitle: "频道",
                        liveGuideActive: panel == .guide,
                        onPlayPause: { co.togglePause(); flashChrome() },
                        onEpisodes: { toggle(.episodes) },
                        onRateOrGuide: {
                            if co.isLive { toggle(.guide) }
                            else { toggle(.rates) }
                        },
                        onDanmakuOrQuality: {
                            if co.isLive { toggle(.quality) }
                            else {
                                guard danmakuAvailable else { showOSD("当前片源不支持弹幕"); return }
                                danmaku.enabled.toggle(); flashChrome()
                            }
                        },
                        onFullscreen: { OrientationGate.enterLandscape(); flashChrome() }
                    )
                    .opacity(dim)
                    .modifier(ChromeFade(on: chrome))
                }
                .padding(.horizontal, 18)
                .padding(.bottom, max(10, ins.bottom))
            }
        }
        .foregroundStyle(.white)
        .frame(width: full.width, height: full.height)
        .modifier(ChromeFade(on: chrome))
    }

    private func portraitSubline(_ i: Int) -> String {
        let e = co.episodes[i]
        if co.channelList {
            return [e.page ?? "", liveSourceLabel(i)].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if suppliedDetail != nil { return "第 \(e.ep) 章 · " + e.title }
        var parts: [String] = []
        if !shortFixture { parts.append(series.source.label) }
        if !lineName.isEmpty { parts.append(lineName) }
        if let tag = seasonTag { parts.append(tag) }
        if co.episodes.count > 1 {
            parts.append(e.title.isEmpty ? "第 \(e.ep) 集 / 共 \(co.episodes.count) 集" : e.title)
        } else if let q = qualityTag {
            parts.append(q)
        }
        return parts.joined(separator: " · ")
    }

    private func mainTitle(_ i: Int) -> String {
        if let r = co.replay { return r.title }
        return co.channelList ? co.episodes[i].title : (co.detail?.title ?? series.title)
    }

    @ViewBuilder private var favoriteIcon: some View {
        if co.channelList {
            if let i = co.current, co.episodes.indices.contains(i) {
                let on = LiveHooks.isFavorite(co.episodes[i])
                PlayerClusterIcon(symbol: on ? "star.fill" : "star", label: on ? "取消收藏" : "收藏", tint: on ? STVTheme.accentWarm : .white) {
                    LiveHooks.toggleFavorite(co.episodes[i])
                    favoriteTick += 1
                    flashChrome()
                }
                .id(favoriteTick)
            }
        } else {
            let on = library.isFavorite(series)
            PlayerClusterIcon(symbol: on ? "heart.fill" : "heart", label: on ? "取消收藏" : "收藏", tint: on ? STVTheme.favorite : .white) {
                library.toggleFavorite(series); flashChrome()
            }
        }
    }

    /// Title + episode sit beside 返回; tech line, 连播 switch, lock and exit on the right; full-width progress row, then
    /// 跳过片头 on the left and the labelled glass chips on the right. `compactChrome` is the always-on overlay.
    private func landscapeControls(_ full: CGSize, ins: EdgeInsets, chrome: Bool, interactive: Bool) -> some View {
        let side = max(ins.leading, ins.trailing, 64) + 2
        return VStack(spacing: 0) {
            LiquidGlassGroup(spacing: 10) {
                HStack(spacing: 10) {
                    PlayerIconButton(symbol: "chevron.left", label: "返回") { exitPlayer() }
                        .accessibilityIdentifier("player.back")
                        .opacity(dim).modifier(ChromeFade(on: chrome))
                    if let i = co.current, co.episodes.indices.contains(i) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(co.isLive && footballMatch != nil ? footballScoreline : mainTitle(i))
                                .font(.system(size: 16, weight: .bold)).lineLimit(1)
                                .minimumScaleFactor(0.78)
                                .accessibilityIdentifier("player.title")
                                .accessibilityValue("第\(co.episodes[i].ep)集")
                            Group {
                                if co.isLive { PlayerProgramLine(series: series, channel: co.episodes[i]) }
                                else { Text(landSubline(i)).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
                            }
                            .accessibilityIdentifier("player.episodeInfo")
                            .accessibilityValue("第\(co.episodes[i].ep)集")
                        }
                        .shadow(color: .black.opacity(chrome ? 0 : 0.7), radius: 3)
                        .opacity(scrubbing ? 0.28 : 1)
                        .padding(.leading, 4)
                        .layoutPriority(1)
                    }
                    Spacer(minLength: 12)
                    Group {
                        if showTech { PlayerTechStrip(telemetry: co.telemetry, landscape: true).padding(.trailing, 4) }
                        if !co.isLive {
                            PlayerChip(action: PlayerAction(id: "player.autoNext", a11y: co.autoNext ? "关闭连播" : "开启连播", symbol: "repeat",
                                                            title: "连播", value: co.autoNext ? "开" : "关", accent: co.autoNext) {
                                co.autoNext.toggle(); showOSD(co.autoNext ? "连播：开" : "连播：关"); flashChrome()
                            })
                        }
                        PlayerIconCluster {
                            if co.channelList, suppliedDetail == nil { favoriteIcon }
                            PlayerClusterIcon(symbol: "lock.open", label: "锁屏") { locked = true; panel = nil; flashChrome() }
                                .accessibilityIdentifier("player.lock")
                            PlayerClusterIcon(symbol: "ellipsis", label: "更多", tint: panel == .more ? STVTheme.accent : .white) { toggle(.more) }
                                .accessibilityIdentifier("player.more")
                            PlayerClusterIcon(symbol: "arrow.down.right.and.arrow.up.left", label: "退出横屏") { OrientationGate.exitLandscape(); flashChrome() }
                                .accessibilityIdentifier("player.exitFullscreen")
                        }
                    }
                    .opacity(dim).modifier(ChromeFade(on: chrome))
                }
            }
            .frame(height: 44)
            .padding(.horizontal, side).padding(.top, 16)
            Spacer(minLength: 0)
            if let i = co.current, co.episodes.indices.contains(i) {
                VStack(spacing: 12) {
                    if !co.isLive {
                        PlayerTimelineV3(co: co, scrubbing: $scrubbing, onInteract: flashChrome).id(i)
                            .opacity(panel != nil ? 0.35 : 1)
                            .shadow(color: .black.opacity(chrome ? 0 : 0.6), radius: 2)
                            .allowsHitTesting(interactive && co.readyIndex == i)
                    }
                    HStack(spacing: 10) {
                        Button { co.togglePause(); flashChrome() } label: {
                            Image(systemName: co.paused ? "play.fill" : "pause.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .offset(x: co.paused ? 1 : 0)
                                .foregroundStyle(PlayerPalette.ivory)
                                .frame(width: 36, height: 36)
                                .background(Color.white.opacity(0.12), in: Circle())
                                .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
                                .contentShape(Circle())
                        }
                        .buttonStyle(PressScale())
                        .accessibilityLabel(co.paused ? "播放" : "暂停")
                        .accessibilityIdentifier("player.playPause")
                        if co.channelList { PlayerLiveBadge(replay: co.replay != nil) } else { skipIntroButton }
                        Spacer(minLength: 8)
                        PlayerActionChips(actions: actions(i))
                    }
                    .opacity(dim).modifier(ChromeFade(on: chrome))
                }
                .padding(.horizontal, side)
                .padding(.bottom, max(ins.bottom, 8) + 4)
            }
        }
        .foregroundStyle(.white)
        .frame(width: full.width, height: full.height)
        .modifier(ChromeFade(on: chrome))
    }

    private func landSubline(_ i: Int) -> String {
        let e = co.episodes[i]
        if suppliedDetail != nil { return "第 \(e.ep) 章 · " + e.title }
        if series.source.isTVBox { return [lineName, e.title].filter { !$0.isEmpty }.joined(separator: " · ") }
        if longForm {
            return co.episodes.count > 1 ? "S1:E\(e.ep)" + (e.title.isEmpty ? "" : " · " + e.title) : (series.subtitle ?? Fmt.meta(series))
        }
        return (seasonTag.map { $0 + " · " } ?? "") + "第 \(e.ep) 集 / 共 \(co.episodes.count) 集"
    }

    private var lineName: String { co.lines.indices.contains(co.lineIndex) && co.lines.count > 1 ? co.lines[co.lineIndex].name : "" }

    private func lockOnly(_ full: CGSize, ins: EdgeInsets) -> some View {
        PlayerIconButton(symbol: "lock.fill", label: "解锁") { locked = false; flashChrome() }
            .accessibilityIdentifier("player.unlock")
            .position(x: max(ins.leading, 16) + 44, y: full.height / 2)
    }

    private var moreSettingsContent: some View {
        MoreSettingsHost(telemetry: co.telemetry) { info in
            MoreSettingsPopover(
                fillScreen: fillScreen,
                enhanceLevel: co.enhanceLevel,
                sdrToHdr: co.sdrToHdr,
                isNativeHdr: co.nativeHDR,
                sleepMode: co.sleepMode,
                autoNext: co.autoNext,
                autoNextDrama: co.autoNextDrama,
                showAutoNext: !co.isLive,
                showAutoNextDrama: !series.source.isLongVideo && suppliedDetail == nil,
                showTech: showTech,
                muted: muted,
                showDanmaku: danmakuAvailable,
                danmakuSummary: danmaku.summary,
                prebufferInfo: info,
                qualityLabel: co.lines.count > 1 ? "线路 · \(lineName.isEmpty ? "默认" : lineName)" : (qualityTag.map { "画质 · \($0)" } ?? "画质与线路"),
                onOpenQuality: { withAnimation(DS.panel) { panel = .quality }; flashChrome() },
                onOpenAudio: { withAnimation(DS.panel) { panel = .audio }; flashChrome() },
                onClose: { closePanel() },
                onOpenDanmaku: { withAnimation(DS.panel) { panel = .danmaku }; flashChrome() },
                onFillScreen: { fill in
                    fillScreen = fill
                    showOSD(fill ? "画面：铺满全屏" : "画面：完整自适应")
                },
                onEnhance: { lvl in
                    co.enhanceLevel = lvl
                    showOSD(lvl == 0 ? "画质增强：已关闭" : "画质增强：\(lvl == 1 ? "标准" : "强效")锐化")
                },
                onSdrToHdr: { on in
                    co.sdrToHdr = on
                    showOSD(on ? "SDR 转 HDR：已开启" : "SDR 转 HDR：已关闭")
                },
                onSleep: { mode in
                    co.setSleepTimer(mode) { msg in showOSD(msg) }
                    showOSD(mode == 0 ? "定时关闭：已取消" : (mode == -1 ? "定时关闭：播完本集暂停" : "定时关闭：\(mode) 分钟后暂停"))
                },
                onAutoNext: { on in
                    co.autoNext = on
                    showOSD(on ? "自动连播：已开启" : "自动连播：已关闭")
                },
                onAutoNextDrama: { on in
                    co.autoNextDrama = on
                    showOSD(on ? "播完连刷推荐：已开启" : "播完连刷推荐：已关闭")
                },
                onToggleTech: {
                    showTech.toggle()
                    showOSD(showTech ? "技术信息：已显示" : "技术信息：已隐藏")
                },
                onToggleMute: {
                    muted.toggle()
                    co.setMuted(muted)
                    showOSD(muted ? "已静音" : "已取消静音")
                },
                onCopyTitle: {
                    UIPasteboard.general.string = co.detail?.title ?? series.title
                    closePanel()
                    showOSD("已复制剧名")
                }
            )
        }
    }

    // MARK: Caption pieces

    /// Season number: 「第N季」-style titles, else a trailing number (「…为神8」), else 1.
    static func seasonNo(_ title: String) -> Int {
        let i = SeasonParser.parse(title)
        if i.explicit { return i.number }
        let tail = String(title.reversed().prefix { $0.isASCII && $0.isNumber }.reversed())
        if (1...2).contains(tail.count), let n = Int(tail), n > 0 { return n }
        return 1
    }

    /// 季 chips, newest first (design: 第8季 · 第7季 …); titles if the numbers don't tell them apart.
    private var seasonChips: [(id: String, title: String)] {
        let nums = seasons.map { Self.seasonNo($0.title) }
        guard Set(nums).count == seasons.count else { return seasons.map { ($0.seriesId, SeasonStore.label($0, in: seasons) ?? $0.title) } }
        return zip(seasons, nums).sorted { $0.1 > $1.1 }.map { ($0.0.seriesId, "第\($0.1)季") }
    }

    private var seasonTag: String? {
        guard seasons.count > 1 else { return nil }
        let nums = seasons.map { Self.seasonNo($0.title) }
        guard Set(nums).count == seasons.count else { return nil }
        return "S\(Self.seasonNo(seasons.first { $0.seriesId == series.seriesId }?.title ?? series.title))"
    }

    private func meta(_ i: Int, skip: Bool) -> some View {
        let e = co.episodes[i]
        let longList = longForm
        var source: String? = shortFixture ? "本地彩条测试" : (longList && co.episodes.count > 1 ? nil : series.source.label)
        let line: String, strong: String, rest: String
        if co.channelList {
            source = nil; line = ""; strong = ""
            rest = [co.replay == nil ? "" : e.title, e.page ?? "", liveSourceLabel(i)].filter { !$0.isEmpty }.joined(separator: " · ")
        } else if suppliedDetail != nil {
            line = ""; strong = "第\(e.ep)章"; rest = " · " + e.title
        } else if series.source.isTVBox {
            source = series.source.label
            line = lineName.isEmpty ? "" : lineName + " · "
            strong = e.title.isEmpty ? "第\(e.ep)集" : e.title
            rest = co.episodes.count > 1 ? " / 共\(co.episodes.count)集" : ""
        } else if longList {
            if co.episodes.count > 1 { line = ""; strong = "S1:E\(e.ep)"; rest = e.title.isEmpty ? "" : " · " + e.title }
            else { line = series.subtitle ?? Fmt.meta(series); strong = ""; rest = "" }
        } else {
            line = seasonTag.map { $0 + " · " } ?? ""; strong = "第\(e.ep)集"; rest = " / 共\(co.episodes.count)集"
        }
        return HStack(spacing: 8) {
            if co.channelList { PlayerLiveBadge(replay: co.replay != nil) }
            PlayerMetaRow(source: source, line: line, lineStrong: strong, rest: rest) {
                if skip && !co.channelList { skipIntroButton }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.episodeInfo")
        .accessibilityValue("第\(e.ep)集")
    }

    private func liveSourceLabel(_ i: Int) -> String {
        guard let all = co.streams[i], all.count > 1, let c = co.chosen[i], let k = all.firstIndex(of: c) else { return "" }
        return "线路 \(k + 1)/\(all.count)"
    }

    @ViewBuilder private var skipIntroButton: some View {
        if skipIntroEnabled {
            PlayerSkipIntro(clock: co.clock, introEnd: introEnd, ready: co.readyIndex != nil, onSkip: skipIntro)
        }
    }

    private var introEnd: Double { series.source.isLongVideo ? 90 : 15 }
    private func skipIntro() {
        guard co.duration > 0 else { return }
        co.seek(fraction: introEnd / co.duration); showOSD("已跳过片头")
    }

    // MARK: Icon row

    private var shortFixture: Bool {
        #if DEBUG
        return series.seriesId.hasPrefix("fixture/") && ProcessInfo.processInfo.environment["STV_FX_SHORT"] == "1"
        #else
        return false
        #endif
    }
    private var longForm: Bool { series.source.isLongVideo && !shortFixture }

    private var qualityTag: String? {
        if !co.resolutionLabel.isEmpty { return co.resolutionLabel }
        if let i = co.current, let q = co.chosen[i]?.quality, !q.isEmpty { return String(q.prefix(5)) }
        return nil
    }

    /// The bottom actions, one list for both orientations and every kind of source.
    private func actions(_ i: Int) -> [PlayerAction] {
        let track = PlayerAction(id: "player.audio", a11y: "音轨与字幕", symbol: "captions.bubble", title: "音轨字幕",
                                 active: panel == .audio || panel == .subtitles) { toggle(.audio) }
        let guide = PlayerAction(id: "player.guide", a11y: "节目单", symbol: "calendar", title: "节目单", active: panel == .guide) { toggle(.guide) }
        let channels = PlayerAction(id: "player.episodes", a11y: "频道", symbol: "list.bullet", title: "频道", active: panel == .episodes) { toggle(.episodes) }
        if co.replay != nil {
            let rate = SpeedPopover.label(co.playbackRate)
            return [
                PlayerAction(id: "player.backToLive", a11y: "返回直播", symbol: "dot.radiowaves.left.and.right", title: "返回直播", accent: true) { co.backToLive(); flashChrome() },
                guide, channels,
                PlayerAction(id: "player.rate", a11y: "播放倍速 " + rate, symbol: "gauge.with.dots.needle.33percent", title: "倍速",
                             value: co.playbackRate == 1 ? "1.0×" : rate, active: panel == .rates, accent: co.playbackRate != 1) { toggle(.rates) },
                track,
            ]
        }
        if co.isLive {
            let count = co.streams[i]?.count ?? 1
            return [
                channels, guide,
                PlayerAction(id: "player.quality", a11y: "线路", symbol: "antenna.radiowaves.left.and.right", title: "线路",
                             value: count > 1 ? "\(count)" : nil, active: panel == .quality) { toggle(.quality) },
                PlayerAction(id: "player.fill", a11y: "画面比例", symbol: "aspectratio", title: "画面", value: fillScreen ? "铺满" : "适应") {
                    fillScreen.toggle(); showOSD(fillScreen ? "画面：铺满全屏" : "画面：完整自适应")
                },
                track,
            ]
        }
        let rate = SpeedPopover.label(co.playbackRate)
        let dmOK = danmakuAvailable
        return [
            PlayerAction(id: "player.episodes", a11y: "选集", symbol: "square.grid.2x2", title: "选集", active: panel == .episodes) { toggle(.episodes) },
            PlayerAction(id: "player.rate", a11y: "播放倍速 " + rate, symbol: "gauge.with.dots.needle.33percent", title: "倍速",
                         value: co.playbackRate == 1 ? "1.0×" : rate, active: panel == .rates, accent: co.playbackRate != 1) { toggle(.rates) },
            PlayerAction(id: "player.quality", a11y: "画质与播放源", symbol: "sparkles.tv", title: co.lines.count > 1 ? "线路" : "画质",
                         value: qualityTag, active: panel == .quality) { toggle(.quality) },
            PlayerAction(id: "player.danmaku", a11y: danmaku.enabled ? "关闭弹幕" : "开启弹幕", symbol: "text.bubble", title: "弹幕",
                         value: dmOK ? (danmaku.enabled ? "开" : "关") : nil, accent: dmOK && danmaku.enabled, dimmed: !dmOK) {
                guard dmOK else { showOSD("当前片源不支持弹幕"); return }
                danmaku.enabled.toggle(); flashChrome()
            },
            track,
        ]
    }

    private func toggle(_ p: PlayerPanel) {
        withAnimation(DS.panel) { panel = panel == p ? nil : p }
        flashChrome()
        if p == .quality, altSearched == nil { altSearched = false; Task { await findAltSources(); altSearched = true } }
    }

    private func closePanel() {
        withAnimation(DS.panel) { panel = nil }
        flashChrome()
    }

    // MARK: Popovers

    /// Panels that scroll fill the height they are given; the others hug their content.
    private func scrolls(_ p: PlayerPanel) -> Bool { p == .episodes || p == .danmaku || p == .more || p == .guide }

    @ViewBuilder private func popover(_ p: PlayerPanel, full: CGSize, ins: EdgeInsets) -> some View {
        let tall = co.channelList && (p == .episodes || p == .guide)
        let width: CGFloat = {
            switch p {
            case .episodes, .guide: return landscape ? (tall ? 340 : 380) : full.width - 24
            case .danmaku, .more: return landscape ? 356 : min(500, full.width - 24)
            case .rates: return landscape ? 340 : full.width - 24
            default: return landscape ? 290 : full.width - 24
            }
        }()
        let maxH: CGFloat = {
            if tall { return landscape ? full.height - 28 : full.height * 0.62 }
            if p == .danmaku { return landscape ? full.height * 0.86 : full.height * 0.48 }
            if p == .more { return landscape ? full.height * 0.84 : min(520, full.height * 0.72) }
            return landscape ? (p == .episodes ? min(300, full.height - 60) : full.height - 44 - 110)
                             : min(p == .episodes ? 392 : 440, full.height * 0.52)
        }()
        let body = popoverContent(p)
            .frame(width: width)
            .frame(maxHeight: maxH, alignment: .top)
            .fixedSize(horizontal: false, vertical: !scrolls(p))
            .playerPanel(landscape ? 26 : 30)
            .gesture(DragGesture(minimumDistance: 24).onEnded { v in if v.translation.height > 60 { closePanel() } })
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("player.popover.\(p.rawValue)")
            .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: landscape ? .trailing : .bottom)))
        if landscape {
            VStack {
                if p == .danmaku || p == .more || tall { Spacer(minLength: 0) }
                HStack { Spacer(); body }
                Spacer(minLength: 0)
            }
            .padding(.top, (scrolls(p)) ? 14 : 44)
            .padding(.bottom, (p == .danmaku || p == .more || tall) ? 14 : 0)
            .padding(.trailing, (p == .danmaku || p == .more || tall) ? max(16, ins.trailing) : 48)
            .frame(width: full.width, height: full.height)
        } else {
            VStack {
                Spacer()
                HStack {
                    if p == .danmaku || p == .more { Spacer(minLength: 0) }
                    body
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, p == .danmaku ? max(14, ins.bottom) : (max(10, ins.bottom) + 52 + 10))
            .frame(width: full.width, height: full.height)
        }
    }

    @ViewBuilder private func popoverContent(_ p: PlayerPanel) -> some View {
        let i = co.current ?? 0
        switch p {
        case .rates:
            SpeedPopover(current: co.playbackRate, landscape: landscape, maxRate: co.engine.maxRate, onPick: { r in
                co.lockRate(r)
                flashChrome()
            }, onClose: { closePanel() })
        case .quality:
            ScrollView {
                QualityPopover(streams: co.streams[i] ?? [], chosen: co.chosen[i], sources: sourceRows,
                               streamsTitle: co.isLive ? "线路" : series.source.isTVBox ? "画质" : longForm ? series.source.streamSectionTitle : "画质",
                               lines: co.lines, lineIndex: co.lineIndex,
                               onLine: { idx in co.selectLine(idx); closePanel() }) { s in
                    co.choose(s, for: i); closePanel()
                }
            }.scrollIndicators(.hidden)
        case .audio:
            VStack(alignment: .leading, spacing: 0) {
                TrackPopover(title: "音轨", options: co.audioOptions, selected: co.audioSelected, allowsOff: false,
                             emptyText: "当前视频只有一条音轨") { o in if let o { co.selectAudio(o) }; closePanel() }
                do {
                    Rectangle().fill(.white.opacity(0.10)).frame(height: 1).padding(.horizontal, 14)
                    TrackPopover(title: "字幕", options: co.subtitleOptions, selected: co.subtitleSelected, allowsOff: true,
                                 emptyText: "当前视频没有可选字幕") { o in co.selectSubtitle(o); closePanel() }
                }
            }
        case .subtitles:
            TrackPopover(title: "字幕", options: co.subtitleOptions, selected: co.subtitleSelected, allowsOff: true,
                         emptyText: "当前视频没有可选字幕") { o in co.selectSubtitle(o); closePanel() }
        case .guide:
            if co.episodes.indices.contains(i) {
                GuidePopover(series: series, channel: co.episodes[i], replaying: co.replay,
                             onReplay: { p, v in closePanel(); co.playReplay(p, video: v) },
                             onLive: { closePanel(); co.backToLive() })
            }
        case .episodes:
            if co.channelList {
                ChannelsPopover(series: series, channels: co.episodes, current: i) { idx in
                    if landscape { co.select(idx); flashChrome() } else { closePanel(); co.select(idx) }
                }
            } else {
                EpisodesPopover(episodes: co.episodes, current: i,
                                seasons: seasonChips, currentSeason: series.seriesId,
                                style: series.source.isTVBox || (co.lines.count > 1) ? .titles : (longForm ? .rows : .numbers),
                                lines: co.lines, lineIndex: co.lineIndex,
                                dateLine: series.onlineTime > 0 ? Self.date(series.onlineTime) : nil,
                                onPick: { idx in closePanel(); co.select(idx) },
                                onSeason: { id in
                                    guard id != series.seriesId, let s = seasons.first(where: { $0.seriesId == id }) else { return }
                                    panel = nil; onSwitchSeries(s)
                                },
                                onLine: { idx in co.selectLine(idx) })
            }
        case .danmaku:
            ScrollView {
                DanmakuSettingsSheet(
                    available: danmakuAvailable,
                    onDismiss: { closePanel() },
                    onReset: { showOSD("弹幕设置已重置") }
                )
            }
            .scrollIndicators(.hidden)
        case .more:
            ScrollView {
                moreSettingsContent
            }
            .scrollIndicators(.hidden)
        }
    }

    private static func date(_ t: Int) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy年MM月dd日"
        return f.string(from: Date(timeIntervalSince1970: TimeInterval(t)))
    }

    /// 播放源 rows: the current source, plus the same title on the other short-drama source (红果 ⇄ 黄果).
    private var sourceRows: [(title: String, detail: String, current: Bool, action: () -> Void)] {
        // 红果 ⇄ 黄果 only while 黄果 is switched on in 片源管理 (18+).
        guard series.source == .huangguo || (series.source == .hongguo && SourceGate.shared.showHuangguo) else { return [] }
        var rows: [(title: String, detail: String, current: Bool, action: () -> Void)] = [(series.source.label, "当前", true, {})]
        for s in altSources.prefix(2) {
            rows.append((s.source.label, "备用", false, { panel = nil; onSwitchSeries(s) }))
        }
        if altSources.isEmpty {
            let other: DramaSource = series.source == .hongguo ? .huangguo : .hongguo
            rows.append((other.label, altSearched == true ? "无同名剧集" : "查找中…", false, {}))
        }
        return rows
    }

    private func findAltSources() async {
        let title = co.detail?.title ?? series.title
        guard !title.isEmpty else { return }
        func norm(_ s: String) -> String { s.replacingOccurrences(of: " ", with: "").lowercased() }
        var found: [HGSeries] = []
        if series.source == .hongguo {
            if SourceGate.shared.showHuangguo, let r = try? await HuangguoClient.shared.search(title) { found = r.filter { norm($0.title) == norm(title) } }
        } else if series.source == .huangguo {
            if let r = try? await HongguoClient.shared.search(title) { found = r.items.filter { norm($0.title) == norm(title) } }
        }
        altSources = Array(found.prefix(1))
    }

    // MARK: Taps

    private func handleTap() {
        if panel != nil { closePanel(); return }
        if locked { flashChrome(); return }
        if showChrome && controlsVisible && !centerSuppressed { withAnimation(.easeOut(duration: 0.2)) { showChrome = false } }
        else { flashChrome() }
    }

    /// Double tap: outer 20% on the left/right seeks −10/+10 s; the middle 60% toggles play / pause.
    private func handleDoubleTap(_ x: CGFloat) {
        guard !locked else { return }
        if !co.isLive, x < 0.20 || x > 0.80 {
            let step = x > 2.0 / 3 ? 10 : -10, now = Date()
            // Same direction within the streak window adds up: +10, +20, +30 …
            let total = (seekRun.flatMap { now.timeIntervalSince($0.at) < 0.9 && ($0.total > 0) == (step > 0) ? $0.total : nil } ?? 0) + step
            co.seek(by: Double(step))
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.easeOut(duration: 0.12)) { seekRun = (total, now) }
            flashChrome()
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                if seekRun?.at == now { withAnimation(.easeIn(duration: 0.2)) { seekRun = nil } }
            }
        }
        else { co.togglePause(); flashChrome() }
    }

    private func showOSD(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { osd = text }
        flashChrome()
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if osd == text { withAnimation(.easeIn(duration: 0.25)) { osd = nil } }
        }
    }

    // MARK: Speed gesture
    // Priority: edge-back (nav) > vertical page swipe > long-press speed > tap.
    // Implemented in PlayerTouchCatcher (UIKit) so ScrollView paging / interactive pop are not stolen.
    // Speed drag only runs after long-press succeeds; scrollDisabled(speedMode) then locks paging.

    private let edgeBackWidth: CGFloat = 36

    private func enterSpeedMode() {
        let base = co.lockedRate ?? co.playbackRate
        // Instant 2.0× boost on long-press when watching at normal/sub-2× rate; slide left/right to fine-tune.
        let boosted = base < 2.0 ? min(2.0, co.engine.maxRate) : base
        previewRate = boosted
        speedBaseIndex = PlaybackCoordinator.stepIndex(of: boosted)
        lastStepOffset = 0
        pendingLock = false
        pendingCancel = false
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) { speedMode = true }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if co.paused { co.togglePause() }
        co.applyRate(previewRate)
    }

    private func handleSpeedTranslation(_ translation: CGSize) {
        let dx = translation.width
        let dy = translation.height
        let absX = abs(dx)
        let absY = abs(dy)
        if absY > 56, absY > absX * 1.15 {
            if dy < -56 {
                pendingLock = true
                pendingCancel = false
            } else if dy > 56 {
                pendingCancel = true
                pendingLock = false
            }
        } else if absX > 28 {
            pendingLock = false
            pendingCancel = false
            let stepPts: CGFloat = 44
            let offset = Int((dx / stepPts).rounded(.towardZero))
            if offset != lastStepOffset {
                lastStepOffset = offset
                let top = PlaybackCoordinator.rateSteps.lastIndex { $0 <= co.engine.maxRate + 0.001 } ?? PlaybackCoordinator.rateSteps.count - 1
                let idx = max(0, min(top, speedBaseIndex + offset))
                let next = PlaybackCoordinator.rateSteps[idx]
                if next != previewRate {
                    previewRate = next
                    co.applyRate(next)
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            }
        }
    }

    private func endSpeedMode() {
        defer {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                speedMode = false
                pendingLock = false
                pendingCancel = false
            }
        }
        if pendingCancel {
            co.unlockRate()
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        if pendingLock {
            co.lockRate(previewRate)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            return
        }
        co.restoreLockedOrNormal()
    }

    private func flashChrome() {
        centerSuppressed = false
        showChrome = true
        lastInteraction = Date()
    }

    private func rearmAutoHide() { lastInteraction = Date() }

    private func load() async {
        do {
            let d: HGSeriesDetail
            // the list may be refreshed between the tap and here
            let picked = startIndex.flatMap { i in series.source.tvboxLiveUID.flatMap { TVBoxStore.engine.listedChannel($0, i) } }
            if let suppliedDetail { d = suppliedDetail } else { d = try await Catalog.detail(series) }
            try Task.checkCancellation()
            loadError = nil
            guard !d.episodes.isEmpty else { throw ProviderError.upstream(d.isLive ? "这个直播源没有频道" : "暂无可播放分集") }
            if d.isLive {
                co.detail = d
                if series.liveMatch != nil {
                    // Football plugin channels use the same player/live pipeline, while honoring
                    // the line selected on the dedicated event detail page.
                    co.adoptPreferredLine()
                    let channels = co.episodes
                    guard !channels.isEmpty else { throw ProviderError.upstream("这个赛事线路没有可用频道") }
                    co.select(min(max(0, startIndex ?? 0), channels.count - 1))
                } else {
                    // Preserve the existing TVBox and other native live-source selection behavior.
                    let last = LiveHooks.lastChannel(series)?.index(in: d.episodes)
                    co.select(min(max(0, startIndex.map { LiveHooks.place($0, picked, in: d.episodes) } ?? last ?? 0), d.episodes.count - 1))
                }
                flashChrome()
                return
            }
            let start = min(max(0, startIndex ?? (shortFixture ? Int(ProcessInfo.processInfo.environment["STV_FX_START"] ?? "") : nil) ?? library.progress(for: series)?.episodeIndex ?? 0), d.episodes.count - 1)
            co.detail = d
            co.adoptPreferredLine()
            co.select(min(start, max(0, co.episodes.count - 1)))
            flashChrome()
            if suppliedDetail == nil, !series.source.isTVBox { seasons = await SeasonStore.seasons(for: d, series: series) }
        } catch { if !Task.isCancelled { loadError = error } }
    }

    /// DEBUG / screenshot hooks (design-v3 state shots):
    /// STV_PANEL=episodes|rates|quality|audio|subtitles|osd, STV_PANEL_DELAY, STV_PAUSE=1, STV_HIDE_CHROME=1,
    /// STV_LANDSCAPE=1, STV_FILL=1, STV_KEEP_CHROME=1.
    private func screenshotHooks() async {
        let env = ProcessInfo.processInfo.environment
        if let v = env["STV_FILL"] { fillScreen = v == "1" }
        if env["STV_KEEP_CHROME"] == "1" { noAutoHide = true }
        #if DEBUG
        if let a = env["STV_ADJUST"], !a.isEmpty {
            try? await Task.sleep(for: .seconds(6))
            let parts = a.split(separator: ":"); let side: AdjustSide = parts.first == "volume" ? .volume : .brightness
            adjuster.begin(side); adjuster.change(side, fraction: (Double(parts.last ?? "") ?? 0.5) - (adjuster.hud?.value ?? 0))
        }
        #endif
        let wantsState = env["STV_PANEL"] != nil || env["STV_PAUSE"] == "1" || env["STV_HIDE_CHROME"] == "1" || env["STV_LANDSCAPE"] == "1"
            || env["STV_SEEK"] != nil
        guard wantsState else { return }
        if let t = Double(env["STV_SEEK"] ?? "") {
            for _ in 0..<80 where co.duration <= 0 || co.readyIndex == nil { try? await Task.sleep(for: .milliseconds(250)) }
            if co.duration > 0 { co.seek(fraction: t / co.duration) }
        }
        try? await Task.sleep(for: .seconds(Double(env["STV_PANEL_DELAY"] ?? "") ?? 8))
        if env["STV_LANDSCAPE"] == "1" { OrientationGate.enterLandscape(); try? await Task.sleep(for: .seconds(1.5)) }
        if env["STV_PAUSE"] == "1", !co.paused { co.togglePause() }
        if env["STV_HIDE_CHROME"] == "1" { noAutoHide = false; withAnimation { showChrome = false }; return }
        flashChrome()
        if let p = env["STV_PANEL"], !p.isEmpty {
            if p == "osd" { showOSD(env["STV_OSD"] ?? "画面：铺满全屏") }
            else if let panelKind = PlayerPanel(rawValue: p) { toggle(panelKind) }
        }
    }
}

struct EpisodePickerSheet: View {
    let episodes: [HGEpisode]
    let ranges: [EpisodeRange]
    let current: Int
    let onPick: (Int) -> Void
    @Environment(\.layoutMetrics) private var layout
    @State private var group = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("选集 · 共\(episodes.count)集").font(.headline).padding(.top, 18).padding(.horizontal, 20)
            if ranges.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ranges.indices, id: \.self) { i in
                            let on = i == group
                            Button { withAnimation(.compatSnappy) { group = i } } label: {
                                Text(EpisodeGroups.label(ranges[i], episodes: episodes))
                                    .font(.subheadline.weight(on ? .semibold : .regular))
                                    .padding(.horizontal, 14).padding(.vertical, 7)
                                    .background(on ? Color.white.opacity(0.18) : Color.white.opacity(0.06), in: Capsule())
                                    .foregroundStyle(.white)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 20)
                }
            }
            let r = ranges.indices.contains(group) ? ranges[group] : EpisodeRange(0, max(0, episodes.count - 1))
            ScrollView {
                LazyVGrid(columns: layout.episodeGridItems(spacing: 8), spacing: 8) {
                    ForEach(r.start...r.end, id: \.self) { i in
                        Button { onPick(i) } label: {
                            Text("\(episodes[i].ep)").font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .background(current == i ? STVTheme.accent.opacity(0.17) : STVTheme.glass, in: RoundedRectangle(cornerRadius: 10))
                                .foregroundStyle(current == i ? STVTheme.accent : STVTheme.text)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 20)
            }
        }
        .onAppear {
            if let i = ranges.firstIndex(where: { current >= $0.start && current <= $0.end }) { group = i }
        }
    }
}

struct PosterBackdrop: View {
    let url: String
    var body: some View {
        CoverView(url: url, corner: 0)
            .overlay(LinearGradient(colors: [.black.opacity(0.38), .black.opacity(0.7)],
                                    startPoint: .top, endPoint: .bottom))
        .ignoresSafeArea()
    }
}

/// Hosts the active core's video surface (AetherPlayerView or an AVPlayerLayer view); swapped when an
/// episode falls back from AetherEngine to AVPlayer.
struct PlayerLayerView: UIViewRepresentable {
    let coordinator: PlaybackCoordinator
    var fill: Bool = false
    var engine: PlayerEngineKind = .mpv

    func makeUIView(context: Context) -> PlayerRenderHost {
        let view = PlayerRenderHost()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        mount(in: view)
        return view
    }

    func updateUIView(_ view: PlayerRenderHost, context: Context) { mount(in: view) }

    static func dismantleUIView(_ view: PlayerRenderHost, coordinator: ()) {
        view.renderSurface = nil
        view.subviews.forEach { $0.removeFromSuperview() }
    }

    private func mount(in container: PlayerRenderHost) {
        coordinator.fill = fill
        let surface = coordinator.engine.surface
        container.renderSurface = surface
        guard surface.superview !== container else { container.setNeedsLayout(); return }
        container.subviews.forEach { $0.removeFromSuperview() }
        surface.frame = container.bounds
        surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(surface)
    }
}

/// Pins the engine's *actual* UIView to the viewport on every native layout, including rotation.
/// The Debug-only accessibility probe reads that render surface and its hosted video layers, not a SwiftUI wrapper.
final class PlayerRenderHost: UIView {
    weak var renderSurface: UIView?
    override init(frame: CGRect) {
        super.init(frame: frame)
        #if DEBUG
        isAccessibilityElement = true
        accessibilityIdentifier = "player.renderSurface"
        #endif
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let surface = renderSurface else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation { surface.frame = bounds; surface.layoutIfNeeded() }
        CATransaction.commit()
    }
    #if DEBUG
    override var accessibilityValue: String? {
        get {
            guard let surface = renderSurface, let window else { return "unmounted" }
            var values = ["surface": NSCoder.string(for: surface.convert(surface.bounds, to: window)),
                          "surfaceBounds": NSCoder.string(for: surface.bounds)]
            func visit(_ layer: CALayer, _ path: String) {
                if layer is AVPlayerLayer || layer is AVSampleBufferDisplayLayer {
                    values[path] = NSCoder.string(for: layer.convert(layer.bounds, to: window.layer))
                    if let av = layer as? AVPlayerLayer { values[path + ".videoRect"] = NSCoder.string(for: av.videoRect) }
                }
                for (i, child) in (layer.sublayers ?? []).enumerated() { visit(child, path + ".\(i)") }
            }
            visit(surface.layer, "renderLayer")
            let d = try? JSONSerialization.data(withJSONObject: values, options: .sortedKeys)
            return d.flatMap { String(data: $0, encoding: .utf8) }
        }
        set { }
    }
    #endif
}

// MARK: - Player touch catcher (UIKit)

/// Clear overlay that owns tap + long-press speed without blocking UIScrollView paging
/// or UINavigationController interactive pop.
///
/// Why UIKit: SwiftUI `LongPressGesture.sequenced(before: DragGesture)` — even as
/// `simultaneousGesture` — still delays/fails ScrollView pans and edge-back. A
/// `UILongPressGestureRecognizer` with `shouldRecognizeSimultaneouslyWith == true`
/// and `hitTest` returning nil on the left edge cooperates cleanly.
struct PlayerTouchCatcher: UIViewRepresentable {
    var playbackReady = true
    var edgeBackWidth: CGFloat
    var speedMode: Bool
    var locked: Bool = false
    /// Long-press speed (off for live).
    var speedEnabled = true
    var onTap: () -> Void
    /// x as a fraction of the width.
    var onDoubleTap: (CGFloat) -> Void = { _ in }
    var seekStartTime: Double = 0
    var seekDuration: Double = 0
    var onSeekBegan: () -> Void = {}
    var onSeekChanged: (Double) -> Void = { _ in }
    var onSeekEnded: (Double?, Bool) -> Void = { _, _ in }
    var onSpeedBegan: () -> Void
    var onSpeedChanged: (CGSize) -> Void
    var onSpeedEnded: () -> Void
    var landscape: Bool = false
    var onAdjustBegan: (AdjustSide) -> Void = { _ in }
    var onAdjustChanged: (AdjustSide, Double) -> Void = { _, _ in }
    var onAdjustEnded: () -> Void = {}
    /// Pinch out → fill the screen, pinch in → fit (true = fill).
    var onPinchFill: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.isMultipleTouchEnabled = true   // pinch to fill / fit
        v.backgroundColor = .clear
        context.coordinator.bind(to: v)
        v.onWindowChanged = { [weak c = context.coordinator] window in c?.mountPinch(in: window) }
        return v
    }

    func updateUIView(_ uiView: CatcherView, context: Context) {
        uiView.edgeBackWidth = edgeBackWidth
        let c = context.coordinator
        c.onTap = onTap
        c.onDoubleTap = onDoubleTap
        c.seekStartTime = seekStartTime
        c.seekDuration = seekDuration
        c.onSeekBegan = onSeekBegan
        c.onSeekChanged = onSeekChanged
        c.onSeekEnded = onSeekEnded
        c.onSpeedBegan = onSpeedBegan
        c.onSpeedChanged = onSpeedChanged
        c.onSpeedEnded = onSpeedEnded
        c.landscape = landscape
        c.speedMode = speedMode
        c.onAdjustBegan = onAdjustBegan
        c.onAdjustChanged = onAdjustChanged
        c.onAdjustEnded = onAdjustEnded
        c.onPinchFill = onPinchFill
        c.pinch.isEnabled = playbackReady && !locked && !speedMode
        // While speed HUD is up, keep catcher receiving the finger; chrome is hit-disabled.
        uiView.isUserInteractionEnabled = true
        c.longPress.isEnabled = playbackReady && !locked && speedEnabled
        c.adjustPan.isEnabled = !locked
        c.seekPan.isEnabled = playbackReady && !locked && !speedMode
        c.doubleTapEnabled = playbackReady && !speedMode && !locked
        c.tap.isEnabled = !speedMode
    }

    static func dismantleUIView(_ uiView: CatcherView, coordinator: Coordinator) {
        uiView.onWindowChanged = nil
        coordinator.mountPinch(in: nil)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTap: () -> Void = {}
        var onDoubleTap: (CGFloat) -> Void = { _ in }
        var onSpeedBegan: () -> Void = {}
        var onSpeedChanged: (CGSize) -> Void = { _ in }
        var onSpeedEnded: () -> Void = {}
        var landscape = false
        var speedMode = false
        var onAdjustBegan: (AdjustSide) -> Void = { _ in }
        var onAdjustChanged: (AdjustSide, Double) -> Void = { _, _ in }
        var onAdjustEnded: () -> Void = {}
        var onSeekBegan: () -> Void = {}
        var onSeekChanged: (Double) -> Void = { _ in }
        var onSeekEnded: (Double?, Bool) -> Void = { _, _ in }
        var onPinchFill: (Bool) -> Void = { _ in }
        let pinch = UIPinchGestureRecognizer()
        let tap = UITapGestureRecognizer()
        /// Double taps are recognised from single-tap timing (no UITapGestureRecognizer(2)), so a single tap
        /// acts at once instead of waiting ~0.3 s for a second tap that may never come.
        var doubleTapEnabled = true
        private var lastTap: (at: Date, x: CGFloat)?
        /// After a side double tap, further taps on that side keep seeking until this time.
        private var streak: (until: Date, right: Bool)?
        let longPress = UILongPressGestureRecognizer()
        /// Brightness / volume vertical pan (outer fifths, leaving the middle for paging).
        let adjustPan = UIPanGestureRecognizer()
        /// Horizontal seek drag; vertical feed paging remains owned by the ScrollView.
        let seekPan = UIPanGestureRecognizer()
        var seekStartTime: Double = 0
        private var activeSeekStartTime: Double = 0
        var seekDuration: Double = 0
        private var adjustSide: AdjustSide?
        private var speedOrigin: CGPoint = .zero
        private var speedArmed = false
        private weak var view: CatcherView?

        func bind(to view: CatcherView) {
            self.view = view
            tap.addTarget(self, action: #selector(handleTap))
            tap.delegate = self
            tap.cancelsTouchesInView = false
            longPress.addTarget(self, action: #selector(handleLongPress))
            longPress.delegate = self
            longPress.minimumPressDuration = 0.45
            // Small movement tolerance so a vertical page flick cancels speed long-press quickly.
            longPress.allowableMovement = 10
            longPress.cancelsTouchesInView = false
            adjustPan.addTarget(self, action: #selector(handleAdjust))
            adjustPan.delegate = self
            adjustPan.maximumNumberOfTouches = 1
            adjustPan.cancelsTouchesInView = false
            seekPan.addTarget(self, action: #selector(handleSeek))
            seekPan.delegate = self
            seekPan.maximumNumberOfTouches = 1
            seekPan.cancelsTouchesInView = false
            view.addGestureRecognizer(tap)
            view.addGestureRecognizer(longPress)
            view.addGestureRecognizer(adjustPan)
            view.addGestureRecognizer(seekPan)
            pinch.addTarget(self, action: #selector(handlePinch))
            pinch.delegate = self
            pinch.cancelsTouchesInView = false
            // Mounted on the containing window once available; see `mountPinch`.
            // Prefer long-press over tap when both could fire (hold, don't tap).
            tap.require(toFail: longPress)
        }

        private weak var pinchWindow: UIWindow?
        func mountPinch(in window: UIWindow?) {
            guard pinchWindow !== window else { return }
            pinchWindow?.removeGestureRecognizer(pinch)
            pinchWindow = window
            window?.addGestureRecognizer(pinch)
        }

        @objc private func handleTap(_ g: UITapGestureRecognizer) {
            guard g.state == .ended, let view else { return }
            tapped(at: g.location(in: view), in: view)
        }

        /// Single tap now; second tap within 0.3 s near the first = double tap; side streak keeps seeking.
        private func tapped(at p: CGPoint, in view: UIView) {
            let x = p.x / max(1, view.bounds.width), now = Date()
            let side: Bool? = x < 0.20 ? false : (x > 0.80 ? true : nil)
            guard doubleTapEnabled else { onTap(); return }
            if let s = streak, now < s.until, side == s.right {
                streak = (now.addingTimeInterval(0.7), s.right)
                onDoubleTap(x); return
            }
            streak = nil
            if let l = lastTap, now.timeIntervalSince(l.at) < 0.3, abs(l.x - x) < 0.2 {
                lastTap = nil
                if let side { streak = (now.addingTimeInterval(0.7), side) }
                onDoubleTap(x); return
            }
            lastTap = (now, x)
            onTap()
        }

        @objc private func handleLongPress(_ g: UILongPressGestureRecognizer) {
            guard let view else { return }
            let loc = g.location(in: view)
            switch g.state {
            case .began:
                speedArmed = true
                speedOrigin = loc
                onSpeedBegan()
            case .changed:
                guard speedArmed else { return }
                let t = CGSize(width: loc.x - speedOrigin.x, height: loc.y - speedOrigin.y)
                onSpeedChanged(t)
            case .ended, .cancelled, .failed:
                // Only end if we actually entered speed mode — a cancelled/failed press
                // (vertical flick) must not call restoreLockedOrNormal().
                if speedArmed {
                    speedArmed = false
                    onSpeedEnded()
                }
            default:
                break
            }
        }

        private var pinchDecided = false
        @objc private func handlePinch(_ g: UIPinchGestureRecognizer) {
            if g.state == .began { pinchDecided = false }
            // Decide once, but never disable/re-enable the recognizer mid-stream: that can lose the
            // following inward gesture while UIKit is still ending the cancelled previous gesture.
            guard g.state == .changed, !pinchDecided, abs(g.scale - 1) > 0.08 else { return }
            pinchDecided = true
            onPinchFill(g.scale > 1)
        }

        @objc private func handleSeek(_ g: UIPanGestureRecognizer) {
            guard let view else { return }
            switch g.state {
            case .began:
                activeSeekStartTime = seekStartTime
                onSeekBegan()
            case .changed:
                let width = max(1, view.bounds.width)
                let target = max(0, min(seekDuration, activeSeekStartTime + Double(g.translation(in: view).x / width) * seekDuration))
                onSeekChanged(target)
            case .ended:
                let width = max(1, view.bounds.width)
                let target = max(0, min(seekDuration, activeSeekStartTime + Double(g.translation(in: view).x / width) * seekDuration))
                onSeekEnded(target, true)
            case .cancelled, .failed:
                onSeekEnded(nil, false)
            default: break
            }
        }

        @objc private func handleAdjust(_ g: UIPanGestureRecognizer) {
            guard let view else { return }
            switch g.state {
            case .began:
                adjustSide = Coordinator.side(g, in: view, landscape: landscape)
                if let s = adjustSide { onAdjustBegan(s) }
            case .changed:
                guard let s = adjustSide else { return }
                let usable = max(200, view.bounds.height * 0.75)
                onAdjustChanged(s, Double(-g.translation(in: view).y / usable))
            case .ended, .cancelled, .failed:
                if adjustSide != nil { onAdjustEnded() }
                adjustSide = nil
            default: break
            }
        }

        static func side(_ g: UIGestureRecognizer, in view: CatcherView, landscape: Bool) -> AdjustSide? {
            PlayerAdjuster.zone(x: g.location(in: view).x, width: view.bounds.width, landscape: landscape, edge: view.edgeBackWidth)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // The adjust pan owns its touch exclusively (no paging/speed at the same time);
            // tap + long-press always coexist with UIScrollView pan + interactive pop.
            if gestureRecognizer === adjustPan || otherGestureRecognizer === adjustPan { return false }
            return true
        }

        /// In the edge strips the feed's paging pan waits for the adjust pan to fail; in the middle the
        /// adjust pan fails on its first move (gestureRecognizerShouldBegin) so paging is not delayed.
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard gestureRecognizer === adjustPan, otherGestureRecognizer !== adjustPan else { return false }
            return otherGestureRecognizer is UIPanGestureRecognizer
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let view else { return true }
            let x = gestureRecognizer.location(in: view).x
            // Left strip reserved for interactive pop — never claim it.
            if gestureRecognizer !== pinch, x < view.edgeBackWidth { return false }
            if gestureRecognizer === adjustPan, let pan = gestureRecognizer as? UIPanGestureRecognizer {
                guard !speedMode, Coordinator.side(pan, in: view, landscape: landscape) != nil else { return false }
                let v = pan.velocity(in: view)
                return abs(v.y) > abs(v.x) * 1.2
            }
            if gestureRecognizer === seekPan, let pan = gestureRecognizer as? UIPanGestureRecognizer {
                guard !speedMode, seekDuration > 0 else { return false }
                let v = pan.velocity(in: view)
                return abs(v.x) > abs(v.y) * 1.2
            }
            return true
        }
    }

    final class CatcherView: UIView {
        var onWindowChanged: ((UIWindow?) -> Void)?
        override func didMoveToWindow() { super.didMoveToWindow(); onWindowChanged?(window) }
        var edgeBackWidth: CGFloat = 36

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            // Pass left-edge touches through so nav interactivePop can begin.
            if point.x < edgeBackWidth { return nil }
            guard self.point(inside: point, with: event) else { return nil }
            return self
        }
    }
}

/// Feed scroll position, shared by reference (see `PlayerScreen.feed`).
@MainActor final class FeedOffset: ObservableObject {
    @Published var y: CGFloat = 0
}

/// Moves its content with the feed: offset of page `index` from rest, capped at one page either way.
private struct FeedDrift<Content: View>: View {
    @ObservedObject var feed: FeedOffset
    let index: Int
    let page: CGFloat
    @ViewBuilder let content: Content
    var body: some View {
        content.offset(y: page > 0 ? -max(-page, min(page, feed.y - CGFloat(index) * page)) : 0)
    }
}

/// Auto-hiding player chrome: fades out, stops taking touches and (unless asked) leaves the
/// accessibility tree, while keeping its layout so the always-on title / progress bar never jump.
private struct ChromeFade: ViewModifier {
    let on: Bool
    var keepAccessible = false
    func body(content: Content) -> some View {
        content.opacity(on ? 1 : 0).allowsHitTesting(on).accessibilityHidden(!on && !keepAccessible)
    }
}


private struct PlayerColorSchemeScope: ViewModifier {
    let forceDark: Bool
    func body(content: Content) -> some View {
        if forceDark { content.stvLocalColorScheme(.dark) } else { content }
    }
}

/// Football-only information panel rendered below the shared video viewport in portrait.
/// It consumes the existing ESPN detail payload and deliberately omits unavailable fields.
private struct FootballLivePlayerInfoView: View {
    private enum Tab: String, CaseIterable {
        case overview = "比赛信息"
        case lineup = "阵容"
        case events = "事件"
        case statistics = "数据"
        case commentary = "文字直播"
    }

    let match: FootballLiveMatch
    let detail: FootballLiveMatchDetail?
    @State private var selectedTab: Tab = .overview
    @ObservedObject private var store = FootballLiveStore.shared
    private var currentMatch: FootballLiveMatch { store.match(id: match.id) ?? match }
    private var currentDetail: FootballLiveMatchDetail? { store.matchDetails[currentMatch.providerEventID] ?? detail }

    private var availableTabs: [Tab] {
        var tabs: [Tab] = [.overview]
        guard let detail = currentDetail else { return tabs }
        if !detail.players.isEmpty || detail.teamStatistics.contains(where: { !($0.formation?.isEmpty ?? true) }) {
            tabs.append(.lineup)
        }
        if detail.events.contains(where: { $0.kind != .other }) { tabs.append(.events) }
        if detail.teamStatistics.contains(where: { !$0.statistics.isEmpty }) { tabs.append(.statistics) }
        if detail.commentary.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            tabs.append(.commentary)
        }
        return tabs
    }

    private var activeTab: Tab {
        availableTabs.contains(selectedTab) ? selectedTab : (availableTabs.first ?? .events)
    }

    private var homeTeamDetail: FootballLiveTeamDetail? {
        currentDetail?.teamStatistics.first { $0.teamID == currentMatch.homeTeam.id }
    }

    private var awayTeamDetail: FootballLiveTeamDetail? {
        currentDetail?.teamStatistics.first { $0.teamID == currentMatch.awayTeam.id }
    }

    private var sortedEvents: [FootballLiveEvent] {
        (currentDetail?.events ?? []).enumerated()
            .filter { $0.element.kind != .other }
            .sorted { lhs, rhs in
                switch (lhs.element.elapsedSeconds, rhs.element.elapsedSeconds) {
                case let (a?, b?) where a != b: return a < b
                case (_?, nil): return true
                case (nil, _?): return false
                default: return lhs.offset < rhs.offset
                }
            }
            .map(\.element)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Tabs stay pinned under the player so the content never loses its structure.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(availableTabs, id: \.self) { tab in
                        Button { selectedTab = tab } label: {
                            Text(tab.rawValue)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(activeTab == tab ? Color.white : Color.primary)
                                .padding(.horizontal, 15)
                                .frame(height: 36)
                                .background(activeTab == tab ? Color.accentColor : Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.vertical, 10)
            .background(Color(uiColor: .systemGroupedBackground))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Group {
                        switch activeTab {
                        case .overview: matchInfoSection
                        case .lineup: lineupSection
                        case .events: eventsSection
                        case .statistics: statisticsSection
                        case .commentary: commentarySection
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .accessibilityIdentifier("player.football.info")
        .modifier(PlayerColorSchemeScope(forceDark: true))
    }

    private var matchInfoSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(currentDetail?.summary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                 ? currentDetail?.summary ?? "比赛信息"
                 : "比赛信息")
                .font(.headline.weight(.bold))
                .frame(maxWidth: .infinity, alignment: .leading)
            infoRow("赛事", value: currentMatch.competition.name, symbol: "trophy")
            if let kickoff = FootballLiveDateFormatter.string(from: currentMatch.kickoffAt, dateStyle: .medium, timeStyle: .short) {
                infoRow("开球时间", value: kickoff, symbol: "calendar")
            }
            let venue = currentDetail?.venueName ?? currentMatch.venueName
            if let venue, !venue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                infoRow("球场", value: venue, symbol: "mappin.and.ellipse")
            }
            if let city = currentMatch.venueCity, !city.isEmpty {
                infoRow("城市", value: city, symbol: "location")
            }
            if let attendance = currentDetail?.attendance {
                infoRow("观众", value: attendance.formatted(), symbol: "person.3")
            }
            if let currentDetail, !currentDetail.officials.isEmpty {
                infoRow("裁判", value: currentDetail.officials.joined(separator: "、"), symbol: "whistle")
            }
            if currentDetail == nil {
                Text("赛事详细数据暂不可用，当前仅显示已确认的比赛信息。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
        }
        .padding(15)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func infoRow(_ title: String, value: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 20)
            Text(title).font(.caption).foregroundStyle(.secondary).frame(width: 58, alignment: .leading)
            Text(value).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
    }

    private var eventsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeading("比赛事件", subtitle: "按比赛时间排列")
            if sortedEvents.isEmpty {
                emptyState("暂无赛事事件")
            } else {
                ForEach(sortedEvents) { event in
                    HStack(spacing: 10) {
                        Text(event.displayClock ?? "—")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .leading)
                        Image(systemName: eventSymbol(event.kind))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(eventColor(event.kind))
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(eventTitle(event))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            if let description = event.description, !description.isEmpty {
                                Text(description).font(.caption).foregroundStyle(.secondary)
                            } else if !event.playerNames.isEmpty {
                                Text(event.playerNames.joined(separator: "、"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        if event.teamID == currentMatch.homeTeam.id {
                            Text(currentMatch.homeTeam.shortName ?? currentMatch.homeTeam.name)
                                .font(.caption2.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                        } else if event.teamID == currentMatch.awayTeam.id {
                            Text(currentMatch.awayTeam.shortName ?? currentMatch.awayTeam.name)
                                .font(.caption2.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .padding(.vertical, 11)
                    if event.id != sortedEvents.last?.id { Divider() }
                }
            }
        }
        .padding(15)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var lineupSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("球队阵容", subtitle: "仅展示 ESPN 返回的球员与阵型")
            let homeStarters = (currentDetail?.players ?? []).filter { $0.teamID == currentMatch.homeTeam.id && $0.isStarter == true }
            let awayStarters = (currentDetail?.players ?? []).filter { $0.teamID == currentMatch.awayTeam.id && $0.isStarter == true }
            if !homeStarters.isEmpty, !awayStarters.isEmpty,
               let homeFormation = homeTeamDetail?.formation, let awayFormation = awayTeamDetail?.formation,
               FootballLiveFormation.lineCounts(homeFormation) != nil, FootballLiveFormation.lineCounts(awayFormation) != nil {
                FootballLiveFormationPitch(homeTeam: currentMatch.homeTeam, awayTeam: currentMatch.awayTeam,
                    homeFormation: homeFormation, awayFormation: awayFormation,
                    homePlayers: homeStarters, awayPlayers: awayStarters).frame(height: 250)
            }
            HStack(alignment: .top, spacing: 10) {
                lineupColumn(currentMatch.homeTeam, teamDetail: homeTeamDetail)
                lineupColumn(currentMatch.awayTeam, teamDetail: awayTeamDetail)
            }
        }
        .padding(15)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func lineupColumn(_ team: FootballLiveTeam, teamDetail: FootballLiveTeamDetail?) -> some View {
        let players = (currentDetail?.players ?? []).filter { $0.teamID == team.id }.sorted {
            if $0.isStarter != $1.isStarter { return $0.isStarter == true }
            return ($0.formationPlace ?? Int.max) < ($1.formationPlace ?? Int.max)
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text(team.shortName ?? team.name)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
            if let formation = teamDetail?.formation, !formation.isEmpty {
                Text(formation).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            if players.isEmpty {
                Text("暂无名单").font(.caption).foregroundStyle(.tertiary)
            } else {
                ForEach(players) { player in
                    HStack(spacing: 5) {
                        Text(player.jersey ?? "–")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 20, alignment: .trailing)
                        Text(player.name)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private var statisticsSection: some View {
        let home = homeTeamDetail?.statistics ?? []
        let away = awayTeamDetail?.statistics ?? []
        var names = home.map(\.name)
        for name in away.map(\.name) where !names.contains(name) { names.append(name) }
        return VStack(alignment: .leading, spacing: 12) {
            sectionHeading("技术统计", subtitle: "主客队数据对比")
            if names.isEmpty {
                emptyState("暂无技术统计")
            } else {
                ForEach(names, id: \.self) { name in
                    let h = home.first { $0.name == name }?.displayValue
                    let a = away.first { $0.name == name }?.displayValue
                    VStack(spacing: 6) {
                        HStack {
                            Text(h ?? "—").font(.caption.weight(.bold).monospacedDigit()).frame(width: 56, alignment: .leading)
                            Spacer()
                            Text(name).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Spacer()
                            Text(a ?? "—").font(.caption.weight(.bold).monospacedDigit()).frame(width: 56, alignment: .trailing)
                        }
                        if let hn = h.flatMap(FootballLiveStatisticValue.number),
                           let an = a.flatMap(FootballLiveStatisticValue.number), hn + an > 0 {
                            GeometryReader { geometry in
                                HStack(spacing: 3) {
                                    Capsule().fill(Color.accentColor).frame(width: max(2, (geometry.size.width - 3) * hn / (hn + an)))
                                    Capsule().fill(Color.red.opacity(0.78)).frame(width: max(2, (geometry.size.width - 3) * an / (hn + an)))
                                }
                            }
                            .frame(height: 5)
                        }
                    }
                }
            }
        }
        .padding(15)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var commentarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("文字直播", subtitle: "赛事接口提供的文字记录")
            let items = (currentDetail?.commentary ?? []).filter {
                !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            if items.isEmpty {
                emptyState("暂无文字直播")
            } else {
                ForEach(items) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Text(item.clock ?? "—")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .leading)
                        Text(item.text).font(.subheadline).foregroundStyle(.primary)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 7)
                }
            }
        }
        .padding(15)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func sectionHeading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.headline.weight(.bold))
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 10)
    }

    private func emptyState(_ message: String) -> some View {
        Text(message)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
    }

    private func eventTitle(_ event: FootballLiveEvent) -> String {
        switch event.kind {
        case .goal: "进球"
        case .yellowCard: "黄牌"
        case .redCard: "红牌"
        case .substitution: "换人"
        case .penalty: "点球"
        case .ownGoal: "乌龙球"
        case .stoppageTime: "补时"
        case .other: "比赛事件"
        }
    }

    private func eventSymbol(_ kind: FootballLiveEventKind) -> String {
        switch kind {
        case .goal, .penalty, .ownGoal: "soccerball"
        case .yellowCard: "rectangle.fill"
        case .redCard: "rectangle.fill"
        case .substitution: "arrow.left.arrow.right"
        case .stoppageTime: "clock"
        case .other: "circle"
        }
    }

    private func eventColor(_ kind: FootballLiveEventKind) -> Color {
        switch kind {
        case .yellowCard: .yellow
        case .redCard: .red
        case .goal, .penalty, .ownGoal: .green
        case .substitution, .stoppageTime, .other: .secondary
        }
    }
}


/// Player-page pitch using the same ESPN formationPlace slots and strict formation validation as match detail.
private struct FootballLiveFormationPitch: View {
    let homeTeam: FootballLiveTeam; let awayTeam: FootballLiveTeam
    let homeFormation: String; let awayFormation: String
    let homePlayers: [FootballLivePlayerDetail]; let awayPlayers: [FootballLivePlayerDetail]
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                RoundedRectangle(cornerRadius: 16).fill(Color(red: 0.10, green: 0.39, blue: 0.25))
                ForEach(0..<8, id: \.self) { stripe in
                    Rectangle().fill(Color.white.opacity(stripe.isMultiple(of: 2) ? 0.035 : 0.012))
                        .frame(width: size.width / 8, height: size.height)
                        .position(x: size.width * (CGFloat(stripe) + 0.5) / 8, y: size.height / 2)
                }
                RoundedRectangle(cornerRadius: 1).stroke(Color.white.opacity(0.48), lineWidth: 1).padding(9)
                Rectangle().fill(Color.white.opacity(0.48)).frame(width: 1)
                Circle().stroke(Color.white.opacity(0.48), lineWidth: 1).frame(width: size.height * 0.28)
                ForEach(Array(markers(homePlayers, formation: homeFormation, isHome: true, size: size).enumerated()), id: \.offset) { item in marker(item.element.player, home: true).position(item.element.point) }
                ForEach(Array(markers(awayPlayers, formation: awayFormation, isHome: false, size: size).enumerated()), id: \.offset) { item in marker(item.element.player, home: false).position(item.element.point) }
                VStack { HStack { teamLabel(homeTeam, formation: homeFormation); Spacer(); teamLabel(awayTeam, formation: awayFormation) }; Spacer() }.padding(10)
            }.clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }
    private func teamLabel(_ team: FootballLiveTeam, formation: String) -> some View {
        Text("\(team.shortName ?? team.name)  \(formation)").font(.system(size: 9, weight: .bold)).foregroundStyle(.white).lineLimit(1).padding(5).background(.black.opacity(0.32), in: Capsule())
    }
    private func marker(_ player: FootballLivePlayerDetail, home: Bool) -> some View {
        // 竖屏球场宽度有限，只显示号码，避免 22 名球员姓名互相重叠；完整名单在下方阵列表格中展示。
        Text(player.jersey ?? "•")
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(home ? Color.blue : Color.red, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 0.8))
    }
    private func markers(_ players: [FootballLivePlayerDetail], formation: String, isHome: Bool, size: CGSize) -> [(player: FootballLivePlayerDetail, point: CGPoint)] {
        guard let counts = FootballLiveFormation.lineCounts(formation) else { return [] }
        let total = counts.count + 1, x0: CGFloat = isHome ? 0.11 : 0.89, x1: CGFloat = isHome ? 0.42 : 0.58
        return (0..<total).flatMap { line in
            let lower = line == 0 ? 1 : 2 + counts.prefix(line - 1).reduce(0, +)
            let upper = line == 0 ? 1 : 1 + counts.prefix(line).reduce(0, +)
            let members = players.filter { guard let place = $0.formationPlace else { return false }; return (lower...upper).contains(place) }.sorted { ($0.formationPlace ?? 99) < ($1.formationPlace ?? 99) }
            return members.enumerated().map { index, player in
                let y = members.count == 1 ? 0.5 : CGFloat(index + 1) / CGFloat(members.count + 1)
                let x = x0 + (x1 - x0) * CGFloat(line) / CGFloat(max(total - 1, 1))
                return (player, CGPoint(x: size.width * x, y: 44 + (size.height - 54) * y))
            }
        }
    }
}
