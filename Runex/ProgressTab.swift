import SwiftUI
import Charts

struct ProgressTab: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: SettingsStore

    @AppStorage("runex.progressSport") private var sportId = "run"
    @State private var period: Period = .week
    @State private var metric: Metric = .distance
    @State private var trend: TrendKind = .avgPace

    enum Period: String, CaseIterable, Identifiable {
        case week = "Weeks", month = "Months", year = "Years"
        var id: String { rawValue }
        var component: Calendar.Component {
            switch self {
            case .week: return .weekOfYear
            case .month: return .month
            case .year: return .year
            }
        }
    }

    enum Metric: String, CaseIterable, Identifiable {
        case distance = "Distance", time = "Time", ascent = "Ascent", count = "Workouts"
        var id: String { rawValue }
    }

    enum TrendKind: String, CaseIterable, Identifiable {
        case avgPace = "Average", paceAtHR = "At fixed HR", avgHR = "Avg HR"
        var id: String { rawValue }
    }

    struct Bucket: Identifiable {
        let id: Date
        let value: Double
    }

    struct TrendPoint: Identifiable {
        let id: UUID
        let date: Date
        let raw: Double
        let smooth: Double
    }

    private var sport: Sport { store.sport(id: sportId) }
    private var miles: Bool { settings.s.useMiles }
    private var items: [WorkoutSummary] { store.summaries.filter { $0.sportId == sportId } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    sportPicker
                    if items.isEmpty {
                        Text("Record or import a \(sport.name.lowercased()) workout to see your progress here.")
                            .foregroundStyle(Color.secondary)
                            .card()
                    } else {
                        totals
                        if sport.tracksGPS { goalCard }
                        barsCard
                        if sport.tracksGPS || sport.tracksHR { trendCard }
                        NavigationLink {
                            RecordsView(sportId: sportId)
                        } label: {
                            HStack {
                                Label("Personal records", systemImage: "trophy")
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(Color.secondary)
                            }
                            .card()
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Progress")
            .navigationDestination(for: UUID.self) { WorkoutDetailView(id: $0) }
        }
    }

    private var sportPicker: some View {
        Picker("Sport", selection: $sportId) {
            ForEach(store.sports) { Text($0.name).tag($0.id) }
        }
        .pickerStyle(.menu)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Totals

    private func total(_ comp: Calendar.Component?) -> (meters: Double, count: Int) {
        let now = Date()
        let cal = Calendar.current
        let list = items.filter { w in
            guard let c = comp else { return true }
            return cal.isDate(w.start, equalTo: now, toGranularity: c)
        }
        return (list.reduce(0) { $0 + $1.distance }, list.count)
    }

    private var totals: some View {
        let cells: [(String, Calendar.Component?)] = [
            ("This week", .weekOfYear), ("This month", .month), ("This year", .year), ("All time", nil)
        ]
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            ForEach(0..<cells.count, id: \.self) { i in
                let t = total(cells[i].1)
                VStack(alignment: .leading, spacing: 4) {
                    Text(cells[i].0).font(.footnote).foregroundStyle(Color.secondary)
                    if sport.tracksGPS {
                        Text("\(Fmt.distance(t.meters, miles: miles, decimals: 1)) \(Fmt.unit(miles))")
                            .font(.title3.weight(.semibold).monospacedDigit())
                    }
                    Text("\(t.count) workout\(t.count == 1 ? "" : "s")")
                        .font(sport.tracksGPS ? .footnote : .title3.weight(.semibold))
                        .foregroundStyle(sport.tracksGPS ? Color.secondary : Color.white)
                }
                .card()
            }
        }
    }

    // MARK: Goal and streaks

    private var weekStart: Date {
        Calendar.current.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
    }

    private func weekDistances() -> [Date: Double] {
        var d: [Date: Double] = [:]
        for w in items {
            if let s = Calendar.current.dateInterval(of: .weekOfYear, for: w.start)?.start {
                d[s, default: 0] += w.distance
            }
        }
        return d
    }

    private func goalStreak(_ goal: Double) -> Int {
        guard goal > 0 else { return 0 }
        let cal = Calendar.current
        let weeks = weekDistances()
        var cursor = weekStart
        var streak = 0
        if (weeks[cursor] ?? 0) >= goal { streak += 1 }
        guard var prev = cal.date(byAdding: .weekOfYear, value: -1, to: cursor) else { return streak }
        while (weeks[prev] ?? 0) >= goal {
            streak += 1
            cursor = prev
            guard let p = cal.date(byAdding: .weekOfYear, value: -1, to: cursor) else { break }
            prev = p
        }
        return streak
    }

    private func dayStreak() -> Int {
        let cal = Calendar.current
        let days = Set(store.summaries.map { cal.startOfDay(for: $0.start) })
        var day = cal.startOfDay(for: Date())
        if !days.contains(day) { day = cal.date(byAdding: .day, value: -1, to: day) ?? day }
        var n = 0
        while days.contains(day) {
            n += 1
            day = cal.date(byAdding: .day, value: -1, to: day) ?? day.addingTimeInterval(-86400)
        }
        return n
    }

    private var goalCard: some View {
        let unit = Fmt.unitMeters(miles)
        let goal = settings.s.weeklyGoals[sportId] ?? 0
        let done = weekDistances()[weekStart] ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            Text("Weekly goal").font(.headline)
            Stepper(value: Binding(
                get: { (goal / unit).rounded() },
                set: { settings.s.weeklyGoals[sportId] = $0 * unit }
            ), in: 0...500, step: 1) {
                Text(goal == 0 ? "No goal set" : "\(Int((goal / unit).rounded())) \(Fmt.unit(miles)) per week")
            }
            if goal > 0 {
                ProgressView(value: min(done / goal, 1))
                    .tint(done >= goal ? Theme.pace : Theme.accent)
                Text("\(Fmt.distance(done, miles: miles, decimals: 1)) of \(Int((goal / unit).rounded())) \(Fmt.unit(miles)) this week")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
            HStack(spacing: 24) {
                VStack(alignment: .leading) {
                    Text("\(goalStreak(goal))").font(.title3.weight(.semibold).monospacedDigit())
                    Text("weeks in a row at goal").font(.caption).foregroundStyle(Color.secondary)
                }
                VStack(alignment: .leading) {
                    Text("\(dayStreak())").font(.title3.weight(.semibold).monospacedDigit())
                    Text("days in a row active").font(.caption).foregroundStyle(Color.secondary)
                }
            }
        }
        .card()
    }

    // MARK: Totals chart

    private func value(_ w: WorkoutSummary) -> Double {
        switch metric {
        case .distance: return w.distance / Fmt.unitMeters(miles)
        case .time: return w.movingTime / 3600
        case .ascent: return w.ascent
        case .count: return 1
        }
    }

    private var unitLabel: String {
        switch metric {
        case .distance: return Fmt.unit(miles)
        case .time: return "h"
        case .ascent: return "m"
        case .count: return ""
        }
    }

    private func buckets() -> [Bucket] {
        let cal = Calendar.current
        let comp = period.component
        var sums: [Date: Double] = [:]
        for w in items {
            if let s = cal.dateInterval(of: comp, for: w.start)?.start { sums[s, default: 0] += value(w) }
        }
        guard let current = cal.dateInterval(of: comp, for: Date())?.start else { return [] }
        var n = 12
        if period == .week { n = 16 }
        if period == .year {
            let first = items.map { $0.start }.min() ?? Date()
            let years = cal.dateComponents([.year], from: first, to: Date()).year ?? 0
            n = max(3, years + 1)
        }
        var out: [Bucket] = []
        for i in stride(from: n - 1, through: 0, by: -1) {
            if let d = cal.date(byAdding: comp, value: -i, to: current) {
                out.append(Bucket(id: d, value: sums[d] ?? 0))
            }
        }
        return out
    }

    private var barsCard: some View {
        let data = buckets()
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Totals").font(.headline)
                Spacer()
                Picker("Metric", selection: $metric) {
                    ForEach(Metric.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
            }
            Picker("Period", selection: $period) {
                ForEach(Period.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            Chart(data) { b in
                BarMark(x: .value("Period", b.id, unit: period.component), y: .value(metric.rawValue, b.value))
                    .foregroundStyle(Theme.accent)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: period.component, count: period == .week ? 2 : 1)) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.08))
                    AxisValueLabel(format: period == .year ? Date.FormatStyle().year()
                                   : (period == .month ? Date.FormatStyle().month(.narrow)
                                      : Date.FormatStyle().day().month(.abbreviated)))
                }
            }
            .frame(height: 170)
            if !unitLabel.isEmpty {
                Text("Per \(period.rawValue.dropLast().lowercased()), in \(unitLabel)")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
        }
        .card()
    }

    // MARK: Trend

    private func paceAtHR(_ w: WorkoutSummary) -> Double? {
        let c = settings.s.hrTrendCenter
        var sec = 0.0
        var m = 0.0
        for k in [c - 5, c] {
            if let b = w.hrBuckets[String(k)] {
                sec += b.seconds
                m += b.meters
            }
        }
        guard sec >= 120, m > 100 else { return nil }
        return m / sec
    }

    /// Converts a speed in m/s (or bpm) into the number that gets plotted.
    private func plotValue(_ v: Double) -> Double {
        if trend == .avgHR { return v }
        if sport.speedInsteadOfPace { return Fmt.speedValue(v, miles: miles) }
        return -(Fmt.unitMeters(miles) / max(v, 0.1))
    }

    private func trendPoints() -> [TrendPoint] {
        var raw: [(UUID, Date, Double)] = []
        for w in items.sorted(by: { $0.start < $1.start }) {
            switch trend {
            case .avgPace:
                if w.distance > 500, w.movingTime > 60 { raw.append((w.id, w.start, w.distance / w.movingTime)) }
            case .paceAtHR:
                if let v = paceAtHR(w) { raw.append((w.id, w.start, v)) }
            case .avgHR:
                if let h = w.avgHR { raw.append((w.id, w.start, h)) }
            }
        }
        let n = max(1, settings.s.trendWindow)
        var out: [TrendPoint] = []
        for i in 0..<raw.count {
            let from = max(0, i - n + 1)
            let slice = raw[from...i].map { $0.2 }
            let mean = slice.reduce(0, +) / Double(slice.count)
            out.append(TrendPoint(id: raw[i].0, date: raw[i].1, raw: plotValue(raw[i].2), smooth: plotValue(mean)))
        }
        return out
    }

    private func trendLabel(_ y: Double) -> String {
        if trend != .avgHR && !sport.speedInsteadOfPace { return Fmt.mmss(abs(y)) }
        return String(Int(y.rounded()))
    }

    private var trendCard: some View {
        let pts = trendPoints()
        let ys = pts.flatMap { [$0.raw, $0.smooth] }
        let lo = (ys.min() ?? 0)
        let hi = (ys.max() ?? 1)
        let pad = max((hi - lo) * 0.1, 3)
        let isPace = trend != .avgHR && !sport.speedInsteadOfPace
        let ticks = Ticks.values(lo: lo - pad, hi: hi + pad, pace: isPace)
        let center = settings.s.hrTrendCenter
        return VStack(alignment: .leading, spacing: 10) {
            Text("Fitness trend").font(.headline)
            Picker("Trend", selection: $trend) {
                ForEach(TrendKind.allCases) { k in
                    Text(k == .avgPace ? (sport.speedInsteadOfPace ? "Avg speed" : "Avg pace") : k.rawValue).tag(k)
                }
            }
            .pickerStyle(.segmented)
            if trend == .paceAtHR {
                SettingSlider(title: "Reference heart rate", value: Binding(
                    get: { Double(settings.s.hrTrendCenter) },
                    set: { settings.s.hrTrendCenter = Int($0) }
                ), range: 100...190, step: 5, unit: "bpm", offAtZero: false)
                Text("Uses time spent between \(center - 5) and \(center + 4) bpm. If this line gets faster over months, your fitness is improving.")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
            if pts.count < 2 {
                Text("Not enough workouts with this data yet.")
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: 100)
            } else {
                Chart {
                    ForEach(pts) { p in
                        PointMark(x: .value("Date", p.date), y: .value("Value", p.raw))
                            .foregroundStyle(Theme.pace.opacity(0.35))
                            .symbolSize(25)
                        LineMark(x: .value("Date", p.date), y: .value("Trend", p.smooth))
                            .foregroundStyle(Theme.pace)
                    }
                }
                .chartYScale(domain: (lo - pad)...(hi + pad))
                .chartYAxis {
                    AxisMarks(position: .leading, values: ticks) { v in
                        AxisGridLine().foregroundStyle(Color.white.opacity(0.1))
                        AxisValueLabel {
                            if let d = v.as(Double.self) { Text(trendLabel(d)) }
                        }
                    }
                }
                .frame(height: 170)
            }
            SettingSlider(title: "Trend line averages", value: Binding(
                get: { Double(settings.s.trendWindow) },
                set: { settings.s.trendWindow = Int($0) }
            ), range: 1...10, step: 1, unit: "workouts", offAtZero: false)
        }
        .card()
    }
}

