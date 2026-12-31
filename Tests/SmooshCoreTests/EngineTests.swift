import CoreGraphics
import Foundation
import Testing
@testable import SmooshCore

final class FakeWindows: WindowSystem {
    var all: [WindowID: CGRect]
    let movesHeldWindow: Bool
    init(_ all: [WindowID: CGRect], movesHeldWindow: Bool = false) { self.all = all; self.movesHeldWindow = movesHeldWindow }
    func bounds(of id: WindowID) -> CGRect? { all[id] }
    var minimums: [WindowID: CGSize] = [:]
    var maximums: [WindowID: CGSize] = [:]
    var fixed: [WindowID: CGSize] = [:]
    func fixedSize(of id: WindowID) -> CGSize? { fixed[id] }
    var frozen: Set<WindowID> = []
    var aspect: [WindowID: CGFloat] = [:]
    private(set) var changes = 0
    func setBounds(_ r: CGRect, of id: WindowID) {
        if frozen.contains(id) { return }
        if r.size != all[id]?.size { changes += 1 }
        if let a = aspect[id] {
            all[id] = CGRect(x: r.minX, y: r.minY, width: r.width, height: (r.width / a).rounded())
            return
        }
        let least = fixed[id] ?? minimums[id] ?? .zero
        let most = fixed[id] ?? maximums[id] ?? CGSize(width: CGFloat.infinity, height: .infinity)
        all[id] = CGRect(x: r.minX, y: r.minY, width: min(max(r.width, least.width), most.width), height: min(max(r.height, least.height), most.height))
    }
    func area(for r: CGRect) -> CGRect { CGRect(x: 0, y: 30, width: 1500, height: 900) }
}

@discardableResult
func settle(_ e: Engine) -> Scene {
    var s = Scene()
    for _ in 0..<600 { s = e.tick(1 / 120) }
    return s
}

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

// Serialised because the user settings are global.
@Suite(.serialized) struct EngineTests {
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

    private func trio() -> Engine {
        let e = pair()
        dragWindow(3, by: CGVector(dx: 100, dy: -180), e, w); settle(e)
        #expect(e.ids.count == 3)
        return e
    }

    @Test func droppingOnTitleBarStacks() {
        let e = pair(), a = w.all[1]!, b = w.all[2]!
        dragWindow(2, by: CGVector(dx: a.midX - b.midX, dy: a.minY + 24 - b.minY - 14), e, w)
        let s = settle(e)
        #expect(e.tree == .leaf(2) && e.ids == [1, 2])
        #expect(w.all[1] == w.all[2])
        #expect(s.tabs.map(\.id) == [1, 2] && s.tabs.map(\.isActive) == [false, true])
        #expect(e.tab(at: s.tabs[0].rect.center) == 1 && e.isGlass(at: s.tabs[0].rect.center))
        #expect(e.nextInStack() == 1)
        e.activate(1)
        #expect(e.tree == .leaf(1) && e.arrangement!.drawOrder == [2, 1])
        e.remove(1)
        #expect(e.ids == [2])
    }

    @Test func breakingApartSendsEveryoneHome() {
        let before = w.all, e = trio()
        #expect(w.all != before)
        e.dissolve()
        #expect(settle(e).frame == nil && e.isIdle)
        #expect(w.all == before)
    }

    @Test func undoAfterBreakingApartRebuildsTheLayout() {
        let e = trio(), layout = w.all, frame = e.frame
        e.dissolve(); settle(e)
        e.undo(); settle(e)
        #expect(e.frame == frame && w.all == layout)
        e.undo(); settle(e)
        #expect(e.ids == [1, 2])
    }

    @Test func undoSkipsClosedWindows() {
        let e = trio()
        e.dissolve(); settle(e)
        w.all[2] = nil
        e.undo(); settle(e)
        #expect(Set(e.ids) == [1, 3])
    }

