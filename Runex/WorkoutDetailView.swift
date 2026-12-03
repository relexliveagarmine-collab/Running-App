import SwiftUI
import MapKit

struct RouteSegment: Identifiable {
    let id: Int
    let a: CLLocationCoordinate2D
    let b: CLLocationCoordinate2D
    let color: Color
}

enum ColorMode: String, CaseIterable, Identifiable {
    case speed, hr, plain
    var id: String { rawValue }
}

/// Column-wise copies of the samples, so graphs do not rebuild them on every redraw.
struct Series {
    var ts: [Double] = []
    var dist: [Double] = []
    var speed: [Double?] = []
    var hr: [Double?] = []
    var alt: [Double?] = []
    var cad: [Double?] = []
    var pow: [Double?] = []
    var hasHR = false
    var hasAlt = false
    var hasCad = false
    var hasPow = false

    init() {}

    init(_ samples: [Sample]) {
        ts = samples.map { $0.t }
        dist = samples.map { $0.dist }
        speed = samples.map { Optional($0.speed) }
        hr = samples.map { s in s.hr.map { Double($0) } }
        alt = samples.map { $0.alt }
        cad = samples.map { s in s.cad.map { Double($0) } }
        pow = samples.map { s in s.pow.map { Double($0) } }
        hasHR = samples.contains { $0.hr != nil }
        hasAlt = samples.contains { $0.alt != nil }
        hasCad = samples.contains { $0.cad != nil }
        hasPow = samples.contains { $0.pow != nil }
    }
}

extension MKCoordinateRegion {
    static func fitting(_ coords: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        guard let first = coords.first else { return nil }
        var minLat = first.latitude, maxLat = first.latitude
        var minLon = first.longitude, maxLon = first.longitude
        for c in coords {
            minLat = min(minLat, c.latitude)
            maxLat = max(maxLat, c.latitude)
            minLon = min(minLon, c.longitude)
            maxLon = max(maxLon, c.longitude)
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max((maxLat - minLat) * 1.4, 0.004),
                                    longitudeDelta: max((maxLon - minLon) * 1.4, 0.004))
        return MKCoordinateRegion(center: center, span: span)
    }
}

struct WorkoutDetailView: View {
    let id: UUID
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var samples: [Sample] = []
    @State private var series = Series()
    @State private var selectedX: Double?
    @State private var xByDistance = true
    @State private var colorMode: ColorMode = .speed
    @State private var camera: MapCameraPosition = .automatic
    @State private var segments: [RouteSegment] = []
    @State private var legendLow = ""
    @State private var legendHigh = ""
    @State private var gpxURL: URL?
    @State private var notes = ""
    @State private var loaded = false
    @State private var confirmDelete = false
    @State private var renaming = false
    @State private var titleDraft = ""
    @FocusState private var notesFocused: Bool

    private var summary: WorkoutSummary? {
        store.summaries.first(where: { $0.id == id })
    }

    private var useDistance: Bool {
        xByDistance && (series.dist.last ?? 0) > 0
    }

    private var xValues: [Double] {
        if useDistance {
            let unit = Fmt.unitMeters(settings.s.useMiles)
            return series.dist.map { $0 / unit }
        }
        return series.ts.map { $0 / 60 }
    }

    private var markerCoord: CLLocationCoordinate2D? {
        guard let x = selectedX,
              let i = Analysis.nearestIndex(xValues, x),
              i < samples.count,
              let la = samples[i].lat,
              let lo = samples[i].lon else { return nil }
        return CLLocationCoordinate2D(latitude: la, longitude: lo)
    }

