import Foundation

/// Harry's motion values (my-motion-style): speed 0.75, give 0.3.
public enum Motion {
    public static let speed = 0.75
    /// Seconds a spring takes to settle, before the speed setting.
    public static let response = 0.42
    /// Damping with "give" (a small slide past the spot) and without.
    public static let give = 0.86, noGive = 1.0
}

/// A damped spring that can be re-aimed mid-flight without a jump.
public struct Spring: Sendable {
    public var x: Double, v: Double = 0, target: Double
    var k = 0.0, c = 0.0

    public init(_ x: Double) { self.x = x; target = x; tune(give: false) }

    public mutating func tune(give: Bool) {
        let r = Motion.response / Motion.speed
        k = pow(2 * .pi / r, 2)
        c = 4 * .pi * (give ? Motion.give : Motion.noGive) / r
    }

    /// Sends the spring to a new target. Give is for things that travel or open, never for closing.
    public mutating func aim(_ t: Double, give: Bool) {
        guard t != target else { return }
        target = t
        tune(give: give)
    }

    public mutating func step(_ dt: Double, reduceMotion: Bool = false) {
        if reduceMotion { x = target; v = 0; return }
        let h = dt / 4
        for _ in 0..<4 {
            let a = -k * (x - target) - c * v
            v += a * h
            x += v * h
        }
    }

    public var settled: Bool { abs(x - target) < 0.01 && abs(v) < 0.01 }
}

/// Where a thrown panel would come to rest (iOS scroll deceleration).
public func project(velocity: Double, rate: Double = 0.998) -> Double {
    (velocity / 1000) * rate / (1 - rate)
}

/// Resistance when dragging past an edge: moves less the further it goes.
public func rubberBand(_ overshoot: Double, dimension: Double, constant c: Double = 0.55) -> Double {
    overshoot * dimension * c / (dimension + c * abs(overshoot))
}

/// Clamps a value to a range, with rubber-band resistance outside it.
public func soften(_ v: Double, _ lo: Double, _ hi: Double, dimension: Double) -> Double {
    if v < lo { return lo - rubberBand(lo - v, dimension: dimension) }
    if v > hi { return hi + rubberBand(v - hi, dimension: dimension) }
    return v
}
