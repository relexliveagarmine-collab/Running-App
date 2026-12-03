import SwiftUI
import Charts
import MapKit

struct CompareView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var sportId = "run"
    @State private var aID: UUID?
    @State private var bID: UUID?
    @State private var a: [Sample] = []
    @State private var b: [Sample] = []

    private let colorA = Theme.accent
    private let colorB = Theme.elev

    private var miles: Bool { settings.s.useMiles }
    private var sport: Sport { store.sport(id: sportId) }
    private var candidates: [WorkoutSummary] { store.summaries.filter { $0.sportId == sportId } }
    private func summary(_ id: UUID?) -> WorkoutSummary? { store.summaries.first(where: { $0.id == id }) }

    /// Workouts that start close to A and have a similar length are listed first.
    private func sameRoute(_ x: WorkoutSummary, as ref: WorkoutSummary) -> Bool {
        guard let la = ref.startLat, let lo = ref.startLon, let xl = x.startLat, let xo = x.startLon else { return false }
        let d = CLLocation(latitude: la, longitude: lo).distance(from: CLLocation(latitude: xl, longitude: xo))
        return d < 300 && abs(x.distance - ref.distance) < max(ref.distance * 0.15, 300)
    }

    private var bOptions: [WorkoutSummary] {
        guard let ref = summary(aID) else { return candidates }
        return candidates.filter { $0.id != ref.id }.sorted { l, r in
            let ls = sameRoute(l, as: ref), rs = sameRoute(r, as: ref)
            if ls != rs { return ls }
            return l.start > r.start
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    pickers
                    if let sa = summary(aID), let sb = summary(bID), !a.isEmpty, !b.isEmpty {
                        statsTable(sa, sb)
                        if sport.tracksGPS { routeMap }
                        if sport.tracksGPS { overlayChart(pace: true) }
                        if a.contains(where: { $0.hr != nil }) || b.contains(where: { $0.hr != nil }) {
                            overlayChart(pace: false)
                        }
                    } else {
                        Text("Choose two workouts. Workouts that start in the same place and have a similar length are listed first.")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                            .card()
                    }
                }
                .padding()
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Compare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onChange(of: sportId) { _, _ in aID = nil; bID = nil; a = []; b = [] }
            .onChange(of: aID) { _, new in
                a = new.map { store.samples(for: $0) } ?? []
                if bID == new { bID = nil; b = [] }
            }
            .onChange(of: bID) { _, new in b = new.map { store.samples(for: $0) } ?? [] }
        }
    }

    private func label(_ w: WorkoutSummary) -> String {
        let d = w.start.formatted(date: .abbreviated, time: .omitted)
        return "\(d), \(Fmt.distance(w.distance, miles: miles, decimals: 1)) \(Fmt.unit(miles))"
    }

    private var pickers: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Sport", selection: $sportId) {
                ForEach(store.sports) { Text($0.name).tag($0.id) }
            }
            .pickerStyle(.menu)
            HStack {
                Circle().fill(colorA).frame(width: 10, height: 10)
                Picker("First", selection: $aID) {
                    Text("Choose").tag(UUID?.none)
                    ForEach(candidates) { Text(label($0)).tag(Optional($0.id)) }
                }
            }
            HStack {
                Circle().fill(colorB).frame(width: 10, height: 10)
                Picker("Second", selection: $bID) {
                    Text("Choose").tag(UUID?.none)
                    ForEach(bOptions) { w in
                        let same = summary(aID).map { sameRoute(w, as: $0) } ?? false
                        Text(same ? label(w) + " (same route)" : label(w)).tag(Optional(w.id))
                    }
                }
            }
        }
        .card()
    }

    // MARK: Stats

    private func avgSpeed(_ w: WorkoutSummary) -> Double {
        w.movingTime > 0 ? w.distance / w.movingTime : 0
    }

    private func speedText(_ w: WorkoutSummary) -> String {
        sport.speedInsteadOfPace
            ? Fmt.speed(avgSpeed(w), miles: miles) + " " + Fmt.speedUnit(miles)
            : Fmt.pace(speed: avgSpeed(w), miles: miles) + " " + Fmt.paceUnit(miles)
    }

    private func statsTable(_ x: WorkoutSummary, _ y: WorkoutSummary) -> some View {
        let dt = y.movingTime - x.movingTime
        return VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow {
                    Text("")
                    Circle().fill(colorA).frame(width: 10, height: 10)
                    Circle().fill(colorB).frame(width: 10, height: 10)
                }
                row("Distance", "\(Fmt.distance(x.distance, miles: miles)) \(Fmt.unit(miles))",
                    "\(Fmt.distance(y.distance, miles: miles)) \(Fmt.unit(miles))")
                row("Time", Fmt.duration(x.movingTime), Fmt.duration(y.movingTime))
                row(sport.speedInsteadOfPace ? "Speed" : "Pace", speedText(x), speedText(y))
                row("Avg heart rate", x.avgHR.map { "\(Int($0.rounded())) bpm" } ?? "-",
                    y.avgHR.map { "\(Int($0.rounded())) bpm" } ?? "-")
                row("Ascent", "\(Int(x.ascent.rounded())) m", "\(Int(y.ascent.rounded())) m")
            }
            .font(.subheadline.monospacedDigit())
            if x.distance > 0, y.distance > 0 {
                let sign = dt < 0 ? "faster" : "slower"
                Text("The second workout took \(Fmt.duration(abs(dt))) \(dt == 0 ? "the same" : sign) in total.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
        }
        .card()
    }

    private func row(_ title: String, _ l: String, _ r: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(Color.secondary)
            Text(l)
            Text(r)
        }
    }

    // MARK: Charts and map

    private var routeMap: some View {
        let ca = coords(a)
        let cb = coords(b)
        let region = MKCoordinateRegion.fitting(ca + cb)
        return Map(initialPosition: region.map { MapCameraPosition.region($0) } ?? .automatic) {
            if ca.count > 1 { MapPolyline(coordinates: ca).stroke(colorA, lineWidth: 5) }
            if cb.count > 1 { MapPolyline(coordinates: cb).stroke(colorB, lineWidth: 5) }
        }
        .mapStyle(.standard(elevation: .flat))
        .frame(height: 240)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func coords(_ s: [Sample]) -> [CLLocationCoordinate2D] {
        let step = max(1, s.count / 400)
        return stride(from: 0, to: s.count, by: step).compactMap { i -> CLLocationCoordinate2D? in
            guard let la = s[i].lat, let lo = s[i].lon else { return nil }
            return CLLocationCoordinate2D(latitude: la, longitude: lo)
        }
    }

    private func line(_ s: [Sample], pace: Bool) -> [GraphPoint] {
        let ts = s.map { $0.t }
        let raw: [Double?] = pace ? s.map { Optional($0.speed) } : s.map { p in p.hr.map { Double($0) } }
        let window = pace ? settings.s.smoothPace : settings.s.smoothHR
        let sm = Smooth.movingAverage(t: ts, v: raw, window: window)
        let unit = Fmt.unitMeters(miles)
        var out: [GraphPoint] = []
        for i in 0..<min(sm.count, s.count) {
            guard let v = sm[i] else { continue }
            var y = v
            if pace {
                if sport.speedInsteadOfPace {
                    y = Fmt.speedValue(v, miles: miles)
                } else {
                    guard v > 0.5 else { continue }
                    y = -min(max(unit / v, 120), 1500)
                }
            }
            out.append(GraphPoint(id: i, x: s[i].dist / unit, y: y))
        }
        let step = max(1, out.count / 400)
        return stride(from: 0, to: out.count, by: step).map { out[$0] }
    }

    private func overlayChart(pace: Bool) -> some View {
        let la = line(a, pace: pace)
        let lb = line(b, pace: pace)
        let ys = (la + lb).map { $0.y }
        let lo = (ys.min() ?? 0)
        let hi = (ys.max() ?? 1)
        let pad = max((hi - lo) * 0.08, 3)
        let isPace = pace && !sport.speedInsteadOfPace
        let ticks = Ticks.values(lo: lo - pad, hi: hi + pad, pace: isPace)
        let title = pace ? (sport.speedInsteadOfPace ? "Speed" : "Pace") : "Heart rate"
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(title) by distance").font(.headline)
            Chart {
                ForEach(la) { p in
                    LineMark(x: .value("d", p.x), y: .value("v", p.y), series: .value("w", "A"))
                        .foregroundStyle(colorA)
                }
                ForEach(lb) { p in
                    LineMark(x: .value("d", p.x), y: .value("v", p.y), series: .value("w", "B"))
                        .foregroundStyle(colorB)
                }
            }
            .chartYScale(domain: (lo - pad)...(hi + pad))
            .chartYAxis {
                AxisMarks(position: .leading, values: ticks) { v in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.1))
                    AxisValueLabel {
                        if let d = v.as(Double.self) {
                            Text(isPace ? Fmt.mmss(abs(d)) : String(Int(d.rounded())))
                        }
                    }
                }
            }
            .frame(height: 170)
            Text("Smoothing follows your defaults in Settings.")
                .font(.caption)
                .foregroundStyle(Color.secondary)
        }
        .card()
    }
}
