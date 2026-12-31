import AppKit
import Carbon.HIToolbox
import JellyCore

/// Watches the mouse and turns it into frame actions on real windows.
final class LiveController: NSObject {
    let desktop = LiveDesktop()
    let stage: Stage
    private let menu: FrameMenu
    private var tap: CFMachPort?
    private var dragging: WindowID?
    private var onGlass = false
    private var swallowRightUp = false

    override init() {
        stage = Stage(desktop: desktop)
        menu = FrameMenu(stage: stage)
        super.init()
    }

    var isRunning: Bool { tap != nil }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let types: [CGEventType] = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .rightMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, me in
            let c = Unmanaged<LiveController>.fromOpaque(me!).takeUnretainedValue()
            return c.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        registerHotKey()
        Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in self?.housekeeping() }
        return true
    }

    func toggleFrontWindow() {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let w = WindowInfo.onScreen().first(where: { $0.pid == pid && $0.layer == 0 }), desktop.canTile(w.id) else { NSSound.beep(); return }
        stage.engine.contains(w.id) ? stage.remove(w.id) : stage.add(w.id)
    }

    /// Returns true when the click belonged to us and the app underneath should not see it.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let p = event.location
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .leftMouseDown:
            guard !stage.engine.ids.isEmpty else { return false }
            switch desktop.hit(p, stage: stage) {
            case .glass:
                onGlass = true
                if event.getIntegerValueField(.mouseEventClickState) == 2 { stage.engine.evenOut(at: p) } else { stage.engine.beginGlassDrag(at: p) }
                stage.wake()
                return true
            case .window(let w):
                dragging = w.id
                stage.engine.beginWindowDrag(w.id, at: p); stage.wake()
            case .nothing: break
            }
        case .leftMouseDragged:
            guard onGlass || dragging != nil else { return false }
            stage.engine.ignoresDrag = event.flags.contains(.maskAlternate)
            stage.engine.movePointer(to: p); stage.wake()
            nudge(event)
            return onGlass
        case .leftMouseUp:
            guard onGlass || dragging != nil else { return false }
            nudge(event)
            stage.engine.endDrag(at: p); stage.wake()
            let front = dragging, ours = onGlass
            dragging = nil; onGlass = false; stage.engine.ignoresDrag = false
            // Give the clicked app a moment to come forward first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [stage] in stage.arrange(front: ours ? stage.engine.ids.first : front) }
            return ours
        case .rightMouseDown:
            guard case .window(let w) = desktop.hit(p, stage: stage),
                  event.flags.contains(.maskAlternate) || desktop.isTitleBar(p, of: w),
                  desktop.canTile(w.id) else { return false }
            swallowRightUp = true
            DispatchQueue.main.async { [menu] in menu.popUp(for: w.id) }
            return true
        case .rightMouseUp:
            defer { swallowRightUp = false }
            return swallowRightUp
        default: break
        }
        return false
    }

    /// Shifts the drag by the magnet's offset, so macOS carries the window a little ahead of the hand.
    private func nudge(_ event: CGEvent) {
        let o = stage.engine.heldOffset
        guard !onGlass, o != .zero else { return }
        event.location = CGPoint(x: event.location.x + o.dx, y: event.location.y + o.dy)
    }

    private func housekeeping() {
        guard dragging == nil, !onGlass, !stage.engine.ids.isEmpty else { return }
        for id in stage.engine.ids where desktop.isGone(id) { stage.remove(id) }
        stage.arrange()
    }

    private func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, me in
            Unmanaged<LiveController>.fromOpaque(me!).takeUnretainedValue().toggleFrontWindow()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        var ref: EventHotKeyRef?
        RegisterEventHotKey(UInt32(kVK_ANSI_J), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x4A4C_5459, id: 1), GetApplicationEventTarget(), 0, &ref)
    }
}
