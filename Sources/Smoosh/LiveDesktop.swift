import AppKit
import ApplicationServices
import SmooshCore

// Private but long-stable: the only way to match an Accessibility window to its window number.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: inout CGWindowID) -> AXError

struct WindowInfo {
    let id: WindowID, pid: pid_t, bounds: CGRect, layer: Int, onScreen: Bool
    init?(_ d: [String: Any]) {
        guard let id = d[kCGWindowNumber as String] as? WindowID,
              let pid = d[kCGWindowOwnerPID as String] as? pid_t,
              let b = d[kCGWindowBounds as String] as? NSDictionary,
              let r = CGRect(dictionaryRepresentation: b),
              (d[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
        self.id = id; self.pid = pid; bounds = r
        layer = d[kCGWindowLayer as String] as? Int ?? 0
        onScreen = d[kCGWindowIsOnscreen as String] as? Bool ?? false
    }

    /// Everything on screen, front to back.
    static func onScreen() -> [WindowInfo] {
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return raw.compactMap(WindowInfo.init)
    }

    static func one(_ id: WindowID) -> WindowInfo? {
        (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first.flatMap(WindowInfo.init)
    }
}

/// Moves one app's window off the main thread. Slow apps skip steps instead of holding up the animation.
private final class Mover {
    let element: AXUIElement
    private let queue = DispatchQueue(label: "smoosh.mover", qos: .userInteractive)
    private let lock = NSLock()
    private var next: CGRect?
    private var running = false

    init(_ element: AXUIElement) {
        self.element = element
        AXUIElementSetMessagingTimeout(element, 0.5)
    }

    func move(to r: CGRect) {
        lock.lock(); defer { lock.unlock() }
        next = r
        guard !running else { return }
        running = true
        queue.async { self.drain() }
    }

    private func drain() {
        var lastSize: CGSize?
        while true {
            lock.lock()
            guard let r = next else { running = false; lock.unlock(); return }
            next = nil
            lock.unlock()
            var p = r.origin, s = r.size
            AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &p)!)
            if s != lastSize {
                AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &s)!)
                lastSize = s
            }
        }
    }

    var isMinimized: Bool {
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &v)
        return v as? Bool ?? false
    }
}

final class LiveDesktop: Desktop {
    private var movers: [WindowID: Mover] = [:]
    private var misses: [WindowID: CFTimeInterval] = [:]

    // macOS owns a real window while it is being dragged; LiveController nudges the drag itself instead.
    let movesHeldWindow = false

    func bounds(of id: WindowID) -> CGRect? { WindowInfo.one(id)?.bounds }
    func setBounds(_ r: CGRect, of id: WindowID) { mover(for: id)?.move(to: r) }
    func area(for r: CGRect) -> CGRect { flip(screen(for: r).visibleFrame).insetBy(dx: 6, dy: 6) }

    func isGone(_ id: WindowID, frameVisible: Bool) -> Bool {
        guard let info = WindowInfo.one(id) else { movers[id] = nil; return true }
        if info.onScreen { return false }
        // Off screen while the frame is visible: closed but kept alive, minimised, full screen or moved to another Space.
        if frameVisible { return true }
        return NSRunningApplication(processIdentifier: info.pid)?.isHidden == true || mover(for: id)?.isMinimized == true
    }

    func isShowing(_ ids: [WindowID]) -> Bool {
        let set = Set(ids)
        return WindowInfo.onScreen().contains { set.contains($0.id) }
    }

    func canTile(_ id: WindowID) -> Bool {
        guard let e = mover(for: id)?.element, isSettable(kAXPositionAttribute, e) == true else { return false }
        // Fixed-size app windows are welcome; dialogs and palettes are not.
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(e, kAXSubroleAttribute as CFString, &v)
        return isSettable(kAXSizeAttribute, e) == true || v as? String == kAXStandardWindowSubrole
    }

    /// Nil when the app did not answer, which is not the same as no.
    private func isSettable(_ attribute: String, _ e: AXUIElement) -> Bool? {
        var ok: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(e, attribute as CFString, &ok) == .success ? ok.boolValue : nil
    }

    func fixedSize(of id: WindowID) -> CGSize? {
        guard let e = mover(for: id)?.element, isSettable(kAXSizeAttribute, e) == false else { return nil }
        return bounds(of: id)?.size
    }

