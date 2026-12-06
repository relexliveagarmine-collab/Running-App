import Foundation

// MARK: - Models

enum ExerciseKind: String, Codable, CaseIterable, Identifiable {
    case reps, weighted, timed, timedWeighted, assisted

    var id: String { rawValue }

    var label: String {
        switch self {
        case .reps: return "Reps, bodyweight only"
        case .weighted: return "Reps with extra weight"
        case .timed: return "Timed hold"
        case .timedWeighted: return "Timed hold with extra weight"
        case .assisted: return "Assisted (band or machine)"
        }
    }

    var isTimed: Bool { self == .timed || self == .timedWeighted }
    var hasWeight: Bool { self == .weighted || self == .timedWeighted || self == .assisted }
    var canAddToBodyweight: Bool { self == .weighted || self == .timedWeighted }
}

struct Exercise: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var kind: ExerciseKind
    var addsBodyweight: Bool     // extra weight is on top of bodyweight (weighted pull-up) instead of a barbell load
    var skillId: UUID?
    var level: Int?              // position inside its skill progression
    var target: Int              // skill target in seconds or reps, 0 = none

    /// True when your own body is part of the load.
    var bodyweightBased: Bool {
        kind == .reps || kind == .timed || kind == .assisted || addsBodyweight
    }
}

struct SetEntry: Codable, Identifiable, Hashable {
    var id: UUID
    var exerciseId: UUID
    var reps: Int
    var seconds: Int
    var weight: Double           // kg, negative = assistance
    var warmup: Bool
    var failure: Bool
    var rpe: Int                 // 0 = not set
    var time: Date
}

struct GymSession: Codable, Identifiable, Hashable {
    var id: UUID
    var start: Date
    var end: Date?
    var title: String
    var notes: String
    var bodyweight: Double?
    var order: [UUID]
    var sets: [SetEntry]
    var hrTrace: [Int]           // one value every 5 seconds, 0 = no signal
    var avgHR: Double?
    var maxHR: Int?

    var duration: Double { (end ?? Date()).timeIntervalSince(start) }
}

struct Skill: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var symbol: String
}

struct Routine: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var exerciseIds: [UUID]
}

struct BodyweightEntry: Codable, Identifiable, Hashable {
    var id: UUID
    var date: Date
    var kg: Double
}

struct TrainData: Codable {
    var exercises: [Exercise]
    var sessions: [GymSession]
    var skills: [Skill]
    var routines: [Routine]
    var bodyweights: [BodyweightEntry]
}

// MARK: - Units and text

struct WeightUnit {
    let lb: Bool

    var name: String { lb ? "lb" : "kg" }
    func toDisplay(_ kg: Double) -> Double { lb ? kg / 0.45359237 : kg }
    func toKg(_ v: Double) -> Double { lb ? v * 0.45359237 : v }

    func number(_ v: Double) -> String {
        let r = (v * 10).rounded() / 10
        return r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)
    }

    func text(_ kg: Double, signed: Bool = false) -> String {
        let v = toDisplay(kg)
        let sign = v < 0 ? "-" : (signed && v > 0 ? "+" : "")
        return "\(sign)\(number(abs(v))) \(name)"
    }
}

func setText(_ s: SetEntry, _ ex: Exercise?, _ u: WeightUnit) -> String {
    let kind = ex?.kind ?? .reps
    var parts: [String] = []
    parts.append(kind.isTimed ? "\(s.seconds) s" : "\(s.reps) reps")
    if s.weight != 0 { parts.append(u.text(s.weight, signed: true)) }
    return parts.joined(separator: "  ")
}

func setsSummary(_ sets: [SetEntry], _ ex: Exercise, _ u: WeightUnit) -> String {
    guard !sets.isEmpty else { return "" }
    let weights = Set(sets.map { $0.weight })
    if weights.count <= 1 {
        let vals = sets.map { ex.kind.isTimed ? String($0.seconds) : String($0.reps) }.joined(separator: " · ")
        let unit = ex.kind.isTimed ? " s" : " reps"
        let w = sets[0].weight != 0 ? "  " + u.text(sets[0].weight, signed: true) : ""
        return vals + unit + w
    }
    return sets.map { setText($0, ex, u) }.joined(separator: ", ")
}

// MARK: - Graph metrics

enum ExMetric: String, CaseIterable, Identifiable {
    case bestWeight = "Best weight"
    case est1RM = "Est. 1RM"
    case bestReps = "Best reps"
    case volume = "Volume"
    case bestHold = "Best hold"
    case totalTime = "Time under tension"

    var id: String { rawValue }
    var usesWeightUnit: Bool { self == .bestWeight || self == .est1RM || self == .volume }
}

