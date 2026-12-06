import Foundation

// MARK: - Sports

struct Sport: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var symbol: String
    var tracksGPS: Bool
    var tracksElevation: Bool
    var tracksHR: Bool
    var tracksCadence: Bool
    var tracksPower: Bool
    var speedInsteadOfPace: Bool

    var isBuiltIn: Bool { id == "run" || id == "bike" }

    static let run = Sport(id: "run", name: "Running", symbol: "figure.run",
                           tracksGPS: true, tracksElevation: true, tracksHR: true,
                           tracksCadence: false, tracksPower: false, speedInsteadOfPace: false)
    static let bike = Sport(id: "bike", name: "Cycling", symbol: "figure.outdoor.cycle",
                            tracksGPS: true, tracksElevation: true, tracksHR: true,
                            tracksCadence: true, tracksPower: true, speedInsteadOfPace: true)
    static let defaults: [Sport] = [run, bike]

    static func custom() -> Sport {
        Sport(id: UUID().uuidString, name: "New sport", symbol: "figure.mixed.cardio",
              tracksGPS: false, tracksElevation: false, tracksHR: true,
              tracksCadence: false, tracksPower: false, speedInsteadOfPace: false)
    }
}

// MARK: - Recorded data

struct Sample: Codable, Hashable {
    var t: Double        // moving time in seconds since start
    var lat: Double?
    var lon: Double?
    var alt: Double?
    var dist: Double     // cumulative metres
    var speed: Double    // m/s
    var hr: Int?
    var cad: Int?
    var pow: Int?
}

struct HRBucket: Codable, Hashable {
    var seconds: Double
    var meters: Double
}

struct WorkoutSummary: Codable, Identifiable, Hashable {
    var id: UUID
    var sportId: String
    var sportName: String
    var start: Date
    var title: String
    var notes: String
    var effort: Int              // 0 = not set, 1...10
    var gearId: UUID?
    var distance: Double
    var movingTime: Double
    var elapsedTime: Double
    var avgHR: Double?
    var maxHR: Int?
    var ascent: Double
    var descent: Double
    var startLat: Double?
    var startLon: Double?
    var bests: [String: Double]          // distance in metres (as text) -> fastest time in seconds
    var hrBuckets: [String: HRBucket]    // lower bound of 5 bpm bucket (as text) -> time and distance
}

struct Draft: Codable {
    var sportId: String
    var start: Date
    var elapsedWall: Double
    var samples: [Sample]
}

struct Gear: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var sportId: String
    var startMeters: Double
    var retired: Bool
    var isDefault: Bool

    static func new(sportId: String) -> Gear {
        Gear(id: UUID(), name: "New gear", sportId: sportId, startMeters: 0, retired: false, isDefault: false)
    }
}

enum HRRange {
    case low, zone, high
}

// MARK: - Settings

struct AppSettings: Codable, Equatable {
    var useMiles = false

    // Smoothing windows in seconds (0 = off). Applied to every graph of that type.
    var smoothPace: Double = 20
    var smoothHR: Double = 10
    var smoothElevation: Double = 30
    var smoothCadence: Double = 10
    var smoothPower: Double = 10

    // Heart rate zones
    var maxHR: Int = 190
    var zoneBounds: [Double] = [0.6, 0.7, 0.8, 0.9]

    // Heart rate sound alerts
    var hrAlertsEnabled = true
    var targetLow = 130
    var targetHigh = 150
    var alertRepeat: Double = 30
    var soundLow = "falling"
    var soundZone = "none"
    var soundHigh = "rising"
    var alertVolume: Double = 0.8

    // Recording
    var autoPause = true
    var autoPauseKmh: Double = 2.5
    var voiceCues = false
    var cueEvery: Double = 1
    var cueDistance = true
    var cuePace = true
    var cueHR = true
    var keepScreenOn = true

    // Training (gym and calisthenics)
    var useLb = false
    var weightStep: Double = 2.5
    var restSeconds: Double = 90
    var restSound = "chime"

    // Progress
    var weeklyGoals: [String: Double] = [:]   // sport id -> metres per week
    var hrTrendCenter = 140
    var trendWindow = 3

    func zone(for hr: Int) -> Int {
        var z = 0
        for b in zoneBounds where Double(hr) >= Double(maxHR) * b { z += 1 }
        return z
    }

    // Stored values are merged over the defaults so new settings never break old installs.
    static func load() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: "runex.settings"),
              let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defaultData = try? JSONEncoder().encode(AppSettings()),
              var merged = try? JSONSerialization.jsonObject(with: defaultData) as? [String: Any]
        else { return AppSettings() }
        for (k, v) in stored { merged[k] = v }
        guard let out = try? JSONSerialization.data(withJSONObject: merged),
              let s = try? JSONDecoder().decode(AppSettings.self, from: out)
        else { return AppSettings() }
        return s
    }
}

final class SettingsStore: ObservableObject {
    @Published var s: AppSettings {
        didSet {
            if s != oldValue, let d = try? JSONEncoder().encode(s) {
                UserDefaults.standard.set(d, forKey: "runex.settings")
            }
        }
    }

    init() {
        s = AppSettings.load()
    }
}
