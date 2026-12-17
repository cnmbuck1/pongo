import SceneKit
import UIKit
import HockeyCore

/// The air hockey table: glass playing surface, rounded neon rails with a
/// goal slot at each end, goal lights and a dark cabinet with under-glow.
/// Scene coordinates: rink x → x, rink y → z, surface at `surfaceY`.
final class RinkNode: SCNNode {

    static let surfaceY: Float = 0.76
    static let railHeight: CGFloat = 0.04
    static let railThickness: Double = 0.06

    private var goalLights: [Side: SCNNode] = [:]

    init(rink: RinkGeometry) {
        super.init()
        name = "rink"
        let W = CGFloat(rink.width), L = CGFloat(rink.length)
        let t = CGFloat(Self.railThickness)
        let y = Self.surfaceY

        // Playing surface.
        let plane = SCNPlane(width: W, height: L)
        plane.materials = [Materials.rinkSurface(rink: rink)]
        let surface = SCNNode(geometry: plane)
        surface.eulerAngles.x = -.pi / 2
        surface.position = SCNVector3(0, y, 0)
        surface.castsShadow = false
        addChildNode(surface)

        // Rails: two C-shaped halves, leaving the goal slots open.
        let railTop = Materials.glow(Palette.cyan.mixed(with: .black, 0.55), intensity: 0.6)
        let railBody = Materials.pbr(UIColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1), metalness: 0.85, roughness: 0.35)
        for s in [-1.0, 1.0] {
            let shape = SCNShape(path: Self.railPath(rink: rink, side: s), extrusionDepth: Self.railHeight)
            shape.materials = [railTop, railBody, railBody]
            let n = SCNNode(geometry: shape)
            n.eulerAngles.x = -.pi / 2
            n.position = SCNVector3(0, y + Float(Self.railHeight) / 2, 0)
            addChildNode(n)
        }

        // Goal slots: a dark pocket behind each gap with a light bar that
        // flashes on a goal.
        for side in Side.allCases {
            let z = Float(side.sign) * Float(L / 2 + t / 2)
            let pocket = SCNNode(geometry: SCNBox(width: CGFloat(rink.goalWidth), height: 0.03, length: t, chamferRadius: 0))
            pocket.geometry?.materials = [Materials.pbr(UIColor(white: 0.01, alpha: 1), roughness: 0.9)]
            pocket.position = SCNVector3(0, y - 0.012, z)
            addChildNode(pocket)
            let color = side == .near ? Palette.cyan : Palette.violet
            let bar = SCNNode(geometry: SCNBox(width: CGFloat(rink.goalWidth) + 0.02, height: 0.012, length: 0.012, chamferRadius: 0.004))
            bar.geometry?.materials = [Materials.glow(color, intensity: 0.8)]
            bar.position = SCNVector3(0, y + 0.006, Float(side.sign) * Float(L / 2 + t))
            addChildNode(bar)
            let flash = SCNNode(geometry: SCNPlane(width: CGFloat(rink.goalWidth) * 3.2, height: 0.5))
            let fm = SCNMaterial()
            fm.lightingModel = .constant
            fm.diffuse.contents = Materials.radialSprite(color)
            fm.blendMode = .add
            fm.writesToDepthBuffer = false
            flash.geometry?.materials = [fm]
            flash.eulerAngles.x = -.pi / 2
            flash.position = SCNVector3(0, y + 0.002, Float(side.sign) * Float(L / 2 - 0.05))
            flash.opacity = 0
            flash.castsShadow = false
            addChildNode(flash)
            goalLights[side] = flash
        }

