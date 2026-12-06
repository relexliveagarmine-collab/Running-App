import SwiftUI
import Charts

struct ExerciseRoute: Hashable { let id: UUID }
struct SessionRoute: Hashable { let id: UUID }
struct BodyRoute: Hashable {}

enum TrainSection: String, CaseIterable, Identifiable {
    case train = "Train", history = "History", exercises = "Exercises", skills = "Skills"
    var id: String { rawValue }
}

// MARK: - Number field with minus and plus

struct StepField: View {
    let title: String
    @Binding var value: Double
    let step: Double
    var decimals = 0
    var allowZeroMinimum = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Color.secondary)
            HStack(spacing: 6) {
                Button {
                    value = max(0, value - step)
                } label: {
                    Image(systemName: "minus.circle.fill").font(.title3)
                }
                .buttonStyle(.borderless)
                TextField("0", value: $value, format: .number.precision(.fractionLength(0...decimals)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.center)
                    .frame(minWidth: 48)
                    .padding(6)
                    .background(Theme.bg)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                Button {
                    value += step
                } label: {
                    Image(systemName: "plus.circle.fill").font(.title3)
                }
                .buttonStyle(.borderless)
            }
        }
    }
}

// MARK: - Tab

struct TrainTab: View {
    @EnvironmentObject var engine: GymEngine
    @EnvironmentObject var train: TrainStore
    @State private var section: TrainSection = .train
    @State private var recovered: GymSession?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Section", selection: $section) {
                    ForEach(TrainSection.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding([.horizontal, .top])
                .padding(.bottom, 8)

                switch section {
                case .train:
                    if engine.isActive { ActiveGymView() } else { TrainHomeView() }
                case .history:
                    GymHistoryView()
                case .exercises:
                    ExerciseListView()
                case .skills:
                    SkillTreeView()
                }
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Train")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: ExerciseRoute.self) { ExerciseDetailView(id: $0.id) }
            .navigationDestination(for: SessionRoute.self) { GymSessionDetailView(id: $0.id) }
            .navigationDestination(for: BodyRoute.self) { _ in BodyweightView() }
        }
        .alert("Unfinished workout found", isPresented: Binding(
            get: { engine.recoverable != nil },
            set: { _ in }
        )) {
            Button("Save it") { recovered = engine.recover() }
            Button("Discard", role: .destructive) { engine.discardDraft() }
        } message: {
            Text("Runex closed during a training session. Do you want to keep what you logged?")
        }
        .sheet(item: $recovered) { s in
            NavigationStack {
                GymSessionDetailView(id: s.id)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { recovered = nil } }
                    }
            }
        }
    }
}

// MARK: - Home (no active session)

struct TrainHomeView: View {
    @EnvironmentObject var engine: GymEngine
    @EnvironmentObject var train: TrainStore
    @EnvironmentObject var settings: SettingsStore

    private struct WeekBar: Identifiable {
        let id: Date
        let count: Int
    }

    private var unit: WeightUnit { WeightUnit(lb: settings.s.useLb) }

