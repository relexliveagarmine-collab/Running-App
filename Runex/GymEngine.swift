import Foundation
import UIKit
import UserNotifications

final class GymEngine: ObservableObject {
    @Published private(set) var session: GymSession?
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var hr: Int?
    @Published private(set) var restRemaining = 0
    @Published var recoverable: GymSession?
    @Published var notice: String?

    private let train: TrainStore
    private let bt: BluetoothService
    private let settings: SettingsStore
    private var timer: Timer?
    private var restEnd: Date?
    private var lastDraft = Date()

    var isActive: Bool { session != nil }

    init(train: TrainStore, bt: BluetoothService, settings: SettingsStore) {
        self.train = train
        self.bt = bt
        self.settings = settings
        if let data = try? Data(contentsOf: train.draftURL) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            recoverable = try? dec.decode(GymSession.self, from: data)
        }
    }

    // MARK: Session

    func start(routine: Routine?) {
        guard session == nil else { return }
        let now = Date()
        session = GymSession(id: UUID(), start: now, end: nil,
                             title: "Training \(Fmt.daypart(now).lowercased())",
                             notes: "", bodyweight: train.latestBodyweight(),
                             order: routine?.exerciseIds.filter { train.exercise($0) != nil } ?? [],
                             sets: [], hrTrace: [], avgHR: nil, maxHR: nil)
        elapsed = 0
        notice = nil
        lastDraft = now
        UIApplication.shared.isIdleTimerDisabled = settings.s.keepScreenOn
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        saveDraft()
    }

    @discardableResult
    func finish(save: Bool) -> GymSession? {
        timer?.invalidate()
        timer = nil
        UIApplication.shared.isIdleTimerDisabled = false
        skipRest()
        var result: GymSession?
        if var s = session, save, !s.sets.isEmpty {
            s.end = Date()
            let sets = s.sets
            s.order = s.order.filter { id in sets.contains(where: { $0.exerciseId == id }) }
            let hrs = s.hrTrace.filter { $0 > 0 }
            if !hrs.isEmpty {
                s.avgHR = Double(hrs.reduce(0, +)) / Double(hrs.count)
                s.maxHR = hrs.max()
            }
            train.addSession(s)
            result = s
        }
        session = nil
        elapsed = 0
        hr = nil
        notice = nil
        try? FileManager.default.removeItem(at: train.draftURL)
        return result
    }

    func recover() -> GymSession? {
        guard var s = recoverable else { return nil }
        recoverable = nil
        try? FileManager.default.removeItem(at: train.draftURL)
        guard !s.sets.isEmpty else { return nil }
        s.end = s.sets.last?.time ?? Date()
        let hrs = s.hrTrace.filter { $0 > 0 }
        if !hrs.isEmpty {
            s.avgHR = Double(hrs.reduce(0, +)) / Double(hrs.count)
            s.maxHR = hrs.max()
        }
        train.addSession(s)
        return s
    }

    func discardDraft() {
        recoverable = nil
        try? FileManager.default.removeItem(at: train.draftURL)
    }

    // MARK: Editing the active session

    func addExercise(_ id: UUID) {
        guard session != nil, train.exercise(id) != nil else { return }
        if session?.order.contains(id) == false { session?.order.append(id) }
        saveDraft()
    }

    func removeExercise(_ id: UUID) {
        session?.order.removeAll { $0 == id }
        session?.sets.removeAll { $0.exerciseId == id }
        saveDraft()
    }

    func addSet(_ set: SetEntry) {
        guard session != nil else { return }
        if session?.order.contains(set.exerciseId) == false { session?.order.append(set.exerciseId) }
        session?.sets.append(set)
        if !set.warmup { startRest(Int(settings.s.restSeconds)) }
        saveDraft()
    }

    func removeSet(_ id: UUID) {
        session?.sets.removeAll { $0.id == id }
        saveDraft()
    }

    func setBodyweight(_ kg: Double) {
        session?.bodyweight = kg > 0 ? kg : nil
    }

    /// Starting values for a new set: the last set in this session, else last time, else defaults.
    func defaults(for ex: Exercise) -> SetEntry {
        let mine = session?.sets.last(where: { $0.exerciseId == ex.id })
        let past = train.lastTime(for: ex.id, excluding: session?.id)?.sets.last
        let base = mine ?? past
        return SetEntry(id: UUID(), exerciseId: ex.id,
                        reps: base?.reps ?? 8, seconds: base?.seconds ?? 20,
                        weight: ex.kind.hasWeight ? (base?.weight ?? 0) : 0,
                        warmup: false, failure: false, rpe: 0, time: Date())
    }

    /// Adds sets from text such as "pull-up 3x5 +10". Returns true when something was added.
    func quickAdd(_ text: String) -> Bool {
        guard session != nil else { return false }
        guard let p = QuickEntry.parse(text, lb: settings.s.useLb) else {
            notice = "Could not read that. Try: pull-up 3x5 +10, or plank 3x45s."
            return false
        }
        let key = QuickEntry.normalize(p.name)
        var ex: Exercise
        if let found = train.exercises.first(where: { QuickEntry.normalize($0.name) == key }) {
            ex = found
            if p.weightKg != nil && p.weightKg != 0 {
                if ex.kind == .reps { ex.kind = .weighted; ex.addsBodyweight = true }
                if ex.kind == .timed { ex.kind = .timedWeighted; ex.addsBodyweight = true }
                train.update(ex)
            }
            notice = nil
        } else {
            let kind: ExerciseKind
            if p.timed { kind = p.weightKg != nil ? .timedWeighted : .timed }
            else { kind = p.weightKg != nil ? .weighted : .reps }
            ex = Exercise(id: UUID(), name: p.name, kind: kind, addsBodyweight: true,
                          skillId: nil, level: nil, target: 0)
            train.exercises.append(ex)
            notice = "Created new exercise \"\(p.name)\"."
        }
        if session?.order.contains(ex.id) == false { session?.order.append(ex.id) }
        let weight = ex.kind.hasWeight ? (p.weightKg ?? 0) : 0
        for _ in 0..<p.count {
            session?.sets.append(SetEntry(
                id: UUID(), exerciseId: ex.id,
                reps: ex.kind.isTimed ? 0 : Int(p.value.rounded()),
                seconds: ex.kind.isTimed ? Int(p.value.rounded()) : 0,
                weight: ex.kind == .assisted ? -abs(weight) : weight,
                warmup: p.warmup, failure: p.failure, rpe: 0, time: Date()))
        }
        if !p.warmup { startRest(Int(settings.s.restSeconds)) }
        saveDraft()
        return true
    }

    // MARK: Rest timer

    func startRest(_ seconds: Int) {
        guard seconds > 0 else { return }
        restEnd = Date().addingTimeInterval(Double(seconds))
        restRemaining = seconds
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["runex.rest"])
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let c = UNMutableNotificationContent()
            c.title = "Rest is over"
            c.body = "Time for your next set."
            c.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: Double(seconds), repeats: false)
            center.add(UNNotificationRequest(identifier: "runex.rest", content: c, trigger: trigger))
        }
    }

    func skipRest() {
        restEnd = nil
        restRemaining = 0
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["runex.rest"])
    }

    // MARK: Timer

    private func tick() {
        guard let s = session else { return }
        let now = Date()
        elapsed = now.timeIntervalSince(s.start)
        hr = bt.freshHR()

        let expected = Int(elapsed / 5)
        while (session?.hrTrace.count ?? 0) < expected {
            session?.hrTrace.append(hr ?? 0)
        }

        if let end = restEnd {
            let left = Int(ceil(end.timeIntervalSince(now)))
            if left <= 0 {
                restEnd = nil
                restRemaining = 0
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["runex.rest"])
                AudioCoach.shared.playTone(settings.s.restSound, volume: 0.9)
            } else {
                restRemaining = left
            }
        }

        if now.timeIntervalSince(lastDraft) > 15 {
            lastDraft = now
            saveDraft()
        }
    }

    private func saveDraft() {
        guard let s = session else { return }
        let url = train.draftURL
        DispatchQueue.global(qos: .utility).async {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            if let d = try? enc.encode(s) { try? d.write(to: url, options: .atomic) }
        }
    }
}
