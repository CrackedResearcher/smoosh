import CoreGraphics
import Foundation

/// The split tree plus stacks. A tree leaf is the visible window of its stack; the others sit hidden behind it.
public struct Arrangement: Equatable, Codable, Sendable {
    public private(set) var tree: Node
    public private(set) var stacks: [[WindowID]] = []

    public init(_ tree: Node) { self.tree = tree }

    public func members(of leaf: WindowID) -> [WindowID] { stacks.first { $0.contains(leaf) } ?? [leaf] }
    public var ids: [WindowID] { tree.ids.flatMap(members) }
    public func leaf(of id: WindowID) -> WindowID? { tree.ids.first { members(of: $0).contains(id) } }

    /// Back to front: hidden stack members come before the windows that cover them.
    public var drawOrder: [WindowID] { ids.filter { !tree.ids.contains($0) } + tree.ids }

    public func with(_ change: (Node) -> Node) -> Arrangement {
        var c = self; c.tree = change(tree); return c
    }

    public func removing(_ id: WindowID) -> Arrangement? {
        var c = self
        guard let i = stacks.firstIndex(where: { $0.contains(id) }) else {
            guard let rest = tree.removing(id) else { return nil }
            c.tree = rest
            return c
        }
        let at = stacks[i].firstIndex(of: id)!
        c.stacks[i].remove(at: at)
        let left = c.stacks[i]
        c.tree = tree.mapping { $0 == id ? left[min(at, left.count - 1)] : $0 }
        if left.count == 1 { c.stacks.remove(at: i) }
        return c
    }

    public func stacking(_ id: WindowID, on leaf: WindowID) -> Arrangement {
        var c = self
        if let i = stacks.firstIndex(where: { $0.contains(leaf) }) { c.stacks[i].append(id) } else { c.stacks.append([leaf, id]) }
        c.tree = tree.mapping { $0 == leaf ? id : $0 }
        return c
    }

    public func activating(_ id: WindowID) -> Arrangement {
        guard let leaf = leaf(of: id), leaf != id else { return self }
        return with { $0.mapping { $0 == leaf ? id : $0 } }
    }

    /// Renames every window, dropping those without a new name. Used by saved setups and undo.
    public func renaming(_ name: (WindowID) -> WindowID?) -> Arrangement? {
        var c: Arrangement? = self
        for id in ids where name(id) == nil { c = c?.removing(id) }
        guard var c else { return nil }
        c.tree = c.tree.mapping { name($0)! }
        c.stacks = c.stacks.map { $0.map { name($0)! } }
        return c
    }
}

extension Node {
    public func mapping(_ f: (WindowID) -> WindowID) -> Node {
        switch self {
        case .leaf(let id): .leaf(f(id))
        case .split(let axis, let ratio, let a, let b): .split(axis, ratio, a.mapping(f), b.mapping(f))
        }
    }

    public func evened() -> Node {
        guard case .split(let axis, _, let a, let b) = self else { return self }
        func span(_ n: Node) -> CGFloat {
            guard case .split(let x, _, let p, let q) = n, x == axis else { return 1 }
            return span(p) + span(q)
        }
        return .split(axis, span(a) / (span(a) + span(b)), a.evened(), b.evened())
    }

    public func minimum(_ mins: [WindowID: CGSize], gap: CGFloat) -> CGSize {
        switch self {
        case .leaf(let id): return mins[id] ?? .zero
        case .split(let axis, _, let a, let b):
            let p = a.minimum(mins, gap: gap), q = b.minimum(mins, gap: gap)
            return axis == .horizontal ? CGSize(width: p.width + gap + q.width, height: max(p.height, q.height))
                                       : CGSize(width: max(p.width, q.width), height: p.height + gap + q.height)
        }
    }

    /// The most room this node can use. Side by side, the taller one decides the height.
    func maximum(_ maxs: [WindowID: CGSize], gap: CGFloat) -> CGSize {
        switch self {
        case .leaf(let id): return maxs[id] ?? CGSize(width: CGFloat.infinity, height: .infinity)
        case .split(let axis, _, let a, let b):
            let p = a.maximum(maxs, gap: gap), q = b.maximum(maxs, gap: gap)
            return axis == .horizontal ? CGSize(width: p.width + gap + q.width, height: max(p.height, q.height))
                                       : CGSize(width: max(p.width, q.width), height: p.height + gap + q.height)
        }
    }

    /// Adjusts ratios so no window gets less room than it needs or more than it can use, as far as the space allows.
    public func honoring(_ mins: [WindowID: CGSize], _ maxs: [WindowID: CGSize] = [:], in r: CGRect, gap: CGFloat) -> Node {
        guard !(mins.isEmpty && maxs.isEmpty), case .split(let axis, var ratio, let a, let b) = self else { return self }
        let p = a.minimum(mins, gap: gap), q = b.minimum(mins, gap: gap)
        let (first, second, length) = axis == .horizontal ? (p.width, q.width, r.width) : (p.height, q.height, r.height)
        let room = max(1, length - gap)
        let s = a.maximum(maxs, gap: gap), t = b.maximum(maxs, gap: gap)
        let (firstMost, secondMost) = axis == .horizontal ? (s.width, t.width) : (s.height, t.height)
        // Only when the other side can take up what is left over.
        if firstMost + secondMost >= room { ratio = max(min(ratio, firstMost / room), 1 - secondMost / room) }
        ratio = first + second <= room ? min(max(ratio, first / room), 1 - second / room) : first / (first + second)
        let (ra, _, rb) = Node.divide(r, axis, ratio, gap)
        return .split(axis, ratio, a.honoring(mins, maxs, in: ra, gap: gap), b.honoring(mins, maxs, in: rb, gap: gap))
    }
}

/// A named layout that can be rebuilt later. Window IDs inside `arrangement` are indexes into `apps`.
public struct Setup: Codable, Equatable, Sendable {
    public struct App: Codable, Equatable, Sendable {
        public var bundle: String, title: String
        public init(bundle: String, title: String) { self.bundle = bundle; self.title = title }
    }
    public var name: String
    public var frame: CGRect
    public var apps: [App]
    public var arrangement: Arrangement

    public init?(name: String, frame: CGRect, arrangement: Arrangement, describe: (WindowID) -> App?) {
        var apps: [App] = [], index: [WindowID: WindowID] = [:]
        for id in arrangement.ids { if let a = describe(id) { index[id] = WindowID(apps.count); apps.append(a) } }
        guard let a = arrangement.renaming({ index[$0] }) else { return nil }
        self.name = name; self.frame = frame; self.apps = apps; self.arrangement = a
    }

    /// Reads a saved list, skipping entries it cannot understand instead of losing them all.
    public static func list(from data: Data) -> (setups: [Setup], damaged: Bool) {
        struct Lossy: Decodable {
            let value: Setup?
            init(from d: Decoder) { value = try? Setup(from: d) }
        }
        guard let all = try? JSONDecoder().decode([Lossy].self, from: data) else { return ([], true) }
        let good = all.compactMap(\.value)
        return (good, good.count != all.count)
    }
}
