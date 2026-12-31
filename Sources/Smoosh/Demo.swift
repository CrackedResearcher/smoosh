import AppKit
import SmooshCore
import SwiftUI

/// A stand-in app window. It is a real window, so the glass behaves exactly as it does with other apps.
private final class DemoWindow: NSPanel {
    unowned let demo: Demo
    private var grab: CGVector?

    init(_ demo: Demo, _ r: CGRect, _ view: some View) {
        self.demo = demo
        super.init(contentRect: flip(r), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        level = Demo.level; hidesOnDeactivate = false; isReleasedWhenClosed = false
        animationBehavior = .none
        let host = NSHostingView(rootView: view.clipShape(.rect(cornerRadius: 16)))
        host.sizingOptions = []
        contentView = host
    }

    var id: WindowID { WindowID(windowNumber) }
    var bounds: CGRect { flip(frame) }
    override var canBecomeKey: Bool { true }

    override func sendEvent(_ e: NSEvent) {
        let p = pointerLocation()
        switch e.type {
        case .leftMouseDown:
            demo.raise(id)
            guard p.y - bounds.minY < 44 else { return }
            grab = CGVector(dx: p.x - bounds.minX, dy: p.y - bounds.minY)
            demo.stage.engine.beginWindowDrag(id, at: p); demo.stage.wake()
        case .leftMouseDragged:
            guard let grab else { return }
            let o = demo.stage.engine.heldOffset
            setFrame(flip(CGRect(origin: CGPoint(x: p.x - grab.dx + o.dx, y: p.y - grab.dy + o.dy), size: bounds.size)), display: true)
            demo.stage.engine.ignoresDrag = e.modifierFlags.contains(.option)
            demo.stage.engine.movePointer(to: p); demo.stage.wake()
        case .leftMouseUp:
            guard grab != nil else { return }
            grab = nil
            demo.stage.engine.endDrag(at: p); demo.stage.wake(); demo.raise(id)
        case .rightMouseDown: demo.menu.popUp(for: id)
        case .keyDown where e.keyCode == 53: demo.close()
        default: super.sendEvent(e)
        }
    }
}

final class Demo: Desktop {
    static let level = NSWindow.Level.floating
    private(set) lazy var stage = Stage(desktop: self, level: Demo.level)
    private(set) lazy var menu = FrameMenu(stage: stage)
    private var windows: [DemoWindow] = []
    private var backdrop: NSPanel!
    private var cursor: NSPanel!
    private var timer: Timer?
    private var script: Task<Void, Never>?
    private let caption = Caption()
    private let onClose: () -> Void
    private let home: CGRect

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
        home = flip(NSScreen.main!.visibleFrame)
        let screen = NSScreen.main!
        backdrop = panel(screen.frame, Backdrop(caption: caption, close: { [weak self] in self?.close() }, replay: { [weak self] in self?.play() }))
        backdrop.orderFrontRegardless()
        let image = NSCursor.arrow.image
        cursor = panel(CGRect(origin: .zero, size: CGSize(width: image.size.width * 1.4, height: image.size.height * 1.4)), Image(nsImage: image).resizable())
        cursor.level = .statusBar; cursor.ignoresMouseEvents = true
        stage.glass.onMouse = { [weak self] type, p, clicks in
            guard let e = self?.stage.engine else { return }
            switch type {
            case .leftMouseDown: self?.stage.glassDown(at: p, clicks: clicks)
            case .leftMouseDragged: e.movePointer(to: p)
            default: e.endDrag(at: p)
            }
            self?.stage.wake()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
            guard let self, NSEvent.pressedMouseButtons == 0 else { return }
            stage.glass.ignoresMouseEvents = !stage.engine.isGlass(at: pointerLocation())
        }
    }

    private func panel(_ r: CGRect, _ view: some View) -> NSPanel {
        let p = NSPanel(contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.level = Demo.level; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view); host.sizingOptions = []
        p.contentView = host
        return p
    }

    let movesHeldWindow = true
    func fixedSize(of id: WindowID) -> CGSize? { nil }
    private var top: WindowID?
    private let looks: [(name: String, symbol: String, color: NSColor)] = [
        ("Notes", "note.text", .systemYellow), ("Music", "music.note", .systemPink), ("Terminal", "terminal", .systemTeal)]