extension ExerciseKind {
    var metrics: [ExMetric] {
        switch self {
        case .reps: return [.bestReps, .volume]
        case .weighted: return [.bestWeight, .est1RM, .bestReps, .volume]
        case .timed: return [.bestHold, .totalTime]
        case .timedWeighted: return [.bestWeight, .bestHold, .totalTime]
        case .assisted: return [.bestWeight, .bestReps]
        }
    }
}

struct ExPoint: Identifiable {
    let id: UUID
    let date: Date
    let value: Double
}

// MARK: - Quick entry ("pull-up 3x5 +10")

struct ParsedSets {
    var name: String
    var count: Int
    var value: Double
    var timed: Bool
    var weightKg: Double?
    var warmup: Bool
    var failure: Bool
}

enum QuickEntry {
    static func parse(_ raw: String, lb: Bool) -> ParsedSets? {
        var words = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .split(separator: " ").map(String.init)
        var warmup = false
        var failure = false
        while let last = words.last, ["wu", "warmup", "warm-up", "fail", "failure"].contains(last) {
            if last.hasPrefix("w") { warmup = true } else { failure = true }
            words.removeLast()
        }
        let text = words.joined(separator: " ")
        let pattern = #"^(.+?)\s+(\d+)\s*[x×]\s*(\d+(?:[.,]\d+)?)\s*(s|sec|secs)?(?:\s*(?:@\s*)?([+-]?\d+(?:[.,]\d+)?)\s*(kg|lbs|lb)?)?$"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }

        func group(_ i: Int) -> String? {
            let r = m.range(at: i)
            guard r.location != NSNotFound, let rr = Range(r, in: text) else { return nil }
            return String(text[rr])
        }
        func number(_ s: String?) -> Double? {
            guard let s = s else { return nil }
            return Double(s.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: " ", with: ""))
        }

        guard let nameRaw = group(1), let count = number(group(2)), let value = number(group(3)) else { return nil }
        let name = nameRaw.prefix(1).uppercased() + nameRaw.dropFirst()
        var kg: Double?
        if let w = number(group(5)) {
            let unit = group(6) ?? (lb ? "lb" : "kg")
            kg = unit == "kg" ? w : w * 0.45359237
        }
        return ParsedSets(name: name, count: min(max(Int(count), 1), 30), value: value,
                          timed: group(4) != nil, weightKg: kg, warmup: warmup, failure: failure)
    }

    static func normalize(_ s: String) -> String {
        var t = s.lowercased().filter { $0.isLetter || $0.isNumber }
        if t.hasSuffix("s") && t.count > 3 { t.removeLast() }
        return t
    }
}

// MARK: - Default content

enum TrainSeed {
    static func make() -> (exercises: [Exercise], skills: [Skill]) {
        var ex: [Exercise] = []
        func std(_ name: String, _ kind: ExerciseKind, _ adds: Bool) {
            ex.append(Exercise(id: UUID(), name: name, kind: kind, addsBodyweight: adds,
                               skillId: nil, level: nil, target: 0))
        }
        std("Pull-up", .weighted, true)
        std("Chin-up", .weighted, true)
        std("Dip", .weighted, true)
        std("Push-up", .weighted, true)
        std("Inverted row", .weighted, true)
        std("Hanging leg raise", .reps, false)
        std("Plank", .timed, false)
        std("Squat", .weighted, false)
        std("Deadlift", .weighted, false)
        std("Bench press", .weighted, false)
        std("Overhead press", .weighted, false)
        std("Barbell row", .weighted, false)

        let ladders: [(String, String, [(String, Bool, Int)])] = [
            ("Planche", "figure.gymnastics", [
                ("Planche lean", true, 20), ("Tuck planche", true, 15), ("Advanced tuck planche", true, 10),
                ("Straddle planche", true, 8), ("Full planche", true, 5)]),
            ("Front lever", "figure.climbing", [
                ("Tuck front lever", true, 15), ("Advanced tuck front lever", true, 12),
                ("One-leg front lever", true, 10), ("Straddle front lever", true, 8), ("Full front lever", true, 5)]),
            ("Handstand", "figure.gymnastics", [
                ("Wall handstand", true, 30), ("Chest-to-wall handstand", true, 30),
                ("Freestanding handstand", true, 10)]),
            ("Handstand push-up", "figure.strengthtraining.traditional", [
                ("Pike push-up", false, 10), ("Elevated pike push-up", false, 10),
                ("Wall handstand push-up negative", false, 5), ("Wall handstand push-up", false, 8),
                ("Freestanding handstand push-up", false, 5)]),
            ("Muscle-up", "figure.climbing", [
                ("Explosive pull-up", false, 8), ("Chest-to-bar pull-up", false, 8),
                ("Negative muscle-up", false, 5), ("Band-assisted muscle-up", false, 5), ("Muscle-up", false, 5)]),
            ("Pistol squat", "figure.strengthtraining.traditional", [
                ("Box squat", false, 12), ("Assisted pistol squat", false, 8),
                ("Negative pistol squat", false, 6), ("Pistol squat", false, 5)]),
            ("L-sit", "figure.gymnastics", [
                ("Tuck L-sit", true, 20), ("One-leg L-sit", true, 15), ("L-sit", true, 15), ("V-sit", true, 10)])
        ]
        var skills: [Skill] = []
        for (name, symbol, levels) in ladders {
            let sk = Skill(id: UUID(), name: name, symbol: symbol)
            skills.append(sk)
            for (i, l) in levels.enumerated() {
                ex.append(Exercise(id: UUID(), name: l.0, kind: l.1 ? .timed : .reps, addsBodyweight: false,
                                   skillId: sk.id, level: i, target: l.2))
            }
        }
        return (ex, skills)
    }
}

