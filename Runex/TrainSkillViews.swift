import SwiftUI

struct IDBox: Identifiable {
    let id: UUID
}

// MARK: - Skill tree

struct SkillTreeView: View {
    @EnvironmentObject var train: TrainStore
    @State private var editing: IDBox?

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Reach the target of a level to unlock the next one. Tap a level to see its progress.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: 22) {
                        ForEach(train.skills) { sk in
                            SkillColumn(skill: sk) { editing = IDBox(id: sk.id) }
                        }
                        addButton
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 12)
                }
            }
        }
        .sheet(item: $editing) { box in
            NavigationStack { SkillEditor(skillId: box.id) }
        }
    }

    private var addButton: some View {
        Button {
            let sk = Skill(id: UUID(), name: "New skill", symbol: "figure.gymnastics")
            train.skills.append(sk)
            train.exercises.append(Exercise(id: UUID(), name: "Level 1", kind: .timed, addsBodyweight: false,
                                            skillId: sk.id, level: 0, target: 10))
            editing = IDBox(id: sk.id)
        } label: {
            VStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.title2)
                    .frame(width: 56, height: 56)
                    .background(Theme.surface)
                    .clipShape(Circle())
                Text("New skill").font(.caption).foregroundStyle(Color.secondary)
            }
        }
        .buttonStyle(.plain)
    }
}

private enum NodeState {
    case mastered, current, locked
}

struct SkillColumn: View {
    let skill: Skill
    let onEdit: () -> Void
    @EnvironmentObject var train: TrainStore

    var body: some View {
        let levels = train.levels(of: skill)
        let mastered = levels.filter { isMastered($0) }.count
        return VStack(spacing: 0) {
            // Highest level at the top, first level at the bottom: progress climbs upwards.
            ForEach(Array(levels.enumerated().reversed()), id: \.element.id) { i, ex in
                let state = nodeState(levels, i)
                SkillNode(exercise: ex, state: state, best: train.best(ex), isTop: i == levels.count - 1,
                          nextMastered: i + 1 < levels.count && isMastered(levels[i + 1]) || state == .mastered)
            }
            Button(action: onEdit) {
                VStack(spacing: 2) {
                    Label(skill.name, systemImage: skill.symbol)
                        .font(.subheadline.weight(.semibold))
                    Text("\(mastered) of \(levels.count) mastered")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
                .padding(.top, 12)
            }
            .buttonStyle(.plain)
        }
        .frame(width: 150)
    }

    private func isMastered(_ ex: Exercise) -> Bool {
        ex.target > 0 && train.best(ex) >= ex.target
    }

    private func nodeState(_ levels: [Exercise], _ i: Int) -> NodeState {
        if isMastered(levels[i]) { return .mastered }
        if i == 0 || isMastered(levels[i - 1]) { return .current }
        return .locked
    }
}

private struct SkillNode: View {
    let exercise: Exercise
    let state: NodeState
    let best: Int
    let isTop: Bool
    let nextMastered: Bool

    private var fraction: Double {
        exercise.target > 0 ? min(Double(best) / Double(exercise.target), 1) : 0
    }

    private var tint: Color {
        switch state {
        case .mastered: return Theme.pace
        case .current: return Theme.accent
        case .locked: return Color(white: 0.35)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            NavigationLink(value: ExerciseRoute(id: exercise.id)) {
                VStack(spacing: 6) {
                    ZStack {
                        Circle().fill(Theme.surface)
                        Circle().stroke(Theme.line, lineWidth: 5)
                        Circle()
                            .trim(from: 0, to: state == .mastered ? 1 : fraction)
                            .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: state == .mastered ? "checkmark" : (state == .locked ? "lock.fill" : "flame.fill"))
                            .font(.title3)
                            .foregroundStyle(tint)
                    }
                    .frame(width: 64, height: 64)
                    Text(exercise.name)
                        .font(.caption.weight(.medium))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(state == .locked ? Color.secondary : Color.white)
                        .lineLimit(2)
                    Text("\(best) / \(exercise.target) \(exercise.kind.isTimed ? "s" : "reps")")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.secondary)
                }
                .frame(width: 140)
            }
            .buttonStyle(.plain)

            // Connector down to the previous (easier) level
            Rectangle()
                .fill(state == .locked ? Color(white: 0.25) : Theme.pace.opacity(0.7))
                .frame(width: 3, height: 22)
        }
        .opacity(state == .locked ? 0.75 : 1)
    }
}

// MARK: - Skill editor

struct SkillEditor: View {
    let skillId: UUID
    @EnvironmentObject var train: TrainStore
    @Environment(\.dismiss) private var dismiss

    @State private var confirmDelete = false

    private var skill: Skill? { train.skills.first(where: { $0.id == skillId }) }
    private var levels: [Exercise] {
        guard let s = skill else { return [] }
        return train.levels(of: s)
    }

    var body: some View {
        Form {
            if skill != nil {
                Section("Skill") {
                    TextField("Name", text: Binding(
                        get: { skill?.name ?? "" },
                        set: { v in
                            if let i = train.skills.firstIndex(where: { $0.id == skillId }) { train.skills[i].name = v }
                        }))
                }
                Section {
                    ForEach(levels) { ex in
                        levelRow(ex)
                    }
                    .onMove { from, to in
                        var ids = levels.map { $0.id }
                        ids.move(fromOffsets: from, toOffset: to)
                        train.setLevelOrder(ids)
                    }
                    .onDelete { offsets in
                        let doomed = offsets.map { levels[$0].id }
                        for id in doomed { train.removeExercise(id) }
                    }
                    Button {
                        let next = (levels.last?.level ?? -1) + 1
                        train.exercises.append(Exercise(id: UUID(), name: "Level \(next + 1)", kind: .timed,
                                                        addsBodyweight: false, skillId: skillId, level: next, target: 10))
                    } label: {
                        Label("Add level", systemImage: "plus")
                    }
                } header: {
                    Text("Levels, easiest first")
                } footer: {
                    Text("Drag to reorder (tap Edit). Deleting a level also deletes the sets logged for it.")
                }
                Section {
                    Button("Delete skill", role: .destructive) { confirmDelete = true }
                } footer: {
                    Text("The levels stay in your exercise list so your history is kept.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Edit skill")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            ToolbarItem(placement: .topBarLeading) { EditButton() }
        }
        .confirmationDialog("Delete this skill?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete skill", role: .destructive) {
                train.deleteSkill(skillId)
                dismiss()
            }
        }
    }

    private func levelRow(_ ex: Exercise) -> some View {
        let nameBinding = Binding<String>(
            get: { train.exercise(ex.id)?.name ?? "" },
            set: { v in
                if var e = train.exercise(ex.id) { e.name = v; train.update(e) }
            })
        let timedBinding = Binding<Bool>(
            get: { train.exercise(ex.id)?.kind.isTimed ?? true },
            set: { v in
                if var e = train.exercise(ex.id) { e.kind = v ? .timed : .reps; train.update(e) }
            })
        let targetBinding = Binding<Double>(
            get: { Double(train.exercise(ex.id)?.target ?? 0) },
            set: { v in
                if var e = train.exercise(ex.id) { e.target = Int(v); train.update(e) }
            })
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Level name", text: nameBinding)
            Toggle("Timed hold (otherwise reps)", isOn: timedBinding)
                .font(.footnote)
            StepField(title: "Target to unlock the next level", value: targetBinding, step: 1)
        }
        .padding(.vertical, 4)
    }
}
