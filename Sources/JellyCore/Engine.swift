import CoreGraphics

/// What the engine needs from the outside world. Real apps and the demo both implement this.
public protocol WindowSystem: AnyObject {
    func bounds(of id: WindowID) -> CGRect?
    func setBounds(_ r: CGRect, of id: WindowID)
    /// Usable screen area (no menu bar or Dock) around a rect.
    func area(for r: CGRect) -> CGRect
    /// True if the engine may place a window while the user is still holding it.
    var movesHeldWindow: Bool { get }
}

public struct Scene: Equatable, Sendable {
    public var frame: CGRect?
    /// Glass around the window being pulled in.
    public var skirt: CGRect?
    public var grips: [CGRect] = []
    /// Speed of a hit that happened this step, in points per second.
    public var impact: CGFloat = 0
}

public final class Engine {
    public enum Metrics {
        public static let rim: CGFloat = 12
        public static let gap: CGFloat = 12
        /// The glass starts reaching for a window from this far away.
        public static let reach: CGFloat = 140
        /// Letting go within this distance joins the frame.
        public static let capture: CGFloat = 80
        /// A tile comes loose once the pointer is this far outside the frame.
        public static let tear: CGFloat = 60
    }

    private enum Drag {
        case window(WindowID, start: CGRect, grab: CGPoint, moving: Bool)
        case divider(Node.Divider)
        case frame(start: CGRect, from: CGPoint)
    }

    public private(set) var tree: Node?
    public private(set) var frame: CGRect = .zero
    public var reduceMotion = false
    /// While true, a dragged window ignores the frame.
    public var ignoresDrag = false

    private let system: WindowSystem
    private var tiles: [WindowID: RectSpring] = [:]
    private var glass: RectSpring?
    private var skirtOwner: WindowID?
    private var skirt = Spring(0, stiffness: 260, damping: 22)
    private var drag: Drag?
    private var pointer: CGPoint = .zero
    private var magnet = Magnet()
    private var arriving: [WindowID: CGFloat] = [:]
    private var ripples: [(delay: CGFloat, id: WindowID, kick: CGVector)] = []

    /// How far the magnet has moved the held window away from the hand.
    public var heldOffset: CGVector { magnet.held }

    public init(system: WindowSystem) { self.system = system }

    public var ids: [WindowID] { tree?.ids ?? [] }
    public func contains(_ id: WindowID) -> Bool { ids.contains(id) }
    public var isIdle: Bool {
        drag == nil && magnet.isSettled && ripples.isEmpty && arriving.isEmpty && skirt.isSettled && (glass?.isSettled ?? true) && tiles.values.allSatisfy(\.isSettled)
    }

    private var content: CGRect { frame.insetBy(dx: Metrics.rim, dy: Metrics.rim) }

    private func spring(_ r: CGRect, _ stiffness: CGFloat, _ damping: CGFloat) -> RectSpring {
        RectSpring(r, stiffness: stiffness, damping: reduceMotion ? 2 * stiffness.squareRoot() : damping)
    }

    // MARK: Commands

    public func add(_ id: WindowID) {
        guard !contains(id), let b = system.bounds(of: id) else { return }
        guard let tree else {
            frame = b.insetBy(dx: -Metrics.rim, dy: -Metrics.rim).fitted(in: system.area(for: b))
            self.tree = .leaf(id)
            glass = spring(b, 230, 11)
            tiles[id] = spring(b, 300, 26)
            return
        }
        let biggest = tree.rects(in: content, gap: Metrics.gap).max { $0.value.width * $0.value.height < $1.value.width * $1.value.height }!
        let edge: Edge = biggest.value.width >= biggest.value.height ? .right : .bottom
        insert(id, bounds: b, at: tree.ids.count == 1 ? .frame(edge) : .tile(biggest.key, edge))
    }

