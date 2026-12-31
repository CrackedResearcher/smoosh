import AppKit
import SmooshCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let live = LiveController()
    private var status: NSStatusItem!
    private var demo: Demo?
    private var settings: NSWindow?
    private let keys = HotKeys()

    func applicationDidFinishLaunching(_ n: Notification) {
        Prefs.load()
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--render-views"), i + 1 < args.count { renderViews(to: args[i + 1]); exit(0) }
        keys.onCommand = { [weak self] in self?.perform($0) }
        live.stage.onFrameChange = { [weak self] _ in self?.updateKeys() }
        NotificationCenter.default.addObserver(forName: Prefs.changed, object: nil, queue: .main) { [weak self] _ in
            self?.stage.wake(); self?.updateKeys()
        }
        updateKeys()
        if args.contains("--demo") {
            openDemo()
            if args.contains("--check") { checkDemo() }
            return
        }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "rectangle.split.2x1.fill", accessibilityDescription: "Smoosh")
        status.menu = NSMenu()
        status.menu?.delegate = self
        if !live.start() { openSettings() }
        // macOS sends no notice when access is switched on, so check until it is.
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [live] t in
            if live.isRunning || (AXIsProcessTrusted() && live.start()) { t.invalidate() }
        }
    }

    private var stage: Stage { demo?.stage ?? live.stage }

    private func updateKeys() {
        keys.update(hasFrame: stage.engine.arrangement != nil, setups: demo == nil ? SetupStore.all.count : 0)
    }

    private func perform(_ c: Command) {
        if case .setup(let i) = c {
            let all = SetupStore.all
            if i < all.count, live.isRunning { live.open(all[i]) }
        } else if demo != nil || live.isRunning { stage.perform(c) }
    }

    private func checkDemo() {
        func cpu() -> Double {
            var u = rusage(); getrusage(RUSAGE_SELF, &u)
            return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        }
        Task { @MainActor in
            await demo?.finished()
            try? await Task.sleep(for: .seconds(1.5))
            let before = cpu(), idle = demo?.stage.engine.isIdle ?? false
            try? await Task.sleep(for: .seconds(3))
            print(demo?.report ?? "closed early")
            print("engine idle: \(idle), idle CPU: \(String(format: "%.1f", (cpu() - before) / 3 * 100))%")
            exit(0)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = [.control, .option], tag: Int = 0) {
            let i = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            i.target = self; i.keyEquivalentModifierMask = mods; i.tag = tag
        }
        let hasFrame = live.stage.engine.arrangement != nil, setups = SetupStore.all
        if live.isRunning {
            add("Put front window in or out of frame", #selector(toggle), "j")
            if hasFrame { add("Break apart", #selector(breakApart), "\u{8}") }
            if live.stage.engine.canUndo { add("Undo", #selector(undo), "z") }
            if !hasFrame, SetupStore.last != nil { add("Bring back last frame", #selector(openLast)) }
            menu.addItem(.separator())
            for (i, s) in setups.enumerated() { add(s.name, #selector(openSetup), i < 5 ? "\(i + 1)" : "", tag: i) }
            if hasFrame { add("Save this setup…", #selector(saveSetup)) }
        } else {
            add("Turn on Accessibility access", #selector(openSettings))
        }
        menu.addItem(.separator())
        add("Play demo", #selector(openDemo))
        add("Settings…", #selector(openSettings), ",", .command)
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "Quit Smoosh", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        quit.target = NSApp
    }

    @objc private func toggle() { live.stage.perform(.toggle) }
    @objc private func breakApart() { live.stage.perform(.breakApart) }
    @objc private func undo() { live.stage.perform(.undo) }
    @objc private func openLast() { if let s = SetupStore.last { live.open(s) } }
    @objc private func openSetup(_ i: NSMenuItem) { live.open(SetupStore.all[i.tag]) }

    @objc private func saveSetup() {
        let a = NSAlert()
        a.messageText = "Save this setup"
        a.informativeText = "Smoosh will open these apps and put them back in place."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Work"
        a.accessoryView = field
        a.addButton(withTitle: "Save"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        NSApp.activate()
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        let used = Set(SetupStore.all.map(\.name))
        let free = (1...).lazy.map { "Setup \($0)" }.first { !used.contains($0) }!
        if !live.saveSetup(named: name.isEmpty ? free : name) { NSSound.beep() }
        updateKeys()
    }

    @objc private func openSettings() {
        if settings == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            w.title = "Smoosh"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settings = w
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    @objc private func openDemo() {
        guard demo == nil else { return }
        demo = Demo { [weak self] in
            self?.demo = nil
            self?.updateKeys()
            if self?.status == nil { NSApp.terminate(nil) }
        }
        demo?.stage.onFrameChange = { [weak self] _ in self?.updateKeys() }
        demo?.play()
        updateKeys()
    }

    /// Draws our own views to files, for checking them without recording the screen.
    private func renderViews(to dir: String) {
        func save(_ v: some View, _ size: CGSize?, _ name: String) {
            let h = NSHostingView(rootView: v)
            let w = NSWindow(contentRect: CGRect(origin: .zero, size: size ?? h.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = h
            h.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date() + 0.3)
            guard let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return }
            h.cacheDisplay(in: h.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
        }
        save(SettingsView(), CGSize(width: 480, height: 980), "settings")
        let icons = ["note.text", "music.note", "terminal"].enumerated().map {
            Candidate(id: WindowID($0.offset), name: $0.element, icon: NSImage(systemSymbolName: $0.element, accessibilityDescription: nil)!)
        }
        save(QuickAddView(list: icons, pick: { _ in }, close: {}).background(.gray), nil, "quickadd")
        save(NotesApp(), CGSize(width: 500, height: 390), "notes")
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
