import XCTest
@testable import HockeyCore

/// Shots must be repeatable: the same contact gives the same result, a flick
/// gives a slapshot, a push gives a soft return, and the contact angle
/// decides the direction.
final class ShotTests: XCTestCase {
    let cfg = PhysicsConfig()

    /// Drives the near mallet in a straight line at `speed` toward `through`
    /// from `start`, and lets the puck run. Returns the puck right after
    /// contact and where it crossed the far goal line (if it did).
    func swing(puck: Vec2, from start: Vec2, through: Vec2, speed: Double, steps: Int = 720)
        -> (afterHit: PuckState?, crossX: Double?, goals: Int, contacts: [Contact]) {
        var w = PuckWorld(config: cfg)
        w.mallets[1].position = w.constrainMallet(Vec2(-0.5, -0.95), side: .far)
        w.puck = PuckState(position: puck)
        let dir = (through - start).normalized
        var m = MalletState(position: start, velocity: dir * speed)
        var afterHit: PuckState?
        var crossX: Double?, goals = 0
        var all: [Contact] = []
        var moving = true
        for _ in 0..<steps {
            if moving {
                let next = w.constrainMallet(m.position + m.velocity * cfg.step, side: .near)
                m.velocity = (next - m.position) / cfg.step
                m.position = next
                if afterHit != nil { moving = false; m.velocity = .zero }
            }
            w.mallets[0] = m
            let before = w.puck
            let cs = w.step(dt: cfg.step)
            all += cs
            for c in cs {
                if case .mallet(.near, _, _) = c, afterHit == nil { afterHit = w.puck }
                if case .goal = c { goals += 1 }
            }
            if crossX == nil, before.position.y > -cfg.rink.halfLength, w.puck.position.y <= -cfg.rink.halfLength {
                crossX = w.puck.position.x
            }
            if crossX == nil, !w.puckActive { crossX = before.position.x }
        }
        return (afterHit, crossX, goals, all)
    }

    func testFlickIsASlapshotAndPushIsSoft() {
        let flick = swing(puck: Vec2(0, 0.4), from: Vec2(0, 0.7), through: Vec2(0, 0.4), speed: 5.0)
        let push = swing(puck: Vec2(0, 0.4), from: Vec2(0, 0.7), through: Vec2(0, 0.4), speed: 0.8)
        let fast = flick.afterHit!.velocity.length, soft = push.afterHit!.velocity.length
        XCTAssertGreaterThan(fast, 5.5, "a flick through contact is a slapshot")
        XCTAssertLessThan(soft, 1.8, "a slow push is a soft return")
        XCTAssertGreaterThan(fast / soft, 3.5)
    }

    func testContactAngleSetsDirection() {
        // Hitting the puck off-centre sends it along the line of centres.
        let r = swing(puck: Vec2(0, 0.4), from: Vec2(0.05, 0.7), through: Vec2(0.0, 0.4), speed: 3)
        let v = r.afterHit!.velocity
        XCTAssertLessThan(v.x, -0.2, "contact right of centre sends the puck left")
        XCTAssertLessThan(v.y, 0)
    }

    func testStraightShotScoresAndIsRepeatable() {
        let a = swing(puck: Vec2(0.12, 0.35), from: Vec2(0.15, 0.7), through: Vec2(0.12, 0.35), speed: 4)
        let b = swing(puck: Vec2(0.12, 0.35), from: Vec2(0.15, 0.7), through: Vec2(0.12, 0.35), speed: 4)
        XCTAssertEqual(a.goals, 1)
        XCTAssertEqual(a.crossX, b.crossX, "same swing, same result")
        XCTAssertEqual(a.afterHit, b.afterHit)
    }

    /// Aim a bank off a chosen rail: line up the mallet behind the puck on
    /// the line to the goal mirrored across that rail.
    func bank(rail: Double, speed: Double = 4.5) -> (afterHit: PuckState?, crossX: Double?, goals: Int, contacts: [Contact]) {
        let puck = Vec2(-rail * 0.15, 0.35)
        let xl = cfg.rink.halfWidth - cfg.puckRadius
        let mirrored = Vec2(2 * rail * xl, -cfg.rink.halfLength)
        let dir = (mirrored - puck).normalized
        let start = puck - dir * 0.3
        return swing(puck: puck, from: start, through: puck, speed: speed)
    }

    func testOneWallBankScoresOffEitherRailAndRepeats() {
        for rail in [1.0, -1.0] {
            let a = bank(rail: rail), b = bank(rail: rail)
            let wallHits = a.contacts.filter { if case .wall = $0 { return true }; return false }.count
            XCTAssertGreaterThanOrEqual(wallHits, 1, "the bank comes off the rail")
            XCTAssertEqual(a.goals, 1, "bank off rail \(rail) scores")
            XCTAssertEqual(a.crossX, b.crossX, "a bank reproduces exactly")
        }
    }

    func testLeftAndRightAreMirrorImages() {
        let r = swing(puck: Vec2(0.3, 0.45), from: Vec2(0.35, 0.8), through: Vec2(0.3, 0.45), speed: 3)
        let l = swing(puck: Vec2(-0.3, 0.45), from: Vec2(-0.35, 0.8), through: Vec2(-0.3, 0.45), speed: 3)
        XCTAssertEqual(r.afterHit!.velocity.x, -l.afterHit!.velocity.x, accuracy: 1e-9)
        XCTAssertEqual(r.afterHit!.velocity.y, l.afterHit!.velocity.y, accuracy: 1e-9)
    }