    func isShowing(_ ids: [WindowID]) -> Bool { true }
    func focus(_ id: WindowID) { top = id; windows.first { $0.id == id }?.orderFrontRegardless() }
    func front() -> WindowID? { top }
    func candidates() -> [Candidate] {
        zip(windows, looks).map { w, l in
            let style = NSImage.SymbolConfiguration(pointSize: 26, weight: .medium).applying(.init(paletteColors: [l.color]))
            return Candidate(id: w.id, name: l.name, icon: NSImage(systemSymbolName: l.symbol, accessibilityDescription: l.name)!.withSymbolConfiguration(style)!)
        }
    }
    func accent(of id: WindowID) -> NSColor { zip(windows, looks).first { $0.0.id == id }?.1.color ?? .white }
    func bounds(of id: WindowID) -> CGRect? { windows.first { $0.id == id }?.bounds }
    func setBounds(_ r: CGRect, of id: WindowID) { windows.first { $0.id == id }?.setFrame(flip(r), display: true) }
    func area(for r: CGRect) -> CGRect { home.insetBy(dx: 40, dy: 60) }

    func arrange(glass: NSPanel, tiles: [WindowID], front: WindowID?) {
        for id in tiles.filter({ $0 != front }) + [front].compactMap({ $0 }) where tiles.contains(id) {
            windows.first { $0.id == id }?.orderFrontRegardless()
        }
        if let lowest = tiles.first(where: { $0 != front }) ?? tiles.first { glass.order(.below, relativeTo: Int(lowest)) }
    }

    func raise(_ id: WindowID) {
        top = id
        stage.syncFocus()
        if stage.engine.contains(id) { stage.arrange(front: id) } else { windows.first { $0.id == id }?.orderFrontRegardless() }
    }

    func close() {
        script?.cancel(); timer?.invalidate(); stage.close()
        (windows + [backdrop, cursor]).forEach { $0?.orderOut(nil) }
        onClose()
    }