    var body: some View {
        Group {
            if let s = summary {
                content(s)
            } else {
                Text("This workout no longer exists.")
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(summary?.title ?? "Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        titleDraft = summary?.title ?? ""
                        renaming = true
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    if let u = gpxURL {
                        ShareLink(item: u) {
                            Label("Export GPX", systemImage: "square.and.arrow.up")
                        }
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
        .onAppear { load() }
        .onDisappear { saveNotes() }
        .onChange(of: colorMode) { _, _ in rebuildSegments() }
        .onChange(of: xByDistance) { _, _ in selectedX = nil }
        .onChange(of: notesFocused) { _, focused in
            if !focused { saveNotes() }
        }
        .alert("Rename workout", isPresented: $renaming) {
            TextField("Title", text: $titleDraft)
            Button("Save") {
                let t = titleDraft.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { store.update(id) { $0.title = t } }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this workout?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete(id)
                dismiss()
            }
        }
    }

    // MARK: Loading

    private func load() {
        guard !loaded, let s = summary else { return }
        loaded = true
        let data = store.samples(for: id)
        samples = data
        series = Series(data)
        notes = s.notes
        let coords = data.compactMap { p -> CLLocationCoordinate2D? in
            guard let la = p.lat, let lo = p.lon else { return nil }
            return CLLocationCoordinate2D(latitude: la, longitude: lo)
        }
        if let r = MKCoordinateRegion.fitting(coords) { camera = .region(r) }
        rebuildSegments()
        if !coords.isEmpty {
            let text = GPX.export(s, samples: data)
            let name = s.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).gpx")
            if (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil { gpxURL = url }
        }
    }

    private func saveNotes() {
        guard loaded, let s = summary, s.notes != notes else { return }
        store.update(id) { $0.notes = notes }
    }

    private func coord(_ s: Sample) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: s.lat ?? 0, longitude: s.lon ?? 0)
    }

    private func rebuildSegments() {
        let idx = samples.indices.filter { samples[$0].lat != nil && samples[$0].lon != nil }
        guard idx.count > 1, let s = summary else {
            segments = []
            return
        }
        var values: [Double?] = []
        switch colorMode {
        case .speed: values = Smooth.movingAverage(t: series.ts, v: series.speed, window: 10)
        case .hr: values = Smooth.movingAverage(t: series.ts, v: series.hr, window: 8)
        case .plain: values = []
        }
        let step = max(1, idx.count / 250)
        var picks = stride(from: 0, to: idx.count, by: step).map { idx[$0] }
        if picks.last != idx.last { picks.append(idx[idx.count - 1]) }

        var lo = 0.0
        var hi = 1.0
        let present = values.compactMap { $0 }.sorted()
        if present.count > 10 {
            lo = present[Int(Double(present.count - 1) * 0.05)]
            hi = present[Int(Double(present.count - 1) * 0.95)]
        }
        if hi - lo < 0.0001 { hi = lo + 1 }

        var out: [RouteSegment] = []
        for k in 1..<picks.count {
            let i0 = picks[k - 1]
            let i1 = picks[k]
            var color = Theme.accent
            if colorMode != .plain, i1 < values.count, let v = values[i1] {
                color = Theme.heat((v - lo) / (hi - lo))
            }
            out.append(RouteSegment(id: k, a: coord(samples[i0]), b: coord(samples[i1]), color: color))
        }
        segments = out

        let miles = settings.s.useMiles
        let sport = store.sport(id: s.sportId)
        switch colorMode {
        case .speed:
            if sport.speedInsteadOfPace {
                legendLow = Fmt.speed(lo, miles: miles)
                legendHigh = Fmt.speed(hi, miles: miles) + " " + Fmt.speedUnit(miles)
            } else {
                legendLow = Fmt.pace(speed: lo, miles: miles)
                legendHigh = Fmt.pace(speed: hi, miles: miles) + " " + Fmt.paceUnit(miles)
            }
        case .hr:
            legendLow = String(Int(lo.rounded()))
            legendHigh = String(Int(hi.rounded())) + " bpm"
        case .plain:
            legendLow = ""
            legendHigh = ""
        }
    }

    // MARK: Layout

    private func content(_ s: WorkoutSummary) -> some View {
        let sport = store.sport(id: s.sportId)
        let miles = settings.s.useMiles
        return ScrollView {
            VStack(spacing: 14) {
                statsCard(s, sport, miles)
                if !segments.isEmpty { mapCard(sport) }
                graphs(sport, miles)
                if series.hasHR { zonesCard() }
                if sport.tracksGPS { splitsCard(sport, miles) }
                logCard(s)
            }
            .padding()
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func statsCard(_ s: WorkoutSummary, _ sport: Sport, _ miles: Bool) -> some View {
        let speed = s.movingTime > 0 ? s.distance / s.movingTime : 0
        return VStack(alignment: .leading, spacing: 14) {
            Text(Fmt.shortDate(s.start))
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 18) {
                if sport.tracksGPS {
                    StatTile(title: "Distance", value: Fmt.distance(s.distance, miles: miles), unit: Fmt.unit(miles))
                }
                StatTile(title: "Moving time", value: Fmt.duration(s.movingTime))
                if sport.tracksGPS {
                    if sport.speedInsteadOfPace {
                        StatTile(title: "Average speed", value: Fmt.speed(speed, miles: miles), unit: Fmt.speedUnit(miles), color: Theme.pace)
                    } else {
                        StatTile(title: "Average pace", value: Fmt.pace(speed: speed, miles: miles), unit: Fmt.paceUnit(miles), color: Theme.pace)
                    }
                }
                if let h = s.avgHR {
                    StatTile(title: "Average heart rate", value: String(Int(h.rounded())), unit: "bpm", color: Theme.hr)
                }
                if let m = s.maxHR {
                    StatTile(title: "Max heart rate", value: String(m), unit: "bpm", color: Theme.hr)
                }
                if sport.tracksElevation && s.ascent > 0 {
                    StatTile(title: "Ascent", value: String(Int(s.ascent.rounded())), unit: "m", color: Theme.elev)
                    StatTile(title: "Descent", value: String(Int(s.descent.rounded())), unit: "m", color: Theme.elev)
                }
                if s.elapsedTime - s.movingTime > 30 {
                    StatTile(title: "Total time", value: Fmt.duration(s.elapsedTime))
                }
            }
        }
        .card()
    }

    private func mapCard(_ sport: Sport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Route colour", selection: $colorMode) {
                Text(sport.speedInsteadOfPace ? "Speed" : "Pace").tag(ColorMode.speed)
                if series.hasHR { Text("Heart rate").tag(ColorMode.hr) }
                Text("Plain").tag(ColorMode.plain)
            }
            .pickerStyle(.segmented)

            Map(position: $camera) {
                ForEach(segments) { seg in
                    MapPolyline(coordinates: [seg.a, seg.b])
                        .stroke(seg.color, lineWidth: 5)
                }
                if let c = markerCoord {
                    Annotation("", coordinate: c, anchor: .center) {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 14, height: 14)
                            .overlay(Circle().stroke(Theme.accent, lineWidth: 3))
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat))
            .frame(height: 280)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            if colorMode != .plain && !legendLow.isEmpty {
                HStack(spacing: 8) {
                    Text(legendLow)
                    LinearGradient(colors: [Theme.heat(0), Theme.heat(0.5), Theme.heat(1)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(height: 6)
                        .clipShape(Capsule())
                    Text(legendHigh)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Color.secondary)
            }
        }
        .card()
    }

    @ViewBuilder
    private func graphs(_ sport: Sport, _ miles: Bool) -> some View {
        let xs = xValues
        VStack(spacing: 14) {
            if (series.dist.last ?? 0) > 0 {
                Picker("Graph axis", selection: $xByDistance) {
                    Text(Fmt.unit(miles)).tag(true)
                    Text("Time").tag(false)
                }
                .pickerStyle(.segmented)
            }
            if sport.tracksGPS {
                GraphCard(title: sport.speedInsteadOfPace ? "Speed" : "Pace",
                          kind: .pace, color: Theme.pace,
                          mode: sport.speedInsteadOfPace ? .speed : .pace,
                          unit: sport.speedInsteadOfPace ? Fmt.speedUnit(miles) : Fmt.paceUnit(miles),
                          xs: xs, ts: series.ts, raw: series.speed, selected: $selectedX)
            }
            if series.hasHR {
                GraphCard(title: "Heart rate", kind: .hr, color: Theme.hr, mode: .plain, unit: "bpm",
                          xs: xs, ts: series.ts, raw: series.hr, selected: $selectedX)
            }
            if series.hasAlt && sport.tracksElevation {
                GraphCard(title: "Elevation", kind: .elev, color: Theme.elev, mode: .plain, unit: "m",
                          xs: xs, ts: series.ts, raw: series.alt, filled: true, selected: $selectedX)
            }
            if series.hasCad {
                GraphCard(title: "Cadence", kind: .cad, color: Theme.cad, mode: .plain, unit: "rpm",
                          xs: xs, ts: series.ts, raw: series.cad, selected: $selectedX)
            }
            if series.hasPow {
                GraphCard(title: "Power", kind: .pow, color: Theme.pow, mode: .plain, unit: "W",
                          xs: xs, ts: series.ts, raw: series.pow, selected: $selectedX)
            }
        }
    }

    private func zonesCard() -> some View {
        let st = settings.s
        let secs = Analysis.zoneSeconds(samples, settings: st)
        let total = max(secs.reduce(0, +), 1)
        let bounds = st.zoneBounds.map { Int((Double(st.maxHR) * $0).rounded()) }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Time in heart rate zones").font(.headline)
            ForEach(0..<5, id: \.self) { z in
                HStack(spacing: 10) {
                    Text("Z\(z + 1)")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 26, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.line)
                            Capsule()
                                .fill(Theme.zones[z])
                                .frame(width: max(4, geo.size.width * secs[z] / total))
                        }
                    }
                    .frame(height: 10)
                    Text(Fmt.duration(secs[z]))
                        .font(.footnote.monospacedDigit())
                        .frame(width: 56, alignment: .trailing)
                }
            }
            if bounds.count == 4 {
                Text("Zone 2 starts at \(bounds[0]) bpm, zone 3 at \(bounds[1]), zone 4 at \(bounds[2]), zone 5 at \(bounds[3]).")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
        }
        .card()
    }

