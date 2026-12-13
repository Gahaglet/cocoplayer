import UIKit

/// The orientations the app allows: any in the library, landscape while a game is open. iOS
/// asks the app delegate every time the device turns, so a game stays landscape even when the
/// phone is held upright (a one-off geometry request alone doesn't hold).
@MainActor
enum OrientationLock {
    private static var requested: UIInterfaceOrientationMask = .all
    private static weak var scene: UIWindowScene?

    static var mask: UIInterfaceOrientationMask { requested }

    static func set(_ mask: UIInterfaceOrientationMask, in scene: UIWindowScene?) {
        requested = mask
        if let scene { Self.scene = scene }
        apply(in: scene ?? Self.scene)
    }

    private static func apply(in scene: UIWindowScene?) {
        for window in scene?.windows ?? [] {
            window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        // UIKit calls the error handler on a background queue (when the request times out while
        // the main thread is busy), so it must not be main-actor isolated, or the isolation check traps.
        scene?.requestGeometryUpdate(.iOS(interfaceOrientations: requested), errorHandler: OrientationLock.ignoreError)
    }

    nonisolated private static func ignoreError(_ error: any Error) {}
}

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.mask
    }
}
