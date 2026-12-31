import AppKit
import JellyCore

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
    }

    override var canBecomeKey: Bool { false }

    func show(_ scene: Scene) {
        guard let f = scene.frame else { orderOut(nil); return }
        let screenFrame = JellyTile.screen(for: f).frame
        if frame != screenFrame { setFrame(screenFrame, display: false) }
        let origin = flip(screenFrame).origin
        func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -origin.x, dy: -origin.y) }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        frameGlass.isHidden = false
        frameGlass.frame = local(f)
        skirtGlass.isHidden = scene.skirt == nil
        if let s = scene.skirt { skirtGlass.frame = local(s) }
        while grips.count < scene.grips.count {
            let v = NSView(); v.wantsLayer = true
            v.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.65).cgColor
            v.layer?.cornerRadius = 2
            host.addSubview(v); grips.append(v)
        }
        for (i, v) in grips.enumerated() {
            v.isHidden = i >= scene.grips.count
            if !v.isHidden { v.frame = local(scene.grips[i]) }
        }
        CATransaction.commit()
    }

    override func sendEvent(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp: onMouse?(e.type, pointerLocation(), e.clickCount)
        default: super.sendEvent(e)
        }
    }
}

/// A soft light over the spot where the held window will land.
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
    private let desktop: Desktop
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
        awakeUntil = CACurrentMediaTime() + 0.5
        engine.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard link == nil else { return }
        last = CACurrentMediaTime()
        link = NSScreen.main?.displayLink(target: self, selector: #selector(step))
        link?.add(to: .main, forMode: .common)
    }

    func arrange(front: WindowID? = nil) {
        guard !engine.ids.isEmpty else { return }
        desktop.arrange(glass: glass, tiles: engine.ids, front: front)
    }

    func add(_ id: WindowID) {
        engine.add(id)
        glass.show(engine.tick(0))
        arrange(front: id)
        wake()
    }

    func remove(_ id: WindowID) { engine.remove(id); wake() }
    func releaseAll() { engine.dissolve(); wake() }

    func close() { link?.invalidate(); link = nil; glass.orderOut(nil); hint.orderOut(nil) }

    @objc private func step() {
        let now = CACurrentMediaTime()
        let scene = engine.tick(min(0.05, now - last))
        glass.show(scene)
        hint.show(scene)
        Feel.shared.play(scene)
        last = now
        if engine.isIdle, now > awakeUntil { link?.invalidate(); link = nil }
    }
}

/// The right-click menu, shared by real windows and the demo.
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
            item("Release all windows", "rectangle.dashed", #selector(releaseAll))
        } else {
            item("Put in tiling frame", "rectangle.split.2x1", #selector(putIn))
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func putIn() { stage.add(target) }
    @objc private func takeOut() { stage.remove(target) }
    @objc private func releaseAll() { stage.releaseAll() }
}