    private func reset() {
        script?.cancel()
        stage.engine.ids.forEach { stage.engine.remove($0) }
        windows.forEach { $0.orderOut(nil) }
        let u = home.width / 1512, v = home.height / 900
        func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: home.minX + x * u, y: home.minY + y * v, width: w * u, height: h * v)
        }
        windows = [DemoWindow(self, r(150, 130, 560, 400), NotesApp()),
                   DemoWindow(self, r(990, 210, 380, 340), MusicApp()),
                   DemoWindow(self, r(520, 610, 620, 210), TerminalApp())]
        windows.forEach { $0.orderFrontRegardless() }
    }

    func play() {
        reset()
        script = Task { @MainActor [weak self] in await self?.walkthrough() }
    }

    @MainActor private func walkthrough() async {
        let (notes, music, term) = (windows[0], windows[1], windows[2])
        func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        defer { if !Task.isCancelled { cursor.orderOut(nil); caption.text = "Your turn. Pull one out, then throw it back at the glass." } }

        caption.text = "Right-click a title bar and put it in a tiling frame"
        var hand = CGPoint(x: notes.bounds.maxX + 90, y: notes.bounds.minY + 160)
        moveCursor(hand); cursor.orderFrontRegardless()
        await pause(0.8)
        await glide(&hand, to: CGPoint(x: notes.bounds.midX, y: notes.bounds.minY + 18), 0.7)
        await pause(0.5)
        if Task.isCancelled { return }
        top = notes.id
        stage.add(notes.id)
        await pause(1.3)

        caption.text = "Bring another window close and the glass reaches for it"
        await carry(music, from: &hand, by: CGVector(dx: notes.bounds.maxX + 128 - music.bounds.minX, dy: -40), 1.3, thenHold: 0.7, finish: CGVector(dx: -50, dy: 0))
        await pause(1.4)

        caption.text = "Drop one below and it stretches across the bottom"
        let f = stage.engine.frame
        await carry(term, from: &hand, by: CGVector(dx: f.midX - term.bounds.midX, dy: f.maxY + 106 - term.bounds.minY), 1.1, thenHold: 0.5, finish: CGVector(dx: 0, dy: -44))
        await pause(1.5)

        caption.text = "Drag the gap to resize both sides"
        guard !Task.isCancelled else { return }
        let gap = CGPoint(x: notes.bounds.maxX + 6, y: notes.bounds.midY)
        await glide(&hand, to: gap, 0.6)
        stage.engine.beginGlassDrag(at: gap)
        for x in [110.0, -60.0] {
            await glide(&hand, to: CGPoint(x: gap.x + x, y: gap.y), 0.8) { [stage] in stage.engine.movePointer(to: $0); stage.wake() }
        }
        stage.engine.endDrag(at: hand); stage.wake()
        await pause(0.9)

        caption.text = "Drop one on another's title bar to stack them"
        await carry(music, from: &hand, by: CGVector(dx: notes.bounds.midX + 60 - music.bounds.midX, dy: 4), 1.1, thenHold: 0.5, finish: .zero)
        await pause(0.4)
        guard !Task.isCancelled else { return }

        caption.text = "Click the small bars to switch between them"
        if let tab = stage.engine.tick(0).tabs.first(where: { !$0.isActive }) {
            await glide(&hand, to: tab.rect.center, 0.6)
            guard !Task.isCancelled else { return }
            stage.glassDown(at: tab.rect.center, clicks: 1)
            await pause(1.1)
        }

        caption.text = "Shake the glass and everything goes back home"
        let rim = CGPoint(x: stage.engine.frame.midX + 120, y: stage.engine.frame.maxY - 5)
        await glide(&hand, to: rim, 0.6)
        guard !Task.isCancelled else { return }
        stage.engine.beginGlassDrag(at: rim)
        for x in [70.0, -70, 70, -70, 70, -70] {
            await glide(&hand, to: CGPoint(x: rim.x + x, y: rim.y), 0.13) { [stage] in stage.engine.movePointer(to: $0); stage.wake() }
        }
        stage.engine.endDrag(at: hand); stage.wake()
        await pause(1.5)
        guard !Task.isCancelled else { return }

        caption.text = "Control + Option + Z brings it all back"
        stage.perform(.undo)
        await pause(1.0)
        stage.perform(.undo)
        await pause(1.2)
    }

    private func moveCursor(_ p: CGPoint) {
        cursor.setFrameOrigin(flip(CGRect(x: p.x - 7, y: p.y - 6, width: cursor.frame.width, height: cursor.frame.height)).origin)
    }

    @MainActor private func glide(_ hand: inout CGPoint, to end: CGPoint, _ seconds: Double, _ each: (CGPoint) -> Void = { _ in }) async {
        let start = hand, t0 = CACurrentMediaTime()
        while !Task.isCancelled {
            let t = min(1, (CACurrentMediaTime() - t0) / seconds), k = t * t * (3 - 2 * t)
            hand = CGPoint(x: start.x + (end.x - start.x) * k, y: start.y + (end.y - start.y) * k)
            moveCursor(hand); each(hand)
            if t == 1 { return }
            try? await Task.sleep(for: .milliseconds(8))
        }
    }

    @MainActor private func carry(_ w: DemoWindow, from hand: inout CGPoint, by d: CGVector, _ seconds: Double, thenHold hold: Double, finish: CGVector) async {
        guard !Task.isCancelled else { return }
        await glide(&hand, to: CGPoint(x: w.bounds.midX, y: w.bounds.minY + 16), 0.6)
        guard !Task.isCancelled else { return }
        raise(w.id)
        let origin = w.bounds, grab = hand
        stage.engine.beginWindowDrag(w.id, at: hand)
        let follow: (CGPoint) -> Void = { [stage] p in
            let o = stage.engine.heldOffset
            w.setFrame(flip(origin.offsetBy(dx: p.x - grab.x + o.dx, dy: p.y - grab.y + o.dy)), display: true)
            stage.engine.movePointer(to: p); stage.wake()
        }
        let near = CGPoint(x: grab.x + d.dx, y: grab.y + d.dy)
        await glide(&hand, to: near, seconds, follow)
        try? await Task.sleep(for: .seconds(hold))
        await glide(&hand, to: CGPoint(x: near.x + finish.dx, y: near.y + finish.dy), 0.6, follow)
        try? await Task.sleep(for: .seconds(0.9))
        guard !Task.isCancelled else { return }
        stage.engine.endDrag(at: hand); stage.wake()
        stage.arrange(front: w.id)
    }

    func finished() async { await script?.value }

    var report: String {
        "frame \(stage.engine.frame)\n" + windows.map { "\($0.id): \($0.bounds) tiled=\(stage.engine.contains($0.id))" }.joined(separator: "\n")
    }
}

