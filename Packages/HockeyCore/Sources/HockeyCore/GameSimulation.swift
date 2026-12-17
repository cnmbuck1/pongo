import Foundation

public enum GameMode: String, Codable {
    /// First to `goalsToWin` against the CPU.
    case match
    /// Endless: a CPU goalie that only blocks and clears. No score limit.
    case practice
    /// Bank Shot Challenge: one fixed setup, a defender on the straight line,
    /// score off either side rail within `BankChallenge.shots` shots.
    case bankChallenge
}

/// "Ouch!": a fast puck smacks into a mallet that wasn't striking it, and that
/// mallet is slowed briefly. All values are tunable for playtesting.
public struct OuchConfig {
    public var enabled = true
    /// Fraction of top speed lost while the penalty lasts (steering and acceleration are unchanged).
    public var slowdown = 0.2
    /// Seconds the penalty lasts.
    public var duration = 0.5
    /// Minimum closing speed of the puck into the mallet (m/s).
    public var minImpact = 3.0
    /// The mallet's own speed toward the puck must be below this (m/s); a real strike is never an Ouch.
    public var maxPush = 0.6
    public init() {}
}

/// Bank Shot Challenge layout.
public enum BankChallenge {
    public static let shots = 3
    /// Where the puck sits at the start of every shot.
    public static let puckStart = Vec2(0, 0.35)
    /// Seconds a shot may run before it counts as a miss.
    public static let shotTimeout = 5.0
}

public enum MatchPhase: String, Codable {
    /// Puck placed on the receiving side; play starts as soon as it moves.
    case faceoff
    case playing
    /// Short pause after a goal while the puck is off the table.
    case goalScored
    case matchEnded
}

public struct GameSetup {
    public var mode: GameMode = .match
    public var difficulty: AIDifficulty = .easy
    public var goalsToWin = 7
    public var seed: UInt64 = 1
    public var physics = PhysicsConfig()
    public var ouch = OuchConfig()
    public init() {}
}

public enum GameEvent: Equatable {
    /// `speed` is the puck speed after the hit (m/s).
    case malletHit(side: Side, speed: Double, point: Vec2)
    case wallHit(impact: Double, point: Vec2)
    case goal(scorer: Side)
    case faceoff(receiver: Side)
    case phaseChanged(MatchPhase)
    case matchWon(by: Side)
    /// A fast puck hit `side`'s mallet: it is slowed for `OuchConfig.duration`.
    case ouch(side: Side, point: Vec2)
    /// The Ouch penalty on `side` is over (timed out, or cleared by a goal or faceoff).
    case ouchEnded(side: Side)
    /// The goal about to be scored is a bank: the puck hit a side rail
    /// (at `railPoint`) after the scorer's last strike, with no mallet touch since.
    case bankGoal(scorer: Side, railPoint: Vec2)
    /// Bank Shot Challenge: the setup is in place for shot `number` (1-based).
    case challengeShot(number: Int)
    /// Bank Shot Challenge: the shot missed. `direct` = it went in without a side rail.
    case challengeMiss(direct: Bool)
    /// Bank Shot Challenge over: cleared on shot `shot`, or all shots used.
    case challengeEnded(cleared: Bool, shot: Int)
}

/// Numbers for the results screen (player = near side).
public struct MatchStats: Codable, Equatable {
    public var shots = 0
    public var shotsOnGoal = 0
    public var saves = 0
    public var hits = 0
    public var fastestShot = 0.0
    public var longestRally = 0
    public var currentRally = 0
    public init() {}
}

