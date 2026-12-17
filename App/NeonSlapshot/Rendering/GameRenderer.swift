import SceneKit
import UIKit
import HockeyCore

/// Owns the SceneKit scene and mirrors a `GameSimulation` into it every frame.
/// Rendering never feeds back into the simulation.
final class GameRenderer {

    enum CameraMode {
        /// Gameplay: high and nearly overhead behind your goal, the whole table in view.
        case gameplay
        /// Home screen: a fixed three-quarter view of the whole table, with a looping bank shot.
        case showcase
    }

    let scene: SCNScene
    let cameraNode = SCNNode()
    private let camera = SCNCamera()
    private let rink: RinkNode
    private let mallets: [SCNNode]
    private let puck = SCNNode()
    // Glowing trail: a ribbon through the puck's real path (rail contacts included).
    private let trailNode = SCNNode()
    private var trailPoints: [(x: Float, z: Float, age: Double)] = []
    private var trailSlap = false
    private static let trailMax = 48
    private struct TrailStyle { let life: Double; let glow: Float; let width: Float }
    private static let normalTrail = TrailStyle(life: 0.10, glow: 0.5, width: 0.55)
    private static let slapTrail = TrailStyle(life: 0.24, glow: 1.1, width: 0.85)
    // Bank goals: the puck's route since the scorer's last strike, traced briefly.
    private var route: [Vec2] = []
    private let routeNode = SCNNode()
    private var routeLife: Double = 0
    // Ouch: the slowed mallet's rim pulses hot pink; a quick white flash when it ends.
    private var ouchOn = [false, false]
    private var ouchBack: [Double] = [0, 0]
    private var malletGlow: [[SCNMaterial]] = []
    private var clock: Double = 0
    private let flashRing = SCNNode()
    private var flashLife: Double = 0
    private let physics: PhysicsConfig

    var cameraMode: CameraMode = .gameplay
    var motionEffects = true
    private var shake: Float = 0
    private var showcaseTime: Double = 0

    static let surfaceY = RinkNode.surfaceY
    static let puckHeight: CGFloat = 0.011
    /// Gameplay camera: high and nearly overhead, so the far end shrinks only
    /// ~10% and the far goal is easy to aim at.
    static let playPosition = SIMD3<Float>(0, RinkNode.surfaceY + 3.6, 0.95)
    /// Home screen camera: three-quarter view.
    static let showcasePosition = SIMD3<Float>(1.35, RinkNode.surfaceY + 1.75, 2.25)
    /// Where each camera looks; `fit` re-aims it so the table is centred.
    private var target = SIMD3<Float>(0, RinkNode.surfaceY, 0.04)
    private var position: SIMD3<Float> { cameraMode == .gameplay ? Self.playPosition : Self.showcasePosition }