// MARK: - Store

final class TrainStore: ObservableObject {
    @Published var exercises: [Exercise] = [] { didSet { save() } }
    @Published var sessions: [GymSession] = [] { didSet { save() } }     // newest first
    @Published var skills: [Skill] = [] { didSet { save() } }
    @Published var routines: [Routine] = [] { didSet { save() } }
    @Published var bodyweights: [BodyweightEntry] = [] { didSet { save() } }

    private let url: URL
    let draftURL: URL
    private let io = DispatchQueue(label: "runex.train")

    init(store: Store) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Runex", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("train.json")
        draftURL = dir.appendingPathComponent("gym-draft.json")

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url), let t = try? dec.decode(TrainData.self, from: data) {
            exercises = t.exercises
            sessions = t.sessions.sorted { $0.start > $1.start }
            skills = t.skills
            routines = t.routines
            bodyweights = t.bodyweights
        } else {
            let seed = TrainSeed.make()
            exercises = seed.exercises
            skills = seed.skills
        }
        store.trainProvider = { [weak self] in self?.snapshot }
        store.trainImporter = { [weak self] t in self?.merge(t) ?? 0 }
        save()
    }

    var snapshot: TrainData {
        TrainData(exercises: exercises, sessions: sessions, skills: skills, routines: routines, bodyweights: bodyweights)
    }

    private func save() {
        let data = snapshot
        let url = self.url
        io.async {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            if let d = try? enc.encode(data) { try? d.write(to: url, options: .atomic) }
        }
    }

    /// Returns the number of gym sessions that were added.
    func merge(_ t: TrainData) -> Int {
        for e in t.exercises where !exercises.contains(where: { $0.id == e.id }) { exercises.append(e) }
        for s in t.skills where !skills.contains(where: { $0.id == s.id }) { skills.append(s) }
        for r in t.routines where !routines.contains(where: { $0.id == r.id }) { routines.append(r) }
        for b in t.bodyweights where !bodyweights.contains(where: { $0.id == b.id }) { bodyweights.append(b) }
        var added = 0
        for s in t.sessions where !sessions.contains(where: { $0.id == s.id }) {
            sessions.append(s)
            added += 1
        }
        sessions.sort { $0.start > $1.start }
        return added
    }

    // MARK: Lookups

    func exercise(_ id: UUID) -> Exercise? { exercises.first(where: { $0.id == id }) }

    func levels(of skill: Skill) -> [Exercise] {
        exercises.filter { $0.skillId == skill.id }.sorted { ($0.level ?? 0) < ($1.level ?? 0) }
    }

    func latestBodyweight(before date: Date = Date()) -> Double? {
        bodyweights.filter { $0.date <= date }.max(by: { $0.date < $1.date })?.kg
            ?? bodyweights.min(by: { $0.date < $1.date })?.kg
    }

    func bodyweight(for s: GymSession) -> Double? {
        s.bodyweight ?? latestBodyweight(before: s.start)
    }

    /// Best seconds or reps ever logged for an exercise (working sets only).
    func best(_ ex: Exercise) -> Int {
        var b = 0
        for s in sessions {
            for st in s.sets where st.exerciseId == ex.id && !st.warmup {
                b = max(b, ex.kind.isTimed ? st.seconds : st.reps)
            }
        }
        return b
    }

    func lastTime(for exerciseId: UUID, excluding: UUID? = nil) -> (date: Date, sets: [SetEntry])? {
        for s in sessions where s.id != excluding {
            let sets = s.sets.filter { $0.exerciseId == exerciseId && !$0.warmup }
            if !sets.isEmpty { return (s.start, sets) }
        }
        return nil
    }

    // MARK: Changes

    func addSession(_ s: GymSession) {
        sessions.append(s)
        sessions.sort { $0.start > $1.start }
    }

    func deleteSession(_ id: UUID) {
        sessions.removeAll { $0.id == id }
    }

    func removeExercise(_ id: UUID) {
        exercises.removeAll { $0.id == id }
        for i in sessions.indices {
            sessions[i].sets.removeAll { $0.exerciseId == id }
            sessions[i].order.removeAll { $0 == id }
        }
        sessions.removeAll { $0.sets.isEmpty }
        for i in routines.indices { routines[i].exerciseIds.removeAll { $0 == id } }
    }

    func update(_ e: Exercise) {
        if let i = exercises.firstIndex(where: { $0.id == e.id }) { exercises[i] = e }
    }

    func setLevelOrder(_ ids: [UUID]) {
        for (i, id) in ids.enumerated() {
            if let k = exercises.firstIndex(where: { $0.id == id }) { exercises[k].level = i }
        }
    }

    func deleteSkill(_ id: UUID) {
        for i in exercises.indices where exercises[i].skillId == id {
            exercises[i].skillId = nil
            exercises[i].level = nil
        }
        skills.removeAll { $0.id == id }
    }

    // MARK: Statistics

    /// One value per session, oldest first. Weights come back in kg.
    func points(_ ex: Exercise, metric: ExMetric, n: Int, total: Bool) -> [ExPoint] {
        var out: [ExPoint] = []
        for s in sessions.reversed() {
            let sets = s.sets.filter { $0.exerciseId == ex.id && !$0.warmup }
            if sets.isEmpty { continue }
            let bw = bodyweight(for: s) ?? 0
            var value: Double?
            switch metric {
            case .bestWeight:
                let hit = sets.filter { ex.kind.isTimed ? $0.seconds >= n : $0.reps >= n }
                let loads = hit.map { ex.bodyweightBased && total ? bw + $0.weight : $0.weight }
                value = loads.max()
            case .est1RM:
                var b = 0.0
                for st in sets where st.reps >= 1 && st.reps <= 12 {
                    let l = ex.bodyweightBased ? bw + st.weight : st.weight
                    if l > 0 { b = max(b, l * (1 + Double(st.reps) / 30)) }
                }
                if b > 0 { value = (ex.bodyweightBased && !total) ? b - bw : b }
            case .bestReps:
                value = Double(sets.map { $0.reps }.max() ?? 0)
            case .volume:
                var v = 0.0
                for st in sets {
                    let l = ex.bodyweightBased ? bw + st.weight : st.weight
                    v += Double(st.reps) * (l > 0 ? l : 1)
                }
                value = v
            case .bestHold:
                value = Double(sets.map { $0.seconds }.max() ?? 0)
            case .totalTime:
                value = Double(sets.reduce(0) { $0 + $1.seconds })
            }
            if let v = value { out.append(ExPoint(id: s.id, date: s.start, value: v)) }
        }
        return out
    }

    func records(_ ex: Exercise, _ u: WeightUnit) -> [(String, String, Date)] {
        var out: [(String, String, Date)] = []
        var heavy: (Double, Date)?
        var reps: (Int, Date)?
        var hold: (Int, Date)?
        for s in sessions {
            for st in s.sets where st.exerciseId == ex.id && !st.warmup {
                if ex.kind.hasWeight, st.weight != 0, st.weight > (heavy?.0 ?? -Double.greatestFiniteMagnitude) { heavy = (st.weight, s.start) }
                if !ex.kind.isTimed, st.reps > (reps?.0 ?? 0) { reps = (st.reps, s.start) }
                if ex.kind.isTimed, st.seconds > (hold?.0 ?? 0) { hold = (st.seconds, s.start) }
            }
        }
        if let h = heavy { out.append((ex.kind == .assisted ? "Least assistance" : "Heaviest", u.text(h.0, signed: true), h.1)) }
        if let r = reps { out.append(("Most reps in a set", "\(r.0)", r.1)) }
        if let h = hold { out.append(("Longest hold", "\(h.0) s", h.1)) }
        let rm = points(ex, metric: .est1RM, n: 1, total: true)
        if ex.kind == .weighted, let top = rm.max(by: { $0.value < $1.value }) {
            out.append(("Best est. 1RM (total load)", u.text(top.value), top.date))
        }
        return out
    }
}