/// The whole game: puck physics, mallets, rules and the CPU, stepped at a
/// fixed rate. Deterministic for a given seed and input.
public final class GameSimulation {
    public let setup: GameSetup
    public private(set) var world: PuckWorld
    public let nearDriver: MalletDriver
    public let farDriver: MalletDriver
    public private(set) var score = [0, 0]
    public private(set) var phase: MatchPhase = .faceoff
    public private(set) var phaseTime = 0.0
    public private(set) var faceoffSide: Side = .near
    public private(set) var winner: Side?
    public private(set) var stats = MatchStats()
    public private(set) var time = 0.0
    /// Total player goals and shots in Practice.
    public var practiceGoals: Int { score[Side.near.rawValue] }
    /// Seconds of Ouch penalty left for each side (index = Side.rawValue).
    public private(set) var penalty = [0.0, 0.0]
    /// Bank Shot Challenge: current shot (1-based) and whether it has been cleared.
    public private(set) var challengeShot = 0
    public private(set) var challengeCleared = false

    // Bank tracking: who struck the puck last, and the first side-rail contact since.
    public private(set) var lastStriker: Side?
    public private(set) var railSinceStrike: Vec2?
    private var challengeMissed = false
    private var settleTime = 0.0

    private var clock: FixedStepClock
    private var events: [GameEvent] = []
    private var slowTime = 0.0
    private let goalPause = 1.4

    public var player: PlayerMalletController? { nearDriver as? PlayerMalletController }

    public init(setup: GameSetup, near: MalletDriver? = nil, far: MalletDriver? = nil) {
        self.setup = setup
        world = PuckWorld(config: setup.physics)
        clock = FixedStepClock(step: setup.physics.step)
        nearDriver = near ?? PlayerMalletController(side: .near)
        switch setup.mode {
        case .bankChallenge:
            farDriver = far ?? BlockerController()
        case .practice:
            farDriver = far ?? AIMalletController(side: .far, profile: .practice, seed: setup.seed)
        case .match:
            farDriver = far ?? AIMalletController(side: .far, profile: .profile(for: setup.difficulty), seed: setup.seed)
        }
        if setup.mode == .bankChallenge { startChallengeShot(1, emit: false) } else { startFaceoff(receiver: .near, emit: false) }
    }

    /// True for a contact on the straight part of a side rail (not a corner, post or end wall).
    public static func isSideRail(_ point: Vec2, rink: RinkGeometry) -> Bool {
        abs(abs(point.x) - rink.halfWidth) < 1e-9 && abs(point.y) <= rink.halfLength - rink.cornerRadius + 1e-9
    }

    public func score(_ side: Side) -> Int { score[side.rawValue] }

    public func drainEvents() -> [GameEvent] {
        defer { events.removeAll() }
        return events
    }

    /// Advances by real elapsed time (any frame rate).
    public func advance(by elapsed: Double) {
        let n = clock.advance(by: elapsed)
        for _ in 0..<n { step() }
    }

    public func restartMatch() {
        score = [0, 0]
        winner = nil
        lastScorer = nil
        stats = MatchStats()
        world = PuckWorld(config: setup.physics)
        nearDriver.reset()
        farDriver.reset()
        clearPenalties()
        if setup.mode == .bankChallenge {
            challengeCleared = false
            startChallengeShot(1, emit: true)
        } else {
            startFaceoff(receiver: .near, emit: true)
        }
    }

    /// Tests only: put the puck or a mallet somewhere.
    func placePuck(_ puck: PuckState) { world.puck = puck }
    func placeMallet(_ side: Side, at p: Vec2) {
        world.mallets[side.rawValue].position = p
        world.mallets[side.rawValue].velocity = .zero
    }

    // MARK: Step

