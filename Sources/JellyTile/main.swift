import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let live = LiveController()
    private var status: NSStatusItem!
    private var demo: Demo?

    func applicationDidFinishLaunching(_ n: Notification) {
        let args = CommandLine.arguments
        if args.contains("--demo") {
            openDemo()
            if args.contains("--check") { checkDemo() }
            return
        }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "rectangle.split.2x1.fill", accessibilityDescription: "JellyTile")
        status.menu = NSMenu()
        status.menu?.delegate = self
        if !live.start() { askForAccess() }
        // macOS sends no notice when access is switched on, so check until it is.
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [live] t in
            if live.isRunning || (AXIsProcessTrusted() && live.start()) { t.invalidate() }
        }
    }

    /// Waits for the walkthrough to end, then reports the layout and the CPU used while nothing moves.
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
        func add(_ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command) {
            let i = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            i.target = self; i.keyEquivalentModifierMask = mods
        }
        if live.isRunning {
            add("Put front window in or out of frame", #selector(toggle), "j", [.control, .option])
            if !live.stage.engine.ids.isEmpty { add("Release all windows", #selector(releaseAll)) }
        } else {
            add("Turn on Accessibility access", #selector(askForAccess))
        }
        menu.addItem(.separator())
        add("Sounds", #selector(toggleSound))
        menu.items.last?.state = Feel.soundOn ? .on : .off
        add("Play demo", #selector(openDemo))
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "Quit JellyTile", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        quit.target = NSApp
    }

    @objc private func toggle() { live.toggleFrontWindow() }
    @objc private func toggleSound() { Feel.soundOn.toggle() }
    @objc private func releaseAll() { live.stage.releaseAll() }

    @objc private func askForAccess() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    @objc private func openDemo() {
        guard demo == nil else { return }
        demo = Demo { [weak self] in
            self?.demo = nil
            if self?.status == nil { NSApp.terminate(nil) }
        }
        demo?.play()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
