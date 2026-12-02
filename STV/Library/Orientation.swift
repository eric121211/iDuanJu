import SwiftUI
import UIKit

/// Root-level status bar visibility gate so `.statusBarHidden` works reliably in portrait even inside
/// nested `GeometryReader` -> `TabView` -> `NavigationStack` hierarchies on iOS 17+.
@MainActor
final class StatusBarGate: ObservableObject {
    static let shared = StatusBarGate()
    @Published private(set) var hidden = false

    func setHidden(_ value: Bool, animated: Bool = true) {
        guard hidden != value else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.2)) { hidden = value }
        } else {
            hidden = value
        }
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for win in scene.windows {
                win.rootViewController?.setNeedsStatusBarAppearanceUpdate()
            }
        }
    }
}

/// Portrait by default on iPhone; unlock all orientations on iPad and while the player is on screen.
/// 短剧/tvbox 播放器壳与足球内嵌流程都会在进入播放器时解锁传感器旋转，离场（onDisappear）恢复竖屏。
final class OrientationGate: NSObject, UIApplicationDelegate {
    private static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    static var mask: UIInterfaceOrientationMask = UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait
    private static var rotationGeneration = 0
    @MainActor private static var fullscreenSnapshot: (mask: UIInterfaceOrientationMask, orientation: UIInterfaceOrientation)?

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.isPad ? .all : Self.mask
    }

    @MainActor private static var foregroundScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
            ?? scenes.first
    }

    /// Wait until UIKit has observed the updated app-delegate orientation mask before requesting geometry.
    @MainActor private static func request(
        _ orientation: UIInterfaceOrientationMask,
        in scene: UIWindowScene,
        generation: Int
    ) {
        Task { @MainActor in
            await Task.yield()
            guard generation == rotationGeneration else { return }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { error in
                NSLog("[OrientationGate] geometry update to %@ failed: %@",
                      String(describing: orientation), error.localizedDescription)
            }
        }
    }

    /// Release the sensor-rotation lock while a player screen is visible（dev1.6.45 的 unlock 语义，
    /// 短剧/tvbox 播放器壳经 unlock() 调用，足球内嵌流程直接调用）。
    @MainActor static func allowDeviceRotation() {
        guard fullscreenSnapshot == nil else { return }
        rotationGeneration += 1
        mask = isPad ? .all : .allButUpsideDown
        refresh()
    }

    /// Compatibility alias for callers that explicitly want to release the orientation lock.
    @MainActor static func unlock() {
        allowDeviceRotation()
    }

    /// Enter landscape and remember the exact orientation policy that was active before fullscreen.
    @MainActor static func enterLandscape() {
        rotationGeneration += 1
        let generation = rotationGeneration
        if fullscreenSnapshot == nil {
            fullscreenSnapshot = (mask, foregroundScene?.interfaceOrientation ?? .portrait)
        }
        mask = isPad ? .all : .landscape
        refresh()
        if let scene = foregroundScene {
            request(.landscapeRight, in: scene, generation: generation)
        } else {
            NSLog("[OrientationGate] no foreground UIWindowScene for landscape request")
        }
    }

    /// Return to portrait first, then restore the pre-fullscreen mask. A portrait-locked player
    /// therefore stays portrait; a football inline player may resume following device rotation.
    @MainActor static func exitLandscape() {
        rotationGeneration += 1
        let generation = rotationGeneration
        let restoreMask = fullscreenSnapshot?.mask ?? .portrait
        fullscreenSnapshot = nil
        guard !isPad else {
            mask = .all
            refresh()
            return
        }
        mask = .portrait
        refresh()
        if let scene = foregroundScene {
            request(.portrait, in: scene, generation: generation)
        } else {
            NSLog("[OrientationGate] no foreground UIWindowScene for portrait request")
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard generation == rotationGeneration else { return }
            mask = restoreMask
            refresh()
        }
    }

    @MainActor static func lockPortrait() {
        rotationGeneration += 1
        let generation = rotationGeneration
        fullscreenSnapshot = nil
        if isPad {
            mask = .all
            refresh()
            return
        }
        mask = .portrait
        refresh()
        if let scene = foregroundScene {
            request(.portrait, in: scene, generation: generation)
        }
    }

    @MainActor private static func refresh() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for win in scene.windows {
                win.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
    }
}
