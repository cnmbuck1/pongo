import Foundation

public enum AIDifficulty: String, Codable, CaseIterable {
    case beginner, intermediate, advanced

    public var displayName: String {
        switch self {
        case .beginner: return "Beginner"
        case .intermediate: return "Intermediate"
        case .advanced: return "Advanced"
        }
    }
}

/// How a CPU opponent plays. Difficulty changes behaviour (how quickly it
/// reacts, how well it reads the puck, whether it banks shots), not only
/// speed.
public struct AIProfile: Codable, Equatable {
    /// Normal top speed (m/s).
    public var maxSpeed: Double
    public var acceleration: Double
    /// Top speed while striking.
    public var strikeSpeed: Double
    /// Seconds between re-reading the puck (reaction time).
    public var thinkInterval: Double
    /// Standard deviation of where it thinks the puck will arrive (m).
    public var readError: Double
    /// Standard deviation of where it aims in your goal (m).
    public var aimError: Double
    /// Chance of aiming a shot off a side rail.
    public var bankChance: Double
    /// How far in front of its goal it defends (m from the end rail).
    public var defenseDepth: Double
    /// Chance per decision of hesitating instead of attacking a loose puck.
    public var hesitation: Double
    /// Only blocks and clears gently (Practice mode).
    public var defendOnly = false

    public static let beginner = AIProfile(
        maxSpeed: 1.25, acceleration: 7, strikeSpeed: 1.7, thinkInterval: 0.30,
        readError: 0.11, aimError: 0.22, bankChance: 0, defenseDepth: 0.20, hesitation: 0.35)
    public static let intermediate = AIProfile(
        maxSpeed: 2.0, acceleration: 13, strikeSpeed: 2.7, thinkInterval: 0.17,
        readError: 0.055, aimError: 0.12, bankChance: 0.15, defenseDepth: 0.22, hesitation: 0.12)
    public static let advanced = AIProfile(
        maxSpeed: 3.0, acceleration: 24, strikeSpeed: 3.9, thinkInterval: 0.08,
        readError: 0.02, aimError: 0.05, bankChance: 0.35, defenseDepth: 0.24, hesitation: 0.0)
    public static var practice: AIProfile {
        var p = beginner
        p.defendOnly = true
        p.maxSpeed = 1.4
        p.strikeSpeed = 1.2
        p.hesitation = 0
        return p
    }

    public static func profile(for d: AIDifficulty) -> AIProfile {
        switch d {
        case .beginner: return .beginner
        case .intermediate: return .intermediate
        case .advanced: return .advanced
        }
    }
}

/// CPU opponent. Three behaviours: defend (get between the puck and the
/// goal), attack (line up behind a loose puck and strike it at the other
/// goal) and recover (drift home, shadowing the puck).
public final class AIMalletController: MalletDriver {
    public enum Mode: String { case recover, defend, lineUp, strike }

    public let side: Side
    public let profile: AIProfile
    public private(set) var mode: Mode = .recover
    private var rng: RandomSource
    private var thinkTimer = 0.0
    private var goal: Vec2 = .zero
    private var aimPoint: Vec2 = .zero
    private var attackTime = 0.0
    private var strikeTime = 0.0

    public var maxSpeed: Double { mode == .strike ? profile.strikeSpeed : profile.maxSpeed }
    public var acceleration: Double { mode == .strike ? profile.acceleration * 1.6 : profile.acceleration }

    public init(side: Side = .far, profile: AIProfile, seed: UInt64) {
        self.side = side
        self.profile = profile
        self.rng = RandomSource(seed: seed)
    }

    public func reset() {
        mode = .recover
        thinkTimer = 0
        attackTime = 0
        strikeTime = 0
    }

    public func target(context: DriverContext, dt: Double) -> Vec2? {
        let w = context.world
        let cfg = w.config, rink = cfg.rink
        let me = w.mallet(side).position
        let puck = w.puck.position, v = w.puck.velocity
        let s = side.sign
        // Positions in "my frame": depth > 0 means toward my own goal.
        let homeY = s * (rink.halfLength - profile.defenseDepth)

        currentPuck = w.puck
        guard w.puckActive else { return Vec2(0, homeY) }

        // Hold still for a moment at a faceoff, so the player can see the
        // puck placed.
        if context.phase == .faceoff, context.phaseTime < 0.6 {
            return Vec2(0, homeY)
        }

        thinkTimer -= dt
        if mode == .lineUp || mode == .strike { attackTime += dt }
        if mode == .strike { strikeTime += dt }

        let onMySide = puck.y * s > 0
        let towardMe = v.y * s          // > 0: puck moving toward my goal
        let speed = v.length

        // Strike finished: the puck has left, or the swing ran too long.
        if mode == .strike && (towardMe < -0.6 || strikeTime > 0.45 || !onMySide) {
            mode = .recover
            thinkTimer = 0.05
        }
        // Give up a line-up that is going nowhere.
        if mode == .lineUp && (attackTime > 2.2 || !onMySide) {
            mode = .recover
            thinkTimer = 0
        }

        if thinkTimer <= 0 && mode != .strike {
            thinkTimer = profile.thinkInterval * rng.uniform(0.8, 1.25)
            decide(onMySide: onMySide, towardMe: towardMe, speed: speed, puck: puck, cfg: cfg)
        }

        switch mode {
        case .recover:
            // Shadow the puck across the goal mouth.
            let x = clamp(puck.x * 0.45, -rink.goalHalfWidth, rink.goalHalfWidth)
            return Vec2(x, homeY)
        case .defend:
            return goal
        case .lineUp, .strike:
            return attackTarget(me: me, puck: puck, cfg: cfg)
        }
    }

