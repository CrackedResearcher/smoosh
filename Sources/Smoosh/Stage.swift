import AppKit
import SmooshCore

/// Accessibility and CoreGraphics measure from the top-left; AppKit from the bottom-left.
func flip(_ r: CGRect) -> CGRect {
    let h = NSScreen.screens.first?.frame.height ?? 0
    return CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
}

func pointerLocation() -> CGPoint {
    let p = NSEvent.mouseLocation
    return CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - p.y)
}

func screen(for r: CGRect) -> NSScreen {
    let f = flip(r)
    func overlap(_ s: NSScreen) -> CGFloat { let i = s.frame.intersection(f); return i.isNull ? 0 : i.width * i.height }
    return NSScreen.screens.max { overlap($0) < overlap($1) } ?? NSScreen.main!
}

protocol Desktop: WindowSystem {
    /// Keeps the tiles together in front and slides the glass right underneath them.
    func arrange(glass: NSPanel, tiles: [WindowID], front: WindowID?)
    func focus(_ id: WindowID)
    /// False while the user is on another Space than these windows.
    func isShowing(_ ids: [WindowID]) -> Bool
    /// The window the user is working in, in the frame or not.
    func front() -> WindowID?
    func candidates() -> [Candidate]
    func accent(of id: WindowID) -> NSColor
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// The see-through panel that draws the glass. One container holds every piece, so macOS melts them together.
final class GlassPanel: NSPanel {
    var onMouse: ((NSEvent.EventType, CGPoint, Int) -> Void)?
    private let host = FlippedView()
    private let frameGlass = NSGlassEffectView()
    private let skirtGlass = NSGlassEffectView()
    private var grips: [NSView] = []
    private var tabs: [NSView] = []
    private let light = NSView()
    var accent = NSColor.white

    init(level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        self.level = level
        hidesOnDeactivate = false; isReleasedWhenClosed = false
        ignoresMouseEvents = true
        animationBehavior = .none
        let container = NSGlassEffectContainerView()
        container.spacing = Engine.Metrics.reach
        container.contentView = host
        host.autoresizingMask = [.width, .height]
        contentView = container
        for (glass, radius) in [(frameGlass, 28.0), (skirtGlass, 26.0)] {
            glass.style = .clear
            glass.cornerRadius = radius
            glass.isHidden = true
            glass.contentView = NSView()
            host.addSubview(glass)
        }
        light.wantsLayer = true
        light.layer?.cornerRadius = 20
        light.layer?.cornerCurve = .continuous
        light.layer?.borderWidth = 3
        light.isHidden = true
        host.addSubview(light)
    }

    private func bars(_ pool: inout [NSView], _ rects: [CGRect], _ look: (Int) -> CGFloat) {
        while pool.count < rects.count {
            let v = NSView(); v.wantsLayer = true
            v.layer?.cornerRadius = 2
            host.addSubview(v); pool.append(v)
        }
        for (i, v) in pool.enumerated() {
            v.isHidden = i >= rects.count
            guard !v.isHidden else { continue }
            v.frame = rects[i]
            v.layer?.backgroundColor = NSColor.white.withAlphaComponent(look(i)).cgColor
        }
    }

    override var canBecomeKey: Bool { false }

    func show(_ scene: Scene) {
        guard let f = scene.frame else { orderOut(nil); return }
        let screenFrame = Smoosh.screen(for: f).frame
        if frame != screenFrame { setFrame(screenFrame, display: false) }
        let origin = flip(screenFrame).origin
        func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -origin.x, dy: -origin.y) }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        frameGlass.isHidden = false
        frameGlass.frame = local(f)
        skirtGlass.isHidden = scene.skirt == nil
        if let s = scene.skirt { skirtGlass.frame = local(s) }
        bars(&grips, scene.grips.map(local)) { _ in 0.65 }
        bars(&tabs, scene.tabs.map { local($0.rect) }) { scene.tabs[$0].isActive ? 0.95 : 0.4 }
        light.isHidden = scene.focus == nil || !UserDefaults.standard.bool(forKey: "focusLight")
        if let f = scene.focus {
            light.frame = local(f.insetBy(dx: -3, dy: -3))
            light.layer?.borderColor = accent.withAlphaComponent(0.8).cgColor
        }
        alphaValue = scene.opacity
        CATransaction.commit()
    }

    override func sendEvent(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp: onMouse?(e.type, pointerLocation(), e.clickCount)
        default: super.sendEvent(e)
        }
    }
}

