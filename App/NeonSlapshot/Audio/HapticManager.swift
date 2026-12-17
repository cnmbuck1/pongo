import UIKit

/// Subtle haptic when your mallet hits the puck (firmer for a slapshot),
/// and a notification buzz on goals. Rate limited so rallies don't buzz
/// constantly.
final class HapticManager {
    static let shared = HapticManager()

    var enabled = true

    private let light = UIImpactFeedbackGenerator(style: .light)
    private let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private let notify = UINotificationFeedbackGenerator()
    private var lastFire: CFTimeInterval = 0
    private let minInterval: CFTimeInterval = 0.07

    private init() {
        light.prepare(); rigid.prepare(); notify.prepare()
    }

    private func allowed() -> Bool {
        let now = CACurrentMediaTime()
        guard enabled, now - lastFire >= minInterval else { return false }
        lastFire = now
        return true
    }

    /// - Parameter power: 0...1 (puck speed after the hit, as a share of the maximum).
    func malletContact(power: Double) {
        guard allowed() else { return }
        if power > 0.85 {
            rigid.impactOccurred(intensity: 0.8)
        } else {
            light.impactOccurred(intensity: CGFloat(0.3 + power * 0.4))
        }
    }

    /// Ouch: two quick light taps.
    func ouch() {
        guard enabled else { return }
        rigid.impactOccurred(intensity: 0.5)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { self.light.impactOccurred(intensity: 0.4) }
    }

    func goal(scored: Bool) {
        guard enabled else { return }
        notify.notificationOccurred(scored ? .success : .warning)
    }
}
