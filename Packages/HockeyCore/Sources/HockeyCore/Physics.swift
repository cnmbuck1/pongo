import Foundation

/// Shape of the playing surface (metres). A rounded rectangle with a goal
/// slot in the middle of each end wall.
public struct RinkGeometry: Codable, Equatable {
    public var width: Double = 1.1
    public var length: Double = 2.0
    public var cornerRadius: Double = 0.14
    public var goalWidth: Double = 0.34

    public init() {}

    public var halfWidth: Double { width / 2 }
    public var halfLength: Double { length / 2 }
    public var goalHalfWidth: Double { goalWidth / 2 }

    /// Centre of the goal mouth defended by `side`.
    public func goalCenter(of side: Side) -> Vec2 { Vec2(0, side.sign * halfLength) }
}

/// All physical tuning in one place.
public struct PhysicsConfig: Codable, Equatable {
    public var rink = RinkGeometry()
    public var puckRadius: Double = 0.048
    public var malletRadius: Double = 0.064
    /// Fraction of normal speed kept off the rails.
    public var wallRestitution: Double = 0.88
    /// Fraction of relative normal speed kept off a mallet.
    public var malletRestitution: Double = 0.9
    /// Air-cushion drag: speed decays by exp(-airDrag · t).
    public var airDrag: Double = 0.16
    /// Hard cap on puck speed (m/s), so shots stay readable on a phone.
    public var maxPuckSpeed: Double = 6.0
    /// Fixed simulation step (s).
    public var step: Double = 1.0 / 240.0

    public init() {}
}

public struct PuckState: Codable, Equatable {
    public var position: Vec2
    public var velocity: Vec2
    public init(position: Vec2 = .zero, velocity: Vec2 = .zero) {
        self.position = position
        self.velocity = velocity
    }
}

public struct MalletState: Codable, Equatable {
    public var position: Vec2
    public var velocity: Vec2
    public init(position: Vec2 = .zero, velocity: Vec2 = .zero) {
        self.position = position
        self.velocity = velocity
    }
}

/// Something the puck touched during a step.
public enum Contact: Equatable {
    /// `speed` is the puck speed just after the hit.
    case mallet(side: Side, speed: Double, point: Vec2)
    /// `impact` is the normal speed into the rail.
    case wall(impact: Double, point: Vec2)
    /// The puck crossed the goal line of `side`'s goal.
    case goal(defender: Side)
}

/// Puck and mallets on the rink. Mallets are moved by `GameSimulation`;
/// this type moves the puck and resolves every collision.
public struct PuckWorld {
    public let config: PhysicsConfig
    public var puck = PuckState()
    public var mallets: [MalletState] = [MalletState(), MalletState()]
    /// False while the puck is off the table (after a goal).
    public var puckActive = true

    public init(config: PhysicsConfig) {
        self.config = config
        mallets[Side.near.rawValue].position = homePosition(for: .near)
        mallets[Side.far.rawValue].position = homePosition(for: .far)
    }

    public func mallet(_ side: Side) -> MalletState { mallets[side.rawValue] }

    /// Default mallet spot in front of a side's goal.
    public func homePosition(for side: Side) -> Vec2 {
        Vec2(0, side.sign * (config.rink.halfLength - 0.22))
    }

    // MARK: Mallet limits

    /// Keeps a mallet on its own half and inside the rails.
    public func constrainMallet(_ p: Vec2, side: Side) -> Vec2 {
        let r = config.rink, R = config.malletRadius
        var q = p
        q.x = clamp(q.x, -r.halfWidth + R, r.halfWidth - R)
        if side == .near {
            q.y = clamp(q.y, R, r.halfLength - R)
        } else {
            q.y = clamp(q.y, -r.halfLength + R, -R)
        }
        // Rounded corners.
        let cx = r.halfWidth - r.cornerRadius, cy = r.halfLength - r.cornerRadius
        if abs(q.x) > cx, abs(q.y) > cy {
            let c = Vec2(q.x > 0 ? cx : -cx, q.y > 0 ? cy : -cy)
            let d = q - c
            let maxD = max(0, r.cornerRadius - R)
            if d.length > maxD { q = c + d.normalized * maxD }
        }
        return q
    }

    // MARK: Step

