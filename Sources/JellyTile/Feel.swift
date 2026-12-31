import AppKit
import AVFoundation
import JellyCore

/// Sound and trackpad taps. Sounds are made in code, so there are no audio files to ship.
final class Feel {
    static let shared = Feel()
    static var soundOn: Bool {
        get { UserDefaults.standard.object(forKey: "sound") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "sound") }
    }

    private var lastPlayed: CFTimeInterval = 0
    /// A low, damped thump: two soft bodies meeting.
    private let thunk = Feel.player(seconds: 0.16) { t in
        let pitch = 92 + 90 * exp(-t * 45)
        return sin(2 * .pi * pitch * t) * exp(-t * 30) + 0.25 * sin(2 * .pi * 410 * t) * exp(-t * 90)
    }
    /// A small rising blip, like a bubble letting go.
    private let pop = Feel.player(seconds: 0.09) { t in
        sin(2 * .pi * (260 * t + 2600 * t * t)) * exp(-t * 48)
    }

    func play(_ scene: Scene) {
        let haptic = NSHapticFeedbackManager.defaultPerformer
        if scene.impact > 150 {
            haptic.perform(.levelChange, performanceTime: .now)
            sound(thunk, volume: Float(min(1, scene.impact / 1200)) * 0.45 + 0.05)
        } else if scene.detent {
            haptic.perform(.alignment, performanceTime: .now)
        } else if scene.released {
            haptic.perform(.generic, performanceTime: .now)
            sound(pop, volume: 0.16)
        }
    }

    private func sound(_ p: AVAudioPlayer?, volume: Float) {
        let now = CACurrentMediaTime()
        guard Feel.soundOn, now - lastPlayed > 0.09, let p else { return }
        lastPlayed = now
        p.volume = volume; p.currentTime = 0; p.play()
    }

    private static func player(seconds: Double, _ wave: (Double) -> Double) -> AVAudioPlayer? {
        let rate = 44_100, n = Int(seconds * Double(rate))
        var d = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: "RIFF".utf8); put(UInt32(36 + n * 2)); d.append(contentsOf: "WAVEfmt ".utf8)
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        d.append(contentsOf: "data".utf8); put(UInt32(n * 2))
        for i in 0..<n {
            let t = Double(i) / Double(rate)
            let edge = min(1, t / 0.002) * min(1, (seconds - t) / 0.01)   // no clicks at the ends
            put(Int16(max(-1, min(1, wave(t) * edge * 0.8)) * 32_000))
        }
        let p = try? AVAudioPlayer(data: d)
        p?.prepareToPlay()
        return p
    }
}
