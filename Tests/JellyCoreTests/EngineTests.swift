import CoreGraphics
import Testing
@testable import JellyCore

final class FakeWindows: WindowSystem {
    var all: [WindowID: CGRect]
    let movesHeldWindow: Bool
    init(_ all: [WindowID: CGRect], movesHeldWindow: Bool = false) { self.all = all; self.movesHeldWindow = movesHeldWindow }
    func bounds(of id: WindowID) -> CGRect? { all[id] }
    func setBounds(_ r: CGRect, of id: WindowID) { all[id] = r }
    func area(for r: CGRect) -> CGRect { CGRect(x: 0, y: 30, width: 1500, height: 900) }
}

@discardableResult
func settle(_ e: Engine) -> Scene {
    var s = Scene()
    for _ in 0..<600 { s = e.tick(1 / 120) }
    return s
}

/// Moves a window as a person would: in steps, holding a point on its title bar.
func dragWindow(_ id: WindowID, by d: CGVector, _ e: Engine, _ w: FakeWindows) {
    let start = w.all[id]!, grab = CGPoint(x: start.midX, y: start.minY + 14)
    e.beginWindowDrag(id, at: grab)
    for i in 1...30 {
        let t = CGFloat(i) / 30
        w.all[id] = start.offsetBy(dx: d.dx * t, dy: d.dy * t)
        e.movePointer(to: CGPoint(x: grab.x + d.dx * t, y: grab.y + d.dy * t))
        _ = e.tick(1 / 120)
    }
    e.endDrag(at: CGPoint(x: grab.x + d.dx, y: grab.y + d.dy))
}

@Suite struct EngineTests {
    let w = FakeWindows([1: CGRect(x: 100, y: 100, width: 500, height: 400),
                         2: CGRect(x: 900, y: 120, width: 400, height: 300),
                         3: CGRect(x: 200, y: 700, width: 500, height: 200)])

    @Test func firstWindowGetsAFrameAroundIt() {
        let e = Engine(system: w)
        e.add(1)
        let s = settle(e)
        #expect(s.frame == CGRect(x: 88, y: 88, width: 524, height: 424))
        #expect(w.all[1] == CGRect(x: 100, y: 100, width: 500, height: 400))
        #expect(e.isIdle)
    }

    @Test func droppingNearbyJoinsOnThatSide() {
        let e = Engine(system: w)
        e.add(1); settle(e)
        dragWindow(2, by: CGVector(dx: -250, dy: 0), e, w)
        #expect(e.ids == [1, 2])
        settle(e)
        #expect(w.all[2]!.minX - w.all[1]!.maxX == 12)
        #expect(w.all[1]!.height == w.all[2]!.height)
        #expect(e.isIdle)
    }

    @Test func droppingFarAwayDoesNothing() {
        let e = Engine(system: w)
        e.add(1); settle(e)
        dragWindow(2, by: CGVector(dx: 40, dy: 0), e, w)
        #expect(e.ids == [1])
        #expect(w.all[2]!.width == 400)
    }

    @Test func glassReachesForANearbyWindow() {
        let e = Engine(system: w)
        e.add(1); settle(e)
        w.all[2] = CGRect(x: 720, y: 120, width: 400, height: 300)
        e.beginWindowDrag(2, at: CGPoint(x: 900, y: 134))
        w.all[2]!.origin.x = 640
        e.movePointer(to: CGPoint(x: 820, y: 134))
        let s = settle(e)
        #expect(s.skirt != nil)
        #expect(s.frame!.maxX > 612)
        #expect(w.all[1]!.minX > 100)
    }

    @Test func sketchLayout() {
        let e = Engine(system: w)
        e.add(1); settle(e)
        dragWindow(2, by: CGVector(dx: -250, dy: 0), e, w); settle(e)
        dragWindow(3, by: CGVector(dx: 100, dy: -180), e, w); settle(e)
        let (a, b, c) = (w.all[1]!, w.all[2]!, w.all[3]!)
        #expect(a.minY == b.minY && a.maxY == b.maxY)
        #expect(c.minX == a.minX && c.maxX == b.maxX)
        #expect(abs(c.minY - a.maxY - 12) <= 1)
        #expect(e.frame.maxY <= 930)
    }