    @Test func shakingBreaksApartButCarryingDoesNot() {
        let e = pair()
        let rim = CGPoint(x: e.frame.midX, y: e.frame.minY + 4)
        func go(_ xs: [CGFloat], steps: Int) {
            var x = xs[0]
            for next in xs.dropFirst() {
                for i in 1...steps { e.movePointer(to: CGPoint(x: rim.x + x + (next - x) * CGFloat(i) / CGFloat(steps), y: rim.y)); _ = e.tick(1 / 120) }
                x = next
            }
        }
        e.beginGlassDrag(at: rim)
        go([0, 90, 0, 90, 0, 90, 0], steps: 90)
        #expect(e.ids.count == 2, "slow back and forth is just moving it")
        go([0, 90, 0, 90, 0, 90, 0], steps: 12)
        #expect(e.ids.isEmpty)
        e.endDrag(at: rim)
        #expect(settle(e).frame == nil)
    }

    @Test func stubbornWindowsGetTheRoomTheyNeed() {
        let e = pair()
        w.minimums[2] = CGSize(width: 420, height: 100)
        let grab = CGPoint(x: w.all[1]!.maxX + 6, y: 300)
        e.beginGlassDrag(at: grab); e.endDrag(at: CGPoint(x: grab.x + 250, y: 300)); settle(e)
        #expect(w.all[2]!.width >= 420)
        #expect(w.all[2]!.minX - w.all[1]!.maxX == 12, "no overlap")
        #expect(w.all[2]!.maxX <= e.frame.maxX - 11)
        #expect(e.isIdle)
    }

    @Test func pullingATilesOwnEdgeMovesTheGap() {
        let e = pair(), a = w.all[1]!, b = w.all[2]!
        e.beginWindowDrag(1, at: CGPoint(x: a.maxX - 1, y: 300))
        for i in 1...20 { w.all[1]!.size.width = a.width + CGFloat(i * 3); e.movePointer(to: CGPoint(x: a.maxX + CGFloat(i * 3), y: 300)); _ = e.tick(1 / 120) }
        #expect(w.all[2]!.minX > b.minX, "the neighbour follows while you pull")
        e.endDrag(at: CGPoint(x: a.maxX + 60, y: 300)); settle(e)
        #expect(abs(w.all[1]!.width - a.width - 60) <= 1)
        #expect(w.all[2]!.minX - w.all[1]!.maxX == 12 && w.all[2]!.maxX == b.maxX)
    }

    @Test func keyboardFocusSwapZoomEven() {
        let e = trio()
        e.focused = 1
        #expect(e.neighbour(.right) == 2 && e.neighbour(.bottom) == 3 && e.neighbour(.left) == nil)
        let a = w.all[1]!, b = w.all[2]!
        e.swapFocused(.right); settle(e)
        #expect(w.all[2]!.minX == a.minX && w.all[1]!.maxX == b.maxX)
        e.toggleZoom(); settle(e)
        #expect(w.all[1]! == e.frame.insetBy(dx: 12, dy: 12))
        e.toggleZoom(); settle(e)
        #expect(w.all[1]!.maxX == b.maxX)
        e.evenOutAll(); settle(e)
        #expect(abs(w.all[1]!.width - w.all[2]!.width) <= 1)
    }

    @Test func setupSurvivesSavingAndNewWindowNumbers() throws {
        let e = trio(), layout = w.all, frame = e.frame
        let saved = Setup(name: "Work", frame: frame, arrangement: e.arrangement!) { .init(bundle: "app\($0)", title: "") }!
        let back = try JSONDecoder().decode(Setup.self, from: JSONEncoder().encode(saved))
        #expect(back == saved)
        let w2 = FakeWindows([11: CGRect(x: 0, y: 50, width: 300, height: 300), 12: CGRect(x: 50, y: 50, width: 300, height: 300), 13: CGRect(x: 90, y: 50, width: 300, height: 300)])
        let e2 = Engine(system: w2)
        e2.adopt(back.arrangement.renaming { i in WindowID(back.apps[Int(i)].bundle.dropFirst(3)).map { $0 + 10 } }!, frame: back.frame)
        settle(e2)
        #expect(w2.all[11] == layout[1] && w2.all[12] == layout[2] && w2.all[13] == layout[3])
    }

    @Test func nudgingAZoomedWindowKeepsTheLayout() {
        let e = pair(), layout = w.all, before = e.arrangement
        e.focused = 1
        e.toggleZoom(); settle(e)
        dragWindow(1, by: CGVector(dx: 10, dy: 3), e, w); settle(e)
        #expect(e.arrangement == before)
        if e.zoomed != nil { e.toggleZoom() }
        settle(e)
        #expect(w.all == layout)
    }

