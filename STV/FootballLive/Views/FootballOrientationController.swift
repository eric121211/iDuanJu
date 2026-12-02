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
        case returningToPortrait
        case ended
    }

    private var state: State = .idle

    var isFullscreenLocked: Bool {
        if case .fullscreenLocked = state { return true }
        return false
    }

    func beginInlinePlayback() {
        switch state {
        case .idle, .ended:
            break
        default:
            return
        }
        state = .inline
        OrientationGate.allowDeviceRotation()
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
            OrientationGate.allowDeviceRotation()
        }
    }

    /// An explicit exit is a user choice: hold portrait until they enter fullscreen again.
    /// This prevents the still-landscape device state from immediately reopening the cover.
    func requestExitFullscreen(isLandscape: Bool) {
        switch state {
        case .fullscreenFollowingDevice, .fullscreenLocked:
            state = isLandscape ? .returningToPortrait : .inline
            OrientationGate.lockPortrait()
        default:
            break
        }
    }

    func didReturnToPortrait() {
        if case .returningToPortrait = state {
            state = .inline
        }
    }

    /// Device-driven exit already observes portrait; keep the inline player following the sensor.
    func completeDeviceDrivenExit() {
        if case .fullscreenFollowingDevice = state {
            state = .inline
        }
    }

    /// Handles both the explicit close button and system fullScreenCover dismissal.
    func fullscreenDidDismiss(isLandscape: Bool) {
        requestExitFullscreen(isLandscape: isLandscape)
    }

    func endPlayback() {
        if case .ended = state { return }
        state = .ended
        OrientationGate.lockPortrait()
    }
}
