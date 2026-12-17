import SceneKit
import UIKit
import HockeyCore

/// The air hockey table: glass playing surface, rounded rails with a neon
/// lip, a recessed, lit goal pocket at each end, goal lights and a dark
/// cabinet. Scene coordinates: rink x → x, rink y → z, surface at `surfaceY`.
final class RinkNode: SCNNode {

    static let surfaceY: Float = 0.76
    static let railHeight: CGFloat = 0.04
    static let railThickness: Double = 0.06
    /// Goal recess: depth below the surface, and length behind the goal line.
    static let pocketDrop: CGFloat = 0.05
    static let pocketDepth: CGFloat = 0.13

    private var goalLights: [Side: SCNNode] = [:]

    init(rink: RinkGeometry) {
        super.init()
        name = "rink"
        let W = CGFloat(rink.width), L = CGFloat(rink.length)
        let t = CGFloat(Self.railThickness)
        let y = Self.surfaceY
        let drop = Self.pocketDrop, depth = Self.pocketDepth, rh = Self.railHeight

        // Playing surface.
        let plane = SCNPlane(width: W, height: L)
        plane.materials = [Materials.rinkSurface(rink: rink)]
        let surface = SCNNode(geometry: plane)
        surface.eulerAngles.x = -.pi / 2
        surface.position = SCNVector3(0, y, 0)
        surface.castsShadow = false
        addChildNode(surface)

        // Rails: two C-shaped halves, leaving the goal openings. They reach
        // down past the surface so the goal recesses are walled in.
        let railTop = Materials.pbr(UIColor(red: 0.045, green: 0.08, blue: 0.14, alpha: 1), metalness: 0.6, roughness: 0.3)
        let railBody = Materials.pbr(UIColor(red: 0.05, green: 0.065, blue: 0.10, alpha: 1), metalness: 0.85, roughness: 0.35)
        let lipMat = Materials.glow(Palette.cyan, intensity: 1.2)
        for s in [-1.0, 1.0] {
            let h = rh + drop + 0.01
            let shape = SCNShape(path: Self.railPath(rink: rink, side: s, thickness: Self.railThickness), extrusionDepth: h)
            shape.materials = [railTop, railBody, railBody]
            let n = SCNNode(geometry: shape)
            n.eulerAngles.x = -.pi / 2
            n.position = SCNVector3(0, y + Float(rh) - Float(h) / 2, 0)
            addChildNode(n)
            // Neon lip along the inner edge.
            let lip = SCNShape(path: Self.railPath(rink: rink, side: s, thickness: 0.009), extrusionDepth: 0.003)
            lip.materials = [lipMat]
            let ln = SCNNode(geometry: lip)
            ln.eulerAngles.x = -.pi / 2
            ln.position = SCNVector3(0, y + Float(rh) + 0.0015, 0)
            ln.castsShadow = false
            addChildNode(ln)
        }

        // Goal pockets.
        for side in Side.allCases {
            let sg = Float(side.sign)
            let color = side == .near ? Palette.cyan : Palette.violet
            let gw = CGFloat(rink.goalWidth)
            let ghw = Float(rink.goalHalfWidth)
            let hl = Float(L / 2)
            let wallH = drop + rh
            let midY = y + Float(rh - drop) / 2

            let floor = SCNNode(geometry: SCNPlane(width: gw, height: depth))
            floor.geometry?.materials = [Materials.pocketFloor(color)]
            // Image top = back wall: +z for your goal, -z for the CPU's (double sided).
            floor.eulerAngles.x = side == .near ? .pi / 2 : -.pi / 2
            floor.position = SCNVector3(0, y - Float(drop), sg * (hl + Float(depth) / 2))
            addChildNode(floor)

            let back = SCNNode(geometry: SCNPlane(width: gw, height: wallH))
            let bm = Materials.glow(color, intensity: 0.55)
            bm.isDoubleSided = true
            back.geometry?.materials = [bm]
            back.position = SCNVector3(0, midY, sg * (hl + Float(depth)))
            addChildNode(back)

            let wallMat = Materials.glow(color.mixed(with: .black, 0.82), intensity: 1)
            wallMat.isDoubleSided = true
            for sx: Float in [-1, 1] {
                let wall = SCNNode(geometry: SCNPlane(width: depth, height: wallH))
                wall.geometry?.materials = [wallMat]
                wall.eulerAngles.y = .pi / 2
                wall.position = SCNVector3(sx * ghw, midY, sg * (hl + Float(depth) / 2))
                addChildNode(wall)
                // Housing round the part of the pocket behind the rail.
                let house = SCNNode(geometry: SCNBox(width: 0.05, height: wallH + 0.01, length: depth - t + 0.02, chamferRadius: 0))
                house.geometry?.materials = [railBody]
                house.position = SCNVector3(sx * (ghw + 0.025), midY, sg * (hl + Float(t) + Float(depth - t) / 2))
                addChildNode(house)
                // Glowing posts mark the edges of the opening.
                let post = SCNNode(geometry: SCNCylinder(radius: 0.011, height: rh + 0.012))
                post.geometry?.materials = [Materials.glow(color, intensity: 1.8)]
                post.position = SCNVector3(sx * ghw, y + Float(rh + 0.012) / 2, sg * hl)
                addChildNode(post)
            }
            let backHouse = SCNNode(geometry: SCNBox(width: gw + 0.1, height: wallH + 0.01, length: 0.03, chamferRadius: 0))
            backHouse.geometry?.materials = [railBody]
            backHouse.position = SCNVector3(0, midY, sg * (hl + Float(depth) + 0.015))
            addChildNode(backHouse)
            // Goal line across the mouth.
            let line = SCNNode(geometry: SCNPlane(width: gw, height: 0.008))
            line.geometry?.materials = [Materials.glow(color, intensity: 1.4)]
            line.eulerAngles.x = -.pi / 2
            line.position = SCNVector3(0, y + 0.001, sg * hl)
            addChildNode(line)

            // Goal light: flashes on the surface in front of the goal.
            let flash = SCNNode(geometry: SCNPlane(width: gw * 3.4, height: 0.6))
            flash.geometry?.materials = [Materials.additive(color)]
            flash.eulerAngles.x = -.pi / 2
            flash.position = SCNVector3(0, y + 0.003, sg * (hl - 0.06))
            flash.opacity = 0
            flash.castsShadow = false
            addChildNode(flash)
            goalLights[side] = flash
        }

        // Cabinet: a rounded slab under the rails.
        let cw = W / 2 + t, cl = L / 2 + t, cr = CGFloat(rink.cornerRadius) + t
        let cabPath = UIBezierPath(roundedRect: CGRect(x: -cw, y: -cl, width: 2 * cw, height: 2 * cl), cornerRadius: cr)
        let cab = SCNNode(geometry: SCNShape(path: cabPath, extrusionDepth: 0.16))
        cab.geometry?.materials = [Materials.pbr(UIColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1), metalness: 0.7, roughness: 0.4)]
        cab.eulerAngles.x = -.pi / 2
        cab.position = SCNVector3(0, y - Float(drop) - 0.09, 0)
        addChildNode(cab)
        // Legs.
        let legH = CGFloat(y) - drop - 0.17
        for sx: Float in [-1, 1] {
            for sz: Float in [-1, 1] {
                let leg = SCNNode(geometry: SCNBox(width: 0.07, height: legH, length: 0.07, chamferRadius: 0.01))
                leg.geometry?.materials = [Materials.darkMetal]
                leg.position = SCNVector3(sx * Float(W / 2 - 0.05), Float(legH) / 2, sz * Float(L / 2 - 0.1))
                addChildNode(leg)
            }
        }
        // Soft under-glow on the floor.
        let pool = SCNNode(geometry: SCNPlane(width: W * 2.4, height: L * 1.6))
        pool.geometry?.materials = [Materials.additive(Palette.cyan.withAlphaComponent(0.45))]
        pool.eulerAngles.x = -.pi / 2
        pool.position = SCNVector3(0, 0.004, 0)
        pool.castsShadow = false
        addChildNode(pool)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Flash the light of the goal that was scored in.
    func flashGoal(_ defender: Side) {
        guard let n = goalLights[defender] else { return }
        n.removeAllActions()
        n.opacity = 0
        n.runAction(.sequence([
            .fadeOpacity(to: 1, duration: 0.08),
            .fadeOpacity(to: 0.4, duration: 0.2),
            .fadeOpacity(to: 1, duration: 0.12),
            .fadeOpacity(to: 0, duration: 1.0)
        ]))
    }

    /// One rail half (`side` -1 = left, +1 = right) as a closed outline in
    /// path space (path x = rink x, path y = -rink y), ready for SCNShape.
    /// `thickness` is measured outward from the playing surface's edge.
    static func railPath(rink: RinkGeometry, side s: Double, thickness t: Double) -> UIBezierPath {
        let hw = rink.halfWidth, hl = rink.halfLength, cr = rink.cornerRadius
        let g = rink.goalHalfWidth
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
            // Mirror x for the right half.
            let pt = CGPoint(x: CGFloat(s < 0 ? p.0 : -p.0), y: CGFloat(-p.1))
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.close()
        return path
    }
}