    @Test func aLostMouseUpRecovers() {
        let e = pair(), layout = w.all
        e.beginWindowDrag(2, at: CGPoint(x: w.all[2]!.midX, y: w.all[2]!.minY + 14))
        w.all[2]!.origin.x += 30
        e.movePointer(to: CGPoint(x: w.all[2]!.midX, y: w.all[2]!.minY + 14)); _ = e.tick(1 / 120)
        e.cancelDrag(); settle(e)
        #expect(e.isIdle && w.all == layout)
    }

    @Test func aWindowClosingMidDragIsHarmless() {
        let e = pair()
        e.beginWindowDrag(2, at: CGPoint(x: w.all[2]!.midX, y: w.all[2]!.minY + 14))
        w.all[2] = nil
        _ = e.tick(1 / 120)
        e.endDrag(at: .zero)
        e.remove(2); settle(e)
        #expect(e.ids == [1] && e.isIdle)
    }

    @Test func aMaximisedWindowDoesNotSquashItsNeighbour() {
        let e = pair(), width = w.all[1]!.width, frame = e.frame
        w.minimums[2] = CGSize(width: 1500, height: 900)
        w.all[2] = CGRect(x: 0, y: 30, width: 1500, height: 900)
        settle(e)
        #expect(e.frame == frame && w.all[1]!.width == width)
    }

    @Test func windowsInFlightKeepTheirHome() {
        let start = w.all, e = pair()
        func midFlight() {
            e.dissolve()
            for _ in 0..<12 { _ = e.tick(1 / 120) }
            #expect(w.all[2] != start[2])
        }
        midFlight()
        let p = CGPoint(x: w.all[2]!.midX, y: w.all[2]!.minY + 14)
        e.beginWindowDrag(2, at: p); e.endDrag(at: p); settle(e)
        #expect(w.all[2] == start[2], "a click does not strand it")

        e.undo(); settle(e)
        midFlight()
        e.add(2); settle(e)
        e.dissolve(); settle(e)
        #expect(w.all[2] == start[2], "joining again mid-flight keeps the real home")
    }

    @Test func leavingAFrameBehindMovesNothing() {
        let e = pair(), layout = w.all
        e.abandon(); settle(e)
        #expect(e.ids.isEmpty && w.all == layout && e.isIdle)
        e.undo(); e.undo(); settle(e)
        #expect(e.ids.isEmpty && w.all == layout, "undo does not reach back into the other Space")
    }

    @Test func oneDamagedSetupDoesNotHideTheRest() throws {
        let good = Setup(name: "A", frame: .zero, arrangement: Arrangement(.leaf(1))) { _ in .init(bundle: "a", title: "") }!
        let json = String(decoding: try JSONEncoder().encode([good]), as: UTF8.self)
        let mixed = Setup.list(from: Data((json.dropLast() + ",{\"name\":5}]").utf8))
        #expect(mixed.setups == [good] && mixed.damaged)
        #expect(!Setup.list(from: Data(json.utf8)).damaged)
    }

    @Test func fixedSizeWindowsKeepTheirSizeAndNeighboursFillTheRest() {
        w.fixed[2] = w.all[2]!.size
        let e = pair(), one = w.all[1]!, two = w.all[2]!
        #expect(two.size == w.fixed[2]!)
        #expect(two.minX - one.maxX == 12 && two.maxX == e.frame.maxX - 12)
        #expect(abs(two.midY - e.frame.midY) <= 1, "centred in the taller row")
        #expect(e.isGlass(at: CGPoint(x: two.midX, y: two.minY - 20)))
        let grab = CGPoint(x: one.maxX + 6, y: 300)
        e.beginGlassDrag(at: grab); e.endDrag(at: CGPoint(x: grab.x - 150, y: 300)); settle(e)
        #expect(w.all[1] == one && w.all[2] == two && e.isIdle)
    }

    @Test func aFixedWindowTallerThanTheFrameMakesItGrow() {
        w.all[2]!.size.height = 600
        w.fixed[2] = w.all[2]!.size
        let e = pair()
        #expect(w.all[2]!.height == 600 && e.frame.height == 624)
        #expect(w.all[2]!.maxY == e.frame.maxY - 12)
        #expect(w.all[1]!.height == 600)
    }

