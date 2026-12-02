import XCTest
@testable import STV

@MainActor
final class FootballOrientationControllerTests: XCTestCase {
    func testExplicitExitWaitsForPortraitBeforeAllowingAutomaticFullscreenAgain() {
        let controller = FootballOrientationController()
        defer { OrientationGate.lockPortrait() }

        controller.beginInlinePlayback()
        XCTAssertTrue(controller.shouldEnterFullscreen(isLandscape: true, isFullscreen: false))

        controller.enterFullscreen(explicitLock: true)
        controller.requestExitFullscreen(isLandscape: true)

        // The device may still report landscape while the portrait geometry request is settling.
        XCTAssertFalse(controller.shouldEnterFullscreen(isLandscape: true, isFullscreen: false))

        controller.didReturnToPortrait()
        XCTAssertFalse(controller.shouldEnterFullscreen(isLandscape: false, isFullscreen: false))
    }

    func testDeviceDrivenExitReturnsToInlineAndKeepsSensorRotationAvailable() {
        let controller = FootballOrientationController()
        defer { OrientationGate.lockPortrait() }

        controller.beginInlinePlayback()
        controller.enterFullscreen(explicitLock: false)
        XCTAssertTrue(controller.shouldExitFullscreen(isLandscape: false, isFullscreen: true))

        controller.completeDeviceDrivenExit()
        XCTAssertTrue(controller.shouldEnterFullscreen(isLandscape: true, isFullscreen: false))
    }

    func testExplicitlyLockedFullscreenDoesNotExitWhenDeviceReportsPortrait() {
        let controller = FootballOrientationController()
        defer { OrientationGate.lockPortrait() }

        controller.beginInlinePlayback()
        controller.enterFullscreen(explicitLock: true)

        XCTAssertFalse(controller.shouldExitFullscreen(isLandscape: false, isFullscreen: true))
    }
}
