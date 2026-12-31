import CoreGraphics

public struct Spring: Sendable {
    public var value: CGFloat
    public var velocity: CGFloat = 0
    public var target: CGFloat
    public var stiffness: CGFloat
    public var damping: CGFloat

    public init(_ value: CGFloat, stiffness: CGFloat, damping: CGFloat) {
        self.value = value; target = value
        self.stiffness = stiffness; self.damping = damping
    }

    public mutating func step(_ dt: CGFloat) {
        // Small substeps keep stiff springs stable when a frame is late.
        let n = max(1, Int((dt / 0.004).rounded(.up))), h = dt / CGFloat(n)
        for _ in 0..<n {
            velocity += ((target - value) * stiffness - velocity * damping) * h
            value += velocity * h
        }
        if abs(target - value) < 0.05, abs(velocity) < 1 { value = target; velocity = 0 }
    }

    public var isSettled: Bool { value == target && velocity == 0 }
}

/// Springs the four sides separately, so a rect stretches like jelly instead of sliding.
public struct RectSpring: Sendable {
    var left, top, right, bottom: Spring

    public init(_ r: CGRect, stiffness: CGFloat, damping: CGFloat) {
        func s(_ v: CGFloat) -> Spring { Spring(v, stiffness: stiffness, damping: damping) }
        left = s(r.minX); top = s(r.minY); right = s(r.maxX); bottom = s(r.maxY)
    }

    public var value: CGRect {
        CGRect(x: left.value, y: top.value,
               width: max(1, right.value - left.value), height: max(1, bottom.value - top.value))
    }

    public var target: CGRect {
        get { CGRect(x: left.target, y: top.target, width: right.target - left.target, height: bottom.target - top.target) }
        set { left.target = newValue.minX; top.target = newValue.minY; right.target = newValue.maxX; bottom.target = newValue.maxY }
    }

    public mutating func snap(to r: CGRect) {
        target = r
        for k in [\RectSpring.left, \.top, \.right, \.bottom] { self[keyPath: k].value = self[keyPath: k].target; self[keyPath: k].velocity = 0 }
    }

    mutating func setFeel(stiffness: CGFloat, damping: CGFloat) {
        for k in [\RectSpring.left, \.top, \.right, \.bottom] {
            self[keyPath: k].stiffness = stiffness; self[keyPath: k].damping = damping
        }
    }

    mutating func push(_ v: CGVector) {
        left.velocity += v.dx; right.velocity += v.dx; top.velocity += v.dy; bottom.velocity += v.dy
    }

    /// A knock travelling along `v`: the side that is hit moves more than the far side, so the rect squashes.
    mutating func knock(_ v: CGVector) {
        let far: CGFloat = 0.3
        left.velocity += v.dx * (v.dx > 0 ? 1 : far); right.velocity += v.dx * (v.dx < 0 ? 1 : far)
        top.velocity += v.dy * (v.dy > 0 ? 1 : far); bottom.velocity += v.dy * (v.dy < 0 ? 1 : far)
        // Jelly keeps its volume: squashed one way, it swells the other.
        let sx = abs(v.dy) * 0.12, sy = abs(v.dx) * 0.12
        left.velocity -= sx; right.velocity += sx; top.velocity -= sy; bottom.velocity += sy
    }

    var speed: CGFloat { max(abs(left.velocity), abs(top.velocity), abs(right.velocity), abs(bottom.velocity)) }
    var error: CGFloat { max(abs(left.target - left.value), abs(top.target - top.value), abs(right.target - right.value), abs(bottom.target - bottom.value)) }

    public mutating func step(_ dt: CGFloat) {
        left.step(dt); top.step(dt); right.step(dt); bottom.step(dt)
    }

    public var isSettled: Bool { left.isSettled && top.isSettled && right.isSettled && bottom.isSettled }
}
