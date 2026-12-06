import SwiftUI
import UniformTypeIdentifiers
import CoreBluetooth

struct SettingsView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var store: Store
    @EnvironmentObject var bt: BluetoothService

    @State private var backupURL: URL?
    @State private var importingBackup = false
    @State private var info: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Units") {
                    Toggle("Use miles", isOn: $settings.s.useMiles)
                }

                Section {
                    SettingSlider(title: "Pace and speed", value: $settings.s.smoothPace, range: 0...120)
                    SettingSlider(title: "Heart rate", value: $settings.s.smoothHR, range: 0...60)
                    SettingSlider(title: "Elevation", value: $settings.s.smoothElevation, range: 0...120)
                    SettingSlider(title: "Cadence", value: $settings.s.smoothCadence, range: 0...30)
                    SettingSlider(title: "Power", value: $settings.s.smoothPower, range: 0...30)
                } header: {
                    Text("Graph smoothing")
                } footer: {
                    Text("Averaging window in seconds. Every graph of the same type uses it. Each graph also has its own slider button to override it temporarily.")
                }

                Section("Heart rate zones") {
                    Stepper("Max heart rate: \(settings.s.maxHR) bpm", value: $settings.s.maxHR, in: 120...230)
                    ForEach(0..<4, id: \.self) { i in
                        zoneSlider(i)
                    }
                }

                Section {
                    Toggle("Play sounds", isOn: $settings.s.hrAlertsEnabled)
                    Stepper("Target from \(settings.s.targetLow) bpm",
                            value: $settings.s.targetLow, in: 60...(settings.s.targetHigh - 1))
                    Stepper("Target up to \(settings.s.targetHigh) bpm",
                            value: $settings.s.targetHigh, in: (settings.s.targetLow + 1)...230)
                    soundRow("Too low", $settings.s.soundLow)
                    soundRow("In target", $settings.s.soundZone)
                    soundRow("Too high", $settings.s.soundHigh)
                    SettingSlider(title: "Repeat every", value: $settings.s.alertRepeat, range: 5...120, offAtZero: false)
                    SettingSlider(title: "Volume", value: $settings.s.alertVolume, range: 0.1...1, step: 0.1, unit: "", offAtZero: false)
                } header: {
                    Text("Heart rate sounds")
                } footer: {
                    Text("A sound plays the moment you enter a range, then repeats at the interval above while you stay in it. Choose Silent for any range.")
                }

                Section("Recording") {
                    Toggle("Auto-pause when standing still", isOn: $settings.s.autoPause)
                    if settings.s.autoPause {
                        SettingSlider(title: "Pause below", value: $settings.s.autoPauseKmh, range: 1...8, step: 0.5, unit: "km/h", offAtZero: false)
                    }
                    Toggle("Keep screen on", isOn: $settings.s.keepScreenOn)
                    Toggle("Spoken updates", isOn: $settings.s.voiceCues)
                    if settings.s.voiceCues {
                        SettingSlider(title: "Every", value: $settings.s.cueEvery, range: 0.5...5, step: 0.5,
                                      unit: settings.s.useMiles ? "mi" : "km", offAtZero: false)
                        Toggle("Distance and time", isOn: $settings.s.cueDistance)
                        Toggle("Pace or speed", isOn: $settings.s.cuePace)
                        Toggle("Heart rate", isOn: $settings.s.cueHR)
                    }
                }

                Section {
                    Toggle("Use pounds", isOn: $settings.s.useLb)
                    SettingSlider(title: "Weight step", value: $settings.s.weightStep, range: 0.5...10, step: 0.5,
                                  unit: settings.s.useLb ? "lb" : "kg", offAtZero: false)
                    SettingSlider(title: "Rest timer", value: $settings.s.restSeconds, range: 0...300, step: 5)
                    HStack {
                        Picker("Rest over sound", selection: $settings.s.restSound) {
                            ForEach(AudioCoach.tones) { Text($0.label).tag($0.id) }
                        }
                        Button {
                            AudioCoach.shared.playTone(settings.s.restSound, volume: 0.9)
                        } label: {
                            Image(systemName: "play.circle.fill").font(.title3)
                        }
                        .buttonStyle(.borderless)
                    }
                } header: {
                    Text("Training (gym and calisthenics)")
                } footer: {
                    Text("The rest timer starts after every working set. When the screen is locked, a notification tells you the rest is over. Allow notifications when asked.")
                }

                Section("Sensors and library") {
                    NavigationLink("Bluetooth sensors") { DevicesView() }
                    NavigationLink("Sports") { SportsView() }
                    NavigationLink("Gear") { GearView() }
                }

                Section {
                    Button("Create backup file") { backupURL = store.makeBackup() }
                    if let u = backupURL {
                        ShareLink(item: u) { Label("Share backup", systemImage: "square.and.arrow.up") }
                    }
                    Button("Restore from backup") { importingBackup = true }
                } header: {
                    Text("Data")
                } footer: {
                    Text("Your workouts live only on this iPhone. Make a backup now and then, and do not delete the app: deleting it erases the data. Re-signing it every 7 days keeps it.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Settings")
            .fileImporter(isPresented: $importingBackup, allowedContentTypes: [.json, .data]) { result in
                if case .success(let url) = result {
                    if let n = store.importBackup(url) {
                        info = n == 0 ? "Nothing new in this backup." : "Restored \(n) workout\(n == 1 ? "" : "s")."
                    } else {
                        info = "This file is not a Runex backup."
                    }
                }
            }
            .alert("Backup", isPresented: Binding(get: { info != nil }, set: { _ in info = nil })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(info ?? "")
            }
        }
    }

    private func zoneSlider(_ i: Int) -> some View {
        let lower = i == 0 ? 0.4 : settings.s.zoneBounds[i - 1] + 0.01
        let upper = i == 3 ? 0.99 : settings.s.zoneBounds[i + 1] - 0.01
        let bpm = Int((Double(settings.s.maxHR) * settings.s.zoneBounds[i]).rounded())
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Zone \(i + 2) starts at")
                Spacer()
                Text("\(Int((settings.s.zoneBounds[i] * 100).rounded()))%  \(bpm) bpm")
                    .foregroundStyle(Color.secondary)
                    .monospacedDigit()
            }
            Slider(value: $settings.s.zoneBounds[i], in: lower...upper, step: 0.01)
        }
    }

    private func soundRow(_ title: String, _ selection: Binding<String>) -> some View {
        HStack {
            Picker(title, selection: selection) {
                ForEach(AudioCoach.tones) { Text($0.label).tag($0.id) }
            }
            Button {
                AudioCoach.shared.playTone(selection.wrappedValue, volume: settings.s.alertVolume)
            } label: {
                Image(systemName: "play.circle.fill").font(.title3)
            }
            .buttonStyle(.borderless)
        }
    }
}

