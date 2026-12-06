import Foundation

struct Backup: Codable {
    var version: Int
    var summaries: [WorkoutSummary]
    var samples: [String: [Sample]]
    var sports: [Sport]
    var gear: [Gear]
    var train: TrainData?
}

final class Store: ObservableObject {
    @Published private(set) var summaries: [WorkoutSummary] = []
    @Published var sports: [Sport] = Sport.defaults {
        didSet { write(sports, "sports.json") }
    }
    @Published var gear: [Gear] = [] {
        didSet { write(gear, "gear.json") }
    }

    private let dir: URL
    private let io = DispatchQueue(label: "runex.io")

    // Set by TrainStore so backups include gym data.
    var trainProvider: (() -> TrainData?)?
    var trainImporter: ((TrainData) -> Int)?

    var draftURL: URL { dir.appendingPathComponent("draft.json") }

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        dir = docs.appendingPathComponent("Runex", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let loaded: [WorkoutSummary] = read([WorkoutSummary].self, "index.json") ?? []
        summaries = loaded.sorted { $0.start > $1.start }
        sports = read([Sport].self, "sports.json") ?? Sport.defaults
        gear = read([Gear].self, "gear.json") ?? []
    }

    // MARK: Disk helpers

    private func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(T.self, from: data)
    }

    private func write<T: Encodable>(_ value: T, _ name: String) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(value) else { return }
        let url = dir.appendingPathComponent(name)
        io.async { try? data.write(to: url, options: .atomic) }
    }

    private func sampleURL(_ id: UUID) -> URL {
        dir.appendingPathComponent("w-\(id.uuidString).json")
    }

    private func saveIndex() {
        write(summaries, "index.json")
    }

    // MARK: Queries

    func sport(id: String) -> Sport {
        if let s = sports.first(where: { $0.id == id }) { return s }
        if let s = Sport.defaults.first(where: { $0.id == id }) { return s }
        return Sport.run
    }

    func samples(for id: UUID) -> [Sample] {
        read([Sample].self, "w-\(id.uuidString).json") ?? []
    }

    func gearMeters(_ g: Gear) -> Double {
        g.startMeters + summaries.filter { $0.gearId == g.id }.reduce(0) { $0 + $1.distance }
    }

    // MARK: Changes

    @discardableResult
    func addWorkout(sport: Sport, start: Date, elapsed: Double, samples: [Sample], title: String? = nil) -> WorkoutSummary {
        var s = Analysis.makeSummary(sport: sport, start: start, elapsed: elapsed, samples: samples,
                                     title: title ?? Fmt.autoTitle(sport, start))
        s.gearId = gear.first(where: { $0.sportId == sport.id && $0.isDefault && !$0.retired })?.id
        add(s, samples: samples)
        return s
    }

    func add(_ s: WorkoutSummary, samples: [Sample]) {
        write(samples, "w-\(s.id.uuidString).json")
        summaries.append(s)
        summaries.sort { $0.start > $1.start }
        saveIndex()
    }

    func update(_ id: UUID, _ change: (inout WorkoutSummary) -> Void) {
        guard let i = summaries.firstIndex(where: { $0.id == id }) else { return }
        var copy = summaries[i]
        change(&copy)
        summaries[i] = copy
        saveIndex()
    }

    func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: sampleURL(id))
        summaries.removeAll { $0.id == id }
        saveIndex()
    }

    // MARK: Draft (crash recovery)

    func saveDraft(_ draft: Draft) {
        let url = draftURL
        io.async {
            if let data = try? JSONEncoder().encode(draft) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func loadDraft() -> Draft? {
        guard let data = try? Data(contentsOf: draftURL) else { return nil }
        return try? JSONDecoder().decode(Draft.self, from: data)
    }

    func deleteDraft() {
        let url = draftURL
        io.async { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: Backup

    func makeBackup() -> URL? {
        var all: [String: [Sample]] = [:]
        for s in summaries { all[s.id.uuidString] = samples(for: s.id) }
        let backup = Backup(version: 2, summaries: summaries, samples: all, sports: sports, gear: gear, train: trainProvider?())
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(backup) else { return nil }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Runex-backup-\(f.string(from: Date())).json")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// Returns the number of workouts that were added.
    func importBackup(_ url: URL) -> Int? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let b = try? dec.decode(Backup.self, from: data) else { return nil }
        var added = 0
        let known = Set(summaries.map { $0.id })
        for s in b.summaries where !known.contains(s.id) {
            add(s, samples: b.samples[s.id.uuidString] ?? [])
            added += 1
        }
        for sp in b.sports where !sports.contains(where: { $0.id == sp.id }) { sports.append(sp) }
        for g in b.gear where !gear.contains(where: { $0.id == g.id }) { gear.append(g) }
        if let t = b.train { added += trainImporter?(t) ?? 0 }
        return added
    }

    // MARK: GPX

    func importGPX(_ url: URL, sportId: String?) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let track = GPX.parse(data) else { return false }
        let sp = sport(id: sportId ?? track.sportId)
        if summaries.contains(where: { $0.sportId == sp.id && abs($0.start.timeIntervalSince(track.start)) < 2 }) {
            return false
        }
        let elapsed = track.elapsed
        addWorkout(sport: sp, start: track.start, elapsed: elapsed, samples: track.samples, title: track.name)
        return true
    }
}
