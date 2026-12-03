import Foundation
import CoreLocation
import UIKit

final class Recorder: ObservableObject {
    enum State { case idle, recording, paused, autoPaused }

    @Published private(set) var state: State = .idle
    @Published private(set) var sport: Sport = .run
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var distance: Double = 0
    @Published private(set) var speed: Double = 0
    @Published private(set) var hr: Int?
    @Published private(set) var cadence: Int?
    @Published private(set) var power: Int?
    @Published private(set) var ascent: Double = 0
    @Published private(set) var hrRange: HRRange?
    @Published private(set) var coords: [CLLocationCoordinate2D] = []
    @Published var recoverable: Draft?

    private let settings: SettingsStore
    private let location: LocationService
    private let bt: BluetoothService
    private let store: Store
    private let audio = AudioCoach.shared

    private var samples: [Sample] = []
    private var timer: Timer?
    private var startDate = Date()
    private var lastTick = Date()
    private var lastLoc: CLLocation?
    private var lastGPS: CLLocation?
    private var elev = ElevationTracker()
    private var slowSeconds = 0.0
    private var hrWindow: [Int] = []
    private var currentRange: HRRange?
    private var lastAlert = Date.distantPast
    private var nextCue = 0.0
    private var lastCueTime = 0.0
    private var lastCueDist = 0.0
    private var lastDraftSave = Date()

    init(settings: SettingsStore, location: LocationService, bt: BluetoothService, store: Store) {
        self.settings = settings
        self.location = location
        self.bt = bt
        self.store = store
        location.onLocation = { [weak self] loc in self?.handle(loc) }
        recoverable = store.loadDraft()
    }

    var isActive: Bool { state != .idle }

    // MARK: Controls

