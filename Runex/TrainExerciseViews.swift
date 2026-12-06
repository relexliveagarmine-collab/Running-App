import SwiftUI
import Charts

// MARK: - List

struct ExerciseListView: View {
    @EnvironmentObject var train: TrainStore
    @EnvironmentObject var settings: SettingsStore

    @State private var query = ""
    @State private var adding = false
    @State private var pendingDelete: UUID?

    private var unit: WeightUnit { WeightUnit(lb: settings.s.useLb) }

    private var filtered: [Exercise] {
        train.exercises.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            Section {
                NavigationLink(value: BodyRoute()) {
                    HStack {
                        Label("Bodyweight", systemImage: "scalemass")
                        Spacer()
                        Text(train.latestBodyweight().map { unit.text($0) } ?? "-")
                            .foregroundStyle(Color.secondary)
                    }
                }
            }
            Section("Exercises") {
                let plain = filtered.filter { $0.skillId == nil }.sorted { $0.name < $1.name }
                ForEach(plain) { ex in row(ex) }
                    .onDelete { offsets in
                        if let i = offsets.first { pendingDelete = plain[i].id }
                    }
            }
            ForEach(train.skills) { sk in
                let items = filtered.filter { $0.skillId == sk.id }.sorted { ($0.level ?? 0) < ($1.level ?? 0) }
                if !items.isEmpty {
                    Section(sk.name) {
                        ForEach(items) { ex in row(ex) }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .searchable(text: $query)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { adding = true } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $adding) {
            NavigationStack { ExerciseEditor(exerciseId: nil) }
        }
        .confirmationDialog("Delete this exercise and all its logged sets?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let id = pendingDelete { train.removeExercise(id) }
                pendingDelete = nil
            }
        }
    }

    private func row(_ ex: Exercise) -> some View {
        NavigationLink(value: ExerciseRoute(id: ex.id)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ex.name)
                if let l = train.lastTime(for: ex.id) {
                    Text("\(l.date.formatted(date: .abbreviated, time: .omitted)): \(setsSummary(l.sets, ex, unit))")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

// MARK: - Detail with graphs

struct ExerciseDetailView: View {
    let id: UUID
    @EnvironmentObject var train: TrainStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var engine: GymEngine

    @State private var metric: ExMetric?
    @State private var n = 5
    @State private var total = false
    @State private var selected: Date?
    @State private var editing = false

    private var unit: WeightUnit { WeightUnit(lb: settings.s.useLb) }

    var body: some View {
        Group {
            if let ex = train.exercise(id) {
                content(ex)
            } else {
                Text("This exercise no longer exists.")
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(train.exercise(id)?.name ?? "Exercise")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if engine.isActive {
                    Button {
                        engine.addExercise(id)
                    } label: {
                        Image(systemName: "plus.circle")
                    }
                }
                Button { editing = true } label: { Image(systemName: "pencil") }
            }
        }
        .sheet(isPresented: $editing) {
            NavigationStack { ExerciseEditor(exerciseId: id) }
        }
        .onAppear {
            if let ex = train.exercise(id) { n = ex.kind.isTimed ? 10 : 5 }
        }
    }

    private func content(_ ex: Exercise) -> some View {
        let current = metric ?? ex.kind.metrics[0]
        let recs = train.records(ex, unit)
        return ScrollView {
            VStack(spacing: 14) {
                if !recs.isEmpty { recordsCard(recs) }
                graphCard(ex, current)
                historyCard(ex)
            }
            .padding()
        }
    }

    private func recordsCard(_ recs: [(String, String, Date)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Records").font(.headline)
            ForEach(0..<recs.count, id: \.self) { i in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recs[i].0)
                        Text(recs[i].2.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                    }
                    Spacer()
                    Text(recs[i].1).font(.headline.monospacedDigit())
                }
            }
        }
        .card()
    }

    private func convert(_ v: Double, _ m: ExMetric) -> Double {
        m.usesWeightUnit ? unit.toDisplay(v) : v
    }

    private func unitLabel(_ m: ExMetric) -> String {
        switch m {
        case .bestWeight, .est1RM: return unit.name
        case .volume: return "\(unit.name) x reps"
        case .bestReps: return "reps"
        case .bestHold, .totalTime: return "s"
        }
    }

    private func graphCard(_ ex: Exercise, _ m: ExMetric) -> some View {
        let showTotal = ex.bodyweightBased && (m == .bestWeight || m == .est1RM) && ex.kind != .assisted
        let raw = train.points(ex, metric: m, n: n, total: total && showTotal)
        let pts = raw.map { ExPoint(id: $0.id, date: $0.date, value: convert($0.value, m)) }
        let lo = pts.map { $0.value }.min() ?? 0
        let hi = pts.map { $0.value }.max() ?? 1
        let pad = max((hi - lo) * 0.1, 1)
        let nearest = selected.flatMap { sel in pts.min(by: { abs($0.date.timeIntervalSince(sel)) < abs($1.date.timeIntervalSince(sel)) }) }

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Progress").font(.headline)
                Spacer()
                if let p = nearest {
                    Text("\(unit.number(p.value)) \(unitLabel(m))  \(p.date.formatted(date: .abbreviated, time: .omitted))")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Theme.pace)
                }
            }
            Picker("Metric", selection: Binding(get: { m }, set: { metric = $0 })) {
                ForEach(ex.kind.metrics) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)

            if m == .bestWeight {
                Stepper(value: $n, in: 1...30) {
                    Text(ex.kind.isTimed ? "Best weight held for at least \(n) s" : "Best weight for at least \(n) rep\(n == 1 ? "" : "s")")
                        .font(.subheadline)
                }
            }
            if showTotal {
                Picker("Load", selection: $total) {
                    Text("Extra weight").tag(false)
                    Text("Total load").tag(true)
                }
                .pickerStyle(.segmented)
            }

            if pts.count < 2 {
                Text(pts.isEmpty ? "Log this exercise in a workout to see its graph." : "One more session and the line appears.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: 100)
            } else {
                Chart {
                    ForEach(pts) { p in
                        LineMark(x: .value("Date", p.date), y: .value("Value", p.value))
                            .foregroundStyle(Theme.pace)
                        PointMark(x: .value("Date", p.date), y: .value("Value", p.value))
                            .foregroundStyle(Theme.pace)
                    }
                    if let p = nearest {
                        RuleMark(x: .value("Date", p.date))
                            .foregroundStyle(Color.white.opacity(0.35))
                    }
                }
                .chartXSelection(value: $selected)
                .chartYScale(domain: (lo - pad)...(hi + pad))
                .frame(height: 190)
                Text(captions(ex, m, showTotal))
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
        }
        .card()
    }

    private func captions(_ ex: Exercise, _ m: ExMetric, _ showTotal: Bool) -> String {
        switch m {
        case .bestWeight: return showTotal && total ? "Bodyweight plus extra weight." : "Extra weight only."
        case .est1RM: return "Estimated with the Epley formula from sets of 1 to 12 reps."
        case .volume: return "Reps times total load, added up per session."
        default: return "One point per session, warm-up sets left out."
        }
    }

    private func historyCard(_ ex: Exercise) -> some View {
        let rows = train.sessions.compactMap { s -> (Date, [SetEntry])? in
            let sets = s.sets.filter { $0.exerciseId == ex.id }
            return sets.isEmpty ? nil : (s.start, sets)
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text("History").font(.headline)
            if rows.isEmpty {
                Text("Nothing logged yet.").foregroundStyle(Color.secondary)
            }
            ForEach(0..<min(rows.count, 12), id: \.self) { i in
                VStack(alignment: .leading, spacing: 2) {
                    Text(rows[i].0.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                    Text(setsSummary(rows[i].1, ex, unit)).monospacedDigit()
                }
            }
        }
        .card()
    }
}

// MARK: - Editor

struct ExerciseEditor: View {
    let exerciseId: UUID?
    var preset = ""
    var onSaved: ((UUID) -> Void)? = nil

    @EnvironmentObject var train: TrainStore
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var kind: ExerciseKind = .weighted
    @State private var adds = true
    @State private var target = 0.0
    @State private var isSkillMove = false
    @State private var loaded = false

    var body: some View {
        Form {
            Section("Name") {
                TextField("Exercise name", text: $name)
            }
            Section {
                Picker("Type", selection: $kind) {
                    ForEach(ExerciseKind.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("How is it measured?")
            }
            if kind.canAddToBodyweight {
                Section {
                    Toggle("Weight is added to my bodyweight", isOn: $adds)
                } footer: {
                    Text("On for weighted pull-ups and dips. Off for barbell lifts like squat, where the bar is the whole load.")
                }
            }
            if isSkillMove {
                Section {
                    StepField(title: kind.isTimed ? "Target hold (seconds)" : "Target reps", value: $target, step: 1)
                } footer: {
                    Text("Reaching the target unlocks the next level in the skill tree.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(exerciseId == nil ? "New exercise" : "Edit exercise")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear { load() }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let id = exerciseId, let e = train.exercise(id) {
            name = e.name
            kind = e.kind
            adds = e.addsBodyweight
            target = Double(e.target)
            isSkillMove = e.skillId != nil
        } else {
            name = preset
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        if let id = exerciseId, var e = train.exercise(id) {
            e.name = trimmed
            e.kind = kind
            e.addsBodyweight = adds
            if e.skillId != nil { e.target = Int(target) }
            train.update(e)
            onSaved?(id)
        } else {
            let e = Exercise(id: UUID(), name: trimmed, kind: kind, addsBodyweight: adds,
                             skillId: nil, level: nil, target: 0)
            train.exercises.append(e)
            onSaved?(e.id)
        }
        dismiss()
    }
}
