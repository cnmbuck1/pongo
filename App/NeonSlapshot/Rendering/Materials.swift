import SceneKit
import UIKit
import HockeyCore

extension Vec2 {
    /// Rink position on the table surface in scene space (rink y → scene z).
    func scn(height: Float) -> SCNVector3 { SCNVector3(Float(x), height, Float(y)) }
}

/// Reusable materials and procedural textures (no external art assets
/// except the Cnmbuck Orb from the brand kit).
enum Materials {

    static func pbr(_ color: UIColor, metalness: CGFloat = 0, roughness: CGFloat = 0.5,
                    emission: UIColor? = nil) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.metalness.contents = metalness
        m.roughness.contents = roughness
        if let e = emission { m.emission.contents = e }
        return m
    }

    /// Unlit glowing material (lines, trims, neon architecture).
    static func glow(_ color: UIColor, intensity: CGFloat = 1) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color.withAlphaComponent(1)
        m.emission.contents = color
        m.emission.intensity = intensity
        return m
    }

    static let darkMetal = pbr(Palette.charcoal, metalness: 0.9, roughness: 0.4)
    static let metalFrame = pbr(Palette.silver, metalness: 1.0, roughness: 0.28)

    /// The rink surface: dark glass with air holes, neon markings, goal
    /// creases and the Orb at centre ice. Unlit, with the shading baked in,
    /// so the surface always reads clearly whatever the arena lights do.
    static func rinkSurface(rink: RinkGeometry) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = rinkTexture(rink: rink)
        return m
    }

    /// Texture covering exactly the rink rectangle: u across (x), v along
    /// (y, far goal at the top of the image).
    static func rinkTexture(rink: RinkGeometry) -> UIImage {
        let ppm: CGFloat = 900 // pixels per metre
        let W = CGFloat(rink.width) * ppm, L = CGFloat(rink.length) * ppm
        let size = CGSize(width: W, height: L)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            // Base: deep blue glass with a soft pool of light in the middle.
            let colors = [UIColor(red: 0.07, green: 0.12, blue: 0.24, alpha: 1).cgColor,
                          UIColor(red: 0.025, green: 0.045, blue: 0.10, alpha: 1).cgColor] as CFArray
            let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            cg.drawRadialGradient(grad, startCenter: CGPoint(x: W / 2, y: L / 2), startRadius: 0,
                                  endCenter: CGPoint(x: W / 2, y: L / 2), endRadius: L * 0.62,
                                  options: [.drawsAfterEndLocation])
            // Air holes.
            UIColor(red: 0.35, green: 0.6, blue: 0.9, alpha: 0.22).setFill()
            let pitch = ppm * 0.045
            var y = pitch / 2
            while y < L {
                var x = pitch / 2
                while x < W {
                    cg.fillEllipse(in: CGRect(x: x - 2.2, y: y - 2.2, width: 4.4, height: 4.4))
                    x += pitch
                }
                y += pitch
            }
            func neon(_ color: UIColor, width: CGFloat, _ path: UIBezierPath) {
                cg.saveGState()
                cg.setShadow(offset: .zero, blur: width * 3, color: color.cgColor)
                color.setStroke()
                path.lineWidth = width
                path.stroke()
                cg.restoreGState()
                UIColor(white: 1, alpha: 0.55).setStroke()
                path.lineWidth = width * 0.3
                path.stroke()
            }
            // Centre line and circle.
            let mid = UIBezierPath()
            mid.move(to: CGPoint(x: 0, y: L / 2)); mid.addLine(to: CGPoint(x: W, y: L / 2))
            neon(Palette.white.withAlphaComponent(0.8), width: 7, mid)
            let r = ppm * 0.19
            neon(Palette.white.withAlphaComponent(0.8), width: 6,
                 UIBezierPath(ovalIn: CGRect(x: W / 2 - r, y: L / 2 - r, width: 2 * r, height: 2 * r)))
            // The Orb at centre ice, faint, so it never competes with the puck.
            if let orb = UIImage(named: GameConfig.orbAssetName) {
                let s = r * 1.4
                orb.draw(in: CGRect(x: W / 2 - s / 2, y: L / 2 - s / 2, width: s, height: s), blendMode: .normal, alpha: 0.13)
            }
            // Goal creases: violet at the CPU end (top), cyan at yours.
            let g = CGFloat(rink.goalHalfWidth) * ppm * 1.45
            let top = UIBezierPath(arcCenter: CGPoint(x: W / 2, y: 0), radius: g, startAngle: 0, endAngle: .pi, clockwise: true)
            neon(Palette.violet, width: 7, top)
            let bottom = UIBezierPath(arcCenter: CGPoint(x: W / 2, y: L), radius: g, startAngle: .pi, endAngle: 2 * .pi, clockwise: true)
            neon(Palette.cyan, width: 7, bottom)
            // Faceoff dots.
            for fy in [L * 0.29, L * 0.71] {
                (fy < L / 2 ? Palette.violet : Palette.cyan).withAlphaComponent(0.8).setFill()
                cg.fillEllipse(in: CGRect(x: W / 2 - 9, y: fy - 9, width: 18, height: 18))
            }
        }
    }

    /// Goal pocket floor: the team colour glowing at the back, dark at the
    /// mouth, so the recess reads as a lit opening. Image top = back wall.
    static func pocketFloor(_ color: UIColor) -> SCNMaterial {
        let size = CGSize(width: 64, height: 128)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [color.withAlphaComponent(0.75).cgColor, UIColor(red: 0.008, green: 0.016, blue: 0.035, alpha: 1).cgColor] as CFArray
            UIColor(red: 0.008, green: 0.016, blue: 0.035, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 128), options: [])
        }
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = img
        m.isDoubleSided = true
        return m
    }

    /// Additive glow sprite material (halos, trails, goal flashes).
    static func additive(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = radialSprite(color)
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        return m
    }

    /// Soft radial sprite for glows and particles.
    static func radialSprite(_ color: UIColor) -> UIImage {
        let size = CGSize(width: 64, height: 64)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            ctx.cgContext.drawRadialGradient(g, startCenter: CGPoint(x: 32, y: 32), startRadius: 0,
                                             endCenter: CGPoint(x: 32, y: 32), endRadius: 32, options: [])
        }
    }
}

extension UIColor {
    func mixed(with other: UIColor, _ t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: a1 + (a2 - a1) * t)
    }
}