// MARK: - Bluetooth sensors

struct DevicesView: View {
    @EnvironmentObject var bt: BluetoothService

    private var nearby: [BluetoothService.Device] {
        bt.devices.filter { $0.connected || $0.lastSeen != nil }
    }

    private var savedOnly: [BluetoothService.Device] {
        bt.devices.filter { !($0.connected || $0.lastSeen != nil) && bt.isSaved($0.id) }
    }

    private var statusText: String? {
        switch bt.state {
        case .poweredOff: return "Bluetooth is off. Turn it on in Control Center."
        case .unauthorized: return "Allow Bluetooth for Runex in the iPhone Settings app."
        case .unsupported: return "This device does not support Bluetooth LE."
        default: return bt.message
        }
    }

    var body: some View {
        List {
            if let t = statusText {
                Section { Text(t).foregroundStyle(Theme.elev) }
            }

            Section {
                liveRow("Heart rate", "heart.fill", Theme.hr, bt.freshHR().map { "\($0) bpm" })
                liveRow("Cadence", "arrow.triangle.2.circlepath", Theme.cad, bt.freshCadence().map { "\($0) rpm" })
                liveRow("Power", "bolt.fill", Theme.pow, bt.freshPower().map { "\($0) W" })
            } header: {
                Text("Live values")
            } footer: {
                Text("Wear the strap with moistened pads so it starts sending. A strap can only talk to one app at a time, so close other fitness apps first.")
            }

            Section("Nearby") {
                if nearby.isEmpty {
                    Text(bt.scanning ? "Searching..." : "Nothing found. Tap Scan.")
                        .foregroundStyle(Color.secondary)
                }
                ForEach(nearby) { d in deviceRow(d) }
            }

            if !savedOnly.isEmpty {
                Section {
                    ForEach(savedOnly) { d in deviceRow(d) }
                } header: {
                    Text("Saved, not found")
                } footer: {
                    Text("Runex keeps trying to reconnect to these. Forget a sensor to stop that.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Bluetooth sensors")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(bt.scanning ? "Stop" : "Scan") {
                    if bt.scanning { bt.stopScan() } else { bt.startScan() }
                }
            }
        }
        .onAppear { bt.startScan() }
        .onDisappear { bt.stopScan() }
    }

    private func liveRow(_ title: String, _ symbol: String, _ color: Color, _ value: String?) -> some View {
        HStack {
            Label(title, systemImage: symbol).foregroundStyle(color)
            Spacer()
            Text(value ?? "no signal").foregroundStyle(Color.secondary)
        }
    }

    private func statusLine(_ d: BluetoothService.Device) -> String {
        switch d.link {
        case .connected: return "Connected"
        case .connecting: return "Connecting..."
        case .idle: return d.alreadyConnected ? "Connected to iPhone or another app" : "Not connected"
        }
    }

    private func deviceRow(_ d: BluetoothService.Device) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(d.name)
                HStack(spacing: 6) {
                    ForEach(Array(d.kinds), id: \.self) { k in
                        Image(systemName: k.symbol).font(.caption)
                    }
                    Text(statusLine(d)).font(.caption)
                }
                .foregroundStyle(d.connected ? Theme.pace : Color.secondary)
            }
            Spacer()
            if d.connected {
                Button("Disconnect") { bt.forget(d.id) }
                    .buttonStyle(.borderless)
            } else {
                if bt.isSaved(d.id) {
                    Button("Forget") { bt.forget(d.id) }
                        .buttonStyle(.borderless)
                        .foregroundStyle(Theme.danger)
                }
                Button(d.link == .connecting ? "Retry" : "Connect") { bt.connect(d.id) }
                    .buttonStyle(.borderless)
            }
        }
    }
}

