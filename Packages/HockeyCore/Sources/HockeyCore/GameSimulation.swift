import Foundation

public enum GameMode: String, Codable {
    /// First to `goalsToWin` against the CPU.
    case match
    /// Endless: a CPU goalie that only blocks and clears. No score limit.
    case practice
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
        let profile = setup.mode == .practice ? AIProfile.practice : AIProfile.profile(for: setup.difficulty)
        farDriver = far ?? AIMalletController(side: .far, profile: profile, seed: setup.seed)
        startFaceoff(receiver: .near, emit: false)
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
        startFaceoff(receiver: .near, emit: true)
    }

    /// Tests only: put the puck somewhere.
    func placePuck(_ puck: PuckState) { world.puck = puck }

    // MARK: Step

    public func step() {
        let dt = setup.physics.step
        time += dt
        phaseTime += dt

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
                m = steer(m, toward: goal, maxSpeed: driver.maxSpeed, accel: driver.acceleration, dt: dt)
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
                recordHit(side: side, before: puckBefore, speed: speed)
                ((side == .near ? nearDriver : farDriver) as? AIMalletController)?.didHit()
                if phase == .faceoff { setPhase(.playing) }
            case let .wall(impact, point):
                if impact > 0.05 { events.append(.wallHit(impact: impact, point: point)) }
            case let .goal(defender):
                goalScored(by: defender.opponent)
                return
            }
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

    private func startFaceoff(receiver: Side, emit: Bool) {
        faceoffSide = receiver
        slowTime = 0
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
