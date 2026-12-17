import Foundation

public enum AIDifficulty: String, Codable, CaseIterable {
    case easy, normal, hard

    public var displayName: String {
        switch self {
        case .easy: return "Easy"
        case .normal: return "Normal"
        case .hard: return "Hard"
        }
    }
}

/// How far ahead the CPU reads an incoming puck.
public enum Anticipation: String, Codable {
    /// Follows where the puck is now (no prediction). Angled shots and
    /// banks arrive somewhere else.
    case none
    /// Predicts a straight path, ignoring rail bounces. Banks fool it until
    /// the puck has come off the rail.
    case straight
    /// Predicts rail bounces too, on a share of its reads (`bankRead`).
    case banks
}

/// How a CPU opponent plays. Every level uses the same physics, mallet and
/// goal; difficulty changes only how the CPU reads and reacts.
public struct AIProfile: Codable, Equatable {
    /// Top speed (m/s) when moving to defend or set up.
    public var maxSpeed: Double
    public var acceleration: Double
    /// Top speed while striking.
    public var strikeSpeed: Double
    /// Seconds between reads of the puck (its reaction delay).
    public var reactionTime: Double
    /// After the CPU hits the puck, how long before it starts recovering.
    public var recoveryDelay: Double
    public var anticipation: Anticipation
    /// Chance that a read predicts the rail bounce (`.banks` only).
    public var bankRead: Double
    /// Standard deviation of where it thinks the puck will arrive (m).
    public var readError: Double
    /// How far across it follows the puck (1 = all the way; less leaves
    /// the far post open).
    public var coverage: Double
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

    public static let easy = AIProfile(
        maxSpeed: 0.85, acceleration: 5, strikeSpeed: 1.5, reactionTime: 0.38, recoveryDelay: 0.55,
        anticipation: .none, bankRead: 0, readError: 0.09, coverage: 0.7,
        aimError: 0.24, bankChance: 0, defenseDepth: 0.16, hesitation: 0.45)
    public static let normal = AIProfile(
        maxSpeed: 1.5, acceleration: 10, strikeSpeed: 2.5, reactionTime: 0.2, recoveryDelay: 0.25,
        anticipation: .straight, bankRead: 0, readError: 0.05, coverage: 0.85,
        aimError: 0.13, bankChance: 0.12, defenseDepth: 0.2, hesitation: 0.15)
    public static let hard = AIProfile(
        maxSpeed: 2.3, acceleration: 18, strikeSpeed: 3.6, reactionTime: 0.11, recoveryDelay: 0.08,
        anticipation: .banks, bankRead: 0.6, readError: 0.03, coverage: 1.0,
        aimError: 0.07, bankChance: 0.3, defenseDepth: 0.22, hesitation: 0.03)
    public static var practice: AIProfile {
        var p = easy
        p.defendOnly = true
        p.maxSpeed = 1.1
        p.strikeSpeed = 1.2
        p.hesitation = 0
        return p
    }

    public static func profile(for d: AIDifficulty) -> AIProfile {
        switch d {
        case .easy: return .easy
        case .normal: return .normal
        case .hard: return .hard
        }
    }
}

/// CPU opponent. Behaviours: defend (get where it expects the puck),
/// attack (line up behind a loose puck and strike it at the other goal),
/// follow through after a hit, and recover (drift home, shadowing the puck).
public final class AIMalletController: MalletDriver {
    public enum Mode: String { case recover, defend, lineUp, strike, followThrough }