    @Test func pullingATileOutFreesIt() {
        let e = Engine(system: w)
        e.add(1); settle(e)
        dragWindow(2, by: CGVector(dx: -250, dy: 0), e, w); settle(e)
        dragWindow(2, by: CGVector(dx: 0, dy: 600), e, w)
        #expect(e.ids == [1])
        settle(e)
        #expect(w.all[1]!.width == e.frame.width - 24)
    }

    @Test func dividerAndFrameDrag() {
        let e = Engine(system: w)
        e.add(1); settle(e)
        dragWindow(2, by: CGVector(dx: -250, dy: 0), e, w); settle(e)
        let p = CGPoint(x: w.all[1]!.maxX + 6, y: 300), before = w.all[1]!.width
        #expect(e.isGlass(at: p))
        e.beginGlassDrag(at: p); e.endDrag(at: CGPoint(x: p.x + 80, y: 300)); settle(e)
        #expect(abs(w.all[1]!.width - before - 80) <= 1)
        let f = e.frame, rim = CGPoint(x: f.midX, y: f.minY + 4)
        e.beginGlassDrag(at: rim); e.endDrag(at: CGPoint(x: rim.x + 30, y: rim.y + 50)); settle(e)
        #expect(e.frame == f.offsetBy(dx: 30, dy: 50))
    }

    @Test func lastWindowOutRemovesFrame() {
        let e = Engine(system: w)
        e.add(1); e.remove(1)
        #expect(settle(e).frame == nil)
    }

    /// Drags window 2 smoothly until the hand has it `gap` points from the frame, then holds still.
    private func hold(gap: CGFloat, from: CGFloat, _ e: Engine, _ w: FakeWindows) -> (path: [CGFloat], impact: CGFloat) {
        var path: [CGFloat] = [], impact: CGFloat = 0
        for i in 0..<600 {
            let g = from + (gap - from) * min(1, CGFloat(i) / 40)
            e.movePointer(to: CGPoint(x: 812 + g, y: 134))
            impact = max(impact, e.tick(1 / 120).impact)
            path.append(w.all[2]!.minX - 612)
        }
        return (path, impact)
    }

    @Test func magnetLeansThenSnapsThenHolds() {
        let w = FakeWindows(w.all, movesHeldWindow: true)
        let e = Engine(system: w)
        e.add(1); settle(e)
        e.beginWindowDrag(2, at: CGPoint(x: 1100, y: 134))
        w.all[2]!.origin.x -= 10

        let lean = hold(gap: 110, from: 288, e, w).path.last!
        #expect(lean < 110 && lean > 60, "outside the tipping point it only leans: \(lean)")
        #expect(w.all[1]!.minX > 100, "the tiled window is pulled too")

        let snap = hold(gap: 76, from: 110, e, w)
        #expect(snap.path.last! < 40, "inside it, contact: \(snap.path.last!)")
        #expect(snap.impact > 300, "it hits hard: \(snap.impact)")

        #expect(hold(gap: 110, from: 76, e, w).path.last! < 60, "still stuck where it had only leaned before")
        #expect(hold(gap: 260, from: 110, e, w).path.last! > 250, "a long tug breaks it")
        print("MEASURED lean \(lean), impact \(Int(snap.impact)) pt/s, contact \(snap.path.last!)")
    }