    public func remove(_ id: WindowID) {
        guard contains(id) else { return }
        tree = tree?.removing(id)
        tiles[id] = nil
        arriving[id] = nil
        ripples.removeAll { $0.id == id }
        if tree == nil { glass = nil; frame = .zero }
    }

    public func dissolve() { ids.forEach(remove) }

    private func insert(_ id: WindowID, bounds b: CGRect, at drop: Drop) {
        guard let tree else { return }
        switch drop {
        case .tile(let target, let edge):
            self.tree = tree.splitting(target, with: id, at: edge)
        case .frame(let edge):
            let horizontal = edge.axis == .horizontal
            let want = horizontal ? b.width : b.height
            let have = horizontal ? content.width : content.height
            let area = system.area(for: frame)
            frame = frame.extended(edge, by: want + Metrics.gap).fitted(in: area)
            self.tree = tree.adding(id, at: edge, share: min(0.75, max(0.25, want / (want + have))))
        }
        launch(id, from: b)
        skirtOwner = id
        skirt.value = max(skirt.value, 0.6)
    }

    /// Lets a window fly to its slot, keeping the speed it already had.
    private func launch(_ id: WindowID, from b: CGRect) {
        tiles[id] = spring(b.moved(magnet.home * -1), 90, 14)
        tiles[id]?.push(magnet.velocity)
        arriving[id] = 0
        magnet.letGo()
    }

    /// Sends a knock through the glass and then outwards through the tiles, nearest first.
    private func hit(_ speed: CGFloat, _ direction: CGVector, from source: CGRect, skipping: WindowID?) {
        guard !reduceMotion else { return }
        let s = min(speed, 1400)
        glass?.knock(direction * (s * 0.55))
        guard let tree else { return }
        for (id, r) in tree.rects(in: content, gap: Metrics.gap) where id != skipping {
            let d = r.distance(to: source)
            ripples.append((d / 2600, id, direction * (s * 0.32 / (1 + d / 500))))
        }
    }

    // MARK: Pointer

    /// True when the point is on bare glass: the rim or a gap between tiles.
    public func isGlass(at p: CGPoint) -> Bool {
        guard let tree, frame.contains(p) else { return false }
        return !tree.rects(in: content, gap: Metrics.gap).values.contains { $0.contains(p) }
    }

    public func beginGlassDrag(at p: CGPoint) {
        pointer = p
        let bar = tree?.dividers(in: content, gap: Metrics.gap).first { $0.rect.insetBy(dx: -2, dy: -2).contains(p) }
        drag = bar.map(Drag.divider) ?? .frame(start: frame, from: p)
    }

    public func beginWindowDrag(_ id: WindowID, at p: CGPoint) {
        pointer = p
        guard tree != nil, let b = system.bounds(of: id) else { return }
        magnet.letGo()
        drag = .window(id, start: b, grab: p, moving: false)
    }

    public func movePointer(to p: CGPoint) {
        pointer = p
        switch drag {
        case .divider(let d):
            let ratio = d.axis == .horizontal
                ? (p.x - d.parent.minX - Metrics.gap / 2) / max(1, d.parent.width - Metrics.gap)
                : (p.y - d.parent.minY - Metrics.gap / 2) / max(1, d.parent.height - Metrics.gap)
            tree = tree?.settingRatio(ratio, at: d.path[...])
        case .frame(let start, let from):
            let moved = start.offsetBy(dx: p.x - from.x, dy: p.y - from.y)
            frame = moved.fitted(in: system.area(for: moved))
        default: break
        }
    }

    public func endDrag(at p: CGPoint) {
        movePointer(to: p)
        updateWindowDrag()
        defer { drag = nil; magnet.letGo() }
        guard case .window(let id, _, _, true) = drag, let b = system.bounds(of: id) else { return }
        if contains(id) {
            let others = tree?.removing(id)
            launch(id, from: b)
            if let others, let drop = drop(for: p, in: others) {
                tree = others
                switch drop {
                case .tile(let t, let e): tree = others.splitting(t, with: id, at: e)
                case .frame(let e): tree = others.adding(id, at: e, share: others.ids.count == 1 ? 0.5 : 0.35)
                }
            }
        } else if tree != nil, !ignoresDrag, frame.distance(to: b) <= Metrics.capture, let drop = drop(for: p, in: tree!) {
            insert(id, bounds: b, at: drop)
        }
    }

