import SceneKit
import HockeyCore

/// Bridges SceneKit's render loop to the fixed-timestep simulation.
///
/// The render thread advances the simulation by the real elapsed time (the
/// simulation itself always steps in fixed 1/240 s ticks), then mirrors the
/// state into the scene. UI-thread access goes through `withSim`, guarded by
/// a lock.
final class SimulationHost: NSObject, SCNSceneRendererDelegate {

    private(set) var sim: GameSimulation
    let renderer: GameRenderer
    private let lock = NSLock()
    private var lastTime: TimeInterval?
    private var paused = false

    /// False on the home screen: the scene animates (scripted) but the simulation stays still.
    var advancesSimulation = true

    /// Delivered on the main thread.
    var onEvents: (([GameEvent]) -> Void)?

    init(sim: GameSimulation, renderer: GameRenderer) {
        self.sim = sim
        self.renderer = renderer
        super.init()
    }

    var isPaused: Bool {
        get { lock.lock(); defer { lock.unlock() }; return paused }
        set { lock.lock(); paused = newValue; lock.unlock() }
    }

    @discardableResult
    func withSim<T>(_ body: (GameSimulation) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(sim)
    }

    /// Swaps in a new simulation (attract mode restarts).
    func replace(_ newSim: GameSimulation) {
        lock.lock(); sim = newSim; lock.unlock()
    }

    func renderer(_ r: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let dt = lastTime.map { min(0.1, max(0, time - $0)) } ?? 0
        lastTime = time
        lock.lock()
        if !paused && advancesSimulation { sim.advance(by: dt) }
        let events = sim.drainEvents()
        let maxSpeed = sim.setup.physics.maxPuckSpeed
        for e in events {
            switch e {
            case let .malletHit(side, speed, point):
                renderer.malletHit(side: side, point: point, power: min(1, speed / maxSpeed))
                renderer.malletStruck(point: point, power: min(1, speed / maxSpeed))
            case let .wallHit(_, point):
                renderer.wallHit(point: point)
            case let .ouch(side, _):
                renderer.setOuch(side, true)
            case let .ouchEnded(side):
                renderer.setOuch(side, false)
            case let .bankGoal(_, railPoint):
                renderer.bankGoal(railPoint: railPoint, puck: sim.world.puck.position)
            case .faceoff, .challengeShot:
                renderer.clearTrail()
            case let .goal(scorer):
                renderer.goal(defender: scorer.opponent)
                renderer.clearTrail()
            default:
                break
            }
        }
        renderer.update(sim: sim, frameDt: paused ? 0 : dt)
        lock.unlock()
        if !events.isEmpty, let handler = onEvents {
            DispatchQueue.main.async { handler(events) }
        }
    }
}
