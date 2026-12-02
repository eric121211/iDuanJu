import SwiftUI

/// Football-only orientation policy. The shared OrientationGate remains the system adapter;
/// this state machine decides when the football feature is allowed to call it.
@MainActor
final class FootballOrientationController {
    private enum State {
        case idle
        case inline
        case fullscreenFollowingDevice
        case fullscreenLocked
        case suspendedForPiP
        case ended
    }

    private var state: State = .idle

    func beginInlinePlayback() {
        guard state != .suspendedForPiP else { return }
        guard state == .idle || state == .ended else { return }
        state = .inline
        OrientationGate.applyVideoOrientation(isPortrait: false)
    }

    func shouldEnterFullscreen(isLandscape: Bool, isFullscreen: Bool) -> Bool {
        guard isLandscape, !isFullscreen else { return false }
        if case .inline = state { return true }
        return false
    }

    func shouldExitFullscreen(isLandscape: Bool, isFullscreen: Bool) -> Bool {
        guard !isLandscape, isFullscreen else { return false }
        if case .fullscreenFollowingDevice = state { return true }
        return false
    }

    func enterFullscreen(explicitLock: Bool) {
        guard case .inline = state else { return }
        if explicitLock {
            state = .fullscreenLocked
            OrientationGate.enterLandscape()
        } else {
            state = .fullscreenFollowingDevice
            OrientationGate.applyVideoOrientation(isPortrait: false)
        }
    }

    func requestExitFullscreen() {
        switch state {
        case .fullscreenFollowingDevice, .fullscreenLocked:
            state = .inline
            OrientationGate.exitLandscape()
        default:
            break
        }
    }

    /// Handles both the explicit close button and the system fullScreenCover dismissal.
    /// The second callback is intentionally a no-op after the first transition.
    func fullscreenDidDismiss() {
        requestExitFullscreen()
    }

    func suspendForPiP() {
        state = .suspendedForPiP
    }

    func endPlayback() {
        guard state != .suspendedForPiP, state != .ended else { return }
        state = .ended
        OrientationGate.lockPortrait()
    }
}