    private func mover(for id: WindowID) -> Mover? {
        if let m = movers[id] { return m }
        // A failed lookup is slow and runs on the main thread, so do not repeat it every frame.
        if let missed = misses[id], CACurrentMediaTime() - missed < 2 { return nil }
        guard let pid = WindowInfo.one(id)?.pid, pid != getpid() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v)
        for e in v as? [AXUIElement] ?? [] {
            var n: CGWindowID = 0
            if _AXUIElementGetWindow(e, &n) == .success, n == id {
                let m = Mover(e); movers[id] = m; misses[id] = nil; return m
            }
        }
        misses[id] = CACurrentMediaTime()
        return nil
    }

    func focus(_ id: WindowID) {
        guard let e = mover(for: id)?.element, let pid = WindowInfo.one(id)?.pid else { return }
        AXUIElementSetAttributeValue(e, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(e, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: pid)?.activate()
    }

    /// Includes menu bar apps such as Tailscale, which have real windows but no Dock icon.
    private func ordinary() -> [WindowInfo] {
        WindowInfo.onScreen().filter {
            $0.layer == 0 && $0.bounds.width > 120 && $0.bounds.height > 100
                && $0.pid != getpid() && (NSRunningApplication(processIdentifier: $0.pid)?.activationPolicy ?? .prohibited) != .prohibited
        }
    }

    func front() -> WindowID? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let w = ordinary().first(where: { $0.pid == pid }), canTile(w.id) else { return nil }
        return w.id
    }

    func candidates() -> [Candidate] {
        var usable: [WindowInfo] = []
        for w in ordinary() where usable.count < 10 && canTile(w.id) { usable.append(w) }
        return usable.compactMap { w in
            guard let app = NSRunningApplication(processIdentifier: w.pid), let icon = app.icon else { return nil }
            return Candidate(id: w.id, name: app.localizedName ?? "Window", icon: icon)
        }
    }

    private var accents: [pid_t: NSColor] = [:]
    func accent(of id: WindowID) -> NSColor {
        guard let pid = WindowInfo.one(id)?.pid else { return .white }
        if let c = accents[pid] { return c }
        let c = NSRunningApplication(processIdentifier: pid)?.icon?.liveliestColor ?? .white
        accents[pid] = c
        return c
    }

    private func title(of id: WindowID) -> String {
        guard let e = mover(for: id)?.element else { return "" }
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(e, kAXTitleAttribute as CFString, &v)
        return v as? String ?? ""
    }

    func describe(_ id: WindowID) -> Setup.App? {
        guard let pid = WindowInfo.one(id)?.pid, let b = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { return nil }
        return Setup.App(bundle: b, title: title(of: id))
    }

    /// Finds a window for each app in a setup, opening apps that are not running. Gives up on stragglers after 8 seconds.
    @MainActor func windows(for apps: [Setup.App]) async -> [WindowID: WindowID] {
        var found: [WindowID: WindowID] = [:], opened: Set<String> = []
        for _ in 0..<27 {
            let open = ordinary().filter { !found.values.contains($0.id) && canTile($0.id) }
                .map { (id: $0.id, bundle: NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier, title: title(of: $0.id)) }
            // Exact titles first, so two windows of one app do not swap places.
            for exact in [true, false] {
                for (i, app) in apps.enumerated() where found[WindowID(i)] == nil {
                    if let w = open.first(where: { w in w.bundle == app.bundle && !found.values.contains(w.id) && (!exact || w.title == app.title) }) {
                        found[WindowID(i)] = w.id
                    }
                }
            }
            if found.count == apps.count { break }
            for (i, app) in apps.enumerated() where found[WindowID(i)] == nil && opened.insert(app.bundle).inserted {
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundle) else { continue }
                let how = NSWorkspace.OpenConfiguration()
                how.activates = false
                _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: how)
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
        return found
    }

    func arrange(glass: NSPanel, tiles: [WindowID], front: WindowID?) {
        let set = Set(tiles)
        let stack = WindowInfo.onScreen().filter { $0.layer == 0 && $0.id != WindowID(max(0, glass.windowNumber)) }
        guard let lowest = stack.lastIndex(where: { set.contains($0.id) }) else { return }
        let area = tiles.compactMap { id in stack.first { $0.id == id }?.bounds }.reduce(CGRect.null) { $0.union($1) }
        let covered = stack[..<lowest].contains { !set.contains($0.id) && $0.bounds.intersects(area) }
        if covered, let front, set.contains(front) {
            for id in tiles.filter({ $0 != front }) + [front] {
                if let e = mover(for: id)?.element { AXUIElementPerformAction(e, kAXRaiseAction as CFString) }
            }
        }
        glass.order(.below, relativeTo: Int(WindowInfo.onScreen().last { set.contains($0.id) }?.id ?? stack[lowest].id))
    }

    enum Hit { case glass, window(WindowInfo), nothing }

    func hit(_ p: CGPoint, stage: Stage) -> Hit {
        for w in WindowInfo.onScreen() where w.bounds.contains(p) {
            if w.id == WindowID(max(0, stage.glass.windowNumber)) {
                if stage.engine.isGlass(at: p) { return .glass }
                continue
            }
            if w.layer == 0 { return .window(w) }
            // A menu, the Dock or a popover is on top here.
            if w.layer > 0, w.layer < 1000, w.bounds.width < 1200 { return .nothing }
        }
        return .nothing
    }

    /// True for the empty part of a title bar or toolbar, so tabs and buttons keep their own menus.
    func isTitleBar(_ p: CGPoint, of w: WindowInfo) -> Bool {
        let y = p.y - w.bounds.minY
        guard y < 52 else { return false }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.15)
        var e: AXUIElement?, role: CFTypeRef?
        guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &e) == .success, let e else { return y < 28 }
        AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &role)
        switch role as? String {
        case kAXWindowRole, kAXToolbarRole: return true
        case kAXStaticTextRole, kAXGroupRole, kAXTabGroupRole, kAXSplitGroupRole: return y < 30
        default: return false
        }
    }
}

extension NSImage {
    /// The most colourful part of an app icon, brightened so it reads as light.
    var liveliestColor: NSColor {
        let n = 16
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return .white }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw(in: NSRect(x: 0, y: 0, width: n, height: n))
        NSGraphicsContext.restoreGraphicsState()
        var bins = [(weight: CGFloat, hue: CGFloat)](repeating: (0, 0), count: 12)
        for x in 0..<n { for y in 0..<n {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.alphaComponent > 0.5 else { continue }
            let w = c.saturationComponent * c.brightnessComponent, b = min(11, Int(c.hueComponent * 12))
            guard w > 0.25 else { continue }
            bins[b].weight += w; bins[b].hue += c.hueComponent * w
        } }
        guard let best = bins.max(by: { $0.weight < $1.weight }), best.weight > 4 else { return .white }
        return NSColor(deviceHue: best.hue / best.weight, saturation: 0.55, brightness: 1, alpha: 1)
    }
}
