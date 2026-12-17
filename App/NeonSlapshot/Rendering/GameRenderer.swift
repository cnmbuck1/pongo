import SceneKit
import UIKit
import HockeyCore

/// Owns the SceneKit scene and mirrors a `GameSimulation` into it every frame.
/// Rendering never feeds back into the simulation.
final class GameRenderer {

    enum CameraMode {
        /// Gameplay: high and steep behind your goal, the whole rink in view.
        case gameplay
        /// Menu: slow orbit around the table.
        case orbit
    }

    let scene: SCNScene
    let cameraNode = SCNNode()
    private let camera = SCNCamera()
    private let rink: RinkNode
    private let mallets: [SCNNode]
    private let puck = SCNNode()
    private var trail: [SCNNode] = []
    private var trailPoints: [(x: Float, z: Float, age: Double)] = []
    private let flashRing = SCNNode()
    private var flashLife: Double = 0
    private let physics: PhysicsConfig

    var cameraMode: CameraMode = .gameplay
    var motionEffects = true
    private var shake: Float = 0
    private var orbitAngle: Float = 0

    static let surfaceY = RinkNode.surfaceY
    static let puckHeight: CGFloat = 0.016
    /// Gameplay camera: high and steep, so the far end shrinks only ~20%
    /// and the far goal reads clearly.
    static let cameraPosition = SIMD3<Float>(0, RinkNode.surfaceY + 2.0, 0.5)
    static let cameraTarget = SIMD3<Float>(0, RinkNode.surfaceY, 0.1)

    init(physics: PhysicsConfig) {
        self.physics = physics
        rink = RinkNode(rink: physics.rink)
        scene = ArenaBuilder.makeScene(rink: rink)
        mallets = [Self.makeMallet(color: Palette.cyan, radius: physics.malletRadius),
                   Self.makeMallet(color: Palette.violet, radius: physics.malletRadius)]

        camera.projectionDirection = .vertical
        camera.fieldOfView = 60
        camera.zNear = 0.05
        camera.zFar = 60
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.bloomIntensity = 0.35
        camera.bloomThreshold = 1.0
        camera.bloomBlurRadius = 6
        camera.vignettingIntensity = 0.3
        camera.vignettingPower = 0.6
        cameraNode.camera = camera
        cameraNode.simdPosition = Self.cameraPosition
        cameraNode.simdLook(at: Self.cameraTarget)

        let root = scene.rootNode
        root.addChildNode(cameraNode)
        mallets.forEach { root.addChildNode($0) }
        buildPuck()
        root.addChildNode(puck)

        // Short trail: a few fading dots behind a fast puck.
        for _ in 0..<7 {
            let n = SCNNode(geometry: SCNPlane(width: 1, height: 1))
            n.geometry?.materials = [Materials.additive(UIColor(red: 1, green: 0.75, blue: 0.45, alpha: 1))]
            n.eulerAngles.x = -.pi / 2
            n.isHidden = true
            n.castsShadow = false
            root.addChildNode(n)
            trail.append(n)
        }
        // Contact flash: one ring that pops where the puck is hit.
        let tube = SCNTube(innerRadius: 0.7, outerRadius: 1, height: 0.001)
        let fm = Materials.glow(.white, intensity: 1)
        fm.blendMode = .add
        fm.writesToDepthBuffer = false
        tube.materials = [fm]
        flashRing.geometry = tube
        flashRing.isHidden = true
        flashRing.castsShadow = false
        root.addChildNode(flashRing)
    }

    // MARK: Models

    /// The puck: a bright, solid white-hot core in an orange rim, so it never
    /// reads as either mallet (cyan = you, purple = CPU).
    private func buildPuck() {
        let r = CGFloat(physics.puckRadius), h = Self.puckHeight
        let body = SCNCylinder(radius: r, height: h)
        body.radialSegmentCount = 40
        body.materials = [Materials.glow(Palette.orange, intensity: 1.1),
                          Materials.glow(.white, intensity: 1),
                          Materials.glow(UIColor(red: 0.2, green: 0.1, blue: 0, alpha: 1))]
        let bn = SCNNode(geometry: body)
        bn.position = SCNVector3(0, Float(h) / 2, 0)
        puck.addChildNode(bn)
        let core = SCNNode(geometry: SCNCylinder(radius: r * 0.62, height: 0.001))
        core.geometry?.materials = [Materials.glow(UIColor(red: 1, green: 0.96, blue: 0.86, alpha: 1), intensity: 1.6)]
        core.position = SCNVector3(0, Float(h) + 0.0008, 0)
        puck.addChildNode(core)
        let ring = SCNNode(geometry: SCNTube(innerRadius: r * 0.72, outerRadius: r * 0.98, height: 0.001))
        ring.geometry?.materials = [Materials.glow(Palette.orange, intensity: 1.5)]
        ring.position = SCNVector3(0, Float(h) + 0.0006, 0)
        puck.addChildNode(ring)
        let halo = SCNNode(geometry: SCNPlane(width: r * 5, height: r * 5))
        halo.geometry?.materials = [Materials.additive(UIColor(red: 1, green: 0.75, blue: 0.43, alpha: 0.7))]
        halo.eulerAngles.x = -.pi / 2
        halo.position = SCNVector3(0, 0.002, 0)
        halo.castsShadow = false
        puck.addChildNode(halo)
    }

