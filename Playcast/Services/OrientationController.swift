import UIKit

/// Controls supported interface orientations so gameplay locks smoothly into landscape
/// (ideal for Backbone One) while library browsing supports both portrait and landscape.
@MainActor
final class OrientationController {
    static let shared = OrientationController()

    private(set) var allowedOrientations: UIInterfaceOrientationMask = .allButUpsideDown

    private init() {}

    func setLandscapeLocked(_ locked: Bool) {
        let target: UIInterfaceOrientationMask = locked ? .landscape : .allButUpsideDown
        guard allowedOrientations != target else { return }
        allowedOrientations = target
        UIApplication.shared.isIdleTimerDisabled = locked

        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            if locked {
                let prefs = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: .landscape)
                windowScene.requestGeometryUpdate(prefs) { _ in }
            }
        }
    }
}