    public func step() {
        let dt = setup.physics.step
        time += dt
        phaseTime += dt
        for side in Side.allCases where penalty[side.rawValue] > 0 {
            penalty[side.rawValue] -= dt
            if penalty[side.rawValue] <= 0 {
                penalty[side.rawValue] = 0
                events.append(.ouchEnded(side: side))
            }
        }

        // Mallets.
        let ctx = DriverContext(world: world, phase: phase, phaseTime: phaseTime, faceoffSide: faceoffSide)
        for driver in [nearDriver, farDriver] {
            let side = driver.side
            var m = world.mallets[side.rawValue]
            if phase == .matchEnded {
                m.velocity = .zero
            } else if let t = driver.target(context: ctx, dt: dt) {
                let goal = world.constrainMallet(t, side: side)
                let before = m.position
                // Ouch: a lower top speed for a moment; acceleration (steering) is unchanged.
                let top = driver.maxSpeed * (penalty[side.rawValue] > 0 ? 1 - setup.ouch.slowdown : 1)
                m = steer(m, toward: goal, maxSpeed: top, accel: driver.acceleration, dt: dt)
                m.position = world.constrainMallet(m.position, side: side)
                m.velocity = (m.position - before) / dt
            } else {
                m.velocity = .zero
            }
            world.mallets[side.rawValue] = m
        }

        switch phase {
        case .goalScored:
            if phaseTime >= goalPause { afterGoal() }
            return
        case .matchEnded:
            return
        case .faceoff, .playing:
            break
        }

        let puckBefore = world.puck
        for c in world.step(dt: dt) {
            switch c {
            case let .mallet(side, speed, point):
                events.append(.malletHit(side: side, speed: speed, point: point))
                checkOuch(side: side, point: point, puckBefore: puckBefore)
                recordHit(side: side, before: puckBefore, speed: speed)
                ((side == .near ? nearDriver : farDriver) as? AIMalletController)?.didHit()
                lastStriker = side
                railSinceStrike = nil
                if phase == .faceoff { setPhase(.playing) }
            case let .wall(impact, point):
                if impact > 0.05 { events.append(.wallHit(impact: impact, point: point)) }
                if lastStriker != nil, railSinceStrike == nil, Self.isSideRail(point, rink: setup.physics.rink) {
                    railSinceStrike = point
                }
            case let .goal(defender):
                goalScored(by: defender.opponent)
                return
            }
        }
        if setup.mode == .bankChallenge {
            challengeStep(dt)
            return
        }
        if phase == .faceoff && phaseTime > 0.8 { setPhase(.playing) }

        // A puck left sitting still for a long time is put back in play.
        if world.puck.velocity.length < 0.03 {
            slowTime += dt
            if slowTime > 7 {
                let side: Side = world.puck.position.y >= 0 ? .near : .far
                startFaceoff(receiver: side, emit: true)
            }
        } else {
            slowTime = 0
        }
    }

    private func recordHit(side: Side, before: PuckState, speed: Double) {
        stats.currentRally += 1
        stats.longestRally = max(stats.longestRally, stats.currentRally)
        guard side == .near else { return }
        stats.hits += 1
        let v = world.puck.velocity
        // A save: the puck was heading at your goal with some pace.
        if before.velocity.y > 1.0 && before.position.y > setup.physics.rink.halfLength * 0.3 {
            stats.saves += 1
        }
        if v.y < -0.8 {
            stats.shots += 1
            stats.fastestShot = max(stats.fastestShot, speed)
            let cfg = setup.physics
            if let x = AIMalletController.predictCrossing(from: world.puck, y: -cfg.rink.halfLength, cfg: cfg),
               abs(x) < cfg.rink.goalHalfWidth {
                stats.shotsOnGoal += 1
            }
        }
    }

    // MARK: Rules

    private func goalScored(by scorer: Side) {
        let bank = lastStriker == scorer ? railSinceStrike : nil
        if let rail = bank { events.append(.bankGoal(scorer: scorer, railPoint: rail)) }
        clearPenalties()
        if setup.mode == .bankChallenge {
            lastScorer = scorer
            events.append(.goal(scorer: scorer))
            if scorer == .near && bank != nil {
                challengeCleared = true
                score[Side.near.rawValue] += 1
            } else {
                challengeMissed = true
                events.append(.challengeMiss(direct: scorer == .near))
            }
            setPhase(.goalScored)
            return
        }
        // Practice counts only your goals.
        if setup.mode == .match || scorer == .near { score[scorer.rawValue] += 1 }
        lastScorer = scorer
        stats.currentRally = 0
        events.append(.goal(scorer: scorer))
        setPhase(.goalScored)
        if setup.mode == .match && score[scorer.rawValue] >= setup.goalsToWin {
            winner = scorer
        }
    }