// MARK: - Personal records

struct RecordsView: View {
    let sportId: String
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: SettingsStore

    private var sport: Sport { store.sport(id: sportId) }
    private var items: [WorkoutSummary] { store.summaries.filter { $0.sportId == sportId } }
    private var miles: Bool { settings.s.useMiles }

    var body: some View {
        List {
            Section("Overall") {
                if sport.tracksGPS, let w = items.max(by: { $0.distance < $1.distance }) {
                    recordRow("Longest distance", "\(Fmt.distance(w.distance, miles: miles)) \(Fmt.unit(miles))", w)
                }
                if let w = items.max(by: { $0.movingTime < $1.movingTime }) {
                    recordRow("Longest time", Fmt.duration(w.movingTime), w)
                }
                if sport.tracksElevation, let w = items.max(by: { $0.ascent < $1.ascent }), w.ascent > 0 {
                    recordRow("Most ascent", "\(Int(w.ascent.rounded())) m", w)
                }
            }
            if sport.tracksGPS {
                Section("Fastest efforts") {
                    ForEach(Analysis.effortDistances, id: \.self) { d in
                        let key = Analysis.key(d)
                        let hits = items.compactMap { w in w.bests[key].map { (w, $0) } }
                        if let best = hits.min(by: { $0.1 < $1.1 }) {
                            recordRow(Analysis.label(d, miles: miles), Fmt.duration(best.1), best.0)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Records")
    }

    private func recordRow(_ title: String, _ value: String, _ w: WorkoutSummary) -> some View {
        NavigationLink(value: w.id) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(w.start.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
                Spacer()
                Text(value).font(.headline.monospacedDigit())
            }
        }
        .listRowBackground(Theme.surface)
    }
}