        // Cabinet.
        let cabinet = SCNNode(geometry: SCNBox(width: W + 2 * t, height: 0.16, length: L + 2 * t, chamferRadius: 0.03))
        cabinet.geometry?.materials = [Materials.pbr(UIColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1), metalness: 0.7, roughness: 0.4)]
        cabinet.position = SCNVector3(0, y - 0.085, 0)
        addChildNode(cabinet)
        let skirt = SCNNode(geometry: SCNBox(width: W + 2 * t + 0.01, height: 0.012, length: L + 2 * t + 0.01, chamferRadius: 0.01))
        skirt.geometry?.materials = [Materials.glow(Palette.cyan.mixed(with: .black, 0.3), intensity: 0.7)]
        skirt.position = SCNVector3(0, y - 0.15, 0)
        addChildNode(skirt)
        // Legs.
        for sx: Float in [-1, 1] {
            for sz: Float in [-1, 1] {
                let leg = SCNNode(geometry: SCNBox(width: 0.07, height: CGFloat(y) - 0.16, length: 0.07, chamferRadius: 0.01))
                leg.geometry?.materials = [Materials.darkMetal]
                leg.position = SCNVector3(sx * Float(W / 2 - 0.05), (y - 0.16) / 2, sz * Float(L / 2 - 0.1))
                addChildNode(leg)
            }
        }
        // Soft under-glow on the floor.
        let pool = SCNNode(geometry: SCNPlane(width: W * 2.2, height: L * 1.5))
        let pm = SCNMaterial()
        pm.lightingModel = .constant
        pm.diffuse.contents = Materials.radialSprite(Palette.cyan.withAlphaComponent(0.35))
        pm.blendMode = .add
        pm.writesToDepthBuffer = false
        pool.geometry?.materials = [pm]
        pool.eulerAngles.x = -.pi / 2
        pool.position = SCNVector3(0, 0.003, 0)
        pool.castsShadow = false
        addChildNode(pool)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Flash the goal light of the goal that was scored in.
    func flashGoal(_ defender: Side) {
        guard let n = goalLights[defender] else { return }
        n.removeAllActions()
        n.opacity = 0
        n.runAction(.sequence([
            .fadeOpacity(to: 1, duration: 0.08),
            .fadeOpacity(to: 0.3, duration: 0.25),
            .fadeOpacity(to: 1, duration: 0.12),
            .fadeOpacity(to: 0, duration: 0.9)
        ]))
    }

    /// One rail half (`side` -1 = left, +1 = right) as a closed outline in
    /// path space (px = rink x, py = -rink y), ready for SCNShape.
    static func railPath(rink: RinkGeometry, side s: Double) -> UIBezierPath {
        let hw = rink.halfWidth, hl = rink.halfLength, cr = rink.cornerRadius
        let g = rink.goalHalfWidth, t = railThickness
        var pts: [(Double, Double)] = []   // rink coordinates, left half
        func arc(_ cx: Double, _ cy: Double, _ r: Double, _ a0: Double, _ a1: Double) {
            let n = 12
            for i in 0...n {
                let a = a0 + (a1 - a0) * Double(i) / Double(n)
                pts.append((cx + r * cos(a), cy + r * sin(a)))
            }
        }
        // Inner edge: far post → far corner → side → near corner → near post.
        pts.append((-g, -hl))
        arc(-(hw - cr), -(hl - cr), cr, -.pi / 2, -.pi)
        arc(-(hw - cr), hl - cr, cr, .pi, .pi / 2)
        pts.append((-g, hl))
        // Outer edge back the other way.
        pts.append((-g, hl + t))
        arc(-(hw - cr), hl - cr, cr + t, .pi / 2, .pi)
        arc(-(hw - cr), -(hl - cr), cr + t, -.pi, -.pi / 2)
        pts.append((-g, -hl - t))

        let path = UIBezierPath()
        for (i, p) in pts.enumerated() {
            let q = CGPoint(x: CGFloat(-s * -p.0) * -1 * -1, y: CGFloat(-p.1))
            // Left half as built; mirror x for the right half.
            let x = CGFloat(s < 0 ? p.0 : -p.0)
            let pt = CGPoint(x: x, y: q.y)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.close()
        path.flatness = 0.001
        return path
    }
}