@Observable final class Caption { var text = "" }

private struct Backdrop: View {
    let caption: Caption
    let close: () -> Void, replay: () -> Void
    var body: some View {
        ZStack(alignment: .bottom) {
            MeshGradient(width: 3, height: 3,
                         points: [[0, 0], [0.5, 0], [1, 0], [0, 0.45], [0.6, 0.55], [1, 0.4], [0, 1], [0.4, 1], [1, 1]],
                         colors: [Color(red: 0.05, green: 0.22, blue: 0.30), Color(red: 0.10, green: 0.42, blue: 0.50), Color(red: 0.98, green: 0.72, blue: 0.50),
                                  Color(red: 0.09, green: 0.38, blue: 0.42), Color(red: 0.93, green: 0.45, blue: 0.42), Color(red: 0.99, green: 0.80, blue: 0.58),
                                  Color(red: 0.13, green: 0.14, blue: 0.30), Color(red: 0.45, green: 0.22, blue: 0.42), Color(red: 0.86, green: 0.36, blue: 0.40)])
            HStack(spacing: 14) {
                Text(caption.text).font(.system(size: 15, weight: .medium)).contentTransition(.opacity)
                Button("Replay", action: replay)
                Button("Close demo", action: close)
            }
            .buttonStyle(.glass)
            .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 8)
            .glassEffect(.regular, in: .capsule)
            .padding(.bottom, 26)
            .animation(.easeOut(duration: 0.25), value: caption.text)
        }
        .ignoresSafeArea()
    }
}

private struct Chrome<Content: View>: View {
    let title: String, bar: Color, ink: Color
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                HStack(spacing: 8) {
                    ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.79, blue: 0.25)], id: \.self) {
                        Circle().fill($0).frame(width: 12, height: 12)
                    }
                    Spacer()
                }.padding(.leading, 14)
            }
            .frame(height: 38).background(bar)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
        }.background(bar)
    }
}

struct NotesApp: View {
    var body: some View {
        Chrome(title: "Notes", bar: .white, ink: Color(white: 0.25)) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Trip to Kyoto").font(.system(size: 26, weight: .bold))
                Text("Land on Thursday evening. Drop the bags, then walk along the river before dinner.")
                ForEach(["Book the train from Osaka", "Fushimi Inari before 7am", "Ask Mei about the tea house", "Leave Sunday free"], id: \.self) {
                    Label($0, systemImage: "circle").foregroundStyle(Color(white: 0.3))
                }
            }
            .font(.system(size: 15)).foregroundStyle(Color(white: 0.12)).padding(.horizontal, 26).padding(.top, 14)
        }
    }
}

struct MusicApp: View {
    var body: some View {
        Chrome(title: "Music", bar: Color(red: 0.17, green: 0.09, blue: 0.16), ink: .white.opacity(0.8)) {
            VStack(alignment: .leading, spacing: 14) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(AngularGradient(colors: [.orange, .pink, .indigo, .teal, .orange], center: .bottomLeading))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text("Low Tide").font(.system(size: 20, weight: .bold))
                Capsule().fill(.white.opacity(0.2)).frame(height: 4)
                    .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: 110, height: 4) }
                HStack(spacing: 28) { ForEach(["backward.fill", "pause.fill", "forward.fill"], id: \.self) { Image(systemName: $0) } }
                    .font(.system(size: 20)).frame(maxWidth: .infinity)
            }.foregroundStyle(.white).padding(20)
        }
    }
}

struct TerminalApp: View {
    var body: some View {
        Chrome(title: "Terminal", bar: Color(red: 0.07, green: 0.10, blue: 0.13), ink: .white.opacity(0.7)) {
            Text("~/smoosh $ swift test\nBuild complete\n8 tests passed\n~/smoosh $ ▍")
                .font(.system(size: 14, design: .monospaced)).lineSpacing(5)
                .foregroundStyle(Color(red: 0.62, green: 0.90, blue: 0.80)).padding(18)
        }
    }
}
