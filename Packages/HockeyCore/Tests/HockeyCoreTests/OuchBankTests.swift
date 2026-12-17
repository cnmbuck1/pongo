import XCTest
@testable import HockeyCore

/// Ouch penalty, bank-goal detection and the Bank Shot Challenge.
final class OuchTests: XCTestCase {

    /// A match where the CPU mallet stays parked in a far corner.
    func quietMatch() -> GameSimulation {
        var setup = GameSetup()
        setup.seed = 3
        return GameSimulation(setup: setup, far: ScriptedDriver(side: .far) { _ in Vec2(-0.45, -0.9) })
    }

    func run(_ sim: GameSimulation, seconds: Double, each: ((GameSimulation, [GameEvent]) -> Void)? = nil) -> [GameEvent] {
        var all: [GameEvent] = []
        for _ in 0..<Int(seconds / sim.setup.physics.step) {
            sim.step()
            let e = sim.drainEvents()
            all += e
            each?(sim, e)
        }
        return all
    }

    func ouches(_ e: [GameEvent]) -> [Side] { e.compactMap { if case let .ouch(s, _) = $0 { return s }; return nil } }

    func testFastPuckIntoStillMalletIsAnOuchAndSlowsItForHalfASecond() {
        let sim = quietMatch()
        let home = sim.world.mallet(.near).position
        sim.placePuck(PuckState(position: Vec2(home.x, home.y - 0.4), velocity: Vec2(0, 4.5)))
        var ouchAt: Double?, endedAt: Double?
        var topDuring = 0.0, topAfter = 0.0
        _ = run(sim, seconds: 1.4) { s, e in
            if ouchAt == nil, self.ouches(e) == [.near] {
                ouchAt = s.time
                // Park the puck out of the way, then ask for a long move right away:
                // steering must still respond.
                s.placePuck(PuckState(position: Vec2(0.4, -0.5), velocity: .zero))
                s.player?.fingerTarget = Vec2(-0.45, 0.25)
            }
            if let t = ouchAt, s.time - t > 0.5, s.time - t < 0.5 + s.setup.physics.step * 1.5 {
                s.player?.fingerTarget = Vec2(0.45, 0.85)   // another long move at full speed
            }
            if e.contains(.ouchEnded(side: .near)) { endedAt = s.time }
            let v = s.world.mallet(.near).velocity.length
            if let t = ouchAt {
                if s.time - t < 0.48 { topDuring = max(topDuring, v) } else if s.time - t > 0.52 && s.time - t < 0.75 { topAfter = max(topAfter, v) }
            }
        }
        XCTAssertNotNil(ouchAt, "a 4.5 m/s puck into a still mallet is an Ouch")
        XCTAssertEqual((endedAt ?? 0) - (ouchAt ?? 0), 0.5, accuracy: 0.01, "penalty lasts 0.5 s and clears itself")
        XCTAssertGreaterThan(topDuring, 1.0, "steering still works during the penalty")
        XCTAssertLessThanOrEqual(topDuring, 5.0 * 0.8 + 1e-6, "top speed is cut by 20%")
        XCTAssertGreaterThan(topAfter, 4.0 + 0.1, "full speed comes back")
    }

    func testAStrikeIsNeverAnOuch() {
        let sim = quietMatch()
        sim.placeMallet(.near, at: Vec2(0, 0.6))
        sim.placePuck(PuckState(position: Vec2(0, 0.3), velocity: .zero))
        sim.player?.fingerTarget = Vec2(0, -0.2)
        let e = run(sim, seconds: 0.5)
        XCTAssertTrue(e.contains { if case .malletHit(.near, _, _) = $0 { return true }; return false })
        XCTAssertTrue(ouches(e).isEmpty)
    }

