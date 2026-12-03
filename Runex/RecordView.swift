import SwiftUI
import MapKit

struct RecordView: View {
    @EnvironmentObject var recorder: Recorder
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var bt: BluetoothService
    @EnvironmentObject var loc: LocationService

    @AppStorage("runex.lastSport") private var sportId = "run"
    @State private var saved: WorkoutSummary?
    @State private var confirmFinish = false

    private var selectedSport: Sport { store.sport(id: sportId) }

    var body: some View {
        NavigationStack {
            Group {
                if recorder.isActive {
                    ActiveWorkoutView(confirmFinish: $confirmFinish)
                } else {
                    idleView
                }
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(recorder.isActive ? "" : "Runex")
            .navigationBarTitleDisplayMode(.inline)
        }
        .confirmationDialog("Finish workout?", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("Save workout") { saved = recorder.finish(save: true) }
            Button("Discard", role: .destructive) { recorder.finish(save: false) }
            Button("Keep going", role: .cancel) {}
        }
        .sheet(item: $saved) { s in
            NavigationStack {
                WorkoutDetailView(id: s.id)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { saved = nil }
                        }
                    }
            }
        }
        .alert("Unfinished workout found", isPresented: Binding(
            get: { recorder.recoverable != nil },
            set: { _ in }
        )) {
            Button("Save it") { saved = recorder.recoverDraft() }
            Button("Discard", role: .destructive) { recorder.discardDraft() }
        } message: {
            Text("Runex closed while a workout was being recorded. Do you want to keep what was recorded?")
        }
        .onAppear { loc.requestAccess() }
    }

    // MARK: Idle

    private var idleView: some View {
        ScrollView {
            VStack(spacing: 18) {
                sportPicker
                sensorStatus
                if selectedSport.tracksGPS { previewMap }
                Button {
                    recorder.start(sport: selectedSport)
                } label: {
                    Text("Start \(selectedSport.name.lowercased())")
                }
                .buttonStyle(SolidButton())
                .padding(.top, 6)
            }
            .padding()
        }
    }

    private var sportPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(store.sports) { sp in
                    Button {
                        sportId = sp.id
                    } label: {
                        Label(sp.name, systemImage: sp.symbol)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(sp.id == sportId ? Theme.accent : Theme.surface)
                            .foregroundStyle(Color.white)
                            .clipShape(Capsule())
                    }
                }
            }
        }
    }

    private var sensorStatus: some View {
        VStack(alignment: .leading, spacing: 10) {
            if selectedSport.tracksGPS {
                statusRow(symbol: "location.fill",
                          text: loc.isAuthorized ? "GPS ready" : "Allow location access in iPhone Settings",
                          ok: loc.isAuthorized)
            }
            if selectedSport.tracksHR {
                if let h = bt.freshHR() {
                    statusRow(symbol: "heart.fill", text: "\(bt.hrDeviceName ?? "Heart rate strap")  \(h) bpm", ok: true)
                } else {
                    statusRow(symbol: "heart", text: "No heart rate strap. Connect one in Settings", ok: false)
                }
            }
        }
        .card()
    }

    private func statusRow(symbol: String, text: String, ok: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(ok ? Theme.pace : Color.secondary)
                .frame(width: 22)
            Text(text).font(.subheadline)
            Spacer()
        }
    }

    private var previewMap: some View {
        Map {
            UserAnnotation()
        }
        .mapStyle(.standard(elevation: .flat))
        .frame(height: 220)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Active workout

struct ActiveWorkoutView: View {
    @EnvironmentObject var recorder: Recorder
    @EnvironmentObject var settings: SettingsStore
    @Binding var confirmFinish: Bool

    private var miles: Bool { settings.s.useMiles }
    private var sport: Sport { recorder.sport }

    private var hrColor: Color {
        switch recorder.hrRange {
        case .some(.low): return Theme.pace
        case .some(.zone): return Color(red: 0.25, green: 0.82, blue: 0.50)
        case .some(.high): return Theme.hr
        case .none: return Color.white
        }
    }

    private var hrHint: String {
        guard settings.s.hrAlertsEnabled else { return "bpm" }
        switch recorder.hrRange {
        case .some(.low): return "bpm, below target"
        case .some(.zone): return "bpm, in target"
        case .some(.high): return "bpm, above target"
        case .none: return "bpm"
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                Text(Fmt.duration(recorder.elapsed))
                    .font(.system(size: 76, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)

                Divider().overlay(Theme.line)
                stats
                if sport.tracksGPS {
                    LiveMap(recorder: recorder)
                        .frame(height: 230)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                controls
            }
            .padding()
        }
    }

    private var header: some View {
        HStack {
            Label(sport.name, systemImage: sport.symbol)
                .font(.headline)
            Spacer()
            switch recorder.state {
            case .paused:
                Text("Paused").foregroundStyle(Theme.elev)
            case .autoPaused:
                Text("Auto-paused").foregroundStyle(Theme.elev)
            default:
                EmptyView()
            }
        }
    }

    private var stats: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 20) {
            if sport.tracksGPS {
                StatTile(title: "Distance", value: Fmt.distance(recorder.distance, miles: miles), unit: Fmt.unit(miles))
                if sport.speedInsteadOfPace {
                    StatTile(title: "Speed", value: Fmt.speed(recorder.speed, miles: miles), unit: Fmt.speedUnit(miles), color: Theme.pace)
                } else {
                    StatTile(title: "Pace", value: Fmt.pace(speed: recorder.speed, miles: miles), unit: Fmt.paceUnit(miles), color: Theme.pace)
                }
            }
            if sport.tracksHR {
                StatTile(title: "Heart rate", value: recorder.hr.map { String($0) } ?? "--", unit: hrHint, color: hrColor)
            }
            if sport.tracksElevation && sport.tracksGPS {
                StatTile(title: "Ascent", value: String(Int(recorder.ascent.rounded())), unit: "m", color: Theme.elev)
            }
            if sport.tracksCadence {
                StatTile(title: "Cadence", value: recorder.cadence.map { String($0) } ?? "--", unit: "rpm", color: Theme.cad)
            }
            if sport.tracksPower {
                StatTile(title: "Power", value: recorder.power.map { String($0) } ?? "--", unit: "W", color: Theme.pow)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 14) {
            Button {
                if recorder.state == .paused { recorder.resume() } else { recorder.pause() }
            } label: {
                Label(recorder.state == .paused ? "Resume" : "Pause",
                      systemImage: recorder.state == .paused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(SolidButton())

            Button {
                confirmFinish = true
            } label: {
                Label("Finish", systemImage: "stop.fill")
            }
            .buttonStyle(SolidButton(color: Theme.danger))
        }
    }
}

struct LiveMap: View {
    @ObservedObject var recorder: Recorder
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)

    var body: some View {
        Map(position: $camera) {
            UserAnnotation()
            if recorder.coords.count > 1 {
                MapPolyline(coordinates: recorder.coords)
                    .stroke(Theme.accent, lineWidth: 5)
            }
        }
        .mapStyle(.standard(elevation: .flat))
        .mapControls {
            MapUserLocationButton()
        }
    }
}