// MARK: - Sports

struct SportsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        List {
            Section {
                ForEach($store.sports) { $sport in
                    NavigationLink {
                        SportEditor(sport: $sport)
                    } label: {
                        Label(sport.name, systemImage: sport.symbol)
                    }
                }
                .onDelete { offsets in
                    let doomed = offsets.map { store.sports[$0] }.filter { !$0.isBuiltIn }
                    store.sports.removeAll { s in doomed.contains(where: { $0.id == s.id }) }
                }
                Button {
                    store.sports.append(Sport.custom())
                } label: {
                    Label("Add sport", systemImage: "plus")
                }
            } footer: {
                Text("Choose which data each sport records. Past workouts keep the data they were recorded with.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Sports")
    }
}

struct SportEditor: View {
    @Binding var sport: Sport

    private let symbols = [
        "figure.run", "figure.outdoor.cycle", "figure.walk", "figure.hiking", "figure.pool.swim",
        "figure.rower", "figure.skiing.downhill", "figure.strengthtraining.traditional", "figure.yoga",
        "figure.mixed.cardio", "figure.indoor.cycle", "figure.climbing", "figure.skating",
        "figure.elliptical", "figure.stair.stepper", "figure.roll"
    ]

    var body: some View {
        Form {
            Section("Name") {
                TextField("Sport name", text: $sport.name)
            }
            Section("Icon") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                    ForEach(symbols, id: \.self) { s in
                        Button {
                            sport.symbol = s
                        } label: {
                            Image(systemName: s)
                                .font(.title2)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(sport.symbol == s ? Theme.accent : Theme.line)
                                .foregroundStyle(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            Section("Data to record") {
                Toggle("GPS route and distance", isOn: $sport.tracksGPS)
                if sport.tracksGPS {
                    Toggle("Elevation", isOn: $sport.tracksElevation)
                    Toggle("Show speed instead of pace", isOn: $sport.speedInsteadOfPace)
                }
                Toggle("Heart rate", isOn: $sport.tracksHR)
                Toggle("Cadence", isOn: $sport.tracksCadence)
                Toggle("Power", isOn: $sport.tracksPower)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(sport.name)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: sport.tracksGPS) { _, on in
            if !on { sport.tracksElevation = false }
        }
    }
}

// MARK: - Gear

struct GearView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: SettingsStore

    var body: some View {
        List {
            Section {
                ForEach($store.gear) { $g in
                    NavigationLink {
                        GearEditor(gear: $g)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g.name + (g.retired ? " (retired)" : ""))
                            Text("\(Fmt.distance(store.gearMeters(g), miles: settings.s.useMiles, decimals: 0)) \(Fmt.unit(settings.s.useMiles))  \(store.sport(id: g.sportId).name)")
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
                .onDelete { store.gear.remove(atOffsets: $0) }
                ForEach(store.sports.filter { $0.tracksGPS }) { sp in
                    Button {
                        store.gear.append(Gear.new(sportId: sp.id))
                    } label: {
                        Label("Add gear for \(sp.name.lowercased())", systemImage: "plus")
                    }
                }
            } footer: {
                Text("Shoes, bikes and so on. The default gear for a sport is attached to every new workout, and its mileage is added up automatically.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Gear")
    }
}

struct GearEditor: View {
    @Binding var gear: Gear
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: SettingsStore

    var body: some View {
        Form {
            TextField("Name", text: $gear.name)
            Toggle("Default for new workouts", isOn: Binding(
                get: { gear.isDefault },
                set: { on in
                    if on {
                        for i in store.gear.indices where store.gear[i].sportId == gear.sportId && store.gear[i].id != gear.id {
                            store.gear[i].isDefault = false
                        }
                    }
                    gear.isDefault = on
                }
            ))
            Toggle("Retired", isOn: $gear.retired)
            SettingSlider(title: "Distance before Runex", value: Binding(
                get: { gear.startMeters / Fmt.unitMeters(settings.s.useMiles) },
                set: { gear.startMeters = $0 * Fmt.unitMeters(settings.s.useMiles) }
            ), range: 0...2000, step: 10, unit: Fmt.unit(settings.s.useMiles), offAtZero: false)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(gear.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