    private func drop(for p: CGPoint, in tree: Node) -> Drop? {
        let onBorder = !frame.insetBy(dx: 30, dy: 30).contains(p)
        if onBorder || tree.ids.count == 1 { return .frame(frame.nearestEdge(to: p)) }
        let hit = tree.rects(in: content, gap: Metrics.gap).min {
            $0.value.distance(to: CGRect(origin: p, size: .zero)) < $1.value.distance(to: CGRect(origin: p, size: .zero))
        }
        return hit.map { .tile($0.key, $0.value.nearestEdge(to: p)) }
    }

    /// Works out whether the held window is really being moved, and tears it loose if pulled far enough.
    private func updateWindowDrag() {
        guard case .window(let id, let start, let grab, var moving) = drag, let b = system.bounds(of: id) else { return }
        if !moving, abs(b.width - start.width) < 1, abs(b.height - start.height) < 1,
           hypot(b.minX - start.minX, b.minY - start.minY) > 4 { moving = true }
        drag = .window(id, start: start, grab: grab, moving: moving)
        guard moving, contains(id) else { return }
        if ids.count == 1 {
            // The only tile carries its frame along.
            frame = b.insetBy(dx: -Metrics.rim, dy: -Metrics.rim)
            tiles[id]?.snap(to: b)
        } else if !frame.insetBy(dx: -Metrics.tear, dy: -Metrics.tear).contains(pointer) {
            remove(id)
        }
    }

    // MARK: Animation