    public let side: Side
    public let profile: AIProfile
    public private(set) var mode: Mode = .recover
    private var rng: RandomSource
    private var thinkTimer = 0.0
    private var goal: Vec2 = .zero
    private var aimPoint: Vec2 = .zero
    private var attackTime = 0.0
    private var strikeTime = 0.0
    private var holdUntil = 0.0
    private var clock = 0.0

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
        holdUntil = 0
    }

    /// Called by the simulation when this mallet hits the puck.
    public func didHit() {
        guard mode != .followThrough else { return }
        mode = .followThrough
        holdUntil = clock + profile.recoveryDelay
    }

    public func target(context: DriverContext, dt: Double) -> Vec2? {
        clock += dt
        let w = context.world
        let cfg = w.config, rink = cfg.rink
        let m = w.mallet(side)
        let me = m.position
        let puck = w.puck.position, v = w.puck.velocity
        let s = side.sign
        let homeY = s * (rink.halfLength - profile.defenseDepth)

        guard w.puckActive else { return Vec2(0, homeY) }
        // Hold still for a moment at a faceoff, so the player can see the
        // puck placed.
        if context.phase == .faceoff, context.phaseTime < 0.6 { return Vec2(0, homeY) }

        // After a hit, carry on through the stroke for the recovery delay.
        if mode == .followThrough {
            if clock < holdUntil { return me + m.velocity * 0.05 }
            mode = .recover
            thinkTimer = 0
        }

        thinkTimer -= dt
        if mode == .lineUp || mode == .strike { attackTime += dt }
        if mode == .strike { strikeTime += dt }

        let onMySide = puck.y * s > 0
        let towardMe = v.y * s          // > 0: puck moving toward my goal
        let speed = v.length

        if mode == .strike && (towardMe < -0.6 || strikeTime > 0.45 || !onMySide) {
            mode = .recover
            thinkTimer = 0.05
        }
        if mode == .lineUp && (attackTime > 2.2 || !onMySide) {
            mode = .recover
            thinkTimer = 0
        }

        if thinkTimer <= 0 && mode != .strike {
            thinkTimer = profile.reactionTime * rng.uniform(0.8, 1.25)
            decide(onMySide: onMySide, towardMe: towardMe, speed: speed, puck: w.puck, cfg: cfg)
        }

        switch mode {
        case .recover, .followThrough:
            // Shadow the puck across the goal mouth.
            let x = clamp(puck.x * 0.45 * profile.coverage, -rink.goalHalfWidth, rink.goalHalfWidth)
            return Vec2(x, homeY)
        case .defend:
            return goal
        case .lineUp, .strike:
            return attackTarget(me: me, puck: puck, cfg: cfg)
        }
    }

    /// Where this CPU thinks the puck will cross its defence line.
    func read(_ puck: PuckState, lineY: Double, cfg: PhysicsConfig) -> Double {
        let xl = cfg.rink.halfWidth - cfg.puckRadius
        func straightLine() -> Double {
            guard abs(puck.velocity.y) > 1e-4 else { return puck.position.x }
            let t = (lineY - puck.position.y) / puck.velocity.y
            guard t > 0 else { return puck.position.x }
            return clamp(puck.position.x + puck.velocity.x * t, -xl, xl)
        }
        switch profile.anticipation {
        case .none:
            return puck.position.x
        case .straight:
            return straightLine()
        case .banks:
            if rng.chance(profile.bankRead), let x = Self.predictCrossing(from: puck, y: lineY, cfg: cfg) { return x }
            return straightLine()
        }
    }

    private func decide(onMySide: Bool, towardMe: Double, speed: Double, puck p: PuckState, cfg: PhysicsConfig) {
        let rink = cfg.rink
        let s = side.sign
        let puck = p.position
        if towardMe > 0.35 {
            // Incoming: block where it expects the puck, then counter if it slows.
            let defenseY = s * (rink.halfLength - profile.defenseDepth)
            var x = read(p, lineY: defenseY, cfg: cfg) * profile.coverage
            x += rng.gaussian(sd: profile.readError)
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
    public static func predictCrossing(from puck: PuckState, y: Double, cfg: PhysicsConfig) -> Double? {
        var p = puck.position, v = puck.velocity
        guard abs(v.y) > 1e-4, (y - p.y) * v.y > 0 else { return nil }
        let xl = cfg.rink.halfWidth - cfg.puckRadius
        var t = (y - p.y) / v.y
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