    private func weeks() -> [WeekBar] {
        let cal = Calendar.current
        var counts: [Date: Int] = [:]
        for s in train.sessions {
            if let w = cal.dateInterval(of: .weekOfYear, for: s.start)?.start { counts[w, default: 0] += 1 }
        }
        guard let current = cal.dateInterval(of: .weekOfYear, for: Date())?.start else { return [] }
        var out: [WeekBar] = []
        for i in stride(from: 11, through: 0, by: -1) {
            if let d = cal.date(byAdding: .weekOfYear, value: -i, to: current) {
                out.append(WeekBar(id: d, count: counts[d] ?? 0))
            }
        }
        return out
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Button {
                    engine.start(routine: nil)
                } label: {
                    Text("Start workout")
                }
                .buttonStyle(SolidButton())

                routinesCard
                weekCard
                bodyweightCard
            }
            .padding()
        }
    }

    private var routinesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Routines").font(.headline)
            if train.routines.isEmpty {
                Text("Save the exercises of a workout as a routine and start it here next time.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
            ForEach(train.routines) { r in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name)
                        Text(r.exerciseIds.compactMap { train.exercise($0)?.name }.joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    Button("Start") { engine.start(routine: r) }
                        .buttonStyle(.borderedProminent)
                }
                .contextMenu {
                    Button(role: .destructive) {
                        train.routines.removeAll { $0.id == r.id }
                    } label: {
                        Label("Delete routine", systemImage: "trash")
                    }
                }
            }
        }
        .card()
    }

    private var weekCard: some View {
        let cal = Calendar.current
        let thisWeek = train.sessions.filter { cal.isDate($0.start, equalTo: Date(), toGranularity: .weekOfYear) }
        let sets = thisWeek.reduce(0) { acc, s in acc + s.sets.filter { !$0.warmup }.count }
        return VStack(alignment: .leading, spacing: 10) {
            Text("This week").font(.headline)
            Text("\(thisWeek.count) workout\(thisWeek.count == 1 ? "" : "s"), \(sets) working sets")
                .foregroundStyle(Color.secondary)
            Chart(weeks()) { w in
                BarMark(x: .value("Week", w.id, unit: .weekOfYear), y: .value("Workouts", w.count))
                    .foregroundStyle(Theme.accent)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.08))
                    AxisValueLabel(format: Date.FormatStyle().day().month(.abbreviated))
                }
            }
            .frame(height: 120)
        }
        .card()
    }

    private var bodyweightCard: some View {
        NavigationLink(value: BodyRoute()) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bodyweight").font(.headline)
                    Text(train.latestBodyweight().map { unit.text($0) } ?? "Not logged yet")
                        .foregroundStyle(Color.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Color.secondary)
            }
            .card()
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Active workout

struct ActiveGymView: View {
    @EnvironmentObject var engine: GymEngine
    @EnvironmentObject var train: TrainStore
    @EnvironmentObject var settings: SettingsStore

    @State private var quick = ""
    @State private var picking = false
    @State private var confirmFinish = false
    @State private var savingRoutine = false
    @State private var routineName = ""
    @State private var saved: GymSession?

    private var unit: WeightUnit { WeightUnit(lb: settings.s.useLb) }