    @Test func impactRipplesAndDiesOut() {
        let w = FakeWindows(w.all, movesHeldWindow: true)
        let e = Engine(system: w)
        e.add(1); settle(e)
        e.beginWindowDrag(2, at: CGPoint(x: 1100, y: 134))
        w.all[2]!.origin.x -= 10
        e.movePointer(to: CGPoint(x: 870, y: 134))
        var hits: [CGFloat] = []
        for _ in 0..<240 { let s = e.tick(1 / 120); if s.impact > 0 { hits.append(s.impact) } }
        #expect(!hits.isEmpty && hits.count < 8)
        #expect(hits == hits.sorted(by: >), "each bounce is weaker: \(hits)")
        e.endDrag(at: CGPoint(x: 870, y: 134))
        #expect(e.ids == [1, 2])
        settle(e)
        #expect(e.isIdle)
        #expect(w.all[2]!.minX - w.all[1]!.maxX == 12)
    }

    private func pair() -> Engine {
        let e = Engine(system: w)
        e.add(1); settle(e)
        dragWindow(2, by: CGVector(dx: -250, dy: 0), e, w); settle(e)
        return e
    }

    /// Moves window 2 left by `distance` in `steps` frames, then lets go.
    private func fling(_ distance: CGFloat, steps: Int) -> Engine {
        let e = Engine(system: w)
        e.add(1); settle(e)
        w.all[2]!.origin.x = 1050
        let start = w.all[2]!
        e.beginWindowDrag(2, at: CGPoint(x: 1200, y: 134))
        for i in 1...steps {
            let d = distance * CGFloat(i) / CGFloat(steps)
            w.all[2] = start.offsetBy(dx: -d, dy: 0)
            e.movePointer(to: CGPoint(x: 1200 - d, y: 134)); _ = e.tick(1 / 120)
        }
        e.endDrag(at: CGPoint(x: 1200 - distance, y: 134))
        return e
    }

    @Test func throwingJoinsButASlowDropDoesNot() {
        #expect(fling(180, steps: 10).ids == [1, 2])
        #expect(fling(180, steps: 120).ids == [1])
    }

    @Test func droppingOnTheMiddleSwaps() {
        let e = pair(), a = w.all[1]!, b = w.all[2]!
        dragWindow(2, by: CGVector(dx: a.midX - b.midX, dy: a.midY - b.minY - 14), e, w)
        #expect(e.ids == [2, 1])
        settle(e)
        #expect(w.all[2] == a && w.all[1] == b)
    }

    @Test func gapClicksAtHalfAndDoubleClickEvensOut() {
        let e = pair()
        let y: CGFloat = 300, grab = CGPoint(x: w.all[1]!.maxX + 6, y: y), middle = e.frame.midX
        e.beginGlassDrag(at: grab)
        e.movePointer(to: CGPoint(x: middle + 7, y: y))
        #expect(e.tick(1 / 120).detent)
        #expect(!e.tick(1 / 120).detent, "clicks once, not continuously")
        e.endDrag(at: CGPoint(x: middle + 7, y: y)); settle(e)
        #expect(abs(w.all[1]!.width - w.all[2]!.width) <= 1)
        e.beginGlassDrag(at: CGPoint(x: middle, y: y)); e.endDrag(at: CGPoint(x: middle + 60, y: y)); settle(e)
        #expect(w.all[1]!.width > w.all[2]!.width + 50)
        e.evenOut(at: CGPoint(x: w.all[1]!.maxX + 6, y: y)); settle(e)
        #expect(abs(w.all[1]!.width - w.all[2]!.width) <= 1)
    }

    @Test func hintMatchesWhereItLands() {
        let e = Engine(system: w)
        e.add(1); settle(e)
        let start = w.all[2]!
        e.beginWindowDrag(2, at: CGPoint(x: 1100, y: 134))
        w.all[2] = start.offsetBy(dx: -250, dy: 0)
        e.movePointer(to: CGPoint(x: 850, y: 134))
        let hint = settle(e).landing!
        e.endDrag(at: CGPoint(x: 850, y: 134))
        let after = settle(e)
        #expect(abs(hint.minX - w.all[2]!.minX) <= 1 && abs(hint.width - w.all[2]!.width) <= 1)
        #expect(after.landing == nil && e.isIdle)
    }
}