    func testDefensiveReturnFromTheCpuSide() {
        // The CPU's mallet blocks a straight shot: it comes back.
        var w = PuckWorld(config: cfg)
        w.mallets[0].position = Vec2(0.45, 0.9)
        w.mallets[1].position = Vec2(0, -0.8)
        w.puck = PuckState(position: Vec2(0, 0), velocity: Vec2(0, -4))
        var hit = false
        for _ in 0..<100 { for c in w.step(dt: cfg.step) { if case .mallet(.far, _, _) = c { hit = true } } }
        XCTAssertGreaterThan(w.puck.velocity.y, 0, "it comes back up the rink")
        XCTAssertTrue(hit)
        XCTAssertTrue(w.puckActive, "a block is not a goal")
    }

    func testFastPucksAtPostsAndGoalLineScoreAtMostOnceAndStayInside() {
        var rng = RandomSource(seed: 7)
        let r = cfg.rink
        for _ in 0..<600 {
            var w = PuckWorld(config: cfg)
            w.mallets[0].position = Vec2(0.45, 0.9)
            w.mallets[1].position = Vec2(-0.45, -0.9)
            // Aim near a post or along the goal line at full speed.
            let target = Vec2(rng.uniform(-r.goalHalfWidth - 0.08, r.goalHalfWidth + 0.08), -r.halfLength)
            let start = Vec2(rng.uniform(-0.45, 0.45), rng.uniform(-0.6, 0.6))
            w.puck = PuckState(position: start, velocity: (target - start).normalized * cfg.maxPuckSpeed)
            var goals = 0
            for _ in 0..<1200 {
                for c in w.step(dt: cfg.step) { if case .goal = c { goals += 1 } }
                if !w.puckActive { break }
                let p = w.puck.position
                XCTAssertLessThanOrEqual(abs(p.x), r.halfWidth - cfg.puckRadius + 1e-6)
                if abs(p.y) > r.halfLength - cfg.puckRadius + 1e-6 {
                    XCTAssertLessThan(abs(p.x), r.goalHalfWidth + 1e-6)
                }
            }
            XCTAssertLessThanOrEqual(goals, 1)
        }
    }
}

/// Simulated playtests: bots standing in for players of different skill.
final class DifficultyTests: XCTestCase {
    static var novice: AIProfile {
        var p = AIProfile.normal
        p.maxSpeed = 3.0; p.acceleration = 30; p.strikeSpeed = 3.4; p.reactionTime = 0.25
        p.recoveryDelay = 0.3; p.anticipation = .straight; p.readError = 0.07; p.coverage = 0.9
        p.aimError = 0.16; p.bankChance = 0.15; p.hesitation = 0.1
        return p
    }
    static var skilled: AIProfile {
        var p = novice
        p.reactionTime = 0.14; p.readError = 0.035; p.aimError = 0.07; p.bankChance = 0.4
        p.strikeSpeed = 4.5; p.coverage = 1; p.anticipation = .banks; p.bankRead = 0.7
        return p
    }

    func play(_ player: AIProfile, vs cpu: AIDifficulty, matches: Int = 16) -> (wins: Int, goalsFor: Double) {
        var wins = 0, goals = 0
        for i in 0..<matches {
            var setup = GameSetup()
            setup.difficulty = cpu
            setup.seed = UInt64(1000 + i)
            let sim = GameSimulation(setup: setup, near: AIMalletController(side: .near, profile: player, seed: UInt64(i + 50)))
            var steps = 0
            while sim.phase != .matchEnded && steps < 240 * 1200 { sim.step(); steps += 1 }
            XCTAssertEqual(sim.phase, .matchEnded)
            if sim.winner == .near { wins += 1 }
            goals += sim.score(.near)
        }
        return (wins, Double(goals) / Double(matches))
    }

    func testDefaultIsEasyAndFirstToSeven() {
        let s = GameSetup()
        XCTAssertEqual(s.difficulty, .easy)
        XCTAssertEqual(s.goalsToWin, 7)
    }

    func testNewPlayerCanScoreAndWinOnEasy() {
        let r = play(Self.novice, vs: .easy)
        XCTAssertGreaterThanOrEqual(r.goalsFor, 4, "a new player scores plenty on Easy")
        XCTAssertGreaterThanOrEqual(r.wins, 11)
    }

    func testLevelsAreMeaningfullyDifferent() {
        // 40 matches per level so the margins aren't at the mercy of a few close games
        // (results differ slightly between platforms' maths libraries).
        let easy = play(Self.novice, vs: .easy, matches: 40)
        let normal = play(Self.novice, vs: .normal, matches: 40)
        let hard = play(Self.novice, vs: .hard, matches: 40)
        XCTAssertGreaterThanOrEqual(easy.wins, normal.wins + 8)
        XCTAssertGreaterThan(normal.wins, hard.wins + 8)
        XCTAssertGreaterThan(easy.goalsFor, normal.goalsFor)
        XCTAssertGreaterThan(normal.goalsFor, hard.goalsFor)
        XCTAssertLessThanOrEqual(hard.wins, 10, "Hard beats a new player most of the time")
    }

    func testHardCanStillBeBeaten() {
        let r = play(Self.skilled, vs: .hard)
        XCTAssertGreaterThanOrEqual(r.goalsFor, 3, "well-placed shots still beat Hard")
        XCTAssertGreaterThanOrEqual(r.wins, 2)
    }
}