    public func tick(_ dt: CGFloat) -> Scene {
        updateWindowDrag()

        var held: WindowID?, raw: CGRect?
        if case .window(let id, let start, let grab, true) = drag {
            held = id
            raw = start.offsetBy(dx: pointer.x - grab.x, dy: pointer.y - grab.y)
        }

        // The magnet only acts on newcomers; a tile being rearranged just follows the hand.
        let isNewcomer = held != nil && tree != nil && !ignoresDrag && !contains(held!)
        let impact = magnet.step(dt, raw: isNewcomer ? raw : nil, frame: frame, reach: Metrics.reach, calm: reduceMotion)
        if let held, isNewcomer || ignoresDrag, !contains(held), let raw, system.movesHeldWindow {
            system.setBounds(raw.moved(magnet.held).rounded, of: held)
        }
        let heldBounds = held.flatMap { system.bounds(of: $0) }

        var scene = Scene()
        if let impact, let heldBounds {
            scene.impact = impact.speed
            hit(impact.speed, impact.direction, from: heldBounds, skipping: held)
        }

        var near: CGFloat = 0
        var pendingDrop: Drop?
        if let tree, let held, let b = heldBounds, !ignoresDrag, ids != [held] {
            near = max(0, 1 - frame.distance(to: b) / Metrics.reach)
            if near > 0, let rest = contains(held) ? tree.removing(held) : tree { pendingDrop = drop(for: pointer, in: rest) }
        }

        for i in ripples.indices { ripples[i].delay -= dt }
        for r in ripples where r.delay <= 0 { tiles[r.id]?.knock(r.kick) }
        ripples.removeAll { $0.delay <= 0 }

        if let tree {
            var slots = tree.rects(in: content, gap: Metrics.gap)
            var glassTarget = frame
            if isNewcomer, magnet.pull > 0 {
                // The facing side is drawn out by the pull, and the other sides give up a little to feed it.
                let towards = magnet.direction * -1, m = magnet.pull * 40
                let edge: Edge = abs(towards.dx) > abs(towards.dy) ? (towards.dx > 0 ? .right : .left) : (towards.dy > 0 ? .bottom : .top)
                glassTarget = frame.extended(edge, by: m)
                glassTarget = edge.axis == .horizontal ? glassTarget.insetBy(dx: 0, dy: m * 0.1) : glassTarget.insetBy(dx: m * 0.1, dy: 0)
            }
            if case .tile(let target, let edge) = pendingDrop, let r = slots[target], target != held {
                slots[target] = r.extended(edge, by: -min(44, 0.2 * (edge.axis == .horizontal ? r.width : r.height)) * near)
            }
            glass?.target = glassTarget
            glass?.step(dt)

            for id in tiles.keys {
                guard let slot = slots[id], id != held else { continue }
                tiles[id]!.target = slot
                if let age = arriving[id] {
                    // Starts slow and speeds up as it closes in, the way a magnet does.
                    let t = min(1, age / 0.24), k = 90 + 380 * t * t
                    tiles[id]!.setFeel(stiffness: k, damping: (reduceMotion ? 2 : 1.45) * k.squareRoot())
                    arriving[id] = age + dt
                }
                let from = tiles[id]!.value
                tiles[id]!.step(dt)
                if let age = arriving[id], tiles[id]!.error < 3 || age > 1.2 {
                    let v = tiles[id]!.value, d = CGVector(dx: v.midX - from.midX, dy: v.midY - from.midY)
                    if dt > 0, d.length / dt > 90 {
                        let speed = d.length / dt
                        scene.impact = max(scene.impact, speed)
                        hit(speed, d * (1 / d.length), from: v, skipping: id)
                    }
                    arriving[id] = nil
                    let calm = spring(v, 300, 24)
                    tiles[id]!.setFeel(stiffness: 300, damping: calm.left.damping)
                }
                let now = tiles[id]!.value.moved(magnet.home).rounded
                if system.bounds(of: id).map({ !$0.isClose(to: now, within: 0.5) }) ?? false {
                    system.setBounds(now, of: id)
                }
            }
        }

        if near > 0 { skirtOwner = held }
        skirt.target = near > 0 ? 1 : 0
        skirt.step(dt)

        scene.frame = glass?.value.moved(magnet.home)
        if let owner = skirtOwner, skirt.value > 0.02, let b = owner == held ? heldBounds : (tiles[owner]?.value.moved(magnet.home) ?? system.bounds(of: owner)) {
            var r = b.insetBy(dx: -10 * skirt.value, dy: -10 * skirt.value)
            if isNewcomer, magnet.pull > 0 {
                let d = magnet.direction
                let edge: Edge = abs(d.dx) > abs(d.dy) ? (d.dx > 0 ? .right : .left) : (d.dy > 0 ? .bottom : .top)
                r = r.extended(edge, by: 26 * magnet.pull)
            }
            scene.skirt = r
        } else if skirt.isSettled { skirtOwner = nil }
        if near == 0, let tree {
            scene.grips = tree.dividers(in: content, gap: Metrics.gap).map {
                let c = $0.rect.center
                let long = min(44, 0.3 * max($0.rect.width, $0.rect.height))
                return $0.axis == .horizontal ? CGRect(x: c.x - 2, y: c.y - long / 2, width: 4, height: long)
                                              : CGRect(x: c.x - long / 2, y: c.y - 2, width: long, height: 4)
            }
        }
        return scene
    }
}

extension CGRect {
    /// Rounds the edges rather than the size, so neighbours keep an exact gap.
    var rounded: CGRect { CGRect(x: minX.rounded(), y: minY.rounded(), width: maxX.rounded() - minX.rounded(), height: maxY.rounded() - minY.rounded()) }
    func isClose(to o: CGRect, within t: CGFloat) -> Bool {
        abs(minX - o.minX) < t && abs(minY - o.minY) < t && abs(width - o.width) < t && abs(height - o.height) < t
    }
}
