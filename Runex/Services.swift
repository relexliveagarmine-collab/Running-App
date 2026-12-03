import Foundation
import CoreLocation
import AVFoundation

// MARK: - Location

final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var status: CLAuthorizationStatus = .notDetermined
    var onLocation: ((CLLocation) -> Void)?

    private let manager = CLLocationManager()

    var isAuthorized: Bool { status == .authorizedWhenInUse || status == .authorizedAlways }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
        status = manager.authorizationStatus
        if isAuthorized { manager.startUpdatingLocation() }
    }

    func requestAccess() {
        if status == .notDetermined { manager.requestWhenInUseAuthorization() }
    }

    func startRecording() {
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
    }

    func stopRecording() {
        manager.allowsBackgroundLocationUpdates = false
        manager.showsBackgroundLocationIndicator = false
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
        if isAuthorized { manager.startUpdatingLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for l in locations { onLocation?(l) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

// MARK: - Audio (heart rate sounds + spoken cues)

struct ToneOption: Identifiable {
    let id: String
    let label: String
}

final class AudioCoach: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    static let shared = AudioCoach()

    static let tones: [ToneOption] = [
        ToneOption(id: "none", label: "Silent"),
        ToneOption(id: "beep", label: "Single beep"),
        ToneOption(id: "double", label: "Double beep"),
        ToneOption(id: "triple", label: "Triple beep"),
        ToneOption(id: "rising", label: "Rising notes"),
        ToneOption(id: "falling", label: "Falling notes"),
        ToneOption(id: "chime", label: "Soft chime"),
        ToneOption(id: "low", label: "Low tone"),
        ToneOption(id: "alarm", label: "Alarm")
    ]

    private let synth = AVSpeechSynthesizer()
    private var players: [AVAudioPlayer] = []
    private var cache: [String: Data] = [:]
    private var active = 0

    private override init() {
        super.init()
        synth.delegate = self
    }

    // Duck other audio only while a sound or phrase is playing.
    private func begin() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers, .duckOthers])
        try? session.setActive(true)
        active += 1
    }

    private func end() {
        active = max(0, active - 1)
        if active == 0 {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func playTone(_ id: String, volume: Double) {
        guard id != "none", let data = wav(id) else { return }
        begin()
        do {
            let p = try AVAudioPlayer(data: data)
            p.delegate = self
            p.volume = Float(min(max(volume, 0), 1))
            players.append(p)
            p.play()
        } catch {
            end()
        }
    }

    func speak(_ text: String) {
        begin()
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "en-US")
        synth.speak(u)
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        players.removeAll { $0 === player }
        end()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { end() }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { end() }

    // MARK: Tone synthesis

    private func pattern(_ id: String) -> [(Double, Double)] {
        switch id {
        case "beep": return [(880, 0.25)]
        case "double": return [(880, 0.12), (0, 0.08), (880, 0.12)]
        case "triple": return [(988, 0.10), (0, 0.07), (988, 0.10), (0, 0.07), (988, 0.10)]
        case "rising": return [(523, 0.14), (659, 0.14), (784, 0.22)]
        case "falling": return [(784, 0.14), (659, 0.14), (523, 0.22)]
        case "chime": return [(1319, 0.6)]
        case "low": return [(330, 0.45)]
        case "alarm": return [(1200, 0.12), (800, 0.12), (1200, 0.12), (800, 0.12)]
        default: return []
        }
    }

    private func wav(_ id: String) -> Data? {
        if let c = cache[id] { return c }
        let notes = pattern(id)
        guard !notes.isEmpty else { return nil }
        let rate = 44100.0
        var pcm: [Int16] = []
        for (freq, dur) in notes {
            let n = Int(rate * dur)
            for i in 0..<n {
                if freq == 0 { pcm.append(0); continue }
                let x = Double(i) / rate
                var env = min(1.0, x / 0.006) * min(1.0, max(0.0, (dur - x) / 0.04))
                if id == "chime" { env = min(1.0, x / 0.004) * exp(-5.0 * x) }
                let s = sin(2 * Double.pi * freq * x) * env * 0.85
                pcm.append(Int16(max(-1, min(1, s)) * 32767))
            }
        }
        var d = Data()
        func put32(_ v: UInt32) { var le = v.littleEndian; withUnsafeBytes(of: &le) { d.append(contentsOf: $0) } }
        func put16(_ v: UInt16) { var le = v.littleEndian; withUnsafeBytes(of: &le) { d.append(contentsOf: $0) } }
        let dataSize = UInt32(pcm.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); put32(36 + dataSize)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); put32(16); put16(1); put16(1)
        put32(UInt32(rate)); put32(UInt32(rate) * 2); put16(2); put16(16)
        d.append(contentsOf: Array("data".utf8)); put32(dataSize)
        for s in pcm { put16(UInt16(bitPattern: s)) }
        cache[id] = d
        return d
    }
}