    func testPenaltyAppliesOncePerImpactAndClearsOnFaceoff() {
        let sim = quietMatch()
        let home = sim.world.mallet(.near).position
        sim.placePuck(PuckState(position: Vec2(home.x, home.y - 0.4), velocity: Vec2(0, 4.5)))
        var e = run(sim, seconds: 0.3)
        XCTAssertEqual(ouches(e).count, 1)
        // Pin the puck against the mallet: continuous contact must not re-trigger or extend it.
        let left = sim.penalty[Side.near.rawValue]
        sim.placePuck(PuckState(position: Vec2(home.x, home.y - 0.11), velocity: Vec2(0, 0.5)))
        e = run(sim, seconds: 0.05)
        XCTAssertTrue(ouches(e).isEmpty)
        XCTAssertLessThan(sim.penalty[Side.near.rawValue], left)
        sim.restartMatch()
        XCTAssertEqual(sim.penalty, [0, 0], "restart clears the penalty")
    }

    func testOuchCanBeTurnedOff() {
        var setup = GameSetup()
        setup.ouch.enabled = false
        let sim = GameSimulation(setup: setup, far: ScriptedDriver(side: .far) { _ in Vec2(-0.45, -0.9) })
        let home = sim.world.mallet(.near).position
        sim.placePuck(PuckState(position: Vec2(home.x, home.y - 0.4), velocity: Vec2(0, 4.5)))
        XCTAssertTrue(ouches(run(sim, seconds: 0.5)).isEmpty)
    }
}

final class BankTests: XCTestCase {
    let cfg = PhysicsConfig()

    /// Line the player's mallet up behind the puck and push through it toward
    /// `aim` at `speed`, like a player's shot.
    func shoot(_ sim: GameSimulation, aim: Vec2, speed: Double = 3.2) -> [GameEvent] {
        let puck = sim.world.puck.position
        let dir = (aim - puck).normalized
        sim.placeMallet(.near, at: puck - dir * 0.25)
        sim.player?.maxSpeed = speed
        sim.player?.fingerTarget = puck + dir * 0.35
        var all: [GameEvent] = []
        for _ in 0..<Int(3.0 / cfg.step) {
            sim.step()
            all += sim.drainEvents()
            if all.contains(where: { if case .goal = $0 { return true }; return false }) { break }
        }
        sim.player?.fingerTarget = nil
        return all
    }

    /// Aim for the goal mirrored across a rail.
    func bankAim(rail: Double, from puck: Vec2) -> Vec2 {
        Vec2(2 * rail * (cfg.rink.halfWidth - cfg.puckRadius), -cfg.rink.halfLength)
    }

    func banks(_ e: [GameEvent]) -> Int { e.filter { if case .bankGoal = $0 { return true }; return false }.count }
    func goals(_ e: [GameEvent]) -> Int { e.filter { if case .goal(.near) = $0 { return true }; return false }.count }

    func testSideRailClassification() {
        let r = cfg.rink
        XCTAssertTrue(GameSimulation.isSideRail(Vec2(r.halfWidth, 0.2), rink: r))
        XCTAssertTrue(GameSimulation.isSideRail(Vec2(-r.halfWidth, -0.5), rink: r))
        XCTAssertFalse(GameSimulation.isSideRail(Vec2(r.goalHalfWidth, -r.halfLength), rink: r), "goal post")
        XCTAssertFalse(GameSimulation.isSideRail(Vec2(0.3, -r.halfLength), rink: r), "end wall")
        XCTAssertFalse(GameSimulation.isSideRail(Vec2(r.halfWidth - 0.03, -r.halfLength + 0.03), rink: r), "corner")
    }

    func testBankGoalInAMatchIsDetectedAndScoresOnePoint() {
        var setup = GameSetup()
        setup.seed = 5
        for rail in [1.0, -1.0] {
            let sim = GameSimulation(setup: setup, far: ScriptedDriver(side: .far) { _ in Vec2(-rail * 0.45, -0.9) })
            sim.placePuck(PuckState(position: Vec2(0, 0.35), velocity: .zero))
            let e = shoot(sim, aim: bankAim(rail: rail, from: Vec2(0, 0.35)))
            XCTAssertEqual(banks(e), 1, "bank off rail \(rail)")
            XCTAssertEqual(sim.score(.near), 1, "a bank goal is worth one point")
        }
    }

