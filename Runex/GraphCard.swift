import SwiftUI
import Charts

enum SmoothKind {
    case pace, hr, elev, cad, pow

    func window(_ s: AppSettings) -> Double {
        switch self {
        case .pace: return s.smoothPace
        case .hr: return s.smoothHR
        case .elev: return s.smoothElevation
        case .cad: return s.smoothCadence
        case .pow: return s.smoothPower
        }
    }

    var maxWindow: Double {
        switch self {
        case .pace, .elev: return 120
        case .hr: return 60
        case .cad, .pow: return 30
        }
    }
}

enum GraphValue {
    case pace, speed, plain
}

struct GraphPoint: Identifiable {
    let id: Int
    let x: Double
    let y: Double
}

/// One graph. The smoothing window comes from the default for its type in Settings,
/// and can be overridden for just this graph with the slider button.
struct GraphCard: View {
    @EnvironmentObject var settings: SettingsStore

    let title: String
    let kind: SmoothKind
    let color: Color
    let mode: GraphValue
    let unit: String
    let xs: [Double]
    let ts: [Double]
    let raw: [Double?]
    var filled = false
    @Binding var selected: Double?

    @State private var custom: Double?
    @State private var showSlider = false

    private var miles: Bool { settings.s.useMiles }
    private var window: Double { custom ?? kind.window(settings.s) }

    private func plot(_ v: Double) -> Double? {
        switch mode {
        case .pace:
            guard v > 0.5 else { return nil }
            return -min(max(Fmt.unitMeters(miles) / v, 120), 1500)
        case .speed:
            return Fmt.speedValue(v, miles: miles)
        case .plain:
            return v
        }
    }

    private func text(_ y: Double) -> String {
        switch mode {
        case .pace: return Fmt.mmss(abs(y))
        default: return y.rounded() == y ? String(Int(y)) : String(format: "%.1f", y)
        }
    }

    private func buildPoints() -> [GraphPoint] {
        let smooth = Smooth.movingAverage(t: ts, v: raw, window: window)
        var all: [GraphPoint] = []
        let n = min(smooth.count, xs.count)
        for i in 0..<n {
            if let v = smooth[i], let y = plot(v) {
                all.append(GraphPoint(id: i, x: xs[i], y: y))
            }
        }
        let step = max(1, all.count / 500)
        return stride(from: 0, to: all.count, by: step).map { all[$0] }
    }

    private func nearest(_ pts: [GraphPoint], _ x: Double) -> GraphPoint? {
        pts.min(by: { abs($0.x - x) < abs($1.x - x) })
    }

    var body: some View {
        let pts = buildPoints()
        let ys = pts.map { $0.y }
        let lo = ys.min() ?? 0
        let hi = ys.max() ?? 1
        let pad = max((hi - lo) * 0.08, mode == .pace ? 5 : 0.5)
        let domainLo = lo - pad
        let domainHi = hi + pad
        let ticks = Ticks.values(lo: domainLo, hi: domainHi, pace: mode == .pace)

        VStack(alignment: .leading, spacing: 8) {
            header(pts)
            if showSlider { sliderRow }
            if pts.count < 2 {
                Text("Not enough data")
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                chart(pts, domainLo, domainHi, ticks)
            }
        }
        .card()
    }

    private func header(_ pts: [GraphPoint]) -> some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            Text(readout(pts))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(color)
            Button {
                withAnimation { showSlider.toggle() }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(custom == nil ? Color.gray : Theme.accent)
            }
            .buttonStyle(.borderless)
        }
    }

    private func readout(_ pts: [GraphPoint]) -> String {
        guard !pts.isEmpty else { return "" }
        if let sx = selected, let n = nearest(pts, sx) {
            return "\(text(n.y)) \(unit)"
        }
        let mean = pts.reduce(0) { $0 + $1.y } / Double(pts.count)
        return "avg \(text(mean)) \(unit)"
    }

    private var sliderRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                let current = Int(window)
                Text(current == 0 ? "Smoothing off" : "Smoothing \(current) s")
                    .font(.footnote)
                Spacer()
                Button("Use default") { custom = nil }
                    .font(.footnote)
                    .disabled(custom == nil)
                    .buttonStyle(.borderless)
            }
            Slider(value: Binding(get: { window }, set: { custom = $0 }), in: 0...kind.maxWindow, step: 1)
        }
    }

    private func chart(_ pts: [GraphPoint], _ lo: Double, _ hi: Double, _ ticks: [Double]) -> some View {
        Chart {
            ForEach(pts) { p in
                if filled {
                    AreaMark(x: .value("x", p.x), yStart: .value("base", lo), yEnd: .value("y", p.y))
                        .foregroundStyle(color.opacity(0.22))
                }
                LineMark(x: .value("x", p.x), y: .value("y", p.y))
                    .foregroundStyle(color)
            }
            if let sx = selected, let n = nearest(pts, sx) {
                RuleMark(x: .value("sel", n.x))
                    .foregroundStyle(Color.white.opacity(0.35))
                PointMark(x: .value("sel", n.x), y: .value("y", n.y))
                    .foregroundStyle(Color.white)
                    .symbolSize(60)
            }
        }
        .chartXSelection(value: $selected)
        .chartYScale(domain: lo...hi)
        .chartYAxis {
            AxisMarks(position: .leading, values: ticks) { v in
                AxisGridLine().foregroundStyle(Color.white.opacity(0.1))
                AxisValueLabel {
                    if let d = v.as(Double.self) { Text(text(d)) }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine().foregroundStyle(Color.white.opacity(0.08))
                AxisValueLabel()
            }
        }
        .frame(height: 150)
    }
}
