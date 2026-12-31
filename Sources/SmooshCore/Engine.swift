import CoreGraphics

/// Implemented by both real apps and the demo.
public protocol WindowSystem: AnyObject {
    func bounds(of id: WindowID) -> CGRect?
    func setBounds(_ r: CGRect, of id: WindowID)
    /// Usable screen area (no menu bar or Dock) around a rect.
    func area(for r: CGRect) -> CGRect
    /// True if the engine may place a window while the user is still holding it.
    var movesHeldWindow: Bool { get }
    /// The size of a window that cannot be resized at all, nil for ordinary windows.
    func fixedSize(of id: WindowID) -> CGSize?
}

public struct Scene: Equatable, Sendable {
    public var frame: CGRect?
    /// Glass around the window being pulled in.
    public var skirt: CGRect?
    public var grips: [CGRect] = []
    public struct Tab: Equatable, Sendable {
        public let id: WindowID, rect: CGRect, isActive: Bool
    }
    public var tabs: [Tab] = []
    public var focus: CGRect?
    public var opacity: CGFloat = 1
    /// Speed of a hit that happened this step, in points per second.
    public var impact: CGFloat = 0
    /// Where the held window will land if let go now, and how visible that hint is.
    public var landing: CGRect?
    public var landingOpacity: CGFloat = 0
    /// The gap being dragged just clicked into a half or a third.
    public var detent = false
    public var released = false
}

public final class Engine {
    public enum Metrics {
        /// User settings. `wobble` is 1 by default; 0 is stiff.
        public static var gap: CGFloat = 12
        public static var rim: CGFloat { max(8, gap) }
        public static var wobble: CGFloat = 1
        public static var pull: CGFloat {
            get { Magnet.power }
            set { Magnet.power = newValue }
        }
        /// Dropping on the top of a tile, where its title bar is, stacks instead of splitting.
        public static let titleBar: CGFloat = 40
        /// The glass starts reaching for a window from this far away.
        public static let reach: CGFloat = 140
        /// Letting go within this distance joins the frame.
        public static let capture: CGFloat = 80
        /// A tile comes loose once the pointer is this far outside the frame.
        public static let tear: CGFloat = 60
        /// Slowest throw that counts, and how far ahead of the hand it carries.
        public static let throwSpeed: CGFloat = 900
        public static let throwTime: CGFloat = 0.22
        /// The gap sticks to halves and thirds within this distance.
        public static let detent: CGFloat = 12
    }

    private enum Drag {
        case window(WindowID, start: CGRect, grab: CGPoint, moving: Bool)
        case divider(Node.Divider)
        case frame(start: CGRect, from: CGPoint)
    }

    public private(set) var arrangement: Arrangement?
    public private(set) var zoomed: WindowID?
    /// The tile the user is working in. Set by whoever watches the real window order.
    public var focused: WindowID?
    public private(set) var frame: CGRect = .zero
    public var reduceMotion = false
    public var ignoresDrag = false

    private unowned let system: WindowSystem
    private var tiles: [WindowID: RectSpring] = [:]
    private var glass: RectSpring?
    private var skirtOwner: WindowID?
    private var skirt = Spring(0, stiffness: 260, damping: 22)
    private var drag: Drag?
    private var pointer: CGPoint = .zero
    private var lastPointer: CGPoint?
    private var pointerVelocity = CGVector.zero
    private var landing: RectSpring?
    private var landingFade = Spring(0, stiffness: 420, damping: 38)
    private var atDetent = false, detentHit = false, cameLoose = false
    private var magnet = Magnet()
    private var arriving: [WindowID: CGFloat] = [:]
    private var leaving: [WindowID: RectSpring] = [:]
    private var origins: [WindowID: CGRect] = [:]
    private var minimums: [WindowID: CGSize] = [:]
    private var maximums: [WindowID: CGSize] = [:]
    private var fixed: Set<WindowID> = []
    private var rechecks: [WindowID: (due: CGFloat, asked: Bool, size: CGSize)] = [:]
    private var doubts: [WindowID: Int] = [:]
    private static let maxDoubts = 3
    private var frameAtPress = CGRect.zero
    private var slotAtPress = CGRect.zero
    private var roomAtPress = CGSize.zero
    private var refusal: [WindowID: CGFloat] = [:]
    private var firstAnswer: [WindowID: CGSize] = [:]
    private var history: [Snapshot] = []
    private var ring: RectSpring?
    private var fade = Spring(1, stiffness: 300, damping: 34)
    private var shake = Shake(anchor: .zero)
    private var clock: CGFloat = 0
    private var ripples: [(delay: CGFloat, id: WindowID, kick: CGVector)] = []

    /// How far the magnet has moved the held window away from the hand.
    public var heldOffset: CGVector { magnet.held }

    public init(system: WindowSystem) { self.system = system }

