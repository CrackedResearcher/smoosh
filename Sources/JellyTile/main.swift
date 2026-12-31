import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let live = LiveController()
    private var status: NSStatusItem!
    private var demo: Demo?

    func applicationDidFinishLaunching(_ n: Notification) {
        let args = CommandLine.arguments
        if args.contains("--demo") {
            openDemo()
            if args.contains("--check") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 19) { print(self.demo?.report ?? "closed"); exit(0) }
            }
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
