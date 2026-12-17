#if DEBUG
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Screenshot mode only (test builds, `-screenshotMode`): a soft dot where the screen is touched, so a recorded
/// demo shows the taps and swipes. It only watches touches; it never takes one away from the app.
/// Not compiled into Release builds.
final class TouchDots: UIGestureRecognizer {
    private var dots: [ObjectIdentifier: UIView] = [:]

    /// Call once at launch. Adds the watcher to every window, now and as new ones appear.
    static func install() {
        NotificationCenter.default.addObserver(forName: UIWindow.didBecomeVisibleNotification, object: nil,
                                               queue: .main) { note in
            if let window = note.object as? UIWindow { attach(to: window) }
        }
        for scene in UIApplication.shared.connectedScenes {
            (scene as? UIWindowScene)?.windows.forEach { attach(to: $0) }
        }
    }

    private static func attach(to window: UIWindow) {
        if (window.gestureRecognizers ?? []).contains(where: { $0 is TouchDots }) { return }
        let watcher = TouchDots(target: nil, action: nil)
        watcher.cancelsTouchesInView = false
        watcher.delaysTouchesBegan = false
        watcher.delaysTouchesEnded = false
        window.addGestureRecognizer(watcher)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let host = view else { return }
        for touch in touches {
            let dot = UIView(frame: CGRect(x: 0, y: 0, width: 56, height: 56))
            dot.isUserInteractionEnabled = false
            dot.layer.cornerRadius = 28
            dot.backgroundColor = UIColor(red: 0.02, green: 0.47, blue: 0.34, alpha: 0.35)
            dot.layer.borderColor = UIColor.white.withAlphaComponent(0.9).cgColor
            dot.layer.borderWidth = 2.5
            dot.center = touch.location(in: host)
            dot.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
            host.addSubview(dot)
            dots[ObjectIdentifier(touch)] = dot
            UIView.animate(withDuration: 0.12) { dot.transform = .identity }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let host = view else { return }
        for touch in touches { dots[ObjectIdentifier(touch)]?.center = touch.location(in: host) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        fade(touches)
        if dots.isEmpty { state = .failed }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        fade(touches)
        if dots.isEmpty { state = .failed }
    }

    override func reset() {
        for dot in dots.values { dot.removeFromSuperview() }
        dots.removeAll()
    }

    // Never stands in the way of the app's own gestures.
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    private func fade(_ touches: Set<UITouch>) {
        for touch in touches {
            guard let dot = dots.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            UIView.animate(withDuration: 0.35, animations: {
                dot.alpha = 0
                dot.transform = CGAffineTransform(scaleX: 1.5, y: 1.5)
            }, completion: { _ in dot.removeFromSuperview() })
        }
    }
}
#endif