    public var tree: Node? { arrangement?.tree }
    public var ids: [WindowID] { arrangement?.ids ?? [] }
    public func contains(_ id: WindowID) -> Bool { ids.contains(id) }
    public var isIdle: Bool {
        drag == nil && magnet.isSettled && ripples.isEmpty && arriving.isEmpty && leaving.isEmpty && landingFade.isSettled && fade.isSettled
            && skirt.isSettled && (glass?.isSettled ?? true) && (ring?.isSettled ?? true) && tiles.values.allSatisfy(\.isSettled)
    }

    private var content: CGRect { content(of: frame) }
    private func content(of f: CGRect) -> CGRect { f.insetBy(dx: Metrics.rim, dy: Metrics.rim) }

    /// The tree as shown, after making room for windows that refuse to shrink.
    private func shown(_ a: Arrangement, in f: CGRect) -> Node {
        a.tree.honoring(limits(minimums, a, none: 0), limits(maximums, a, none: .infinity), in: content(of: f), gap: Metrics.gap)
    }

    /// The limit of a stack is that of its most demanding window.
    private func limits(_ known: [WindowID: CGSize], _ a: Arrangement, none: CGFloat) -> [WindowID: CGSize] {
        var out: [WindowID: CGSize] = [:]
        for leaf in a.tree.ids {
            let members = a.members(of: leaf)
            guard members.contains(where: { known[$0] != nil }) else { continue }
            let sizes = members.map { known[$0] ?? CGSize(width: none, height: none) }
            out[leaf] = CGSize(width: sizes.map(\.width).max()!, height: sizes.map(\.height).max()!)
        }
        return out
    }

    /// Makes the frame big enough for windows that will not shrink.
    private func grown(_ f: CGRect, for a: Arrangement) -> CGRect {
        let least = a.tree.minimum(limits(minimums, a, none: 0), gap: Metrics.gap)
        var r = f
        r.size.width = max(f.width, least.width + 2 * Metrics.rim)
        r.size.height = max(f.height, least.height + 2 * Metrics.rim)
        return r == f ? f : r.fitted(in: system.area(for: f))
    }

    /// A window that cannot fill its slot sits in the middle of it.
    private func placed(_ id: WindowID, in slot: CGRect) -> CGRect {
        guard let m = maximums[id] else { return slot }
        let w = min(slot.width, m.width), h = min(slot.height, m.height)
        return CGRect(x: slot.midX - w / 2, y: slot.midY - h / 2, width: w, height: h)
    }

    private func noteFixedSize(_ id: WindowID) {
        forgetLimits(id)
        guard let s = system.fixedSize(of: id) else { return }
        fixed.insert(id)
        minimums[id] = s; maximums[id] = s
    }

    private func forgetLimits(_ id: WindowID) {
        minimums[id] = nil; maximums[id] = nil
        fixed.remove(id); rechecks[id] = nil; doubts[id] = nil
    }

    /// Asks again, a little later, for the exact size a window refused. A slow app complies; a stubborn one does not move.
    private func recheckLimits() {
        guard !rechecks.isEmpty, arrangement != nil else { return }
        if drag != nil {
            for id in rechecks.keys { rechecks[id]!.due = clock + 2; rechecks[id]!.asked = false }
            return
        }
        for (id, check) in rechecks where clock >= check.due {
            guard let actual = system.bounds(of: id) else { rechecks[id] = nil; continue }
            if !check.asked {
                rechecks[id]!.due = clock + 1.2
                rechecks[id]!.asked = true
                system.setBounds(CGRect(origin: actual.origin, size: check.size).rounded, of: id)
                continue
            }
            rechecks[id] = nil
            let least = minimums[id] ?? .zero, most = maximums[id] ?? CGSize(width: CGFloat.infinity, height: .infinity)
            let shrank = actual.width < least.width - 8 || actual.height < least.height - 8
            let grew = actual.width > most.width + 8 || actual.height > most.height + 8
            if shrank { minimums[id] = nil }
            if grew { maximums[id] = nil }
            // Bounded, because a window that ties its height to its width could otherwise change its answer forever.
            doubts[id] = shrank || grew ? (doubts[id] ?? 0) + 1 : Engine.maxDoubts
        }
    }

    private var leafRects: [WindowID: CGRect] {
        guard let arrangement else { return [:] }
        return shown(arrangement, in: frame).rects(in: content, gap: Metrics.gap)
    }
    private var dividers: [Node.Divider] {
        guard let arrangement, zoomed == nil else { return [] }
        return shown(arrangement, in: frame).dividers(in: content, gap: Metrics.gap)
    }

    public func slot(of id: WindowID) -> CGRect? {
        guard let leaf = arrangement?.leaf(of: id) else { return nil }
        return (zoomed == leaf ? content : leafRects[leaf]).map { placed(id, in: $0) }
    }