    func start(sport: Sport) {
        guard state == .idle else { return }
        self.sport = sport
        samples = []
        coords = []
        elapsed = 0
        distance = 0
        speed = 0
        ascent = 0
        hr = nil
        cadence = nil
        power = nil
        hrRange = nil
        currentRange = nil
        hrWindow = []
        elev = ElevationTracker()
        slowSeconds = 0
        lastLoc = nil
        lastAlert = Date.distantPast
        lastCueTime = 0
        lastCueDist = 0
        nextCue = cueInterval
        startDate = Date()
        lastTick = startDate
        lastDraftSave = startDate
        state = .recording

        if sport.tracksGPS { location.startRecording() }
        UIApplication.shared.isIdleTimerDisabled = settings.s.keepScreenOn

        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func pause() {
        guard state == .recording || state == .autoPaused else { return }
        state = .paused
        currentRange = nil
        hrRange = nil
    }

    func resume() {
        guard state == .paused || state == .autoPaused else { return }
        slowSeconds = 0
        state = .recording
    }

    @discardableResult
    func finish(save: Bool) -> WorkoutSummary? {
        timer?.invalidate()
        timer = nil
        location.stopRecording()
        UIApplication.shared.isIdleTimerDisabled = false
        var result: WorkoutSummary?
        if save && samples.count >= 5 {
            let wall = Date().timeIntervalSince(startDate)
            result = store.addWorkout(sport: sport, start: startDate, elapsed: wall, samples: samples)
        }
        store.deleteDraft()
        state = .idle
        samples = []
        coords = []
        hrRange = nil
        currentRange = nil
        return result
    }

    // MARK: Crash recovery

    func recoverDraft() -> WorkoutSummary? {
        guard let d = recoverable else { return nil }
        recoverable = nil
        store.deleteDraft()
        guard d.samples.count >= 5 else { return nil }
        return store.addWorkout(sport: store.sport(id: d.sportId), start: d.start,
                                elapsed: d.elapsedWall, samples: d.samples)
    }

    func discardDraft() {
        recoverable = nil
        store.deleteDraft()
    }

    // MARK: Location

    private func handle(_ loc: CLLocation) {
        guard loc.horizontalAccuracy >= 0, loc.horizontalAccuracy <= 40 else { return }
        guard abs(loc.timestamp.timeIntervalSinceNow) < 10 else { return }
        lastGPS = loc
        guard state != .idle else { return }

        let thr = settings.s.autoPauseKmh / 3.6
        if state == .autoPaused, loc.speed >= thr * 1.3 {
            state = .recording
            slowSeconds = 0
        }

        guard state == .recording else {
            lastLoc = loc          // keep the reference current so resuming never adds a jump
            return
        }

        if let prev = lastLoc {
            let d = loc.distance(from: prev)
            let gap = max(loc.timestamp.timeIntervalSince(prev.timestamp), 1)
            let standing = loc.speed >= 0 && loc.speed < 0.3
            if d >= 2 && d / gap < 30 && !standing {
                distance += d
                lastLoc = loc
                coords.append(loc.coordinate)
            }
        } else {
            lastLoc = loc
            coords.append(loc.coordinate)
        }

        if sport.tracksElevation, loc.verticalAccuracy >= 0, loc.verticalAccuracy < 20 {
            elev.add(loc.altitude)
            ascent = elev.up
        }
    }

    // MARK: Timer

    private func tick() {
        let now = Date()
        let dt = now.timeIntervalSince(lastTick)
        lastTick = now
        guard state != .idle else { return }

        hr = sport.tracksHR ? bt.freshHR() : nil
        cadence = sport.tracksCadence ? bt.freshCadence() : nil
        power = sport.tracksPower ? bt.freshPower() : nil

        updateAutoPause(dt)

        if state == .recording {
            elapsed += dt
            appendSample()
            hrAlerts(now)
            voiceCue()
        }

        if now.timeIntervalSince(lastDraftSave) > 20 {
            lastDraftSave = now
            store.saveDraft(Draft(sportId: sport.id, start: startDate,
                                  elapsedWall: now.timeIntervalSince(startDate), samples: samples))
        }
    }

    private func updateAutoPause(_ dt: Double) {
        guard settings.s.autoPause, sport.tracksGPS, elapsed > 10 else { return }
        let thr = settings.s.autoPauseKmh / 3.6
        var v = thr * 2
        if let g = lastGPS, abs(g.timestamp.timeIntervalSinceNow) < 5, g.speed >= 0 { v = g.speed }
        if state == .recording {
            slowSeconds = v < thr ? slowSeconds + dt : 0
            if slowSeconds >= 5 { state = .autoPaused }
        } else if state == .autoPaused, v >= thr * 1.3 {
            state = .recording
            slowSeconds = 0
        }
    }

    private func appendSample() {
        var sp = 0.0
        if sport.tracksGPS {
            if let g = lastGPS, abs(g.timestamp.timeIntervalSinceNow) < 5, g.speed >= 0 {
                sp = g.speed
            } else if samples.count >= 3 {
                let ref = samples[samples.count - 3]
                let dt = elapsed - ref.t
                if dt > 0 { sp = (distance - ref.dist) / dt }
            }
        }
        let g = sport.tracksGPS ? lastGPS : nil
        samples.append(Sample(
            t: elapsed,
            lat: g?.coordinate.latitude,
            lon: g?.coordinate.longitude,
            alt: sport.tracksElevation ? g?.altitude : nil,
            dist: distance,
            speed: sp,
            hr: hr,
            cad: cadence,
            pow: power))
        let recent = samples.suffix(5).map { $0.speed }
        speed = recent.reduce(0, +) / Double(max(recent.count, 1))
    }

    // MARK: Heart rate sounds

    private func classify(_ hr: Int, current: HRRange?) -> HRRange {
        let lo = settings.s.targetLow
        let hi = settings.s.targetHigh
        switch current {
        case .some(.low):
            if hr >= lo + 2 { return hr > hi ? .high : .zone }
            return .low
        case .some(.high):
            if hr <= hi - 2 { return hr < lo ? .low : .zone }
            return .high
        case .some(.zone):
            if hr < lo { return .low }
            if hr > hi { return .high }
            return .zone
        case .none:
            if hr < lo { return .low }
            if hr > hi { return .high }
            return .zone
        }
    }

    private func soundID(_ r: HRRange) -> String {
        switch r {
        case .low: return settings.s.soundLow
        case .zone: return settings.s.soundZone
        case .high: return settings.s.soundHigh
        }
    }

    private func hrAlerts(_ now: Date) {
        guard let h = hr else {
            hrWindow = []
            hrRange = nil
            currentRange = nil
            return
        }
        hrWindow.append(h)
        if hrWindow.count > 3 { hrWindow.removeFirst() }
        let smoothed = Int((Double(hrWindow.reduce(0, +)) / Double(hrWindow.count)).rounded())
        let range = classify(smoothed, current: currentRange)
        hrRange = range
        guard settings.s.hrAlertsEnabled else {
            currentRange = range
            return
        }
        let changed = range != currentRange
        currentRange = range
        if changed || now.timeIntervalSince(lastAlert) >= settings.s.alertRepeat {
            lastAlert = now
            audio.playTone(soundID(range), volume: settings.s.alertVolume)
        }
    }

    // MARK: Spoken cues

    private var cueInterval: Double {
        settings.s.cueEvery * Fmt.unitMeters(settings.s.useMiles)
    }

    private func voiceCue() {
        guard settings.s.voiceCues, sport.tracksGPS, distance >= nextCue else { return }
        let step = max(cueInterval, 100)
        nextCue = (distance / step).rounded(.down) * step + step

        let miles = settings.s.useMiles
        let unitName = miles ? "mile" : "kilometer"
        let units = distance / Fmt.unitMeters(miles)
        var parts: [String] = []

        if settings.s.cueDistance {
            let rounded = (units * 10).rounded() / 10
            let number = rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
            parts.append("\(number) \(unitName)\(rounded == 1 ? "" : "s")")
            parts.append("Time \(spokenDuration(elapsed))")
        }
        if settings.s.cuePace {
            let legMeters = distance - lastCueDist
            let legTime = elapsed - lastCueTime
            if legMeters > 50, legTime > 0 {
                let v = legMeters / legTime
                if sport.speedInsteadOfPace {
                    parts.append("Speed \(Fmt.speed(v, miles: miles)) \(miles ? "miles" : "kilometers") per hour")
                } else {
                    let secs = Int((Fmt.unitMeters(miles) / v).rounded())
                    parts.append("Pace \(secs / 60) minutes \(secs % 60) seconds per \(unitName)")
                }
            }
        }
        if settings.s.cueHR, let h = hr {
            parts.append("Heart rate \(h)")
        }
        lastCueTime = elapsed
        lastCueDist = distance
        if !parts.isEmpty { audio.speak(parts.joined(separator: ". ")) }
    }

    private func spokenDuration(_ seconds: Double) -> String {
        let t = Int(seconds.rounded())
        let h = t / 3600, m = (t % 3600) / 60
        if h > 0 { return "\(h) hours \(m) minutes" }
        return "\(m) minutes"
    }
}