    @Test func windowsThatStopGrowingAreCentredWithoutLeavingAHole() {
        w.maximums[2] = CGSize(width: 400, height: 300)
        let e = pair()
        let grab = CGPoint(x: w.all[1]!.maxX + 6, y: 300)
        e.beginGlassDrag(at: grab); e.endDrag(at: CGPoint(x: grab.x - 150, y: 300)); settle(e)
        #expect(w.all[2]!.width == 400 && w.all[2]!.minX - w.all[1]!.maxX == 12)
        #expect(abs(w.all[2]!.midY - e.frame.midY) <= 1 && e.isIdle)
    }

    @Test func terminalRoundingIsNotMistakenForALimit() {
        w.maximums[2] = CGSize(width: CGFloat.infinity, height: 385)
        let e = pair(), top = w.all[2]!.minY
        #expect(w.all[2]!.height == 385 && top == w.all[1]!.minY)
    }

    private func moveGap(_ dx: CGFloat, _ e: Engine) {
        let grab = CGPoint(x: w.all[1]!.maxX + 6, y: 300)
        e.beginGlassDrag(at: grab); e.endDrag(at: CGPoint(x: grab.x + dx, y: 300))
    }

    @Test(arguments: [-100.0, 100.0]) func aSlowAppIsNotMistakenForAStubbornOne(dx: CGFloat) {
        let e = pair()
        for _ in 1...2 {
            let before = w.all[1]!.width
            w.frozen = [2]
            moveGap(dx, e)
            for _ in 0..<240 { _ = e.tick(1 / 120) }
            #expect(abs(w.all[1]!.width - before - dx) > 20, "the limit was learned")
            w.frozen = []
            settle(e); settle(e)
            #expect(abs(w.all[1]!.width - before - dx) <= 1, "and forgotten once the app caught up")
            #expect(w.all[2]!.minX - w.all[1]!.maxX == 12 && w.all[2]!.maxX == e.frame.maxX - 12)
        }
        #expect(e.isIdle && !e.isWaitingForWindows)
    }

    @Test func draggingDuringARecheckNeverOverlaps() {
        let e = pair()
        w.minimums[2] = CGSize(width: 420, height: 100)
        moveGap(150, e)
        var ticks = 0
        while !e.isWaitingForWindows || ticks < 390, ticks < 600 { _ = e.tick(1 / 120); ticks += 1 }
        let rim = CGPoint(x: e.frame.midX, y: e.frame.minY + 4)
        e.beginGlassDrag(at: rim)
        for i in 1...60 { e.movePointer(to: CGPoint(x: rim.x, y: rim.y + CGFloat(i))); _ = e.tick(1 / 120) }
        for _ in 0..<90 { _ = e.tick(1 / 120) }
        #expect(w.all[2]!.minY == w.all[1]!.minY && w.all[2]!.minX - w.all[1]!.maxX == 12)
        e.endDrag(at: CGPoint(x: rim.x, y: rim.y + 60)); settle(e); settle(e)
        #expect(e.isIdle && !e.isWaitingForWindows)
    }

