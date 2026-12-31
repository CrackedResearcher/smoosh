import CoreGraphics

public typealias WindowID = UInt32

public enum Axis: Sendable { case horizontal, vertical }

public enum Edge: CaseIterable, Sendable {
    case left, right, top, bottom
    public var axis: Axis { self == .left || self == .right ? .horizontal : .vertical }
    var isLeading: Bool { self == .left || self == .top }
}

/// A binary split tree. All rects are in top-left-origin screen coordinates.
public indirect enum Node: Equatable, Sendable {
    case leaf(WindowID)
    case split(Axis, CGFloat, Node, Node)

    public var ids: [WindowID] {
        switch self {
        case .leaf(let id): [id]
        case .split(_, _, let a, let b): a.ids + b.ids
        }
    }

    static func divide(_ r: CGRect, _ axis: Axis, _ ratio: CGFloat, _ gap: CGFloat) -> (CGRect, CGRect, CGRect) {
        switch axis {
        case .horizontal:
            let w = max(0, r.width - gap) * ratio
            return (CGRect(x: r.minX, y: r.minY, width: w, height: r.height),
                    CGRect(x: r.minX + w, y: r.minY, width: gap, height: r.height),
                    CGRect(x: r.minX + w + gap, y: r.minY, width: max(0, r.width - gap - w), height: r.height))
        case .vertical:
            let h = max(0, r.height - gap) * ratio
            return (CGRect(x: r.minX, y: r.minY, width: r.width, height: h),
                    CGRect(x: r.minX, y: r.minY + h, width: r.width, height: gap),
                    CGRect(x: r.minX, y: r.minY + h + gap, width: r.width, height: max(0, r.height - gap - h)))
        }
    }

    public func rects(in r: CGRect, gap: CGFloat) -> [WindowID: CGRect] {
        switch self {
        case .leaf(let id): return [id: r]
        case .split(let axis, let ratio, let a, let b):
            let (ra, _, rb) = Node.divide(r, axis, ratio, gap)
            return a.rects(in: ra, gap: gap).merging(b.rects(in: rb, gap: gap)) { x, _ in x }
        }
    }

    public struct Divider: Equatable, Sendable {
        public let path: [Bool]
        public let axis: Axis
        public let rect: CGRect
        public let parent: CGRect
    }

    public func dividers(in r: CGRect, gap: CGFloat, path: [Bool] = []) -> [Divider] {
        guard case .split(let axis, let ratio, let a, let b) = self else { return [] }
        let (ra, bar, rb) = Node.divide(r, axis, ratio, gap)
        return [Divider(path: path, axis: axis, rect: bar, parent: r)]
            + a.dividers(in: ra, gap: gap, path: path + [false])
            + b.dividers(in: rb, gap: gap, path: path + [true])
    }

    public func removing(_ id: WindowID) -> Node? {
        switch self {
        case .leaf(let x): return x == id ? nil : self
        case .split(let axis, let ratio, let a, let b):
            guard let na = a.removing(id) else { return b }
            guard let nb = b.removing(id) else { return a }
            return .split(axis, ratio, na, nb)
        }
    }

    /// Puts `id` on one side of this whole node. `share` is the part the new window gets.
    public func adding(_ id: WindowID, at edge: Edge, share: CGFloat = 0.5) -> Node {
        edge.isLeading ? .split(edge.axis, share, .leaf(id), self)
                       : .split(edge.axis, 1 - share, self, .leaf(id))
    }

    public func splitting(_ target: WindowID, with id: WindowID, at edge: Edge) -> Node {
        switch self {
        case .leaf(let x): return x == target ? adding(id, at: edge) : self
        case .split(let axis, let ratio, let a, let b):
            return .split(axis, ratio, a.splitting(target, with: id, at: edge), b.splitting(target, with: id, at: edge))
        }
    }

    public func swapping(_ x: WindowID, _ y: WindowID) -> Node {
        switch self {
        case .leaf(let id): return .leaf(id == x ? y : id == y ? x : id)
        case .split(let axis, let ratio, let a, let b): return .split(axis, ratio, a.swapping(x, y), b.swapping(x, y))
        }
    }

    public func settingRatio(_ value: CGFloat, at path: ArraySlice<Bool>) -> Node {
        guard case .split(let axis, let ratio, let a, let b) = self else { return self }
        guard let step = path.first else { return .split(axis, min(0.85, max(0.15, value)), a, b) }
        let rest = path.dropFirst()
        return step ? .split(axis, ratio, a, b.settingRatio(value, at: rest))
                    : .split(axis, ratio, a.settingRatio(value, at: rest), b)
    }
}

public enum Drop: Equatable, Sendable {
    case frame(Edge)
    case tile(WindowID, Edge)
    /// Trade places with this tile.
    case swap(WindowID)
}

extension CGRect {
    public var center: CGPoint { CGPoint(x: midX, y: midY) }

    /// Which side of the rect a point leans towards, relative to the rect's proportions.
    public func nearestEdge(to p: CGPoint) -> Edge {
        let dx = (p.x - midX) / max(1, width), dy = (p.y - midY) / max(1, height)
        return abs(dx) > abs(dy) ? (dx < 0 ? .left : .right) : (dy < 0 ? .top : .bottom)
    }

    /// Gap between two rects; zero when they touch or overlap.
    public func distance(to o: CGRect) -> CGFloat {
        hypot(max(0, max(o.minX - maxX, minX - o.maxX)), max(0, max(o.minY - maxY, minY - o.maxY)))
    }

    /// Moves (and if needed shrinks) the rect so it sits inside `area`.
    public func fitted(in area: CGRect) -> CGRect {
        let w = min(width, area.width), h = min(height, area.height)
        return CGRect(x: min(max(minX, area.minX), area.maxX - w),
                      y: min(max(minY, area.minY), area.maxY - h), width: w, height: h)
    }

    /// Pushes one side outwards (positive) or inwards (negative).
    public func extended(_ edge: Edge, by d: CGFloat) -> CGRect {
        switch edge {
        case .left: CGRect(x: minX - d, y: minY, width: max(1, width + d), height: height)
        case .right: CGRect(x: minX, y: minY, width: max(1, width + d), height: height)
        case .top: CGRect(x: minX, y: minY - d, width: width, height: max(1, height + d))
        case .bottom: CGRect(x: minX, y: minY, width: width, height: max(1, height + d))
        }
    }
}
