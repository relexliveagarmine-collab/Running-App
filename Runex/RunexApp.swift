import SwiftUI

@main
struct RunexApp: App {
    @StateObject private var settings: SettingsStore
    @StateObject private var store: Store
    @StateObject private var location: LocationService
    @StateObject private var bluetooth: BluetoothService
    @StateObject private var recorder: Recorder
    @StateObject private var train: TrainStore
    @StateObject private var gym: GymEngine

    init() {
        let s = SettingsStore()
        let st = Store()
        let l = LocationService()
        let b = BluetoothService()
        _settings = StateObject(wrappedValue: s)
        _store = StateObject(wrappedValue: st)
        _location = StateObject(wrappedValue: l)
        _bluetooth = StateObject(wrappedValue: b)
        _recorder = StateObject(wrappedValue: Recorder(settings: s, location: l, bt: b, store: st))
        let t = TrainStore(store: st)
        _train = StateObject(wrappedValue: t)
        _gym = StateObject(wrappedValue: GymEngine(train: t, bt: b, settings: s))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(store)
                .environmentObject(location)
                .environmentObject(bluetooth)
                .environmentObject(recorder)
                .environmentObject(train)
                .environmentObject(gym)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            RecordView()
                .tabItem { Label("Record", systemImage: "record.circle") }
            TrainTab()
                .tabItem { Label("Train", systemImage: "dumbbell.fill") }
            HistoryView()
                .tabItem { Label("History", systemImage: "list.bullet") }
            ProgressTab()
                .tabItem { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}