    /// Advances the puck by `dt`. Mallets must already be at their positions
    /// for the end of this step, with `velocity` set to their motion during
    /// the step (start of step = position - velocity·dt).
    public mutating func step(dt: Double) -> [Contact] {
        guard puckActive else { return [] }
        var contacts: [Contact] = []
        let cfg = config
        let reach = cfg.malletRadius + cfg.puckRadius

        // Air drag.
        puck.velocity *= exp(-cfg.airDrag * dt)

        // Swept puck-vs-mallet: find the earliest contact in this step.
        var remaining = dt
        var alreadyHit: Set<Side> = []
        for _ in 0..<2 {
            var best: (t: Double, side: Side)?
            for side in Side.allCases where !alreadyHit.contains(side) {
                let m = mallets[side.rawValue]
                // Where the mallet is at the current point in the step.
                let mNow = m.position - m.velocity * remaining
                let d0 = puck.position - mNow
                let vrel = puck.velocity - m.velocity
                if let t = Self.firstContact(d0: d0, v: vrel, radius: reach, within: remaining) {
                    if best == nil || t < best!.t { best = (t, side) }
                }
            }
            guard let hit = best else { break }
            alreadyHit.insert(hit.side)
            puck.position += puck.velocity * hit.t
            remaining -= hit.t
            let m = mallets[hit.side.rawValue]
            let mNow = m.position - m.velocity * remaining
            var n = (puck.position - mNow).normalized
            if n == .zero { n = Vec2(0, -hit.side.sign) }
            // Separate exactly to contact distance.
            puck.position = mNow + n * reach
            let vrel = puck.velocity - m.velocity
            let vn = vrel.dot(n)
            if vn < 0 {
                puck.velocity -= n * ((1 + cfg.malletRestitution) * vn)
                // A mallet moving through the puck always leaves it moving at
                // least as fast as the mallet along the normal.
                let push = m.velocity.dot(n)
                if push > 0, puck.velocity.dot(n) < push {
                    puck.velocity += n * (push - puck.velocity.dot(n))
                }
                puck.velocity = puck.velocity.clamped(maxLength: cfg.maxPuckSpeed)
                contacts.append(.mallet(side: hit.side, speed: puck.velocity.length, point: puck.position - n * cfg.puckRadius))
            }
        }
        puck.position += puck.velocity * remaining

        // Final overlap fix (a mallet that keeps pushing after the hit).
        for side in Side.allCases {
            let m = mallets[side.rawValue]
            let d = puck.position - m.position
            if d.length < reach {
                let n = d.length > 1e-9 ? d.normalized : Vec2(0, -side.sign)
                puck.position = m.position + n * reach
                let vn = (puck.velocity - m.velocity).dot(n)
                if vn < 0 { puck.velocity -= n * vn }
            }
        }

        contacts.append(contentsOf: resolveWalls())

        // A puck pinned between a mallet and a rail: the mallet gives way.
        for side in Side.allCases {
            var m = mallets[side.rawValue]
            let d = m.position - puck.position
            if d.length < reach - 1e-6 {
                let n = d.length > 1e-9 ? d.normalized : Vec2(0, side.sign)
                m.position = constrainMallet(puck.position + n * reach, side: side)
                let vn = m.velocity.dot(-n)
                if vn > 0 { m.velocity += n * vn }
                mallets[side.rawValue] = m
            }
        }

        // Goal: the puck is fully past a goal line.
        let r = cfg.rink
        if abs(puck.position.y) > r.halfLength + cfg.puckRadius {
            let defender: Side = puck.position.y > 0 ? .near : .far
            contacts.append(.goal(defender: defender))
            puckActive = false
            puck.velocity = .zero
        }
        return contacts
    }

    /// Earliest t in [0, within] where |d0 + v t| = radius while closing, or
    /// 0 if already overlapping and closing.
    static func firstContact(d0: Vec2, v: Vec2, radius: Double, within: Double) -> Double? {
        let c = d0.lengthSquared - radius * radius
        let b = d0.dot(v)
        if c <= 0 { return b < 0 ? 0 : nil }
        let a = v.lengthSquared
        guard a > 1e-12, b < 0 else { return nil }
        let disc = b * b - a * c
        guard disc >= 0 else { return nil }
        let t = (-b - disc.squareRoot()) / a
        return (t >= 0 && t <= within) ? t : nil
    }

    private mutating func resolveWalls() -> [Contact] {
        var out: [Contact] = []
        let cfg = config, r = cfg.rink, pr = cfg.puckRadius
        var p = puck.position, v = puck.velocity
        let e = cfg.wallRestitution

        func bounce(normal n: Vec2, contact: Vec2) {
            let vn = v.dot(n)
            if vn < 0 {
                v -= n * ((1 + e) * vn)
                out.append(.wall(impact: -vn, point: contact))
            }
        }

        let cx = r.halfWidth - r.cornerRadius, cy = r.halfLength - r.cornerRadius
        if abs(p.x) > cx, abs(p.y) > cy {
            // Corner arc.
            let c = Vec2(p.x > 0 ? cx : -cx, p.y > 0 ? cy : -cy)
            let d = p - c
            let maxD = r.cornerRadius - pr
            if d.length > maxD {
                let n = -d.normalized
                p = c - n * maxD
                bounce(normal: n, contact: c - n * r.cornerRadius)
            }
        } else {
            // Side rails.
            if p.x > r.halfWidth - pr {
                p.x = r.halfWidth - pr
                bounce(normal: Vec2(-1, 0), contact: Vec2(r.halfWidth, p.y))
            } else if p.x < -r.halfWidth + pr {
                p.x = -r.halfWidth + pr
                bounce(normal: Vec2(1, 0), contact: Vec2(-r.halfWidth, p.y))
            }
            // End rails, except across the goal mouth.
            if abs(p.y) > r.halfLength - pr && abs(p.x) > r.goalHalfWidth {
                let s: Double = p.y > 0 ? 1 : -1
                // Only the rail face counts; once the puck is in the slot it
                // is handled by the posts below.
                if abs(p.y) < r.halfLength {
                    p.y = s * (r.halfLength - pr)
                    bounce(normal: Vec2(0, -s), contact: Vec2(p.x, s * r.halfLength))
                }
            }
        }
        // Goal posts (the ends of the rail at each side of the slot).
        for sx in [-1.0, 1.0] {
            for sy in [-1.0, 1.0] {
                let post = Vec2(sx * r.goalHalfWidth, sy * r.halfLength)
                let d = p - post
                if d.length < pr {
                    var n = d.normalized
                    if n == .zero { n = Vec2(-sx, 0) }
                    p = post + n * pr
                    bounce(normal: n, contact: post)
                }
            }
        }
        // Inside the goal slot: its side walls.
        if abs(p.y) > r.halfLength {
            let lim = r.goalHalfWidth - pr
            if p.x > lim { p.x = lim; if v.x > 0 { v.x = -v.x * 0.3 } }
            if p.x < -lim { p.x = -lim; if v.x < 0 { v.x = -v.x * 0.3 } }
        }
        puck.position = p
        puck.velocity = v
        return out
    }
}