    init(physics: PhysicsConfig) {
        self.physics = physics
        rink = RinkNode(rink: physics.rink)
        scene = ArenaBuilder.makeScene(rink: rink)
        let near = Self.makeMallet(color: Palette.cyan, radius: physics.malletRadius)
        let far = Self.makeMallet(color: Palette.violet, radius: physics.malletRadius)
        mallets = [near.node, far.node]
        malletGlow = [near.glow, far.glow]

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
        cameraNode.simdPosition = Self.playPosition
        cameraNode.simdLook(at: target)

        let root = scene.rootNode
        root.addChildNode(cameraNode)
        mallets.forEach { root.addChildNode($0) }
        buildPuck()
        root.addChildNode(puck)

        trailNode.castsShadow = false
        trailNode.renderingOrder = 5
        root.addChildNode(trailNode)
        routeNode.castsShadow = false
        root.addChildNode(routeNode)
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

    /// The puck: a low-profile disc in warm orange with a bright edge, so it
    /// never reads as either mallet (cyan = you, purple = CPU).
    private func buildPuck() {
        let r = CGFloat(physics.puckRadius), h = Self.puckHeight
        let body = SCNCylinder(radius: r, height: h)
        body.radialSegmentCount = 48
        body.materials = [Materials.glow(Palette.orange, intensity: 1.0),
                          Materials.glow(Palette.orange, intensity: 1.15),
                          Materials.glow(UIColor(red: 0.2, green: 0.1, blue: 0, alpha: 1))]
        let bn = SCNNode(geometry: body)
        bn.position = SCNVector3(0, Float(h) / 2, 0)
        puck.addChildNode(bn)
        let edge = SCNNode(geometry: SCNTube(innerRadius: r * 0.8, outerRadius: r, height: 0.001))
        edge.geometry?.materials = [Materials.glow(UIColor(red: 1, green: 0.89, blue: 0.69, alpha: 1), intensity: 1.7)]
        edge.position = SCNVector3(0, Float(h) + 0.0008, 0)
        puck.addChildNode(edge)
        let inner = SCNNode(geometry: SCNTube(innerRadius: r * 0.36, outerRadius: r * 0.44, height: 0.001))
        inner.geometry?.materials = [Materials.glow(UIColor(red: 1, green: 0.71, blue: 0.36, alpha: 1), intensity: 1.3)]
        inner.position = SCNVector3(0, Float(h) + 0.0006, 0)
        puck.addChildNode(inner)
        let halo = SCNNode(geometry: SCNPlane(width: r * 4, height: r * 4))
        halo.geometry?.materials = [Materials.additive(UIColor(red: 1, green: 0.63, blue: 0.24, alpha: 0.6))]
        halo.eulerAngles.x = -.pi / 2
        halo.position = SCNVector3(0, 0.002, 0)
        halo.castsShadow = false
        puck.addChildNode(halo)
    }

    private static func makeMallet(color: UIColor, radius: Double) -> (node: SCNNode, glow: [SCNMaterial]) {
        let g = SCNNode()
        let R = CGFloat(radius)
        let shell = Materials.pbr(UIColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1), metalness: 0.6, roughness: 0.3)
        let base = SCNNode(geometry: SCNCone(topRadius: R * 0.97, bottomRadius: R, height: 0.022))
        base.geometry?.materials = [shell]
        base.position = SCNVector3(0, 0.011, 0)
        g.addChildNode(base)
        let rim = SCNNode(geometry: SCNTorus(ringRadius: R * 0.93, pipeRadius: 0.007))
        let rimMat = Materials.glow(color, intensity: 1.6)
        rim.geometry?.materials = [rimMat]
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
        let capMat = Materials.glow(color, intensity: 1.4)
        cap.geometry?.materials = [capMat]
        cap.position = SCNVector3(0, 0.112, 0)
        g.addChildNode(cap)
        let glow = SCNNode(geometry: SCNPlane(width: R * 4.2, height: R * 4.2))
        glow.geometry?.materials = [Materials.additive(color.withAlphaComponent(0.55))]
        glow.eulerAngles.x = -.pi / 2
        glow.position = SCNVector3(0, 0.002, 0)
        glow.castsShadow = false
        g.addChildNode(glow)
        return (g, [rimMat, capMat])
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

    /// Every mallet hit restarts the route; a slapshot switches the trail to its bright streak.
    func malletStruck(point: Vec2, power: Double) {
        trailSlap = power > 0.85
        route = [point]
    }

    /// Rail contacts go into the trail and the route, so both bend exactly at the rail.
    func wallHit(point: Vec2) {
        let r = physics.puckRadius
        let side = GameSimulation.isSideRail(point, rink: physics.rink)
        let c = Vec2(point.x - (side ? (point.x > 0 ? r : -r) : 0), point.y - (side ? 0 : (point.y > 0 ? r : -r)))
        pushTrail(c)
        route.append(c)
    }

    func setOuch(_ side: Side, _ on: Bool) {
        if ouchOn[side.rawValue] && !on { ouchBack[side.rawValue] = 1 }
        ouchOn[side.rawValue] = on
    }

    /// Bank goal: flash the rail contact and trace the puck's route.
    func bankGoal(railPoint: Vec2, puck: Vec2) {
        flashRing.position = Vec2(railPoint.x - (railPoint.x > 0 ? 0.01 : -0.01), railPoint.y).scn(height: Self.surfaceY + 0.003)
        flashRing.geometry?.firstMaterial?.diffuse.contents = Palette.orange
        flashRing.geometry?.firstMaterial?.emission.contents = Palette.orange
        flashLife = 1
        let pts = (route + [puck]).map { SCNVector3(Float($0.x), Self.surfaceY + 0.004, Float($0.y)) }
        guard pts.count >= 2 else { return }
        var idx: [Int32] = []
        for i in 0..<(pts.count - 1) { idx += [Int32(i), Int32(i + 1)] }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: pts)],
                            elements: [SCNGeometryElement(indices: idx, primitiveType: .line)])
        let m = Materials.glow(UIColor(red: 1, green: 0.71, blue: 0.36, alpha: 1), intensity: 1.4)
        m.writesToDepthBuffer = false
        g.materials = [m]
        routeNode.geometry = g
        routeNode.opacity = 1
        routeNode.isHidden = false
        routeLife = 1
    }

    func clearTrail() {
        trailPoints.removeAll()
        trailNode.geometry = nil
    }

    private func pushTrail(_ p: Vec2) {
        if let l = trailPoints.last, hypot(Double(l.x) - p.x, Double(l.z) - p.y) < 0.004 { return }
        trailPoints.append((Float(p.x), Float(p.y), 0))
        if trailPoints.count > Self.trailMax { trailPoints.removeFirst() }
    }

    private func drawTrail(head: Vec2?) {
        let style = trailSlap ? Self.slapTrail : Self.normalTrail
        var pts = trailPoints
        if let h = head { pts.append((Float(h.x), Float(h.y), 0)) }
        let n = min(pts.count, Self.trailMax)
        guard n >= 2 else { trailNode.geometry = nil; return }
        pts = Array(pts.suffix(n))
        var verts: [SCNVector3] = [], colors: [SIMD4<Float>] = [], idx: [Int32] = []
        let y = Self.surfaceY + 0.003
        for i in 0..<n {
            let p = pts[i], a = pts[max(0, i - 1)], b = pts[min(n - 1, i + 1)]
            var dx = b.x - a.x, dz = b.z - a.z
            let L = max(1e-6, (dx * dx + dz * dz).squareRoot()); dx /= L; dz /= L
            let k = Float(max(0, 1 - p.age / style.life)) * Float(i) / Float(n - 1)
            let w = Float(physics.puckRadius) * style.width * (0.25 + 0.75 * k)
            verts += [SCNVector3(p.x - dz * w, y, p.z + dx * w), SCNVector3(p.x + dz * w, y, p.z - dx * w)]
            let c = style.glow * k
            let col = SIMD4<Float>(1.0 * c, 0.54 * c, 0.1 * c, 1)
            colors += [col, col]
            if i < n - 1 { let v = Int32(i * 2); idx += [v, v + 1, v + 2, v + 1, v + 3, v + 2] }
        }
        let colorData = colors.withUnsafeBufferPointer { Data(buffer: $0) }
        let colorSource = SCNGeometrySource(data: colorData, semantic: .color, vectorCount: colors.count,
                                            usesFloatComponents: true, componentsPerVector: 4,
                                            bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                            dataStride: MemoryLayout<SIMD4<Float>>.stride)
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), colorSource],
                            elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.white
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        g.materials = [m]
        trailNode.geometry = g
    }

    func goal(defender: Side) {
        rink.flashGoal(defender)
        if motionEffects { shake = max(shake, 0.012) }
    }

    // MARK: Frame

    func update(sim: GameSimulation, frameDt: Double) {
        let w = sim.world
        var p = w.puck.position, sp = w.puck.velocity.length, active = w.puckActive
        if cameraMode == .showcase {
            let prev = showcaseTime
            showcaseTime = (showcaseTime + frameDt).truncatingRemainder(dividingBy: Self.loop)
            let b = bankScene(showcaseTime)
            mallets[0].position = b.near.scn(height: Self.surfaceY)
            mallets[1].position = b.far.scn(height: Self.surfaceY)
            p = b.puck; sp = b.moving ? 2.4 : 0; active = true
            if prev < b.bankAt && showcaseTime >= b.bankAt {
                flashRing.position = b.bankPoint.scn(height: Self.surfaceY + 0.003)
                flashRing.geometry?.firstMaterial?.diffuse.contents = Palette.orange
                flashRing.geometry?.firstMaterial?.emission.contents = Palette.orange
                flashLife = 1
            }
            if prev < b.goalAt && showcaseTime >= b.goalAt { rink.flashGoal(.far) }
            if showcaseTime < prev { clearTrail() }
        } else {
            for (i, m) in w.mallets.enumerated() { mallets[i].position = m.position.scn(height: Self.surfaceY) }
        }
        puck.isHidden = !active
        puck.position = p.scn(height: Self.surfaceY)

        // Trail: from the real path; cleared whenever the puck is reset (never a line from the old spot).
        let style = trailSlap ? Self.slapTrail : Self.normalTrail
        for i in trailPoints.indices { trailPoints[i].age += frameDt }
        trailPoints.removeAll { $0.age > style.life }
        if let l = trailPoints.last, hypot(Double(l.x) - p.x, Double(l.z) - p.y) > 0.35 { trailPoints.removeAll() }
        if !active { trailPoints.removeAll() }
        if active && sp > 1.2 { pushTrail(p); route.append(p) }
        if sp < 2.5 { trailSlap = false }
        drawTrail(head: active && sp > 1.2 ? p : nil)
        if routeLife > 0 {
            routeLife = max(0, routeLife - frameDt / 1.4)
            routeNode.opacity = CGFloat(min(1, routeLife * 2))
            routeNode.isHidden = routeLife <= 0
        }
        // Ouch colours on the mallets.
        clock += frameDt
        for i in 0..<2 {
            let team = i == 0 ? Palette.cyan : Palette.violet
            var c = team
            if ouchOn[i] {
                let pulse = CGFloat(abs(sin(clock * 22)))
                c = UIColor(red: 1, green: 0.23, blue: 0.42, alpha: 1).mixed(with: .white, 0.25 * pulse)
            } else if ouchBack[i] > 0 {
                ouchBack[i] = max(0, ouchBack[i] - frameDt * 6)
                c = team.mixed(with: .white, CGFloat(ouchBack[i]))
            }
            for m in malletGlow[i] { m.diffuse.contents = c; m.emission.contents = c }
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
        var pos = position
        if cameraMode == .gameplay && shake > 0.0001 {
            pos += SIMD3<Float>(Float.random(in: -1...1), 0, Float.random(in: -1...1)) * shake
            shake *= 0.85
        }
        cameraNode.simdPosition = pos
        cameraNode.simdLook(at: target)
    }

    // MARK: Home screen bank shot (scripted, loops)

    static let loop = 2.6
    private func bankScene(_ t: Double) -> (puck: Vec2, moving: Bool, near: Vec2, far: Vec2, bankAt: Double, goalAt: Double, bankPoint: Vec2) {
        let rk = physics.rink, r = physics.puckRadius
        let p0 = Vec2(-0.22, 0.5), bp = Vec2(rk.halfWidth - r, -0.12), g = Vec2(0.03, -rk.halfLength - 0.07)
        let strike = 0.35, v = 2.4
        let d1 = (bp - p0).length, d2 = (g - bp).length
        let t1 = strike + d1 / v, t2 = t1 + d2 / v
        var p = p0, moving = true
        if t < strike { moving = false }
        else if t < t1 { p = p0 + (bp - p0) * ((t - strike) * v / d1) }
        else if t < t2 { p = bp + (g - bp) * ((t - t1) * v / d2) }
        else { p = g; moving = false }
        let ks = min(1, max(0, (t - strike + 0.15) / 0.3))
        let near = Vec2(p0.x - 0.1 + 0.13 * ks, p0.y + 0.15 - 0.17 * ks)
        let kf = min(1, max(0, (t - t1) / 0.6))
        let far = Vec2(-0.18 + 0.08 * kf, -rk.halfLength + 0.25)
        return (p, moving, near, far, t1, t2, Vec2(rk.halfWidth, bp.y))
    }

    // MARK: Camera fit and touch mapping (main thread)

    /// Points the table must show: the top outline (play) or the whole table down to the floor (home screen).
    private func tablePoints() -> [SIMD3<Float>] {
        let cw = Float(physics.rink.halfWidth + RinkNode.railThickness + RinkNode.apron)
        let cl = Float(RinkNode.cabinetHalfLength)
        let top = Self.surfaceY + Float(RinkNode.railHeight)
        var pts = [SIMD3<Float>(-cw, top, -cl), SIMD3<Float>(cw, top, -cl), SIMD3<Float>(-cw, top, cl), SIMD3<Float>(cw, top, cl)]
        if cameraMode == .showcase {
            pts += [SIMD3<Float>(-cw * 0.92, 0, -cl * 0.92), SIMD3<Float>(cw * 0.92, 0, -cl * 0.92),
                    SIMD3<Float>(-cw * 0.92, 0, cl * 0.92), SIMD3<Float>(cw * 0.92, 0, cl * 0.92)]
        }
        return pts
    }

    /// Aims the camera at the middle of the table and returns the table's
    /// extent in view tangent units (half width, half height).
    private func aim() -> (hx: Float, hy: Float) {
        let pos = position, pts = tablePoints()
        target = cameraMode == .gameplay ? SIMD3<Float>(0, Self.surfaceY, 0.04) : SIMD3<Float>(0, Self.surfaceY - 0.12, 0)
        var ext: (Float, Float) = (1, 1)
        for _ in 0..<5 {
            let b = Self.viewBasis(position: pos, target: target)
            let proj = pts.map { c -> (Float, Float) in
                let d = c - pos, z = simd_dot(d, b.f)
                return (simd_dot(d, b.r) / z, simd_dot(d, b.u) / z)
            }
            let x0 = proj.map(\.0).min()!, x1 = proj.map(\.0).max()!
            let y0 = proj.map(\.1).min()!, y1 = proj.map(\.1).max()!
            let dir = simd_normalize(b.f + b.r * ((x0 + x1) / 2) + b.u * ((y0 + y1) / 2))
            target = pos + dir * simd_length(target - pos)
            ext = ((x1 - x0) / 2, (y1 - y0) / 2)
        }
        return ext
    }

    /// Width / height of the table as the camera sees it. The view that shows
    /// the table should have this aspect to leave no unused space.
    func contentAspect() -> CGFloat {
        let e = aim()
        return CGFloat(e.hx / e.hy)
    }

    /// Sets the field of view so the whole table fills a view of `viewSize`,
    /// centred, with a small margin.
    func fitCamera(viewSize: CGSize) {
        guard viewSize.width > 0, viewSize.height > 0 else { return }
        let e = aim()
        let aspect = Float(viewSize.width / viewSize.height)
        let tv = max(e.hy, e.hx / aspect) * 1.015
        camera.fieldOfView = CGFloat(2 * atan(tv) * 180 / .pi)
        cameraNode.simdPosition = position
        cameraNode.simdLook(at: target)
    }

    /// Converts a point in the game view to a rink position on the table
    /// surface, for the gameplay camera (shake ignored).
    func rinkPoint(screen p: CGPoint, viewSize: CGSize) -> Vec2? {
        guard viewSize.width > 0, viewSize.height > 0 else { return nil }
        let fov = Float(camera.fieldOfView)
        let tv = tan(fov * .pi / 360), th = tv * Float(viewSize.width / viewSize.height)
        let nx = Float(p.x / viewSize.width) * 2 - 1
        let ny = 1 - Float(p.y / viewSize.height) * 2
        let pos = Self.playPosition
        let b = Self.viewBasis(position: pos, target: target)
        let dir = b.f + b.r * (nx * th) + b.u * (ny * tv)
        let planeY = Self.surfaceY + 0.02
        guard dir.y < -1e-4 else { return nil }
        let t = (planeY - pos.y) / dir.y
        let hit = pos + dir * t
        return Vec2(Double(hit.x), Double(hit.z))
    }

    private static func viewBasis(position: SIMD3<Float>, target: SIMD3<Float>) -> (f: SIMD3<Float>, r: SIMD3<Float>, u: SIMD3<Float>) {
        let f = simd_normalize(target - position)
        let r = simd_normalize(simd_cross(f, SIMD3<Float>(0, 1, 0)))
        let u = simd_cross(r, f)
        return (f, r, u)
    }
}
