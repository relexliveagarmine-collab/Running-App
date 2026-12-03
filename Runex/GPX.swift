import Foundation
import CoreLocation

struct GPXTrack {
    var name: String
    var sportId: String
    var start: Date
    var elapsed: Double
    var samples: [Sample]
}

enum GPX {
    // MARK: Export

    static func export(_ s: WorkoutSummary, samples: [Sample]) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let type = s.sportId == "run" ? "running" : (s.sportId == "bike" ? "cycling" : "other")
        var x = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        x += "<gpx version=\"1.1\" creator=\"Runex\" xmlns=\"http://www.topografix.com/GPX/1/1\" "
        x += "xmlns:gpxtpx=\"http://www.garmin.com/xmlschemas/TrackPointExtension/v1\">\n"
        x += "<metadata><time>\(iso.string(from: s.start))</time></metadata>\n"
        x += "<trk><name>\(escape(s.title))</name><type>\(type)</type><trkseg>\n"
        for p in samples {
            guard let lat = p.lat, let lon = p.lon else { continue }
            x += "<trkpt lat=\"\(lat)\" lon=\"\(lon)\">"
            if let a = p.alt { x += "<ele>\(String(format: "%.1f", a))</ele>" }
            x += "<time>\(iso.string(from: s.start.addingTimeInterval(p.t)))</time>"
            if p.hr != nil || p.cad != nil {
                x += "<extensions><gpxtpx:TrackPointExtension>"
                if let h = p.hr { x += "<gpxtpx:hr>\(h)</gpxtpx:hr>" }
                if let c = p.cad { x += "<gpxtpx:cad>\(c)</gpxtpx:cad>" }
                x += "</gpxtpx:TrackPointExtension></extensions>"
            }
            x += "</trkpt>\n"
        }
        x += "</trkseg></trk></gpx>\n"
        return x
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: Import

    static func parse(_ data: Data) -> GPXTrack? {
        let handler = Handler()
        let parser = XMLParser(data: data)
        parser.delegate = handler
        guard parser.parse(), handler.points.count > 1 else { return nil }

        let pts = handler.points.filter { $0.time != nil }
        let usable = pts.count > 1 ? pts : handler.points
        let start = usable.first?.time ?? Date()

        var samples: [Sample] = []
        var dist = 0.0
        var t = 0.0
        var prevLoc: CLLocation?
        var prevTime: Date?
        for (i, p) in usable.enumerated() {
            let loc = CLLocation(latitude: p.lat, longitude: p.lon)
            if let pl = prevLoc { dist += loc.distance(from: pl) }
            if let pt = prevTime, let ct = p.time {
                let dt = ct.timeIntervalSince(pt)
                t += dt > 30 ? 1 : max(dt, 0)      // long gaps count as pauses
            } else if i > 0 {
                t += 1
            }
            samples.append(Sample(t: t, lat: p.lat, lon: p.lon, alt: p.ele, dist: dist, speed: 0,
                                  hr: p.hr, cad: p.cad, pow: p.pow))
            prevLoc = loc
            prevTime = p.time
        }

        // Speed over a window of about five seconds
        var j = 0
        for i in 0..<samples.count {
            while j < i && samples[i].t - samples[j].t > 5 { j += 1 }
            let dt = samples[i].t - samples[j].t
            samples[i].speed = dt > 0 ? (samples[i].dist - samples[j].dist) / dt : 0
        }

        let type = (handler.type ?? "").lowercased()
        let sportId: String
        if type.contains("cycl") || type.contains("bik") || type.contains("ride") {
            sportId = "bike"
        } else {
            sportId = "run"
        }
        let name = (handler.name?.isEmpty == false) ? handler.name! : "Imported workout"
        return GPXTrack(name: name, sportId: sportId, start: start, elapsed: t, samples: samples)
    }

    private final class Handler: NSObject, XMLParserDelegate {
        struct Pt {
            var lat: Double
            var lon: Double
            var ele: Double?
            var time: Date?
            var hr: Int?
            var cad: Int?
            var pow: Int?
        }

        var points: [Pt] = []
        var name: String?
        var type: String?
        private var current: Pt?
        private var text = ""

        private static func date(_ s: String) -> Date? {
            let a = ISO8601DateFormatter()
            a.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = a.date(from: s) { return d }
            let b = ISO8601DateFormatter()
            b.formatOptions = [.withInternetDateTime]
            return b.date(from: s)
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            text = ""
            if elementName == "trkpt" {
                current = Pt(lat: Double(attributeDict["lat"] ?? "") ?? 0,
                             lon: Double(attributeDict["lon"] ?? "") ?? 0)
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if current != nil {
                switch local {
                case "ele": current?.ele = Double(value)
                case "time": current?.time = Handler.date(value)
                case "hr": current?.hr = Int(value)
                case "cad": current?.cad = Int(value)
                case "power": current?.pow = Int(value)
                case "trkpt":
                    if let c = current { points.append(c) }
                    current = nil
                default: break
                }
            } else {
                if local == "name", name == nil, !value.isEmpty { name = value }
                if local == "type", type == nil, !value.isEmpty { type = value }
            }
            text = ""
        }
    }
}
