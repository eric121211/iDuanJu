import SwiftUI

/// Football-only fullscreen chrome. It reuses the active coordinator and never creates a player engine.
@MainActor
struct FootballLiveFullscreenPlayer: View {
    @ObservedObject var coordinator: PlaybackCoordinator
    let lineName: String
    let onExit: () -> Void

    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PlayerLayerView(coordinator: coordinator, fill: false, engine: coordinator.engineKind)
                .ignoresSafeArea()

            // A SwiftUI hit surface above the UIKit video layer reliably receives taps
            // even when the native render surface itself is non-interactive.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { revealControls() }
                .ignoresSafeArea()

            if controlsVisible || coordinator.paused {
                LinearGradient(
                    colors: [.black.opacity(0.72), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(maxHeight: .infinity)
                .allowsHitTesting(false)
                .ignoresSafeArea()

                LinearGradient(
                    colors: [.clear, .black.opacity(0.72)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(maxHeight: .infinity)
                .allowsHitTesting(false)
                .ignoresSafeArea()

                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        chromeButton("chevron.down", label: "退出全屏", action: onExit)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("足球直播")
                                .font(.system(size: 14, weight: .semibold))
                            Text(lineName.isEmpty ? "直播线路" : lineName)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.72))
                                .lineLimit(1)
                        }
                        Spacer()
                        if coordinator.pipPossible {
                            chromeButton("pip.enter", label: "画中画") {
                                coordinator.togglePiP()
                            }
                        }
                    }
                    Spacer()
                    if coordinator.paused {
                        Button {
                            coordinator.togglePause()
                            revealControls()
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 72, height: 72)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().strokeBorder(.white.opacity(0.35)))
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    } else {
                        Spacer()
                    }
                    HStack(spacing: 14) {
                        chromeButton(
                            coordinator.paused ? "play.fill" : "pause.fill",
                            label: coordinator.paused ? "播放" : "暂停"
                        ) {
                            coordinator.togglePause()
                            revealControls()
                        }
                        chromeButton(
                            coordinator.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            label: coordinator.muted ? "打开声音" : "静音"
                        ) {
                            coordinator.setMuted(!coordinator.muted)
                            revealControls()
                        }
                        Spacer()
                        Text("LIVE")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .tracking(1.1)
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 22)
                .padding(.top, 24)
                .padding(.bottom, 26)
                .transition(.opacity)
            }
        }
        .statusBarHidden(true)
        .onAppear { scheduleHide() }
        .onDisappear { hideTask?.cancel() }
        .onChange(of: coordinator.paused) { paused in
            if paused {
                hideTask?.cancel()
                withAnimation(.easeOut(duration: 0.18)) { controlsVisible = true }
            } else {
                scheduleHide()
            }
        }
    }

    private func revealControls() {
        withAnimation(.easeOut(duration: 0.16)) { controlsVisible = true }
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard !coordinator.paused else { controlsVisible = true; return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, !coordinator.paused else { return }
            withAnimation(.easeIn(duration: 0.2)) { controlsVisible = false }
        }
    }

    private func chromeButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(.black.opacity(0.38), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.24), lineWidth: 0.7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
