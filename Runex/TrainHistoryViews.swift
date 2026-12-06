import SwiftUI
import Charts

// MARK: - History

struct GymMonth: Identifiable {
    let id: Date
    let items: [GymSession]
}

struct GymHistoryView: View {
    @EnvironmentObject var train: TrainStore

    private var groups: [GymMonth] {
        let cal = Calendar.current
        var dict: [Date: [GymSession]] = [:]
        for s in train.sessions {
            let start = cal.dateInterval(of: .month, for: s.start)?.start ?? s.start
            dict[start, default: []].append(s)
        }
        return dict.keys.sorted(by: >).map { GymMonth(id: $0, items: dict[$0] ?? []) }
    }

    var body: some View {
        if train.sessions.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "dumbbell")
                    .font(.largeTitle)
                    .foregroundStyle(Color.secondary)
                Text("No training sessions yet").font(.headline)
                Text("Start a workout on the Train tab and log your sets.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(groups) { g in
                    Section {
                        ForEach(g.items) { s in
                            NavigationLink(value: SessionRoute(id: s.id)) { row(s) }
                        }
                        .onDelete { offsets in
                            for i in offsets { train.deleteSession(g.items[i].id) }
                        }
                    } header: {
                        Text(g.id.formatted(.dateTime.month(.wide).year()))
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
    }

    private func row(_ s: GymSession) -> some View {
        let names = s.order.compactMap { train.exercise($0)?.name }
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(s.title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(Fmt.duration(s.duration)).font(.caption.monospacedDigit()).foregroundStyle(Color.secondary)
            }
            Text(Fmt.shortDate(s.start)).font(.caption).foregroundStyle(Color.secondary)
            Text("\(s.sets.count) sets: " + names.joined(separator: ", "))
                .font(.caption)
                .foregroundStyle(Color.secondary)
                .lineLimit(2)
        }
    }
}

// MARK: - Session detail

struct GymSessionDetailView: View {
    let id: UUID
    @EnvironmentObject var train: TrainStore
    @EnvironmentObject var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var notes = ""
    @State private var loaded = false
    @State private var renaming = false
    @State private var titleDraft = ""
    @State private var savingRoutine = false
    @State private var routineName = ""
    @State private var confirmDelete = false
    @State private var selectedX: Double?
    @FocusState private var notesFocused: Bool

    private var session: GymSession? { train.sessions.first(where: { $0.id == id }) }
    private var unit: WeightUnit { WeightUnit(lb: settings.s.useLb) }