    private func afterGoal() {
        if setup.mode == .bankChallenge {
            if challengeCleared || challengeShot >= BankChallenge.shots {
                setPhase(.matchEnded)
                events.append(.challengeEnded(cleared: challengeCleared, shot: challengeShot))
            } else {
                startChallengeShot(challengeShot + 1, emit: true)
            }
            return
        }
        if let w = winner {
            setPhase(.matchEnded)
            events.append(.matchWon(by: w))
            return
        }
        // The side that conceded gets the puck.
        let receiver: Side = lastScorer?.opponent ?? .near
        startFaceoff(receiver: receiver, emit: true)
    }

    private var lastScorer: Side?

    // MARK: Ouch

    /// A fast puck into a mallet that wasn't pushing into it: slow that mallet once.
    /// Continuous contact never re-triggers or extends a running penalty.
    private func checkOuch(side: Side, point: Vec2, puckBefore: PuckState) {
        let o = setup.ouch
        guard o.enabled, phase == .playing || phase == .faceoff, penalty[side.rawValue] == 0 else { return }
        let m = world.mallets[side.rawValue]
        let n = (point - m.position).normalized
        guard n != .zero else { return }
        let incoming = -puckBefore.velocity.dot(n)
        let push = m.velocity.dot(n)
        if incoming >= o.minImpact && push < o.maxPush {
            penalty[side.rawValue] = o.duration
            events.append(.ouch(side: side, point: point))
        }
    }

    private func clearPenalties() {
        for side in Side.allCases where penalty[side.rawValue] > 0 {
            penalty[side.rawValue] = 0
            events.append(.ouchEnded(side: side))
        }
    }

    // MARK: Bank Shot Challenge

    private func startChallengeShot(_ n: Int, emit: Bool) {
        challengeShot = n
        challengeMissed = false
        settleTime = 0
        slowTime = 0
        lastStriker = nil
        railSinceStrike = nil
        clearPenalties()
        world.puckActive = true
        world.puck = PuckState(position: BankChallenge.puckStart, velocity: .zero)
        world.mallets[Side.near.rawValue] = MalletState(position: world.homePosition(for: .near), velocity: .zero)
        world.mallets[Side.far.rawValue] = MalletState(position: BlockerController.post, velocity: .zero)
        player?.fingerTarget = nil
        farDriver.reset()
        faceoffSide = .near
        setPhase(.faceoff, emit: emit)
        if emit { events.append(.challengeShot(number: n)) }
    }

    /// A shot that doesn't score ends when the puck settles or times out.
    private func challengeStep(_ dt: Double) {
        guard phase == .playing else { return }
        if world.puck.velocity.length < 0.05 { settleTime += dt } else { settleTime = 0 }
        if settleTime > 0.4 || phaseTime > BankChallenge.shotTimeout {
            challengeMissed = true
            events.append(.challengeMiss(direct: false))
            setPhase(.goalScored)
        }
    }

    private func startFaceoff(receiver: Side, emit: Bool) {
        faceoffSide = receiver
        slowTime = 0
        lastStriker = nil
        railSinceStrike = nil
        clearPenalties()
        let rink = setup.physics.rink
        world.puckActive = true
        world.puck = PuckState(position: Vec2(0, receiver.sign * rink.halfLength * 0.42), velocity: .zero)
        // Clear the receiving mallet off the puck spot if needed.
        for side in Side.allCases {
            let m = world.mallets[side.rawValue]
            if m.position.distance(to: world.puck.position) < setup.physics.malletRadius + setup.physics.puckRadius + 0.02 {
                world.mallets[side.rawValue].position = world.homePosition(for: side)
            }
            world.mallets[side.rawValue].velocity = .zero
        }
        farDriver.reset()
        if emit { events.append(.faceoff(receiver: receiver)) }
        setPhase(.faceoff, emit: emit)
    }

    private func setPhase(_ p: MatchPhase, emit: Bool = true) {
        phase = p
        phaseTime = 0
        if emit { events.append(.phaseChanged(p)) }
    }
}
