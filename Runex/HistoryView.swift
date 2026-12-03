import SwiftUI
import UniformTypeIdentifiers

struct MonthGroup: Identifiable {
    let id: Date
    let items: [WorkoutSummary]
}

struct HistoryView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: SettingsStore

    @State private var filter: String?
    @State private var showCompare = false
    @State private var importing = false
    @State private var message: String?

    private var items: [WorkoutSummary] {
        store.summaries.filter { filter == nil || $0.sportId == filter }
    }

    private var groups: [MonthGroup] {
        let cal = Calendar.current
        var dict: [Date: [WorkoutSummary]] = [:]
        for w in items {
            let start = cal.dateInterval(of: .month, for: w.start)?.start ?? w.start
            dict[start, default: []].append(w)
        }
        return dict.keys.sorted(by: >).map { MonthGroup(id: $0, items: dict[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.summaries.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "figure.run")
                            .font(.largeTitle)
                            .foregroundStyle(Color.secondary)
                        Text("No workouts yet")
                            .font(.headline)
                        Text("Record one on the first tab, or import a GPX file with the + button.")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(40)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    list
                }
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("History")
            .navigationDestination(for: UUID.self) { WorkoutDetailView(id: $0) }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sport", selection: $filter) {
                            Text("All sports").tag(String?.none)
                            ForEach(store.sports) { sp in
                                Text(sp.name).tag(Optional(sp.id))
                            }
                        }
                    } label: {
                        Image(systemName: filter == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    Button { showCompare = true } label: {
                        Image(systemName: "square.on.square")
                    }
                    Button { importing = true } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
                if case .success(let url) = result {
                    message = store.importGPX(url, sportId: nil)
                        ? "Workout imported."
                        : "Could not import this file. It may be a duplicate or not a GPX track."
                }
            }
            .alert("Import", isPresented: Binding(get: { message != nil }, set: { _ in message = nil })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
            .sheet(isPresented: $showCompare) { CompareView() }
        }
    }

    private var list: some View {
        List {
            ForEach(groups) { g in
                Section {
                    ForEach(g.items) { w in
                        NavigationLink(value: w.id) { row(w) }
                            .listRowBackground(Theme.surface)
                    }
                    .onDelete { offsets in
                        for i in offsets { store.delete(g.items[i].id) }
                    }
                } header: {
                    Text(g.id.formatted(.dateTime.month(.wide).year()))
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func row(_ w: WorkoutSummary) -> some View {
        let sport = store.sport(id: w.sportId)
        let miles = settings.s.useMiles
        let speed = w.movingTime > 0 ? w.distance / w.movingTime : 0
        return HStack(spacing: 12) {
            Image(systemName: sport.symbol)
                .frame(width: 34, height: 34)
                .background(Theme.line)
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(w.title).font(.subheadline.weight(.semibold))
                Text(Fmt.shortDate(w.start))
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if sport.tracksGPS {
                    Text("\(Fmt.distance(w.distance, miles: miles)) \(Fmt.unit(miles))")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    Text(sport.speedInsteadOfPace
                         ? "\(Fmt.speed(speed, miles: miles)) \(Fmt.speedUnit(miles))"
                         : "\(Fmt.pace(speed: speed, miles: miles)) \(Fmt.paceUnit(miles))")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .monospacedDigit()
                } else {
                    Text(Fmt.duration(w.movingTime))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                }
            }
        }
    }
}
