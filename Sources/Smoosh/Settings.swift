import AppKit
import ServiceManagement
import SmooshCore
import SwiftUI

enum Prefs {
    static let changed = Notification.Name("SmooshPrefsChanged")
    static func load() {
        let d = UserDefaults.standard
        d.register(defaults: ["pull": 1.0, "wobble": 1.0, "gap": 12.0, "sound": true, "focusLight": true])
        Engine.Metrics.pull = d.double(forKey: "pull")
        Engine.Metrics.wobble = d.double(forKey: "wobble")
        Engine.Metrics.gap = d.double(forKey: "gap").rounded()
    }
}

enum SetupStore {
    static var all: [Setup] {
        get { UserDefaults.standard.data(forKey: "setups").map { Setup.list(from: $0).setups } ?? [] }
        set {
            let d = UserDefaults.standard
            if let old = d.data(forKey: "setups"), Setup.list(from: old).damaged { d.set(old, forKey: "setupsBackup") }
            write(newValue, "setups")
        }
    }
    static var last: Setup? {
        get { read("lastFrame") }
        set { write(newValue, "lastFrame") }
    }
    private static func read<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    private static func write<T: Encodable>(_ v: T, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(v), forKey: key)
    }
}

struct SettingsView: View {
    @AppStorage("pull") private var pull = 1.0
    @AppStorage("wobble") private var wobble = 1.0
    @AppStorage("gap") private var gap = 12.0
    @AppStorage("sound") private var sound = true
    @AppStorage("focusLight") private var focusLight = true
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var setups = SetupStore.all
    @State private var trusted = AXIsProcessTrusted()
    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            if !trusted {
                Section {
                    LabeledContent {
                        Button("Turn on") { askForAccess() }.buttonStyle(.borderedProminent)
                    } label: {
                        Text("Smoosh needs Accessibility access")
                        Text("macOS requires it before an app can move other apps' windows.")
                    }
                }
            }
            Section("Feel") {
                slider("Magnet strength", $pull, 0.4...1.8, "Gentle", "Strong")
                slider("Wobble", $wobble, 0...1.8, "Firm", "Jelly")
                slider("Gap between windows", $gap, 4...28, "Tight", "Airy")
                Toggle("Sounds", isOn: $sound)
                Toggle("Light up the window in use", isOn: $focusLight)
                Button("Reset feel") { pull = 1; wobble = 1; gap = 12 }
            }
            Section("General") {
                Toggle("Open at login", isOn: $login)
                    .onChange(of: login) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = "macOS did not allow this. Move Smoosh to Applications and try again."
                            login = SMAppService.mainApp.status == .enabled
                        }
                    }
                if let loginError { Text(loginError).foregroundStyle(.red) }
            }
            if !setups.isEmpty {
                Section("Saved setups") {
                    ForEach(Array(setups.enumerated()), id: \.offset) { i, s in
                        LabeledContent {
                            Button("Delete", role: .destructive) { SetupStore.all.removeAll { $0.name == s.name }; setups = SetupStore.all; changed() }
                        } label: {
                            Text(s.name)
                            Text(i < 5 ? "⌃⌥\(i + 1)" : "\(s.apps.count) windows")
                        }
                    }
                }
            }
            Section("Shortcuts") {
                ForEach(Self.shortcuts, id: \.0) { LabeledContent($0.0, value: $0.1) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 640)
        .onChange(of: [pull, wobble, gap]) { Prefs.load(); changed() }
        .onChange(of: focusLight) { changed() }
        .onReceive(poll) { _ in
            trusted = AXIsProcessTrusted()
            if setups != SetupStore.all { setups = SetupStore.all }
        }
    }

    static let shortcuts = [
        ("Put front window in or out", "⌃⌥J"), ("Move between windows", "⌃⌥ arrows"), ("Swap windows", "⌃⌥⇧ arrows"),
        ("Fill the frame, and back", "⌃⌥↩"), ("Even sizes", "⌃⌥="), ("Next window in stack", "⌃⌥⇥"),
        ("Break apart", "⌃⌥⌫"), ("Undo", "⌃⌥Z"),
    ]

    private func changed() { NotificationCenter.default.post(name: Prefs.changed, object: nil) }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ low: String, _ high: String) -> some View {
        Slider(value: value, in: range) { Text(title) } minimumValueLabel: { Text(low).foregroundStyle(.secondary) } maximumValueLabel: { Text(high).foregroundStyle(.secondary) }
    }
}

func askForAccess() {
    AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
}
