import AppKit
import SmooshCore

final class LiveController: NSObject {
    let desktop = LiveDesktop()
    let stage: Stage
    private let menu: FrameMenu
    private var tap: CFMachPort?
    private var dragging: WindowID?
    private var onGlass = false
    private var swallowRightUp = false
    private var isOpening = false
    private var lastSaved: (Arrangement, CGRect)?
    private var missing: Set<WindowID> = []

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
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            // The new app's windows are reordered just after this notice.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                guard let self, self.dragging == nil else { return }
                self.stage.syncFocus()
                if let id = self.stage.engine.focused { self.stage.arrange(front: id) }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reset()
            self?.stage.screensChanged()
        }
        Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in self?.housekeeping() }
        return true
    }

    func saveSetup(named name: String) -> Bool {
        guard let s = snapshot(name) else { return false }
        SetupStore.all = SetupStore.all.filter { $0.name != name } + [s]
        return true
    }

    private func snapshot(_ name: String) -> Setup? {
        guard let a = stage.engine.arrangement else { return nil }
        return Setup(name: name, frame: stage.engine.frame, arrangement: a) { self.desktop.describe($0) }
    }

    func open(_ setup: Setup) {
        guard !isOpening else { return }
        isOpening = true
        Task { @MainActor in
            let found = await desktop.windows(for: setup.apps)
            isOpening = false
            guard let a = setup.arrangement.renaming({ found[$0] }) else { NSSound.beep(); return }
            stage.adopt(a, frame: setup.frame)
        }
    }

    /// Returns true to swallow the event.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let p = event.location
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // The button may have come up while we were cut off.
            reset()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .leftMouseDown:
            reset()
            guard !stage.engine.ids.isEmpty, stage.isShowing else { return false }
            switch desktop.hit(p, stage: stage) {
            case .glass:
                onGlass = true
                stage.glassDown(at: p, clicks: Int(event.getIntegerValueField(.mouseEventClickState)))
                return true
            case .window(let w):
                guard stage.engine.contains(w.id) || desktop.canTile(w.id) else { return false }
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
            stage.engine.ignoresDrag = event.flags.contains(.maskAlternate)
            stage.engine.endDrag(at: p); stage.wake()
            let front = dragging, ours = onGlass
            dragging = nil; onGlass = false; stage.engine.ignoresDrag = false
            // Give the clicked app a moment to come forward first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [stage] in
                stage.arrange(front: ours ? stage.engine.focused ?? stage.engine.tree?.ids.first : front)
                stage.syncFocus()
            }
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

    private func reset() {
        guard onGlass || dragging != nil else { return }
        onGlass = false; dragging = nil
        stage.engine.cancelDrag(); stage.wake()
    }

    /// Shifts the drag by the magnet's offset, so macOS carries the window a little ahead of the hand.
    private func nudge(_ event: CGEvent) {
        let o = stage.engine.heldOffset
        guard !onGlass, o != .zero else { return }
        event.location = CGPoint(x: event.location.x + o.dx, y: event.location.y + o.dy)
    }

    /// Behind the lock screen or on a sleeping display every window can look gone.
    private var isScreenAway: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool == true || CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    private func housekeeping() {
        guard dragging == nil, !onGlass, !stage.engine.ids.isEmpty, !isScreenAway else { missing = []; return }
        let visible = stage.isShowing
        // Seen missing twice in a row, because windows blink out briefly while Spaces slide.
        let gone = Set(stage.engine.ids.filter { desktop.isGone($0, frameVisible: visible || stage.glass.isVisible && stage.glass.isOnActiveSpace) })
        for id in gone.intersection(missing) { stage.remove(id, sendHome: false) }
        missing = gone
        guard visible else { return }
        stage.syncFocus()
        stage.arrange()
        if let now = stage.engine.arrangement, lastSaved.map({ $0 != (now, stage.engine.frame) }) ?? true { lastSaved = (now, stage.engine.frame); SetupStore.last = snapshot("Last frame") }
    }
}
