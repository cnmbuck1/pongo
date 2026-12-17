import Foundation

/// 2D vector on the rink surface. `x` runs across the rink (right is
/// positive), `y` runs along it: the player's goal is at +y, the CPU's at -y.
public struct Vec2: Codable, Equatable, Hashable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    public static let zero = Vec2(0, 0)

    public var length: Double { (x * x + y * y).squareRoot() }
    public var lengthSquared: Double { x * x + y * y }

    public var normalized: Vec2 {
        let l = length
        return l > 1e-12 ? Vec2(x / l, y / l) : .zero
    }

    /// Rotated 90° counter-clockwise.
    public var perpendicular: Vec2 { Vec2(-y, x) }

    public func dot(_ o: Vec2) -> Double { x * o.x + y * o.y }

    /// Same direction, length at most `max`.
    public func clamped(maxLength max: Double) -> Vec2 {
        let l = length
        return l > max && l > 0 ? self * (max / l) : self
    }

    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public static func * (s: Double, a: Vec2) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public static func / (a: Vec2, s: Double) -> Vec2 { Vec2(a.x / s, a.y / s) }
    public static prefix func - (a: Vec2) -> Vec2 { Vec2(-a.x, -a.y) }
    public static func += (a: inout Vec2, b: Vec2) { a = a + b }
    public static func -= (a: inout Vec2, b: Vec2) { a = a - b }
    public static func *= (a: inout Vec2, s: Double) { a = a * s }

    public func distance(to o: Vec2) -> Double { (self - o).length }
}

/// The two ends of the rink. The player is `near` (bottom of the screen,
/// defends the goal at +y); the CPU is `far` (defends the goal at -y).
public enum Side: Int, Codable, CaseIterable {
    case near, far

    public var opponent: Side { self == .near ? .far : .near }

    /// +1 for near, -1 for far: the sign of y on this side's half.
    public var sign: Double { self == .near ? 1 : -1 }
}

func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(max(v, lo), hi) }