    private static func makeMallet(color: UIColor, radius: Double) -> SCNNode {
        let g = SCNNode()
        let R = CGFloat(radius)
        let shell = Materials.pbr(UIColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1), metalness: 0.6, roughness: 0.3)
        let base = SCNNode(geometry: SCNCone(topRadius: R * 0.97, bottomRadius: R, height: 0.022))
        base.geometry?.materials = [shell]
        base.position = SCNVector3(0, 0.011, 0)
        g.addChildNode(base)
        let rim = SCNNode(geometry: SCNTorus(ringRadius: R * 0.93, pipeRadius: 0.007))
        rim.geometry?.materials = [Materials.glow(color, intensity: 1.6)]
        rim.position = SCNVector3(0, 0.022, 0)
        g.addChildNode(rim)
        let dome = SCNNode(geometry: SCNSphere(radius: R * 0.75))
        dome.geometry?.materials = [Materials.pbr(color, metalness: 0.3, roughness: 0.25, emission: color.mixed(with: .black, 0.65))]
        dome.scale = SCNVector3(1, 0.35, 1)
        dome.position = SCNVector3(0, 0.022, 0)
        g.addChildNode(dome)
        let stem = SCNNode(geometry: SCNCone(topRadius: R * 0.28, bottomRadius: R * 0.34, height: 0.045))
        stem.geometry?.materials = [shell]
        stem.position = SCNVector3(0, 0.05, 0)
        g.addChildNode(stem)
        let knob = SCNNode(geometry: SCNSphere(radius: R * 0.42))
        knob.geometry?.materials = [Materials.pbr(UIColor(red: 0.11, green: 0.14, blue: 0.19, alpha: 1), metalness: 0.5, roughness: 0.3)]
        knob.scale = SCNVector3(1, 0.75, 1)
        knob.position = SCNVector3(0, 0.085, 0)
        g.addChildNode(knob)
        let cap = SCNNode(geometry: SCNCylinder(radius: R * 0.2, height: 0.002))
        cap.geometry?.materials = [Materials.glow(color, intensity: 1.4)]
        cap.position = SCNVector3(0, 0.112, 0)
        g.addChildNode(cap)
        let glow = SCNNode(geometry: SCNPlane(width: R * 4.2, height: R * 4.2))
        glow.geometry?.materials = [Materials.additive(color.withAlphaComponent(0.55))]
        glow.eulerAngles.x = -.pi / 2
        glow.position = SCNVector3(0, 0.002, 0)
        glow.castsShadow = false
        g.addChildNode(glow)
        return g
    }

    // MARK: Effects (render thread)

    /// Contact: a ring pops at the point of impact, in the hitter's colour.
    func malletHit(side: Side, point: Vec2, power: Double) {
        flashRing.position = point.scn(height: Self.surfaceY + 0.003)
        if let m = flashRing.geometry?.firstMaterial {
            let c = side == .near ? Palette.cyan : Palette.violet
            m.diffuse.contents = c
            m.emission.contents = c
        }
        flashLife = 1
        if motionEffects && power > 0.75 { shake = max(shake, Float(0.004 * power)) }
    }

    func goal(defender: Side) {
        rink.flashGoal(defender)
        if motionEffects { shake = max(shake, 0.012) }
    }

    // MARK: Frame

    func update(sim: GameSimulation, frameDt: Double) {
        let w = sim.world
        for (i, m) in w.mallets.enumerated() { mallets[i].position = m.position.scn(height: Self.surfaceY) }
        puck.isHidden = !w.puckActive
        puck.position = w.puck.position.scn(height: Self.surfaceY)

        // Trail: only when fast, and short (about 0.12 s).
        let p = w.puck.position, sp = w.puck.velocity.length
        for i in trailPoints.indices { trailPoints[i].age += frameDt }
        trailPoints.removeAll { $0.age > 0.12 }
        if w.puckActive && sp > 1.5 {
            let last = trailPoints.last
            if last == nil || hypot(Double(last!.x) - p.x, Double(last!.z) - p.y) > physics.puckRadius * 0.6 {
                trailPoints.append((Float(p.x), Float(p.y), 0))
            }
            if trailPoints.count > trail.count { trailPoints.removeFirst() }
        }
        if !w.puckActive { trailPoints.removeAll() }
        for (i, n) in trail.enumerated() {
            guard i < trailPoints.count else { n.isHidden = true; continue }
            let t = trailPoints[i]
            let k = 1 - t.age / 0.12
            n.isHidden = false
            n.position = SCNVector3(t.x, Self.surfaceY + Float(Self.puckHeight) * 0.6, t.z)
            let s = Float(physics.puckRadius * 2.2 * (0.4 + 0.6 * k))
            n.scale = SCNVector3(s, s, 1)
            n.opacity = CGFloat(0.55 * k)
        }

        if flashLife > 0 {
            flashLife = max(0, flashLife - frameDt * 5)
            flashRing.isHidden = flashLife <= 0
            let r = Float(physics.puckRadius * (1 + (1 - flashLife) * 2.2))
            flashRing.scale = SCNVector3(r, 1, r)
            flashRing.opacity = CGFloat(flashLife * 0.8)
        }
        updateCamera(frameDt)
    }

    private func updateCamera(_ dt: Double) {
        switch cameraMode {
        case .gameplay:
            var pos = Self.cameraPosition
            if shake > 0.0001 {
                pos += SIMD3<Float>(Float.random(in: -1...1), 0, Float.random(in: -1...1)) * shake
                shake *= 0.85
            }
            cameraNode.simdPosition = pos
            cameraNode.simdLook(at: Self.cameraTarget)
        case .orbit:
            orbitAngle += Float(dt) * 0.12
            let r: Float = 2.5
            cameraNode.simdPosition = SIMD3<Float>(sin(orbitAngle) * r * 0.75, Self.surfaceY + 1.35, cos(orbitAngle) * r)
            cameraNode.simdLook(at: SIMD3<Float>(0, Self.surfaceY, 0))
        }
    }

    // MARK: Camera fit and touch mapping (main thread)

    /// Picks the narrowest vertical field of view that shows the whole rink,
    /// goal pockets included, between `topInset` (points from the top, below
    /// the scoreboard) and the bottom edge, with the rails inside the sides.
    func fitCamera(viewSize: CGSize, topInset: CGFloat) {
        guard viewSize.width > 0, viewSize.height > 0 else { return }
        let aspect = Float(viewSize.width / viewSize.height)
        let topLimit = Float(1 - 2 * topInset / viewSize.height)
        let ext = Float(physics.rink.halfLength) + Float(RinkNode.pocketDepth) + 0.02
        let side = Float(physics.rink.halfWidth + RinkNode.railThickness) + 0.01
        let corners = [SIMD3<Float>(-side, Self.surfaceY, -ext), SIMD3<Float>(side, Self.surfaceY, -ext),
                       SIMD3<Float>(-side, Self.surfaceY, ext), SIMD3<Float>(side, Self.surfaceY, ext)]
        let view = Self.viewBasis()
        var fov: Float = 30
        while fov < 120 {
            let tv = tan(fov * .pi / 360), th = tv * aspect
            let ok = corners.allSatisfy { c in
                let d = c - Self.cameraPosition
                let z = simd_dot(d, view.f)
                let x = simd_dot(d, view.r) / z / th
                let y = simd_dot(d, view.u) / z / tv
                return abs(x) <= 0.97 && y <= topLimit && y >= -0.97
            }
            if ok { break }
            fov += 0.5
        }
        camera.fieldOfView = CGFloat(fov)
    }

    /// Converts a point on screen to a rink position on the table surface,
    /// for the gameplay camera (shake ignored).
    func rinkPoint(screen p: CGPoint, viewSize: CGSize) -> Vec2? {
        guard viewSize.width > 0, viewSize.height > 0 else { return nil }
        let fov = Float(camera.fieldOfView)
        let tv = tan(fov * .pi / 360), th = tv * Float(viewSize.width / viewSize.height)
        let nx = Float(p.x / viewSize.width) * 2 - 1
        let ny = 1 - Float(p.y / viewSize.height) * 2
        let b = Self.viewBasis()
        let dir = b.f + b.r * (nx * th) + b.u * (ny * tv)
        let planeY = Self.surfaceY + 0.02
        guard dir.y < -1e-4 else { return nil }
        let t = (planeY - Self.cameraPosition.y) / dir.y
        let hit = Self.cameraPosition + dir * t
        return Vec2(Double(hit.x), Double(hit.z))
    }

    private static func viewBasis() -> (f: SIMD3<Float>, r: SIMD3<Float>, u: SIMD3<Float>) {
        let f = simd_normalize(cameraTarget - cameraPosition)
        let r = simd_normalize(simd_cross(f, SIMD3<Float>(0, 1, 0)))
        let u = simd_cross(r, f)
        return (f, r, u)
    }
}