    private func decide(onMySide: Bool, towardMe: Double, speed: Double, puck: Vec2, cfg: PhysicsConfig) {
        let rink = cfg.rink
        let s = side.sign
        if towardMe > 0.35 {
            // Incoming: block the line to the goal, then counter if it slows.
            let defenseY = s * (rink.halfLength - profile.defenseDepth)
            var x = predictCrossing(y: defenseY, cfg: cfg) ?? puck.x
            x += rng.gaussian(sd: profile.readError)
            // Stay between the puck path and the goal mouth.
            x = clamp(x, -rink.goalHalfWidth - 0.08, rink.goalHalfWidth + 0.08)
            goal = Vec2(x, defenseY)
            mode = .defend
            if onMySide && speed < 0.9 && !rng.chance(profile.hesitation) { startAttack(puck: puck, cfg: cfg) }
            return
        }
        if onMySide && (speed < 1.4 || towardMe <= 0.35) {
            if mode == .lineUp { return }
            if rng.chance(profile.hesitation) { mode = .recover; return }
            startAttack(puck: puck, cfg: cfg)
            return
        }
        mode = .recover
    }

    private func startAttack(puck: Vec2, cfg: PhysicsConfig) {
        let rink = cfg.rink
        let target = side.opponent
        let goalY = target.sign * rink.halfLength
        if profile.defendOnly {
            // Practice: clear it back off a side rail into your half, never
            // straight at your goal.
            let wall = (rng.chance(0.5) ? 1.0 : -1.0) * rink.halfWidth
            aimPoint = Vec2(wall, target.sign * rink.halfLength * 0.25)
        } else {
            var gx = rng.gaussian(sd: profile.aimError)
            gx = clamp(gx, -rink.goalHalfWidth * 1.6, rink.goalHalfWidth * 1.6)
            if rng.chance(profile.bankChance) {
                // Mirror the goal across a side rail for a bank shot.
                let wall = (puck.x >= 0 ? 1.0 : -1.0) * (rink.halfWidth - cfg.puckRadius)
                gx = 2 * wall - gx
            }
            aimPoint = Vec2(gx, goalY)
        }
        mode = .lineUp
        attackTime = 0
        strikeTime = 0
    }

    private func attackTarget(me: Vec2, puck: Vec2, cfg: PhysicsConfig) -> Vec2 {
        let reach = cfg.malletRadius + cfg.puckRadius
        let dir = (aimPoint - puck).normalized
        let behind = puck - dir * (reach + 0.035)
        if mode == .strike {
            return puck + dir * 0.3
        }
        let rel = me - puck
        let along = rel.dot(dir)           // < 0: I'm behind the puck
        let lateral = rel.dot(dir.perpendicular)
        if along < -reach * 0.6 && abs(lateral) < cfg.malletRadius * 0.7 && me.distance(to: behind) < 0.07 {
            mode = .strike
            strikeTime = 0
            return puck + dir * 0.3
        }
        if along > -reach * 0.3 {
            // In front of the puck: go around it, not through it.
            let sideSign: Double = lateral >= 0 ? 1 : -1
            return behind + dir.perpendicular * (sideSign * (reach + 0.04))
        }
        return behind
    }

    /// Where the puck will cross the line `y`, following rail bounces
    /// (straight lines, no drag). Nil if it is not heading there.
    func predictCrossing(y: Double, cfg: PhysicsConfig) -> Double? {
        return Self.predictCrossing(from: currentPuck, y: y, cfg: cfg)
    }

    private var currentPuck = PuckState()

    static func predictCrossing(from puck: PuckState, y: Double, cfg: PhysicsConfig) -> Double? {
        var p = puck.position, v = puck.velocity
        guard abs(v.y) > 1e-4, (y - p.y) * v.y > 0 else { return nil }
        let xl = cfg.rink.halfWidth - cfg.puckRadius
        var t = (y - p.y) / v.y
        // Walk side-rail bounces.
        for _ in 0..<6 {
            guard abs(v.x) > 1e-6 else { return p.x }
            let wallX = v.x > 0 ? xl : -xl
            let tw = (wallX - p.x) / v.x
            if tw >= t { return p.x + v.x * t }
            p = p + v * tw
            t -= tw
            v.x = -v.x
        }
        return clamp(p.x, -xl, xl)
    }
}
