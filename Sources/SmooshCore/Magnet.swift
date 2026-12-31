import CoreGraphics

extension CGVector {
    var length: CGFloat { hypot(dx, dy) }
    static func + (a: CGVector, b: CGVector) -> CGVector { CGVector(dx: a.dx + b.dx, dy: a.dy + b.dy) }
    static func - (a: CGVector, b: CGVector) -> CGVector { CGVector(dx: a.dx - b.dx, dy: a.dy - b.dy) }
    static func * (a: CGVector, k: CGFloat) -> CGVector { CGVector(dx: a.dx * k, dy: a.dy * k) }
    func dot(_ o: CGVector) -> CGFloat { dx * o.dx + dy * o.dy }
}

extension CGRect {
    func moved(_ v: CGVector) -> CGRect { offsetBy(dx: v.dx, dy: v.dy) }
    /// Shortest vector from this rect to another; zero when they overlap.
    func gap(to o: CGRect) -> CGVector {
        CGVector(dx: o.minX > maxX ? o.minX - maxX : o.maxX < minX ? o.maxX - minX : 0,
                 dy: o.minY > maxY ? o.minY - maxY : o.maxY < minY ? o.maxY - minY : 0)
    }
}

/// Two bodies that attract each other. One hangs off the hand by a spring, the other off the frame's home position.
///
/// The pull follows an inverse-square law while the springs are linear, so there is a tipping point:
/// outside it the bodies only lean, inside it they snap shut, and separating them takes a longer tug.
struct Magnet {
    /// User setting: 1 is the tuned default.
    static var power: CGFloat = 1
    static let strength: CGFloat = 1.5e7
    static let core: CGFloat = 26          // softens the pull at zero distance
    static let maxPull: CGFloat = 10500     // sets how far you must tug to break contact
    static let contact: CGFloat = 10       // gap at which the two glass edges touch
    static let handStiffness: CGFloat = 80, handDamping: CGFloat = 6
    static let homeStiffness: CGFloat = 150, homeDamping: CGFloat = 9
    static let massRatio: CGFloat = 0.45   // the frame is heavier than the newcomer
    static let restitution: CGFloat = 0.28

    private(set) var held = CGVector.zero, home = CGVector.zero
    private var heldVelocity = CGVector.zero, homeVelocity = CGVector.zero
    /// Current pull, 0...1.
    private(set) var pull: CGFloat = 0
    private(set) var direction = CGVector.zero
    private(set) var isTouching = false

    struct Impact { let speed: CGFloat; let direction: CGVector }

    var velocity: CGVector { heldVelocity }
    var isSettled: Bool { held == .zero && home == .zero && heldVelocity == .zero && homeVelocity == .zero }

    static func pull(at gap: CGFloat, reach: CGFloat) -> CGFloat {
        guard gap < reach else { return 0 }
        let raw = strength / ((gap + core) * (gap + core))
        let fade = min(1, (reach - gap) / 40)   // no jolt when entering the field
        return min(maxPull, raw) * fade * power
    }

    mutating func letGo() { held = .zero; heldVelocity = .zero; pull = 0; isTouching = false }

    /// `raw` is where the hand is holding the window; nil when nothing magnetic is held.
    mutating func step(_ dt: CGFloat, raw: CGRect?, frame: CGRect, reach: CGFloat, calm: Bool) -> Impact? {
        let n = max(1, Int((dt / 0.002).rounded(.up))), h = dt / CGFloat(n)
        var impact: Impact?
        for _ in 0..<n {
            var force = CGVector.zero
            var normal: CGVector?
            if let raw, !raw.intersects(frame) {
                let g = raw.moved(held).gap(to: frame.moved(home)), d = g.length
                if d > 0 { direction = g * (1 / d) }
                let f = Magnet.pull(at: d, reach: reach)
                pull = f / Magnet.maxPull
                force = direction * f
                if f > 0 { normal = direction }
            } else { pull = 0; isTouching = false }

            let extra: CGFloat = calm ? 3 : 1
            heldVelocity = heldVelocity + (force - held * Magnet.handStiffness - heldVelocity * (Magnet.handDamping * extra)) * h
            homeVelocity = homeVelocity + (force * -Magnet.massRatio - home * Magnet.homeStiffness - homeVelocity * (Magnet.homeDamping * extra)) * h
            held = held + heldVelocity * h
            home = home + homeVelocity * h

            guard let normal, let raw else { continue }
            let g = raw.moved(held).gap(to: frame.moved(home))
            let depth = Magnet.contact - (g.dot(normal))
            if depth > 0, raw.gap(to: frame).length > 0 {
                let share = Magnet.massRatio / (1 + Magnet.massRatio)
                held = held - normal * (depth * (1 - share))
                home = home + normal * (depth * share)
                let closing = (heldVelocity - homeVelocity).dot(normal)
                if closing > 0 {
                    let bounce = closing > 60 ? 1 + Magnet.restitution : 1
                    heldVelocity = heldVelocity - normal * (closing * bounce * (1 - share))
                    homeVelocity = homeVelocity + normal * (closing * bounce * share)
                    if closing > 120, closing > (impact?.speed ?? 0) { impact = Impact(speed: closing, direction: normal) }
                }
                isTouching = true
            } else if depth < -14 { isTouching = false }
        }
        if raw == nil { held = .zero; heldVelocity = .zero }
        if raw == nil, home.length < 0.05, homeVelocity.length < 1 { home = .zero; homeVelocity = .zero }
        return impact
    }
}