    @Test func aZoomedWindowWithALimitHoldsStill() {
        let e = pair()
        w.maximums[2] = CGSize(width: 500, height: CGFloat.infinity)
        e.focused = 2; e.toggleZoom()
        for _ in 0..<150 { _ = e.tick(1 / 120) }
        let height = w.all[2]!.height
        for _ in 0..<500 { _ = e.tick(1 / 120); #expect(w.all[2]!.height == height) }
    }

    @Test func pullingACentredWindowPastItsSlotGrowsOnlyByTheExcess() {
        w.maximums[2] = CGSize(width: 400, height: 300)
        let e = pair(); settle(e)
        w.maximums[2] = nil
        let start = w.all[2]!, frame = e.frame
        #expect(frame.height == 424)
        e.beginWindowDrag(2, at: CGPoint(x: start.midX, y: start.maxY))
        for i in 1...50 { w.all[2]!.size.height = 300 + CGFloat(i * 3); e.movePointer(to: CGPoint(x: start.midX, y: start.maxY + CGFloat(i * 3))); _ = e.tick(1 / 120) }
        e.endDrag(at: CGPoint(x: start.midX, y: start.maxY + 150)); settle(e)
        #expect(w.all[2]!.height == 450 && e.frame.height == 474)
    }

    @Test(arguments: [300.0, 620.0, 700.0]) func aLockedShapeSettlesInsteadOfFlickering(neighbour: CGFloat) {
        w.aspect[2] = 16.0 / 9
        w.all[2]!.size = CGSize(width: 400, height: 225)
        w.minimums[1] = CGSize(width: neighbour, height: 100)
        let e = pair()
        for _ in 0..<6 { settle(e) }
        let settled = w.changes
        for _ in 0..<12 { settle(e) }
        #expect(w.changes == settled, "no more size changes after 30 seconds")
        #expect(e.isIdle && !e.isWaitingForWindows)
        #expect(w.all[2]!.minX >= w.all[1]!.maxX)
    }

    @Test func aRoundingTerminalCanStillShrinkTheFrame() {
        let e = pair(), start = w.all[2]!, frame = e.frame
        w.all[2]!.size.width -= 4
        let pressed = w.all[2]!
        e.beginWindowDrag(2, at: CGPoint(x: pressed.maxX, y: 300))
        for i in 1...20 { w.all[2]!.size.width = pressed.width - CGFloat(i * 4); e.movePointer(to: CGPoint(x: pressed.maxX - CGFloat(i * 4), y: 300)); _ = e.tick(1 / 120) }
        e.endDrag(at: CGPoint(x: pressed.maxX - 80, y: 300)); settle(e)
        #expect(e.frame.width == frame.width - 84 && w.all[2]!.width == start.width - 84)
    }

    @Test func resizingACentredWindowLeavesTheFrameAlone() {
        w.maximums[2] = CGSize(width: 400, height: 300)
        let e = pair(); settle(e)
        let frame = e.frame, start = w.all[2]!
        #expect(start.height == 300)
        w.maximums[2] = nil
        e.beginWindowDrag(2, at: CGPoint(x: start.midX, y: start.maxY))
        for i in 1...10 { w.all[2]!.size.height = 300 + CGFloat(i * 2); e.movePointer(to: CGPoint(x: start.midX, y: start.maxY + CGFloat(i * 2))); _ = e.tick(1 / 120) }
        e.endDrag(at: CGPoint(x: start.midX, y: start.maxY + 20)); settle(e)
        #expect(e.frame == frame && w.all[2]!.height == 320)
        #expect(abs(w.all[2]!.midY - frame.midY) <= 1)
    }

    @Test func pullingAnOuterEdgeGrowsTheFrameByThatMuch() {
        let e = pair(), frame = e.frame, start = w.all[2]!, neighbour = w.all[1]!
        e.beginWindowDrag(2, at: CGPoint(x: start.maxX, y: 300))
        for i in 1...10 { w.all[2]!.size.width = start.width + CGFloat(i * 3); e.movePointer(to: CGPoint(x: start.maxX + CGFloat(i * 3), y: 300)); _ = e.tick(1 / 120) }
        e.endDrag(at: CGPoint(x: start.maxX + 30, y: 300)); settle(e)
        #expect(e.frame == CGRect(x: frame.minX, y: frame.minY, width: frame.width + 30, height: frame.height))
        #expect(w.all[1] == neighbour && w.all[2]!.width == start.width + 30)
    }

    @Test func aFixedWindowThatChangesItsOwnSizeIsFollowed() {
        w.fixed[2] = w.all[2]!.size
        let e = pair()
        w.fixed[2] = CGSize(width: 340, height: 360)
        w.all[2]!.size = w.fixed[2]!
        settle(e)
        #expect(w.all[2]!.size == CGSize(width: 340, height: 360))
        #expect(w.all[2]!.minX - w.all[1]!.maxX == 12 && e.isIdle)
    }

    @Test func aRealLimitDoesNotHideALaterStall() {
        let e = pair()
        w.minimums[2] = CGSize(width: 350, height: 100)
        moveGap(150, e); settle(e); settle(e)
        #expect(w.all[2]!.width == 350)
        moveGap(-200, e); settle(e); settle(e)
        let wide = w.all[2]!.width
        #expect(wide == 550)
        w.frozen = [2]
        moveGap(200, e)
        for _ in 0..<300 { _ = e.tick(1 / 120) }
        w.frozen = []
        settle(e); settle(e)
        #expect(w.all[2]!.width == 350, "it can shrink again once the app wakes up")
        #expect(e.isIdle && !e.isWaitingForWindows)
    }
}