    var body: some View {
        List {
            if let s = engine.session {
                headerSection(s)
                quickSection
                ForEach(s.order, id: \.self) { id in
                    if let ex = train.exercise(id) { exerciseSection(ex, s) }
                }
                actionsSection(s)
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $picking) {
            ExercisePickerSheet { id in engine.addExercise(id) }
        }
        .sheet(item: $saved) { s in
            NavigationStack {
                GymSessionDetailView(id: s.id)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { saved = nil } }
                    }
            }
        }
        .confirmationDialog("Finish workout?", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("Save workout") { saved = engine.finish(save: true) }
            Button("Discard", role: .destructive) { engine.finish(save: false) }
            Button("Keep going", role: .cancel) {}
        }
        .alert("Save as routine", isPresented: $savingRoutine) {
            TextField("Name", text: $routineName)
            Button("Save") {
                let name = routineName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty, let s = engine.session {
                    train.routines.append(Routine(id: UUID(), name: name, exerciseIds: s.order))
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func headerSection(_ s: GymSession) -> some View {
        let bw = Binding<Double>(
            get: { unit.toDisplay(s.bodyweight ?? 0) },
            set: { engine.setBodyweight(unit.toKg($0)) }
        )
        return Section {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Fmt.duration(engine.elapsed))
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text("\(s.sets.count) sets logged")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
                Spacer()
                if let hr = engine.hr {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(hr)")
                            .font(.system(size: 32, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.hr)
                        Text("bpm").font(.caption).foregroundStyle(Color.secondary)
                    }
                }
            }
            if engine.restRemaining > 0 {
                HStack {
                    Label("Rest", systemImage: "timer")
                    Spacer()
                    Text(Fmt.duration(Double(engine.restRemaining)))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                    Button("Skip") { engine.skipRest() }
                        .buttonStyle(.borderless)
                }
                .foregroundStyle(Theme.pace)
            }
            StepField(title: "Bodyweight (\(unit.name))", value: bw, step: 0.5, decimals: 1)
        }
    }

    private var quickSection: some View {
        Section {
            HStack {
                TextField("pull-up 3x5 +10", text: $quick)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { addQuick() }
                Button("Add") { addQuick() }
                    .buttonStyle(.borderless)
                    .disabled(quick.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let n = engine.notice {
                Text(n).font(.caption).foregroundStyle(Theme.elev)
            }
        } header: {
            Text("Quick entry")
        } footer: {
            Text("Examples: pull-up 3x5 +10, plank 3x45s, dip 4x8 +20kg, squat 5x5 100 wu. Add wu for warm-up or fail for to-failure.")
        }
    }

    private func addQuick() {
        if engine.quickAdd(quick) { quick = "" }
    }

    private func exerciseSection(_ ex: Exercise, _ s: GymSession) -> some View {
        let sets = s.sets.filter { $0.exerciseId == ex.id }
        let last = train.lastTime(for: ex.id, excluding: s.id)
        return Section {
            ForEach(Array(sets.enumerated()), id: \.element.id) { i, st in
                setRow(i, st, ex)
            }
            SetDraftRow(exercise: ex, defaults: engine.defaults(for: ex))
        } header: {
            HStack {
                Text(ex.name)
                    .font(.headline)
                    .foregroundStyle(Color.white)
                    .textCase(nil)
                Spacer()
                Menu {
                    Button(role: .destructive) {
                        engine.removeExercise(ex.id)
                    } label: {
                        Label("Remove from workout", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        } footer: {
            if let l = last {
                Text("Last time (\(l.date.formatted(date: .abbreviated, time: .omitted))): \(setsSummary(l.sets, ex, unit))")
            }
        }
    }

    private func setRow(_ i: Int, _ st: SetEntry, _ ex: Exercise) -> some View {
        HStack(spacing: 10) {
            Text("\(i + 1)")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.secondary)
                .frame(width: 22, alignment: .leading)
            Text(setText(st, ex, unit)).monospacedDigit()
            Spacer()
            if st.warmup { badge("W", Theme.elev) }
            if st.failure { badge("F", Theme.hr) }
            if st.rpe > 0 { Text("RPE \(st.rpe)").font(.caption).foregroundStyle(Color.secondary) }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                engine.removeSet(st.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                var copy = st
                copy.id = UUID()
                copy.time = Date()
                engine.addSet(copy)
            } label: {
                Label("Repeat", systemImage: "arrow.counterclockwise")
            }
            .tint(Theme.accent)
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption.weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.25))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    private func actionsSection(_ s: GymSession) -> some View {
        Section {
            Button {
                picking = true
            } label: {
                Label("Add exercise", systemImage: "plus")
            }
            if !s.order.isEmpty {
                Button {
                    routineName = ""
                    savingRoutine = true
                } label: {
                    Label("Save exercises as routine", systemImage: "square.and.arrow.down")
                }
            }
            if settings.s.restSeconds > 0 && engine.restRemaining == 0 {
                Button {
                    engine.startRest(Int(settings.s.restSeconds))
                } label: {
                    Label("Start rest timer (\(Int(settings.s.restSeconds)) s)", systemImage: "timer")
                }
            }
            Button(role: .destructive) {
                confirmFinish = true
            } label: {
                Label("Finish workout", systemImage: "stop.fill")
            }
        }
    }
}

// MARK: - One new set

struct SetDraftRow: View {
    let exercise: Exercise
    @EnvironmentObject var engine: GymEngine
    @EnvironmentObject var settings: SettingsStore

    @State private var reps: Double
    @State private var seconds: Double
    @State private var weightKg: Double
    @State private var warmup = false
    @State private var failure = false
    @State private var rpe = 0

    init(exercise: Exercise, defaults: SetEntry) {
        self.exercise = exercise
        _reps = State(initialValue: Double(defaults.reps))
        _seconds = State(initialValue: Double(defaults.seconds))
        _weightKg = State(initialValue: defaults.weight)
    }

    private var unit: WeightUnit { WeightUnit(lb: settings.s.useLb) }

    // Assistance is stored as a negative weight but shown as a positive number.
    private var weightDisplay: Binding<Double> {
        Binding(
            get: {
                let v = unit.toDisplay(weightKg)
                return exercise.kind == .assisted ? -v : v
            },
            set: { nv in
                let v = exercise.kind == .assisted ? -nv : nv
                weightKg = unit.toKg(v)
            })
    }

    private var weightTitle: String {
        (exercise.kind == .assisted ? "Assistance" : "Extra weight") + " (\(unit.name))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom, spacing: 14) {
                if exercise.kind.isTimed {
                    StepField(title: "Seconds", value: $seconds, step: 5)
                } else {
                    StepField(title: "Reps", value: $reps, step: 1)
                }
                if exercise.kind.hasWeight {
                    StepField(title: weightTitle, value: weightDisplay, step: settings.s.weightStep, decimals: 1)
                }
            }
            HStack(spacing: 8) {
                Toggle("Warm-up", isOn: $warmup)
                    .toggleStyle(.button)
                    .font(.footnote)
                Toggle("Failure", isOn: $failure)
                    .toggleStyle(.button)
                    .font(.footnote)
                Menu {
                    Picker("Effort", selection: $rpe) {
                        Text("No RPE").tag(0)
                        ForEach(1...10, id: \.self) { Text("RPE \($0)").tag($0) }
                    }
                } label: {
                    Text(rpe == 0 ? "RPE" : "RPE \(rpe)").font(.footnote)
                }
                Spacer()
                Button {
                    log()
                } label: {
                    Label("Log set", systemImage: "checkmark")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.vertical, 4)
    }

    private func log() {
        let r = Int(reps.rounded())
        let s = Int(seconds.rounded())
        if exercise.kind.isTimed ? s <= 0 : r <= 0 { return }
        let w = exercise.kind.hasWeight ? weightKg : 0
        engine.addSet(SetEntry(id: UUID(), exerciseId: exercise.id,
                               reps: exercise.kind.isTimed ? 0 : r,
                               seconds: exercise.kind.isTimed ? s : 0,
                               weight: w, warmup: warmup, failure: failure, rpe: rpe, time: Date()))
        warmup = false
        failure = false
        rpe = 0
    }
}

// MARK: - Exercise picker

struct ExercisePickerSheet: View {
    @EnvironmentObject var train: TrainStore
    @Environment(\.dismiss) private var dismiss
    let onPick: (UUID) -> Void

    @State private var query = ""
    @State private var creating = false

    private var filtered: [Exercise] {
        train.exercises.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Exercises") {
                    ForEach(filtered.filter { $0.skillId == nil }.sorted { $0.name < $1.name }) { ex in
                        pickRow(ex, subtitle: nil)
                    }
                }
                ForEach(train.skills) { sk in
                    let items = filtered.filter { $0.skillId == sk.id }.sorted { ($0.level ?? 0) < ($1.level ?? 0) }
                    if !items.isEmpty {
                        Section(sk.name) {
                            ForEach(items) { ex in pickRow(ex, subtitle: nil) }
                        }
                    }
                }
                Section {
                    Button {
                        creating = true
                    } label: {
                        Label(query.isEmpty ? "New exercise" : "New exercise \"\(query)\"", systemImage: "plus")
                    }
                }
            }
            .searchable(text: $query)
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .sheet(isPresented: $creating) {
                NavigationStack {
                    ExerciseEditor(exerciseId: nil, preset: query) { id in
                        onPick(id)
                        dismiss()
                    }
                }
            }
        }
    }

    private func pickRow(_ ex: Exercise, subtitle: String?) -> some View {
        Button {
            onPick(ex.id)
            dismiss()
        } label: {
            HStack {
                Text(ex.name).foregroundStyle(Color.white)
                Spacer()
                Text(ex.kind.isTimed ? "timed" : (ex.kind.hasWeight ? "weight" : "reps"))
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
        }
    }
}