    func testStraightGoalIsNotABank() {
        var setup = GameSetup()
        setup.seed = 5
        let sim = GameSimulation(setup: setup, far: ScriptedDriver(side: .far) { _ in Vec2(-0.45, -0.9) })
        sim.placePuck(PuckState(position: Vec2(0, 0.35), velocity: .zero))
        let e = shoot(sim, aim: Vec2(0, -1))
        XCTAssertEqual(goals(e), 1)
        XCTAssertEqual(banks(e), 0)
    }

    // MARK: Challenge

    func challenge() -> GameSimulation {
        var setup = GameSetup()
        setup.mode = .bankChallenge
        return GameSimulation(setup: setup)
    }

    /// Runs until the next shot is set up or the challenge ends.
    func untilNext(_ sim: GameSimulation) -> [GameEvent] {
        var all: [GameEvent] = []
        for _ in 0..<Int(8.0 / cfg.step) {
            sim.step()
            all += sim.drainEvents()
            if all.contains(where: {
                switch $0 { case .challengeShot, .challengeEnded: return true; default: return false }
            }) { break }
        }
        return all
    }

    func testChallengeClearsOffEitherRail() {
        for rail in [1.0, -1.0] {
            let sim = challenge()
            XCTAssertEqual(sim.challengeShot, 1)
            XCTAssertEqual(sim.world.puck.position, BankChallenge.puckStart)
            var e = shoot(sim, aim: bankAim(rail: rail, from: BankChallenge.puckStart))
            e += untilNext(sim)
            XCTAssertEqual(banks(e), 1, "clean bank off rail \(rail) gets past the defender")
            XCTAssertTrue(e.contains(.challengeEnded(cleared: true, shot: 1)))
            XCTAssertTrue(sim.challengeCleared)
        }
    }

    func testDefenderBlocksStraightShots() {
        let sim = challenge()
        var e = shoot(sim, aim: Vec2(0, -1))
        e += untilNext(sim)
        XCTAssertEqual(goals(e), 0)
        XCTAssertTrue(e.contains(.challengeMiss(direct: false)))
        XCTAssertTrue(e.contains(.challengeShot(number: 2)))
        XCTAssertEqual(sim.world.puck.position, BankChallenge.puckStart, "same setup for the next shot")
    }

    func testDirectGoalAndPostOnlyUseAShotWithoutClearing() {
        let sim = challenge()
        // A direct goal: struck by the player, then straight in with no side rail.
        _ = shoot(sim, aim: Vec2(0, -1), speed: 1.0)
        sim.placePuck(PuckState(position: Vec2(0.05, -0.85), velocity: Vec2(0, -3)))
        var e = untilNext(sim)
        XCTAssertTrue(e.contains(.challengeMiss(direct: true)), "a direct goal uses the shot")
        XCTAssertEqual(sim.challengeShot, 2)
        XCTAssertFalse(sim.challengeCleared)
        // Off the post and in: still not a bank.
        _ = shoot(sim, aim: Vec2(0, -1), speed: 1.0)
        let post = Vec2(cfg.rink.goalHalfWidth, -cfg.rink.halfLength)
        sim.placePuck(PuckState(position: post + Vec2(0.03, 0.2), velocity: Vec2(-0.6, -3)))
        e = untilNext(sim)
        XCTAssertEqual(banks(e), 0)
        XCTAssertFalse(sim.challengeCleared)
        XCTAssertEqual(sim.challengeShot, 3)
    }

    func testThreeMissesEndItAndRetryRestoresTheSetup() {
        let sim = challenge()
        var e: [GameEvent] = []
        for _ in 0..<3 {
            e += shoot(sim, aim: Vec2(0, -1))
            e += untilNext(sim)
        }
        XCTAssertTrue(e.contains(.challengeEnded(cleared: false, shot: 3)))
        XCTAssertEqual(sim.phase, .matchEnded)
        sim.restartMatch()
        XCTAssertEqual(sim.challengeShot, 1)
        XCTAssertFalse(sim.challengeCleared)
        XCTAssertEqual(sim.world.puck.position, BankChallenge.puckStart)
        XCTAssertEqual(sim.world.mallet(.far).position, BlockerController.post)
        XCTAssertTrue(sim.drainEvents().contains(.challengeShot(number: 1)))
    }
}
