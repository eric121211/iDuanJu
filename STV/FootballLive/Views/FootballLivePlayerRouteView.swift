import SwiftUI

/// Football-only route wrapper: the video and controls remain the upstream shared player.
/// Match context is layered over portrait playback only; landscape stays immersive.
@MainActor
struct FootballLivePlayerRouteView: View {
    let series: HGSeries
    let startIndex: Int?
    let match: FootballLiveMatch
    let detail: FootballLiveMatchDetail?

    @ObservedObject private var store = FootballLiveStore.shared

    private var currentMatch: FootballLiveMatch {
        store.match(id: match.id) ?? match
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                VerticalPlayerView(series: series, startIndex: startIndex)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if proxy.size.height >= proxy.size.width {
                    scoreHUD
                        .padding(.horizontal, 16)
                        .padding(.top, proxy.safeAreaInsets.top + 62)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.ignoresSafeArea())
        }
        .background(Color.black.ignoresSafeArea())
        .accessibilityIdentifier("football.sharedPlayerRoute")
    }

    private var scoreHUD: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(currentMatch.competition.name)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
                Text(currentMatch.homeTeam.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(currentMatch.awayTeam.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                if let summary = detail?.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                Text(scoreText)
                    .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                HStack(spacing: 5) {
                    if isLive {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                    }
                    Text(statusText)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isLive ? Color.green : Color.white.opacity(0.72))
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(0.2), radius: 12, y: 5)
        .accessibilityIdentifier("football.player.scoreHUD")
    }

    private var scoreText: String {
        guard let home = currentMatch.homeScore, let away = currentMatch.awayScore else {
            return "— : —"
        }
        return "\(home) : \(away)"
    }

    private var isLive: Bool {
        switch currentMatch.state {
        case .live, .extraTime, .penalties, .suspended:
            return true
        default:
            return false
        }
    }

    private var statusText: String {
        if isLive, let clock = currentMatch.displayClock, !clock.isEmpty {
            return clock
        }
        switch currentMatch.state {
        case .scheduled: return "未开始"
        case .halftime: return "中场休息"
        case .finished: return "完场"
        case .postponed: return "延期"
        case .cancelled: return "取消"
        case .suspended: return "比赛中断"
        case .extraTime: return "加时赛"
        case .penalties: return "点球大战"
        case .live: return "进行中"
        case .unknown: return currentMatch.rawStatus ?? "状态未知"
        }
    }
}