    var body: some View {
        Group {
            if let s = session {
                content(s)
            } else {
                Text("This session no longer exists.")
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(session?.title ?? "Session")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        titleDraft = session?.title ?? ""
                        renaming = true
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    Button {
                        routineName = session?.title ?? ""
                        savingRoutine = true
                    } label: {
                        Label("Save as routine", systemImage: "square.and.arrow.down")
                    }
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .onAppear {
            if !loaded, let s = session {
                loaded = true
                notes = s.notes
            }
        }
        .onDisappear { saveNotes() }
        .onChange(of: notesFocused) { _, focused in
            if !focused { saveNotes() }
        }
        .alert("Rename session", isPresented: $renaming) {
            TextField("Title", text: $titleDraft)
            Button("Save") {
                let t = titleDraft.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty, let i = train.sessions.firstIndex(where: { $0.id == id }) { train.sessions[i].title = t }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Save as routine", isPresented: $savingRoutine) {
            TextField("Name", text: $routineName)
            Button("Save") {
                let name = routineName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty, let s = session {
                    train.routines.append(Routine(id: UUID(), name: name, exerciseIds: s.order))
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this session?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                train.deleteSession(id)
                dismiss()
            }
        }
    }

    private func saveNotes() {
        guard loaded, let i = train.sessions.firstIndex(where: { $0.id == id }), train.sessions[i].notes != notes else { return }
        train.sessions[i].notes = notes
    }

    private func content(_ s: GymSession) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                statsCard(s)
                if s.hrTrace.contains(where: { $0 > 0 }) { hrCard(s) }
                ForEach(s.order, id: \.self) { exId in
                    if let ex = train.exercise(exId) { exerciseCard(ex, s) }
                }
                notesCard
            }
            .padding()
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func statsCard(_ s: GymSession) -> some View {
        let working = s.sets.filter { !$0.warmup }.count
        return VStack(alignment: .leading, spacing: 14) {
            Text(Fmt.shortDate(s.start)).font(.subheadline).foregroundStyle(Color.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 18) {
                StatTile(title: "Duration", value: Fmt.duration(s.duration))
                StatTile(title: "Working sets", value: String(working))
                StatTile(title: "Exercises", value: String(s.order.count))
                if let bw = train.bodyweight(for: s) {
                    StatTile(title: "Bodyweight", value: unit.number(unit.toDisplay(bw)), unit: unit.name)
                }
                if let a = s.avgHR {
                    StatTile(title: "Average heart rate", value: String(Int(a.rounded())), unit: "bpm", color: Theme.hr)
                }
                if let m = s.maxHR {
                    StatTile(title: "Max heart rate", value: String(m), unit: "bpm", color: Theme.hr)
                }
            }
        }
        .card()
    }

    private func hrCard(_ s: GymSession) -> some View {
        let ts = (0..<s.hrTrace.count).map { Double($0) * 5 }
        let xs = ts.map { $0 / 60 }
        let raw: [Double?] = s.hrTrace.map { $0 > 0 ? Double($0) : nil }
        return GraphCard(title: "Heart rate", kind: .hr, color: Theme.hr, mode: .plain, unit: "bpm",
                         xs: xs, ts: ts, raw: raw, selected: $selectedX)
    }

    private func exerciseCard(_ ex: Exercise, _ s: GymSession) -> some View {
        let sets = s.sets.filter { $0.exerciseId == ex.id }
        return VStack(alignment: .leading, spacing: 8) {
            NavigationLink(value: ExerciseRoute(id: ex.id)) {
                HStack {
                    Text(ex.name).font(.headline).foregroundStyle(Color.white)
                    Spacer()
                    Image(systemName: "chart.line.uptrend.xyaxis").foregroundStyle(Color.secondary)
                }
            }
            .buttonStyle(.plain)
            ForEach(Array(sets.enumerated()), id: \.element.id) { i, st in
                HStack(spacing: 10) {
                    Text("\(i + 1)")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 22, alignment: .leading)
                    Text(setText(st, ex, unit)).monospacedDigit()
                    Spacer()
                    if st.warmup { Text("warm-up").font(.caption).foregroundStyle(Theme.elev) }
                    if st.failure { Text("failure").font(.caption).foregroundStyle(Theme.hr) }
                    if st.rpe > 0 { Text("RPE \(st.rpe)").font(.caption).foregroundStyle(Color.secondary) }
                }
            }
        }
        .card()
    }

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notes").font(.headline)
            TextField("How did it go?", text: $notes, axis: .vertical)
                .lineLimit(2...8)
                .focused($notesFocused)
                .padding(10)
                .background(Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .card()
    }
}

// MARK: - Bodyweight

struct BodyweightView: View {
    @EnvironmentObject var train: TrainStore
    @EnvironmentObject var settings: SettingsStore

    @State private var weight = 0.0
    @State private var date = Date()

    private var unit: WeightUnit { WeightUnit(lb: settings.s.useLb) }
    private var sorted: [BodyweightEntry] { train.bodyweights.sorted { $0.date < $1.date } }

    var body: some View {
        List {
            Section("Add weigh-in") {
                StepField(title: "Weight (\(unit.name))", value: $weight, step: 0.5, decimals: 1)
                DatePicker("Date", selection: $date, displayedComponents: .date)
                Button {
                    guard weight > 0 else { return }
                    train.bodyweights.append(BodyweightEntry(id: UUID(), date: date, kg: unit.toKg(weight)))
                    date = Date()
                } label: {
                    Label("Save", systemImage: "plus")
                }
                .disabled(weight <= 0)
            }
            if sorted.count >= 2 {
                Section("Trend") {
                    Chart(sorted) { e in
                        LineMark(x: .value("Date", e.date), y: .value("Weight", unit.toDisplay(e.kg)))
                            .foregroundStyle(Theme.elev)
                        PointMark(x: .value("Date", e.date), y: .value("Weight", unit.toDisplay(e.kg)))
                            .foregroundStyle(Theme.elev)
                    }
                    .chartYScale(domain: yDomain)
                    .frame(height: 170)
                }
            }
            Section("History") {
                if sorted.isEmpty {
                    Text("No weigh-ins yet.").foregroundStyle(Color.secondary)
                }
                ForEach(sorted.reversed()) { e in
                    HStack {
                        Text(e.date.formatted(date: .abbreviated, time: .omitted))
                        Spacer()
                        Text(unit.text(e.kg)).monospacedDigit()
                    }
                }
                .onDelete { offsets in
                    let list = Array(sorted.reversed())
                    let doomed = offsets.map { list[$0].id }
                    train.bodyweights.removeAll { doomed.contains($0.id) }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Bodyweight")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if weight == 0, let last = train.latestBodyweight() { weight = (unit.toDisplay(last) * 10).rounded() / 10 }
        }
    }

    private var yDomain: ClosedRange<Double> {
        let v = sorted.map { unit.toDisplay($0.kg) }
        let lo = v.min() ?? 0
        let hi = v.max() ?? 1
        let pad = max((hi - lo) * 0.2, 1)
        return (lo - pad)...(hi + pad)
    }
}
