import XCTest
@testable import HockeyCore

/// A mallet that sits at a fixed spot (or follows a script).
final class ScriptedDriver: MalletDriver {
    let side: Side
    var maxSpeed: Double = 20
    var acceleration: Double = 1000
    var script: (DriverContext) -> Vec2?
    init(side: Side, script: @escaping (DriverContext) -> Vec2?) { self.side = side; self.script = script }
    func target(context: DriverContext, dt: Double) -> Vec2? { script(context) }
    func reset() {}
}

final class PhysicsTests: XCTestCase {
    let cfg = PhysicsConfig()

    func parkMallets(_ w: inout PuckWorld) {
        // Far away in the corners so they don't interfere.
        w.mallets[0].position = w.constrainMallet(Vec2(0.5, 0.9), side: .near)
        w.mallets[1].position = w.constrainMallet(Vec2(-0.5, -0.9), side: .far)
    }

    func testSideRailBounce() {
        var w = PuckWorld(config: cfg)
        parkMallets(&w)
        w.puck = PuckState(position: Vec2(0.3, 0), velocity: Vec2(3, 0))
        var hitWall = false
        for _ in 0..<60 {
            for c in w.step(dt: cfg.step) { if case .wall = c { hitWall = true } }
        }
        XCTAssertTrue(hitWall)
        XCTAssertLessThan(w.puck.velocity.x, 0, "puck should come back off the right rail")
        XCTAssertLessThanOrEqual(abs(w.puck.position.x), cfg.rink.halfWidth - cfg.puckRadius + 1e-9)
    }

    func testPuckNeverEscapesExceptThroughGoal() {
        var rng = RandomSource(seed: 42)
        let r = cfg.rink
        for _ in 0..<300 {
            var w = PuckWorld(config: cfg)
            parkMallets(&w)
            let a = rng.uniform(0, 2 * .pi)
            let sp = rng.uniform(0.5, cfg.maxPuckSpeed)
            w.puck = PuckState(position: Vec2(rng.uniform(-0.4, 0.4), rng.uniform(-0.7, 0.7)),
                               velocity: Vec2(cos(a), sin(a)) * sp)
            for _ in 0..<2400 {
                _ = w.step(dt: cfg.step)
                guard w.puckActive else { break }
                let p = w.puck.position
                if abs(p.y) > r.halfLength - cfg.puckRadius + 1e-6 {
                    XCTAssertLessThan(abs(p.x), r.goalHalfWidth + 1e-6, "past the end rail outside the goal at \(p)")
                }
                XCTAssertLessThanOrEqual(abs(p.x), r.halfWidth - cfg.puckRadius + 1e-6)
            }
        }
    }

    func testStraightShotScores() {
        var w = PuckWorld(config: cfg)
        parkMallets(&w)
        w.puck = PuckState(position: Vec2(0, 0), velocity: Vec2(0, -3))
        var goal: Side?
        for _ in 0..<480 {
            for c in w.step(dt: cfg.step) { if case let .goal(d) = c { goal = d } }
        }
        XCTAssertEqual(goal, .far)
        XCTAssertFalse(w.puckActive)
    }

    func testShotIntoRailNextToGoalDoesNotScore() {
        var w = PuckWorld(config: cfg)
        parkMallets(&w)
        w.puck = PuckState(position: Vec2(0.3, 0), velocity: Vec2(0, -3))
        var goal = false
        for _ in 0..<120 {
            for c in w.step(dt: cfg.step) { if case .goal = c { goal = true } }
        }
        XCTAssertFalse(goal)
        XCTAssertGreaterThan(w.puck.velocity.y, 0)
    }