final class LandingHint: NSPanel {
    private let glow = CALayer()

    init(above level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false; ignoresMouseEvents = true
        self.level = NSWindow.Level(level.rawValue + 1)
        hidesOnDeactivate = false; isReleasedWhenClosed = false; animationBehavior = .none
        let v = NSView(); v.wantsLayer = true
        contentView = v
        glow.cornerRadius = 16; glow.cornerCurve = .continuous
        glow.backgroundColor = NSColor.white.withAlphaComponent(0.20).cgColor
        glow.borderColor = NSColor.white.withAlphaComponent(0.75).cgColor
        glow.borderWidth = 1.5
        v.layer?.addSublayer(glow)
    }

    func show(_ scene: Scene) {
        guard let r = scene.landing, scene.landingOpacity > 0.01 else {
            if isVisible { orderOut(nil) }
            return
        }
        setFrame(flip(r), display: false)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        glow.frame = CGRect(origin: .zero, size: r.size)
        CATransaction.commit()
        alphaValue = scene.landingOpacity
        if !isVisible { orderFrontRegardless() }
    }
}

/// Connects the engine to the glass and only runs while something is moving.
final class Stage: NSObject {
    let engine: Engine
    let glass: GlassPanel
    private let hint: LandingHint
    private unowned let desktop: Desktop
    private let quickAdd = QuickAdd()
    private var accentOwner: WindowID?
    var onFrameChange: ((Bool) -> Void)?
    private var hadFrame = false
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var awakeUntil: CFTimeInterval = 0

    init(desktop: Desktop, level: NSWindow.Level = .normal) {
        self.desktop = desktop
        engine = Engine(system: desktop)
        glass = GlassPanel(level: level)
        hint = LandingHint(above: level)
        super.init()
    }