    private func spring(_ r: CGRect, _ stiffness: CGFloat, _ damping: CGFloat) -> RectSpring {
        RectSpring(r, stiffness: stiffness, damping: reduceMotion ? 2 * stiffness.squareRoot() : damping / max(0.5, Metrics.wobble))
    }

    private struct Snapshot: Equatable { let arrangement: Arrangement?, frame: CGRect }

    private func remember() {
        history.append(Snapshot(arrangement: arrangement, frame: frame))
        if history.count > 30 { history.removeFirst() }
    }

    public func add(_ id: WindowID) {
        guard !contains(id), let b = system.bounds(of: id) else { return }
        remember()
        noteFixedSize(id)
        guard let arrangement else {
            origins[id] = leaving[id]?.target ?? b
            open(at: b, frame: b.insetBy(dx: -Metrics.rim, dy: -Metrics.rim).fitted(in: system.area(for: b)))
            self.arrangement = Arrangement(.leaf(id))
            tiles[id] = spring(b, 300, 26)
            leaving[id] = nil
            focused = id
            return
        }
        let biggest = leafRects.max { $0.value.width * $0.value.height < $1.value.width * $1.value.height }!
        let edge: Edge = biggest.value.width >= biggest.value.height ? .right : .bottom
        insert(id, bounds: b, at: arrangement.tree.ids.count == 1 ? .frame(edge) : .tile(biggest.key, edge))
    }

    private func open(at b: CGRect, frame f: CGRect) {
        frame = f
        glass = spring(b, 230, 11)
        fade.value = 0; fade.target = 1
    }

    /// Takes a window out. With `sendHome` it flies back to where it was before it joined.
    public func remove(_ id: WindowID, sendHome: Bool = false) {
        guard contains(id) else { return }
        if sendHome { remember() }
        detach(id, sendHome: sendHome)
    }

    private func detach(_ id: WindowID, sendHome: Bool) {
        arrangement = arrangement?.removing(id)
        if sendHome, let home = origins[id], let now = tiles[id]?.value {
            var s = spring(now, 170, 19)
            s.target = home
            leaving[id] = s
        }
        origins[id] = nil
        tiles[id] = nil
        arriving[id] = nil
        forgetLimits(id)
        refusal[id] = nil
        ripples.removeAll { $0.id == id }
        if zoomed == id { zoomed = nil }
        if focused == id { focused = nil }
        if arrangement == nil { fade.target = 0; ring = nil }
    }

    public func dissolve() {
        guard arrangement != nil else { return }
        remember()
        cameLoose = true
        for id in ids { detach(id, sendHome: true) }
    }

    public func adopt(_ next: Arrangement, frame f: CGRect) {
        remember()
        apply(next, frame: f)
    }

    private func apply(_ next: Arrangement?, frame f: CGRect) {
        guard let next = next?.renaming({ system.bounds(of: $0) == nil ? nil : $0 }) else {
            for id in ids { detach(id, sendHome: true) }
            return
        }
        zoomed = nil
        for id in ids where !next.ids.contains(id) { detach(id, sendHome: true) }
        let fresh = next.ids.filter { tiles[$0] == nil }
        if arrangement == nil || glass == nil { open(at: f.insetBy(dx: 30, dy: 30), frame: f) }
        fresh.forEach(noteFixedSize)
        arrangement = next
        frame = grown(f.fitted(in: system.area(for: f)), for: next)
        for id in fresh {
            guard let b = system.bounds(of: id) else { continue }
            origins[id] = leaving[id]?.target ?? b
            leaving[id] = nil
            launch(id, from: b)
        }
    }

    public var canUndo: Bool { !history.isEmpty }
    public func undo() {
        let now = Snapshot(arrangement: arrangement, frame: frame)
        while history.last == now { history.removeLast() }
        guard let last = history.popLast() else { return }
        apply(last.arrangement, frame: last.frame)
    }

    public func toggleZoom() {
        guard let id = focused, let leaf = arrangement?.leaf(of: id), tree!.ids.count > 1 else { return }
        zoomed = zoomed == nil ? leaf : nil
        detentHit = true
    }

    public func evenOutAll() {
        guard arrangement != nil else { return }
        remember()
        arrangement = arrangement?.with { $0.evened() }
        detentHit = true
    }

    public func neighbour(_ edge: Edge) -> WindowID? {
        guard let id = focused, let leaf = arrangement?.leaf(of: id), let from = leafRects[leaf] else { return nil }
        let ahead = leafRects.filter { other, r in
            guard other != leaf else { return false }
            switch edge {
            case .left: return r.maxX <= from.minX
            case .right: return r.minX >= from.maxX
            case .top: return r.maxY <= from.minY
            case .bottom: return r.minY >= from.maxY
            }
        }
        // Straight ahead wins over diagonal; ties go to the nearest middle, then a fixed order.
        func cost(_ e: (key: WindowID, value: CGRect)) -> (CGFloat, CGFloat, WindowID) {
            (from.distance(to: e.value), hypot(e.value.midX - from.midX, e.value.midY - from.midY), e.key)
        }
        return ahead.min { cost($0) < cost($1) }?.key
    }