    func testMovingMalletDrivesPuck() {
        var w = PuckWorld(config: cfg)
        w.mallets[1].position = Vec2(-0.5, -0.9)
        w.puck = PuckState(position: Vec2(0, 0.4), velocity: .zero)
        // Near mallet swings up through the puck at 3 m/s.
        var m = MalletState(position: Vec2(0, 0.7), velocity: Vec2(0, -3))
        var hit = false
        for _ in 0..<40 {
            m.position = w.constrainMallet(m.position + m.velocity * cfg.step, side: .near)
            w.mallets[0] = m
            for c in w.step(dt: cfg.step) { if case .mallet(.near, _, _) = c { hit = true } }
        }
        XCTAssertTrue(hit)
        XCTAssertLessThan(w.puck.velocity.y, -3, "puck leaves faster than the mallet")
        XCTAssertLessThanOrEqual(w.puck.velocity.length, cfg.maxPuckSpeed + 1e-9)
    }

    func testFastMalletDoesNotTunnel() {
        var w = PuckWorld(config: cfg)
        w.mallets[1].position = Vec2(-0.5, -0.9)
        w.puck = PuckState(position: Vec2(0, 0.4), velocity: .zero)
        // 12 m/s: 5 cm per step, more than the puck radius.
        var m = MalletState(position: Vec2(0, 0.75), velocity: Vec2(0, -12))
        for _ in 0..<10 {
            m.position = m.position + m.velocity * cfg.step
            w.mallets[0] = m
            _ = w.step(dt: cfg.step)
        }
        XCTAssertLessThan(w.puck.position.y, m.position.y, "puck stays in front of the mallet")
        XCTAssertLessThan(w.puck.velocity.y, 0)
    }

    func testMalletStaysOnOwnHalf() {
        let w = PuckWorld(config: cfg)
        let p = w.constrainMallet(Vec2(0, -0.5), side: .near)
        XCTAssertGreaterThanOrEqual(p.y, cfg.malletRadius)
        let q = w.constrainMallet(Vec2(2, 2), side: .far)
        XCTAssertLessThanOrEqual(q.y, -cfg.malletRadius)
        XCTAssertLessThanOrEqual(q.x, cfg.rink.halfWidth - cfg.malletRadius)
    }

    func testCrossingPredictionFollowsBounce() {
        // From the middle, heading up-right at 45°: hits the right rail and
        // comes back.
        let puck = PuckState(position: Vec2(0, 0), velocity: Vec2(1, -1))
        let x = AIMalletController.predictCrossing(from: puck, y: -0.8, cfg: cfg)!
        let xl = cfg.rink.halfWidth - cfg.puckRadius
        XCTAssertEqual(x, 2 * xl - 0.8, accuracy: 1e-9)
    }
}

final class GameTests: XCTestCase {

    func run(_ sim: GameSimulation, seconds: Double, until: (() -> Bool)? = nil) {
        let steps = Int(seconds / sim.setup.physics.step)
        for _ in 0..<steps {
            sim.step()
            if let u = until, u() { return }
        }
    }

    func testPlayerShotScoresAndFaceoffGoesToConcedingSide() {
        var setup = GameSetup()
        setup.seed = 3
        // CPU parked in a corner so the shot goes in.
        let cpu = ScriptedDriver(side: .far) { _ in Vec2(-0.5, -0.9) }
        let sim = GameSimulation(setup: setup, far: cpu)
        let puckStart = sim.world.puck.position
        XCTAssertGreaterThan(puckStart.y, 0, "player receives the first faceoff")
        // Swing the player mallet straight up through the puck.
        sim.player!.fingerTarget = puckStart + Vec2(0, 0.25)
        run(sim, seconds: 0.4)
        sim.player!.fingerTarget = Vec2(0, -0.3)
        var events: [GameEvent] = []
        run(sim, seconds: 3) { events += sim.drainEvents(); return sim.phase == .faceoff && sim.score(.near) == 1 }
        XCTAssertEqual(sim.score(.near), 1)
        XCTAssertTrue(events.contains(.goal(scorer: .near)))
        XCTAssertEqual(sim.faceoffSide, .far)
        XCTAssertLessThan(sim.world.puck.position.y, 0)
        XCTAssertEqual(sim.stats.shots, 1)
        XCTAssertEqual(sim.stats.shotsOnGoal, 1)
    }