    @ViewBuilder
    private func splitsCard(_ sport: Sport, _ miles: Bool) -> some View {
        let unit = Fmt.unitMeters(miles)
        let sp = Analysis.splits(samples, unit: unit)
        if !sp.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Splits").font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    GridRow {
                        Text(Fmt.unit(miles))
                        Text("Time")
                        Text(sport.speedInsteadOfPace ? "Speed" : "Pace")
                        Text("HR")
                        Text("Elev")
                    }
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    ForEach(sp) { s in
                        GridRow {
                            Text(s.distance < unit * 0.999 ? String(format: "%.2f", s.distance / unit) : String(s.id))
                            Text(Fmt.duration(s.seconds))
                            Text(sport.speedInsteadOfPace
                                 ? Fmt.speed(s.distance / max(s.seconds, 1), miles: miles)
                                 : Fmt.pace(speed: s.distance / max(s.seconds, 1), miles: miles))
                            Text(s.avgHR.map { String(Int($0.rounded())) } ?? "-")
                            Text(String(format: "%+.0f", s.elevChange))
                        }
                        .font(.subheadline.monospacedDigit())
                    }
                }
            }
            .card()
        }
    }

    private func logCard(_ s: WorkoutSummary) -> some View {
        let gears = store.gear.filter { $0.sportId == s.sportId && (!$0.retired || $0.id == s.gearId) }
        return VStack(alignment: .leading, spacing: 14) {
            Text("Notes").font(.headline)
            TextField("How did it feel?", text: $notes, axis: .vertical)
                .lineLimit(2...6)
                .focused($notesFocused)
                .padding(10)
                .background(Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Perceived effort")
                    Spacer()
                    Text(s.effort == 0 ? "Not set" : "\(s.effort) / 10")
                        .foregroundStyle(Color.secondary)
                }
                Slider(value: Binding(get: { Double(s.effort) },
                                      set: { v in store.update(id) { $0.effort = Int(v) } }),
                       in: 0...10, step: 1)
            }

            if !gears.isEmpty {
                Picker("Gear", selection: Binding(get: { s.gearId },
                                                  set: { g in store.update(id) { $0.gearId = g } })) {
                    Text("None").tag(UUID?.none)
                    ForEach(gears) { g in
                        Text(g.name).tag(Optional(g.id))
                    }
                }
            }
        }
        .card()
    }
}