    public func swapFocused(_ edge: Edge) {
        guard let id = focused, let leaf = arrangement?.leaf(of: id), let other = neighbour(edge) else { return }
        remember()
        zoomed = nil
        arrangement = arrangement?.with { $0.swapping(leaf, other) }
        [leaf, other].forEach { arriving[$0] = 0 }
    }

    public func activate(_ id: WindowID) {
        guard contains(id), arrangement?.leaf(of: id) != id else { focused = contains(id) ? id : focused; return }
        if zoomed == arrangement?.leaf(of: id) { zoomed = id }
        arrangement = arrangement?.activating(id)
        focused = id
        detentHit = true
    }

    public func nextInStack() -> WindowID? {
        guard let id = focused, let leaf = arrangement?.leaf(of: id), let m = arrangement?.members(of: leaf), m.count > 1 else { return nil }
        return m[(m.firstIndex(of: leaf)! + 1) % m.count]
    }

    /// The layout that results from a drop. The hint and the real drop share it, so they always agree.
    private func outcome(of drop: Drop, for id: WindowID, bounds b: CGRect) -> (Arrangement, CGRect)? {
        guard let arrangement else { return nil }
        let isTile = arrangement.ids.contains(id)
        guard let rest = isTile ? arrangement.removing(id) : arrangement else { return nil }
        func fit(_ a: Arrangement, _ f: CGRect) -> (Arrangement, CGRect) { (a, grown(f, for: a)) }
        switch drop {
        case .swap(let t):
            return isTile ? fit(arrangement.with { $0.swapping(id, t) }, frame) : nil
        case .stack(let t):
            return fit(rest.stacking(id, on: t), frame)
        case .tile(let t, let edge):
            return fit(rest.with { $0.splitting(t, with: id, at: edge) }, frame)
        case .frame(let edge):
            if isTile { return fit(rest.with { $0.adding(id, at: edge, share: rest.tree.ids.count == 1 ? 0.5 : 0.35) }, frame) }
            let horizontal = edge.axis == .horizontal
            let want = horizontal ? b.width : b.height
            let have = horizontal ? content.width : content.height
            return fit(rest.with { $0.adding(id, at: edge, share: min(0.75, max(0.25, want / (want + have)))) },
                    frame.extended(edge, by: want + Metrics.gap).fitted(in: system.area(for: frame)))
        }
    }

    private func insert(_ id: WindowID, bounds b: CGRect, at drop: Drop) {
        guard let next = outcome(of: drop, for: id, bounds: b) else { return }
        origins[id] = leaving[id]?.target ?? origins[id] ?? b
        leaving[id] = nil
        zoomed = nil
        (arrangement, frame) = next
        focused = id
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
        let s = min(speed, 1400) * Metrics.wobble
        glass?.knock(direction * (s * 0.55))
        for (leaf, r) in leafRects where leaf != skipping {
            let d = r.distance(to: source)
            for id in arrangement?.members(of: leaf) ?? [] {
                ripples.append((d / 2600, id, direction * (s * 0.32 / (1 + d / 500))))
            }
        }
    }

    /// True when the point is on bare glass: the rim or a gap between tiles.
    public func isGlass(at p: CGPoint) -> Bool {
        guard arrangement != nil, frame.contains(p) else { return false }
        if let zoomed { return !placed(zoomed, in: content).contains(p) }
        return !leafRects.contains { placed($0.key, in: $0.value).contains(p) }
    }

