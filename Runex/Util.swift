import Foundation

// MARK: - Formatting

enum Fmt {
    static let mile = 1609.344

    static func unitMeters(_ miles: Bool) -> Double { miles ? mile : 1000 }
    static func unit(_ miles: Bool) -> String { miles ? "mi" : "km" }
    static func paceUnit(_ miles: Bool) -> String { miles ? "/mi" : "/km" }
    static func speedUnit(_ miles: Bool) -> String { miles ? "mph" : "km/h" }

    static func duration(_ seconds: Double) -> String {
        let t = max(0, Int(seconds.rounded()))
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    static func distance(_ meters: Double, miles: Bool, decimals: Int = 2) -> String {
        String(format: "%.\(decimals)f", meters / unitMeters(miles))
    }

    static func mmss(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0, seconds < 7200 else { return "--:--" }
        let t = Int(seconds.rounded())
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    static func pace(speed: Double, miles: Bool) -> String {
        guard speed > 0.3 else { return "--:--" }
        return mmss(unitMeters(miles) / speed)
    }

    static func speedValue(_ v: Double, miles: Bool) -> Double {
        v * 3.6 / (miles ? 1.609344 : 1)
    }

    static func speed(_ v: Double, miles: Bool) -> String {
        String(format: "%.1f", speedValue(v, miles: miles))
    }

    static func shortDate(_ d: Date) -> String {
        d.formatted(date: .abbreviated, time: .shortened)
    }

    static func daypart(_ d: Date) -> String {
        let h = Calendar.current.component(.hour, from: d)
        switch h {
        case 5..<12: return "Morning"
        case 12..<17: return "Afternoon"
        case 17..<21: return "Evening"
        default: return "Night"
        }
    }

    static func autoTitle(_ sport: Sport, _ start: Date) -> String {
        "\(daypart(start)) \(sport.name.lowercased())"
    }
}

// MARK: - Smoothing

enum Smooth {
    /// Centered moving average over a time window (seconds). Nil values are skipped.
    static func movingAverage(t: [Double], v: [Double?], window: Double) -> [Double?] {
        let n = min(t.count, v.count)
        guard n > 0 else { return [] }
        if window < 1 { return Array(v.prefix(n)) }
        var prefix = [Double](repeating: 0, count: n + 1)
        var count = [Int](repeating: 0, count: n + 1)
        for i in 0..<n {
            prefix[i + 1] = prefix[i] + (v[i] ?? 0)
            count[i + 1] = count[i] + (v[i] == nil ? 0 : 1)
        }
        var out = [Double?](repeating: nil, count: n)
        let half = window / 2
        var lo = 0
        var hi = 0
        for i in 0..<n {
            while t[lo] < t[i] - half { lo += 1 }
            while hi + 1 < n && t[hi + 1] <= t[i] + half { hi += 1 }
            let c = count[hi + 1] - count[lo]
            if v[i] != nil && c > 0 {
                out[i] = (prefix[hi + 1] - prefix[lo]) / Double(c)
            }
        }
        return out
    }
}

enum Ticks {
    static func values(lo: Double, hi: Double, pace: Bool) -> [Double] {
        let range = max(hi - lo, 0.000001)
        let candidates: [Double] = pace
            ? [5, 10, 15, 30, 60, 120, 300, 600]
            : [0.1, 0.2, 0.5, 1, 2, 5, 10, 20, 50, 100, 200, 500, 1000]
        let step = candidates.first(where: { range / $0 <= 5 }) ?? candidates[candidates.count - 1]
        var out: [Double] = []
        var v = (lo / step).rounded(.up) * step
        while v <= hi + 0.000001 {
            out.append(v)
            v += step
        }
        return out
    }
}

// MARK: - Elevation

struct ElevationTracker {
    var ref: Double?
    var up = 0.0
    var down = 0.0

    mutating func add(_ alt: Double) {
        guard let r = ref else { ref = alt; return }
        let d = alt - r
        if abs(d) >= 3 {
            if d > 0 { up += d } else { down -= d }
            ref = alt
        }
    }
}

// MARK: - Analysis

struct Split: Identifiable {
    let id: Int
    let distance: Double
    let seconds: Double
    let avgHR: Double?
    let elevChange: Double
}

enum Analysis {
    static let effortDistances: [Double] = [1000, 1609.344, 5000, 10000, 20000, 21097.5, 40000, 42195, 100000]

    static func key(_ d: Double) -> String { String(Int(d)) }

    static func label(_ d: Double, miles: Bool) -> String {
        switch Int(d) {
        case 1000: return "1 km"
        case 1609: return "1 mile"
        case 5000: return "5 km"
        case 10000: return "10 km"
        case 20000: return "20 km"
        case 21097: return "Half marathon"
        case 40000: return "40 km"
        case 42195: return "Marathon"
        case 100000: return "100 km"
        default: return Fmt.distance(d, miles: miles, decimals: 1) + " " + Fmt.unit(miles)
        }
    }

    static func elevation(_ samples: [Sample]) -> (up: Double, down: Double) {
        var tracker = ElevationTracker()
        for s in samples {
            if let a = s.alt { tracker.add(a) }
        }
        return (tracker.up, tracker.down)
    }

    static func bestEfforts(_ s: [Sample]) -> [String: Double] {
        var out: [String: Double] = [:]
        guard s.count > 1, let total = s.last?.dist else { return out }
        for target in effortDistances where total >= target {
            var best = Double.greatestFiniteMagnitude
            var i = 0
            for j in 0..<s.count {
                while i + 1 <= j && s[j].dist - s[i + 1].dist >= target { i += 1 }
                if s[j].dist - s[i].dist >= target {
                    best = min(best, s[j].t - s[i].t)
                }
            }
            if best < Double.greatestFiniteMagnitude && best > 0 {
                out[key(target)] = best
            }
        }
        return out
    }

    static func hrBuckets(_ s: [Sample]) -> [String: HRBucket] {
        var out: [String: HRBucket] = [:]
        guard s.count > 1 else { return out }
        for i in 1..<s.count {
            guard let hr = s[i].hr else { continue }
            let dt = s[i].t - s[i - 1].t
            let dm = s[i].dist - s[i - 1].dist
            guard dt > 0, dt <= 5, dm / dt > 0.5 else { continue }
            let k = String(hr / 5 * 5)
            var b = out[k] ?? HRBucket(seconds: 0, meters: 0)
            b.seconds += dt
            b.meters += dm
            out[k] = b
        }
        return out
    }

    static func makeSummary(sport: Sport, start: Date, elapsed: Double, samples: [Sample], title: String) -> WorkoutSummary {
        let hrs = samples.compactMap { $0.hr }
        let e = elevation(samples)
        let firstFix = samples.first(where: { $0.lat != nil })
        let moving = samples.last?.t ?? 0
        return WorkoutSummary(
            id: UUID(),
            sportId: sport.id,
            sportName: sport.name,
            start: start,
            title: title,
            notes: "",
            effort: 0,
            gearId: nil,
            distance: samples.last?.dist ?? 0,
            movingTime: moving,
            elapsedTime: max(elapsed, moving),
            avgHR: hrs.isEmpty ? nil : Double(hrs.reduce(0, +)) / Double(hrs.count),
            maxHR: hrs.max(),
            ascent: e.up,
            descent: e.down,
            startLat: firstFix?.lat,
            startLon: firstFix?.lon,
            bests: sport.tracksGPS ? bestEfforts(samples) : [:],
            hrBuckets: hrBuckets(samples)
        )
    }

    static func splits(_ s: [Sample], unit: Double) -> [Split] {
        guard s.count > 1, let total = s.last?.dist, total >= 50, unit > 0 else { return [] }
        var out: [Split] = []
        var startT = s[0].t
        var startIdx = 0
        var next = unit
        var index = 1

        func make(_ id: Int, _ dist: Double, _ secs: Double, _ from: Int, _ to: Int) -> Split {
            let slice = s[from...to]
            let hrs = slice.compactMap { $0.hr }
            let alts = slice.compactMap { $0.alt }
            let elev = (alts.last ?? 0) - (alts.first ?? 0)
            let avg: Double? = hrs.isEmpty ? nil : Double(hrs.reduce(0, +)) / Double(hrs.count)
            return Split(id: id, distance: dist, seconds: secs, avgHR: avg, elevChange: elev)
        }

        for i in 1..<s.count {
            while s[i].dist >= next {
                let a = s[i - 1], b = s[i]
                let frac = (next - a.dist) / max(b.dist - a.dist, 0.000001)
                let tAt = a.t + frac * (b.t - a.t)
                out.append(make(index, unit, tAt - startT, startIdx, i))
                index += 1
                startT = tAt
                startIdx = i
                next += unit
            }
        }
        let covered = next - unit
        let rest = total - covered
        if rest >= unit * 0.1, let last = s.last {
            out.append(make(index, rest, last.t - startT, startIdx, s.count - 1))
        }
        return out
    }

    static func zoneSeconds(_ s: [Sample], settings: AppSettings) -> [Double] {
        var out = [Double](repeating: 0, count: 5)
        guard s.count > 1 else { return out }
        for i in 1..<s.count {
            guard let hr = s[i].hr else { continue }
            let dt = min(max(s[i].t - s[i - 1].t, 0), 5)
            out[min(settings.zone(for: hr), 4)] += dt
        }
        return out
    }

    static func nearestIndex(_ xs: [Double], _ x: Double) -> Int? {
        guard !xs.isEmpty else { return nil }
        var lo = 0
        var hi = xs.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if xs[mid] < x { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0 && abs(xs[lo - 1] - x) <= abs(xs[lo] - x) { return lo - 1 }
        return lo
    }
}