    func testEveryLevelScoresOnAnIdlePlayer() {
        for d in AIDifficulty.allCases {
            var setup = GameSetup()
            setup.difficulty = d
            setup.seed = 11
            let idle = ScriptedDriver(side: .near) { _ in Vec2(0.45, 0.9) }
            let sim = GameSimulation(setup: setup, near: idle)
            // Every faceoff, hand the puck to the CPU.
            run(sim, seconds: 60) {
                if sim.phase == .faceoff, sim.world.puck.position.y > 0 {
                    sim.placePuck(PuckState(position: Vec2(0.1, -0.35)))
                }
                return sim.score(.far) >= 2
            }
            XCTAssertGreaterThanOrEqual(sim.score(.far), 2, "\(d) should score on an empty net")
        }
    }

    func testHarderOpponentsWin() {
        // Advanced vs Beginner, AI on both ends: Advanced should win most.
        var advancedWins = 0
        let n = 6
        for i in 0..<n {
            var setup = GameSetup()
            setup.goalsToWin = 5
            setup.seed = UInt64(100 + i)
            let near = AIMalletController(side: .near, profile: .advanced, seed: setup.seed &+ 7)
            let far = AIMalletController(side: .far, profile: .beginner, seed: setup.seed)
            let sim = GameSimulation(setup: setup, near: near, far: far)
            run(sim, seconds: 600) { sim.phase == .matchEnded }
            XCTAssertEqual(sim.phase, .matchEnded, "match \(i) should finish")
            if sim.winner == .near { advancedWins += 1 }
        }
        XCTAssertGreaterThanOrEqual(advancedWins, n - 1)
    }

    func testAttractModeMatchFinishes() {
        var setup = GameSetup()
        setup.seed = 77
        let near = AIMalletController(side: .near, profile: .intermediate, seed: 1)
        let far = AIMalletController(side: .far, profile: .intermediate, seed: 2)
        let sim = GameSimulation(setup: setup, near: near, far: far)
        var hits = 0
        run(sim, seconds: 900) {
            for e in sim.drainEvents() { if case .malletHit = e { hits += 1 } }
            return sim.phase == .matchEnded
        }
        XCTAssertEqual(sim.phase, .matchEnded)
        XCTAssertGreaterThan(hits, 20, "there should be real rallies")
        XCTAssertEqual(max(sim.score(.near), sim.score(.far)), 7)
    }

    func testPracticeHasNoEnd() {
        var setup = GameSetup()
        setup.mode = .practice
        setup.goalsToWin = 1
        setup.seed = 5
        let shooter = AIMalletController(side: .near, profile: .advanced, seed: 9)
        let sim = GameSimulation(setup: setup, near: shooter)
        run(sim, seconds: 240)
        XCTAssertNotEqual(sim.phase, .matchEnded)
        XCTAssertGreaterThan(sim.score(.near), 1)
        XCTAssertEqual(sim.score(.far), 0, "practice counts only your goals")
    }

    func testRestartClearsScore() {
        let sim = GameSimulation(setup: GameSetup())
        run(sim, seconds: 1)
        sim.restartMatch()
        XCTAssertEqual(sim.score(.near), 0)
        XCTAssertEqual(sim.score(.far), 0)
        XCTAssertEqual(sim.phase, .faceoff)
    }

    func testDeterministic() {
        func play() -> [Int] {
            var setup = GameSetup(); setup.seed = 9
            let sim = GameSimulation(setup: setup,
                                     near: AIMalletController(side: .near, profile: .intermediate, seed: 4),
                                     far: AIMalletController(side: .far, profile: .advanced, seed: 5))
            for _ in 0..<(240 * 60) { sim.step() }
            return [sim.score(.near), sim.score(.far), sim.stats.hits]
        }
        XCTAssertEqual(play(), play())
    }
}