    private var tabs: [Scene.Tab] {
        guard let arrangement else { return [] }
        return leafRects.filter { zoomed == nil || zoomed == $0.key }.flatMap { leaf, r -> [Scene.Tab] in
            let m = arrangement.members(of: leaf)
            guard m.count > 1 else { return [] }
            let top = zoomed == nil ? r : content
            let step = min(34, top.width / CGFloat(m.count)), x = top.midX - step * CGFloat(m.count) / 2
            return m.enumerated().map { i, id in
                Scene.Tab(id: id, rect: CGRect(x: x + step * CGFloat(i) + 3, y: top.minY - Metrics.gap / 2 - 2.5, width: step - 6, height: 5), isActive: id == leaf)
            }
        }.sorted { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
    }

    public func tab(at p: CGPoint) -> WindowID? { tabs.first { $0.rect.insetBy(dx: -3, dy: -5).contains(p) }?.id }

    private func divider(at p: CGPoint) -> Node.Divider? { dividers.first { $0.rect.insetBy(dx: -2, dy: -2).contains(p) } }

    public func beginGlassDrag(at p: CGPoint) {
        pointer = p
        remember()
        shake = Shake(anchor: p)
        drag = divider(at: p).map(Drag.divider) ?? .frame(start: frame, from: p)
    }

    public func evenOut(at p: CGPoint) {
        guard let bar = divider(at: p) else { return }
        remember()
        arrangement = arrangement?.with { $0.settingRatio(0.5, at: bar.path[...]) }
        detentHit = true
    }

    public func beginWindowDrag(_ id: WindowID, at p: CGPoint) {
        pointer = p
        guard arrangement != nil, let b = system.bounds(of: id) else { return }
        magnet.letGo()
        frameAtPress = frame
        slotAtPress = arrangement?.leaf(of: id).flatMap { leafRects[$0] } ?? b
        let own = placed(id, in: slotAtPress)
        roomAtPress = CGSize(width: slotAtPress.width - own.width, height: slotAtPress.height - own.height)
        if contains(id) { focused = id } else { noteFixedSize(id) }
        drag = .window(id, start: b, grab: p, moving: false)
    }

    public func movePointer(to p: CGPoint) {
        pointer = p
        switch drag {
        case .divider(let d):
            var ratio = d.axis == .horizontal
                ? (p.x - d.parent.minX - Metrics.gap / 2) / max(1, d.parent.width - Metrics.gap)
                : (p.y - d.parent.minY - Metrics.gap / 2) / max(1, d.parent.height - Metrics.gap)
            let length = (d.axis == .horizontal ? d.parent.width : d.parent.height) - Metrics.gap
            let stop = [1.0 / 3, 0.5, 2.0 / 3].first { abs($0 - ratio) * length < Metrics.detent }
            if let stop { ratio = stop; if !atDetent { detentHit = true } }
            atDetent = stop != nil
            arrangement = arrangement?.with { $0.settingRatio(ratio, at: d.path[...]) }
        case .frame(let start, let from):
            let moved = start.offsetBy(dx: p.x - from.x, dy: p.y - from.y)
            frame = moved.fitted(in: system.area(for: moved))
            if shake.feel(p, at: clock) {
                drag = nil
                dissolve()
                // Undo should return to where the shake began, not to mid-shake.
                history.removeLast()
            }
        default: break
        }
    }

    public func endDrag(at p: CGPoint) {
        movePointer(to: p)
        updateWindowDrag()
        defer { drag = nil; magnet.letGo() }
        guard case .window(let id, let start, _, let moving) = drag, let b = system.bounds(of: id) else { return }
        guard moving else {
            // Drop any limit learned earlier: this window has just shown what size it accepts.
            if contains(id), b.size != start.size, !fixed.contains(id) {
                minimums[id] = nil
                if zoomed != nil { maximums[id] = nil }
            }
            return
        }
        if contains(id) {
            guard ids.count > 1 else { return }
            let next = drop(for: p, holding: id).flatMap { outcome(of: $0, for: id, bounds: b) }
            if next != nil { remember(); zoomed = nil }
            launch(id, from: b)
            if let next { (arrangement, frame) = next }
        } else {
            defer { if !contains(id) { forgetLimits(id) } }
            let home = origins.removeValue(forKey: id) ?? start
            guard arrangement != nil, !ignoresDrag, let drop = drop(for: p, holding: id) else { return }
            let thrown = !(frame.distance(to: b) <= Metrics.capture) && isThrown(b)
            guard thrown || frame.distance(to: b) <= Metrics.capture else { return }
            let carry = pointerVelocity
            remember()
            origins[id] = home
            insert(id, bounds: b, at: drop)
            if thrown { tiles[id]?.push(carry * 0.6) }
        }
    }

    /// Lets go without dropping, for when the system never tells us the button came up.
    public func cancelDrag() {
        if case .window(let id, _, _, true) = drag, contains(id), let b = system.bounds(of: id) { launch(id, from: b) }
        drag = nil
        ignoresDrag = false
        magnet.letGo()
    }

    /// Brings the frame back into view after displays change.
    public func refit() {
        guard arrangement != nil else { return }
        frame = frame.fitted(in: system.area(for: frame))
        ids.forEach(noteFixedSize)
    }

    /// Drops the frame and leaves every window where it is.
    public func abandon() {
        guard arrangement != nil else { return }
        cancelDrag()
        for id in ids { detach(id, sendHome: false) }
        history = []
    }

    private func isThrown(_ b: CGRect) -> Bool {
        guard pointerVelocity.length > Metrics.throwSpeed else { return false }
        return stride(from: 0.2, through: 1, by: 0.2).contains {
            frame.distance(to: b.moved(pointerVelocity * (Metrics.throwTime * $0))) <= Metrics.capture / 2
        }
    }

    private func drop(for p: CGPoint, holding id: WindowID) -> Drop? {
        guard let arrangement else { return nil }
        let isTile = arrangement.ids.contains(id)
        // The other tiles are out of sight behind a zoomed one, so nothing can be aimed at them.
        if zoomed != nil { return isTile ? nil : .frame(frame.nearestEdge(to: p)) }
        let rects = leafRects
        for (leaf, r) in rects where leaf != id && r.contains(p) {
            if p.y < r.minY + Metrics.titleBar { return .stack(leaf) }
            if isTile, r.insetBy(dx: r.width * 0.28, dy: r.height * 0.28).contains(p) { return .swap(leaf) }
        }
        // Hovering its own slot puts it back.
        if isTile, let own = rects[id], own.contains(p) { return nil }
        guard let rest = isTile ? arrangement.removing(id) : arrangement else { return nil }
        let onBorder = !frame.insetBy(dx: 30, dy: 30).contains(p)
        if onBorder || rest.tree.ids.count == 1 { return .frame(frame.nearestEdge(to: p)) }
        let point = CGRect(origin: p, size: .zero)
        let nearest = shown(rest, in: frame).rects(in: content, gap: Metrics.gap).min { $0.value.distance(to: point) < $1.value.distance(to: point) }
        return nearest.map { .tile($0.key, $0.value.nearestEdge(to: p)) }
    }

    /// A press only counts as a move once the origin shifts and the size does not; otherwise it is a click or a resize.
    private func updateWindowDrag() {
        guard case .window(let id, let start, let grab, var moving) = drag, let b = system.bounds(of: id) else { return }
        let sameSize = abs(b.width - start.width) < 1 && abs(b.height - start.height) < 1
        if !moving, sameSize, hypot(b.minX - start.minX, b.minY - start.minY) > 4, hypot(pointer.x - grab.x, pointer.y - grab.y) > 2 {
            moving = true
            // Caught in mid-flight: remember where it was heading.
            if let flight = leaving.removeValue(forKey: id) { origins[id] = flight.target }
        }
        drag = .window(id, start: start, grab: grab, moving: moving)
        guard contains(id) else { return }
        if !moving {
            if !sameSize { followResize(id, from: start, to: b) }
        } else if ids.count == 1 {
            frame = b.insetBy(dx: -Metrics.rim, dy: -Metrics.rim)
            tiles[id]?.snap(to: b)
        } else if !frame.insetBy(dx: -Metrics.tear, dy: -Metrics.tear).contains(pointer) {
            remember()
            detach(id, sendHome: false)
            cameLoose = true
        }
    }

    /// The user is pulling a tile's own edge: move the matching gap, or the frame itself on an outer edge.
    private func followResize(_ id: WindowID, from start: CGRect, to b: CGRect) {
        guard let leaf = arrangement?.leaf(of: id), let slot = leafRects[leaf], zoomed == nil else { return }
        for edge in Edge.allCases where abs(b.side(edge) - start.side(edge)) > 1 {
            // A centred window has room to spare, so it can change size without moving anything else.
            if var most = maximums[id] {
                let horizontal = edge.axis == .horizontal
                let limited = horizontal ? most.width.isFinite : most.height.isFinite
                let fits = horizontal ? b.width <= slot.width : b.height <= slot.height
                if horizontal { most.width = fits && limited ? b.width : .infinity } else { most.height = fits && limited ? b.height : .infinity }
                maximums[id] = most
                if limited && fits { continue }
            }
            let bar = dividers.first {
                guard $0.axis == edge.axis else { return false }
                let touches = edge == .left || edge == .top ? $0.rect.side(edge == .left ? .right : .bottom) : $0.rect.side(edge == .right ? .left : .top)
                let overlaps = edge.axis == .horizontal ? $0.parent.minY <= slot.midY && slot.midY <= $0.parent.maxY : $0.parent.minX <= slot.midX && slot.midX <= $0.parent.maxX
                return overlaps && abs(touches - slot.side(edge)) < 1.5
            }
            let horizontal = edge.axis == .horizontal
            let outward: CGFloat = edge.isLeading ? -1 : 1
            var side = b.side(edge)
            if (horizontal ? roomAtPress.width : roomAtPress.height) > 1.5 {
                // It was centred with room around it, so only what no longer fits pushes the edge out.
                let excess = horizontal ? b.width - slotAtPress.width : b.height - slotAtPress.height
                side = slotAtPress.side(edge) + max(0, excess) * outward
            }
            if let bar {
                let start = horizontal ? bar.parent.minX : bar.parent.minY
                let length = (horizontal ? bar.parent.width : bar.parent.height) - Metrics.gap
                let first = side - start - (edge.isLeading ? Metrics.gap : 0)
                arrangement = arrangement?.with { $0.settingRatio(first / max(1, length), at: bar.path[...]) }
            } else {
                let past = (side - slotAtPress.side(edge)) * outward
                let now = (frame.side(edge) - frameAtPress.side(edge)) * outward
                let bars = dividers.filter { $0.axis == edge.axis }.sorted { $0.path.count < $1.path.count }
                frame = frame.extended(edge, by: past - now)
                // Hold the gaps still, so the pulled window takes the whole change and its neighbours none.
                for old in bars {
                    guard let parent = dividers.first(where: { $0.path == old.path })?.parent else { continue }
                    let from = horizontal ? old.rect.minX - parent.minX : old.rect.minY - parent.minY
                    let length = (horizontal ? parent.width : parent.height) - Metrics.gap
                    arrangement = arrangement?.with { $0.settingRatio(from / max(1, length), at: old.path[...]) }
                }
            }
        }
        tiles[id]?.snap(to: b)
    }

    /// Notices windows that will not shrink to their slot and makes room for them.
    private func learnMinimum(_ id: WindowID, wanted: CGRect, actual: CGRect, dt: CGFloat) -> Bool {
        let waited = (refusal[id] ?? 0) + dt
        refusal[id] = waited
        // Slow apps need a moment before a mismatch means "no", so it takes the same answer twice.
        if waited > 0.6, waited - dt <= 0.6 { firstAnswer[id] = actual.size }
        if waited > 0.95, waited - dt <= 0.95, firstAnswer.removeValue(forKey: id) == actual.size, let arrangement {
            // A window that fills the screen is maximised, not picky.
            let area = system.area(for: frame)
            let tooWide = actual.width > wanted.width + 8 && actual.width < area.width * 0.85
            let tooTall = actual.height > wanted.height + 8 && actual.height < area.height * 0.85
            if tooWide || tooTall {
                var m = minimums[id] ?? .zero
                if tooWide { m.width = actual.width }
                if tooTall { m.height = actual.height }
                minimums[id] = m
                frame = grown(frame, for: arrangement)
            }
            // A generous margin, because terminals round their size down to whole characters.
            let tooNarrow = actual.width < wanted.width - 40, tooShort = actual.height < wanted.height - 40
            if tooNarrow || tooShort {
                var m = maximums[id] ?? CGSize(width: CGFloat.infinity, height: .infinity)
                if tooNarrow { m.width = actual.width }
                if tooShort { m.height = actual.height }
                maximums[id] = m
            }
            if tooWide || tooTall || tooNarrow || tooShort, doubts[id] ?? 0 < Engine.maxDoubts { rechecks[id] = (clock + 2, false, wanted.size) }
        }
        // Ask again a few times, then accept what the app chose.
        return waited < 1 && Int(waited * 6) != Int((waited - dt) * 6)
    }

    /// True while a window has not yet taken the size it was given.
    public var isWaitingForWindows: Bool { !rechecks.isEmpty || refusal.values.contains { $0 < 1 } }

    public func tick(_ dt: CGFloat) -> Scene {
        clock += dt
        updateWindowDrag()
        recheckLimits()

        if dt > 0 {
            if drag != nil, let last = lastPointer {
                let v = CGVector(dx: (pointer.x - last.x) / dt, dy: (pointer.y - last.y) / dt)
                pointerVelocity = pointerVelocity + (v - pointerVelocity) * min(1, dt * 28)
            } else { pointerVelocity = .zero }
            lastPointer = drag == nil ? nil : pointer
        }
        let wasTouching = magnet.isTouching

        var held: WindowID?, raw: CGRect?
        if case .window(let id, let start, let grab, true) = drag {
            held = id
            raw = start.offsetBy(dx: pointer.x - grab.x, dy: pointer.y - grab.y)
        }

        // The magnet only acts on newcomers; a tile being rearranged just follows the hand.
        let isNewcomer = held != nil && arrangement != nil && !ignoresDrag && !contains(held!)
        let impact = magnet.step(dt, raw: isNewcomer ? raw : nil, frame: frame, reach: Metrics.reach, calm: reduceMotion)
        if let held, isNewcomer || ignoresDrag, !contains(held), let raw, system.movesHeldWindow {
            system.setBounds(raw.moved(magnet.held).rounded, of: held)
        }
        let heldBounds = held.flatMap { system.bounds(of: $0) }

        var scene = Scene()
        scene.detent = detentHit
        scene.released = cameLoose || (wasTouching && !magnet.isTouching && isNewcomer && !frame.intersects(raw ?? .zero))
        detentHit = false; cameLoose = false
        if let impact, let heldBounds {
            scene.impact = impact.speed
            hit(impact.speed, impact.direction, from: heldBounds, skipping: held)
        }

        var near: CGFloat = 0
        var pendingDrop: Drop?
        if arrangement != nil, let held, let b = heldBounds, !ignoresDrag, ids != [held] {
            near = max(0, 1 - frame.distance(to: b) / Metrics.reach)
            if near > 0 { pendingDrop = drop(for: pointer, holding: held) }

            if frame.distance(to: b) <= Metrics.capture, let pendingDrop, let next = outcome(of: pendingDrop, for: held, bounds: b),
               let slot = shown(next.0, in: next.1).rects(in: content(of: next.1), gap: Metrics.gap)[held].map({ placed(held, in: $0) }) {
                if landing == nil || landingFade.value < 0.02 { landing = spring(slot.insetBy(dx: 18, dy: 18), 380, 30) }
                landing?.target = slot
                landingFade.target = 1
            } else { landingFade.target = 0 }
        } else { landingFade.target = 0 }
        landing?.step(dt)
        landingFade.step(dt)
        if landingFade.isSettled, landingFade.value == 0 { landing = nil }
        scene.landing = landing?.value
        scene.landingOpacity = min(1, max(0, landingFade.value))

        for i in ripples.indices { ripples[i].delay -= dt }
        for r in ripples where r.delay <= 0 { tiles[r.id]?.knock(r.kick) }
        ripples.removeAll { $0.delay <= 0 }

        var pressed: WindowID?
        if case .window(let id, _, _, _) = drag { pressed = id }

        if let arrangement {
            var slots = leafRects
            if let zoomed { slots[zoomed] = content }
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
            for leaf in arrangement.tree.ids { let slot = slots[leaf]!; for id in arrangement.members(of: leaf) { slots[id] = placed(id, in: slot) } }

            for id in tiles.keys {
                guard let slot = slots[id], id != held, id != pressed else { continue }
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
                guard let actual = system.bounds(of: id), !actual.isClose(to: now, within: 0.5) else {
                    refusal[id] = nil
                    if let m = minimums[id], now.width < m.width - 1 || now.height < m.height - 1 { minimums[id] = nil }
                    continue
                }
                if fixed.contains(id), actual.size != maximums[id] {
                    minimums[id] = actual.size; maximums[id] = actual.size
                    frame = grown(frame, for: arrangement)
                }
                if rechecks[id]?.asked == true {
                    if tiles[id]!.isSettled { continue }
                    rechecks[id]!.due = clock + 2; rechecks[id]!.asked = false
                }
                if !tiles[id]!.isSettled || !magnet.isSettled { refusal[id] = nil; system.setBounds(now, of: id) }
                else if learnMinimum(id, wanted: now, actual: actual, dt: dt) { system.setBounds(now, of: id) }
            }
        }

        glass?.step(dt)
        fade.step(dt)
        if arrangement == nil, fade.isSettled { glass = nil }

        for id in leaving.keys {
            leaving[id]!.step(dt)
            system.setBounds(leaving[id]!.value.rounded, of: id)
            if leaving[id]!.isSettled { leaving[id] = nil }
        }

        if let id = focused, id != held, let r = tiles[id]?.value.moved(magnet.home), let slot = slot(of: id) {
            if ring == nil { ring = spring(r, 420, 32) }
            ring!.target = slot
            ring!.step(dt)
            scene.focus = ring!.value.moved(magnet.home)
        } else { ring = nil }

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
        scene.opacity = min(1, max(0, fade.value))
        if near == 0, arrangement != nil {
            scene.tabs = tabs
            scene.grips = dividers.map {
                let c = $0.rect.center
                let long = min(44, 0.3 * max($0.rect.width, $0.rect.height))
                return $0.axis == .horizontal ? CGRect(x: c.x - 2, y: c.y - long / 2, width: 4, height: long)
                                              : CGRect(x: c.x - long / 2, y: c.y - 2, width: long, height: 4)
            }
        }
        return scene
    }
}

struct Shake {
    var anchor: CGPoint
    private var heading: CGFloat = 0
    private var turns: [CGFloat] = []

    init(anchor: CGPoint) { self.anchor = anchor }

    mutating func feel(_ p: CGPoint, at time: CGFloat) -> Bool {
        let dx = p.x - anchor.x
        if heading == 0 || dx * heading > 0 {
            if abs(dx) > 24 { heading = dx < 0 ? -1 : 1; anchor = p }
        } else if abs(dx) > 24 {
            heading = -heading
            anchor = p
            turns = turns.filter { time - $0 < 0.9 } + [time]
        }
        return turns.count >= 4
    }
}

extension CGRect {
    func side(_ e: Edge) -> CGFloat {
        switch e { case .left: minX; case .right: maxX; case .top: minY; case .bottom: maxY }
    }

    /// Rounds the edges rather than the size, so neighbours keep an exact gap.
    var rounded: CGRect { CGRect(x: minX.rounded(), y: minY.rounded(), width: maxX.rounded() - minX.rounded(), height: maxY.rounded() - minY.rounded()) }
    func isClose(to o: CGRect, within t: CGFloat) -> Bool {
        abs(minX - o.minX) < t && abs(minY - o.minY) < t && abs(width - o.width) < t && abs(height - o.height) < t
    }
}
