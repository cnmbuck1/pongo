import Foundation

/// What a mallet driver can see each tick.
public struct DriverContext {
    public let world: PuckWorld
    public let phase: MatchPhase
    /// Seconds since the current phase began.
    public let phaseTime: Double
    /// The side that receives the puck at a faceoff.
    public let faceoffSide: Side
}

/// Decides where a mallet wants to go. `GameSimulation` moves the mallet
/// toward `target` with the driver's speed and acceleration limits.
public protocol MalletDriver: AnyObject {
    var side: Side { get }
    /// Current top speed (m/s). May change, e.g. during a CPU strike.
    var maxSpeed: Double { get }
    /// Acceleration limit (m/s²).
    var acceleration: Double { get }
    /// Returns the target position for this tick, or nil to stay put.
    func target(context: DriverContext, dt: Double) -> Vec2?
    /// Called at every faceoff and match restart.
    func reset()
}

/// The player's mallet follows the finger. The app converts the touch to a
/// rink position and sets `fingerTarget`; lifting the finger leaves the
/// mallet where it is.
public final class PlayerMalletController: MalletDriver {
    public let side: Side
    public var fingerTarget: Vec2?
    /// The mallet follows the finger closely but with a finite top speed:
    /// a jump in touch position never teleports it through the puck, and a
    /// fast flick still gives a full-power shot (the puck leaves at up to
    /// 1.9× the mallet speed, capped at `PhysicsConfig.maxPuckSpeed`).
    public var maxSpeed: Double = 5.0
    public var acceleration: Double = 160

    public init(side: Side = .near) { self.side = side }

    public func target(context: DriverContext, dt: Double) -> Vec2? { fingerTarget }
    public func reset() {}
}

/// Moves a mallet one step toward a target: "arrive" steering that never
/// overshoots, limited by top speed and acceleration.
func steer(_ m: MalletState, toward target: Vec2, maxSpeed: Double, accel: Double, dt: Double) -> MalletState {
    let to = target - m.position
    let dist = to.length
    // Fastest speed that can still stop at the target.
    let stopSpeed = (2 * accel * dist).squareRoot()
    var desired = dist > 1e-9 ? to.normalized * min(maxSpeed, stopSpeed, dist / dt) : .zero
    // Limit acceleration.
    let dv = desired - m.velocity
    let maxDv = accel * dt
    if dv.length > maxDv { desired = m.velocity + dv.normalized * maxDv }
    var out = m
    out.velocity = desired
    out.position = m.position + desired * dt
    return out
}

/// Bank Shot Challenge defender: stands on the straight line between the
/// puck's starting spot and the goal and only shuffles a little, so straight
/// shots are blocked and a clean bank off either side rail gets past.
public final class BlockerController: MalletDriver {
    public let side: Side = .far
    public var maxSpeed: Double = 0.8
    public var acceleration: Double = 6
    /// Where the defender stands (rink coordinates).
    public static let post = Vec2(0, -0.65)
    /// How far it may shuffle sideways from `post`.
    public var reach = 0.03

    public init() {}

    public func target(context: DriverContext, dt: Double) -> Vec2? {
        let x = clamp(context.world.puck.position.x * 0.5, -reach, reach)
        return Vec2(Self.post.x + x, Self.post.y)
    }
    public func reset() {}
}