    func wake() {
        awakeUntil = CACurrentMediaTime() + 0.8
        engine.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard link == nil else { return }
        last = CACurrentMediaTime()
        link = NSScreen.main?.displayLink(target: self, selector: #selector(step))
        link?.add(to: .main, forMode: .common)
    }

    func arrange(front: WindowID? = nil) {
        guard !engine.ids.isEmpty else { return }
        desktop.arrange(glass: glass, tiles: engine.arrangement?.drawOrder ?? [], front: front)
    }

    var isShowing: Bool { engine.arrangement == nil || desktop.isShowing(engine.ids) }

    func add(_ id: WindowID) {
        leaveOtherSpace()
        engine.add(id)
        glass.show(engine.tick(0))
        arrange(front: id)
        wake()
        if engine.tree?.ids.count == 1 { offerMore() }
    }

    /// One frame at a time: starting one on another Space lets go of the old one.
    private func leaveOtherSpace() {
        guard !isShowing else { return }
        engine.abandon()
        // A window stays on its Space until it is ordered out.
        glass.orderOut(nil)
    }

    private func offerMore() {
        guard engine.arrangement != nil else { return }
        let list = desktop.candidates().filter { !engine.contains($0.id) }
        quickAdd.show(list, under: engine.frame) { [weak self] id in
            guard let self else { return }
            quickAdd.close()
            guard engine.arrangement != nil else { return }
            add(id)
            if engine.ids.count > 1 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.offerMore() } }
        }
    }

    func remove(_ id: WindowID, sendHome: Bool = true) { engine.remove(id, sendHome: sendHome); arrange(); wake() }
    func releaseAll() { engine.dissolve(); wake() }

    func adopt(_ a: Arrangement, frame: CGRect) {
        leaveOtherSpace()
        engine.adopt(a, frame: frame)
        glass.show(engine.tick(0))
        arrange(front: engine.arrangement?.tree.ids.first)
        wake()
    }

    func glassDown(at p: CGPoint, clicks: Int) {
        if let id = engine.tab(at: p) { select(id) }
        else if clicks == 2 { engine.evenOut(at: p) }
        else { engine.beginGlassDrag(at: p) }
        wake()
    }

    func select(_ id: WindowID) {
        engine.activate(id)
        desktop.focus(id)
        wake()
    }

    /// Follows clicks and app switching, so the light and the stacks match what is really in front.
    func syncFocus() {
        guard engine.arrangement != nil else { return }
        let id = desktop.front().flatMap { engine.contains($0) ? $0 : nil }
        guard id != engine.focused else { return }
        if let id { engine.activate(id) }
        engine.focused = id
        wake()
    }

    func perform(_ c: Command) {
        guard isShowing || c == .toggle else { NSSound.beep(); return }
        defer { wake() }
        if engine.focused == nil { engine.focused = desktop.front().flatMap { engine.contains($0) ? $0 : nil } ?? engine.tree?.ids.first }
        switch c {
        case .toggle:
            guard let id = desktop.front() else { NSSound.beep(); return }
            engine.contains(id) ? remove(id) : add(id)
        case .focus(let e): if let id = engine.neighbour(e) { select(id) }
        case .swap(let e): engine.swapFocused(e)
        case .zoom:
            engine.toggleZoom()
            if let z = engine.zoomed { desktop.focus(z) }
        case .even: engine.evenOutAll()
        case .nextInStack: if let id = engine.nextInStack() { select(id) }
        case .breakApart: releaseAll()
        case .undo:
            engine.undo()
            glass.show(engine.tick(0))
            arrange(front: engine.tree?.ids.first)
        case .setup: break
        }
    }

    func screensChanged() {
        // The link belongs to a display that may be gone.
        link?.invalidate(); link = nil
        engine.cancelDrag()
        engine.refit()
        if engine.arrangement != nil || !engine.isIdle { wake() }
    }

    func close() { link?.invalidate(); link = nil; glass.orderOut(nil); hint.orderOut(nil); quickAdd.close() }

    @objc private func step() {
        let now = CACurrentMediaTime()
        let scene = engine.tick(min(0.05, now - last))
        glass.show(scene)
        hint.show(scene)
        if engine.focused != accentOwner {
            accentOwner = engine.focused
            if let id = accentOwner { glass.accent = desktop.accent(of: id) }
        }
        let hasFrame = engine.arrangement != nil
        if hasFrame != hadFrame {
            hadFrame = hasFrame
            if !hasFrame { quickAdd.close() }
            onFrameChange?(hasFrame)
        }
        Feel.shared.play(scene)
        last = now
        if engine.isIdle, !engine.isWaitingForWindows, now > awakeUntil { link?.invalidate(); link = nil }
    }
}

final class FrameMenu: NSObject {
    private let stage: Stage
    private var target: WindowID = 0
    init(stage: Stage) { self.stage = stage }

    func popUp(for id: WindowID) {
        target = id
        let menu = NSMenu()
        func item(_ title: String, _ symbol: String, _ action: Selector) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(i)
        }
        if stage.engine.contains(id) {
            item("Take out of tiling frame", "rectangle.portrait.and.arrow.right", #selector(takeOut))
            item("Break apart", "rectangle.dashed", #selector(releaseAll))
        } else {
            item("Put in tiling frame", "rectangle.split.2x1", #selector(putIn))
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func putIn() { stage.add(target) }
    @objc private func takeOut() { stage.remove(target) }
    @objc private func releaseAll() { stage.releaseAll() }
}
