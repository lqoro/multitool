import Foundation

struct GeoPoint: Equatable {
    var latitude: Double
    var longitude: Double

    var isValid: Bool { (-90...90).contains(latitude) && (-180...180).contains(longitude) }
}

enum CoordinateFormat: String, CaseIterable, Identifiable {
    case decimal = "Decimal degrees"
    case dms = "Degrees, minutes, seconds"
    case decimalMinutes = "Decimal minutes"
    case appleMaps = "Apple Maps link"
    case googleMaps = "Google Maps link"
    case geoURI = "geo: link"
    case geoJSON = "GeoJSON"
    case wkt = "WKT"
    var id: String { rawValue }
}

enum CoordinateLogic {
    static let earthRadiusMeters = 6_371_008.8

    // MARK: Formatting

    private static func number(_ value: Double, _ places: Int) -> String {
        let text = String(format: "%.\(places)f", value)
        return text.hasPrefix("-") && Double(text) == 0 ? String(text.dropFirst()) : text
    }

    static func format(_ point: GeoPoint, as format: CoordinateFormat, places: Int = 6) -> String {
        let lat = number(point.latitude, places), lon = number(point.longitude, places)
        switch format {
        case .decimal: return "\(lat), \(lon)"
        case .dms: return "\(dms(point.latitude, positive: "N", negative: "S", places: max(places - 3, 0))) \(dms(point.longitude, positive: "E", negative: "W", places: max(places - 3, 0)))"
        case .decimalMinutes: return "\(decimalMinutes(point.latitude, positive: "N", negative: "S", places: places)) \(decimalMinutes(point.longitude, positive: "E", negative: "W", places: places))"
        case .appleMaps: return "https://maps.apple.com/?ll=\(lat),\(lon)&q=\(lat),\(lon)"
        case .googleMaps: return "https://www.google.com/maps?q=\(lat),\(lon)"
        case .geoURI: return "geo:\(lat),\(lon)"
        case .geoJSON: return "{\"type\":\"Point\",\"coordinates\":[\(lon),\(lat)]}"
        case .wkt: return "POINT(\(lon) \(lat))"
        }
    }

    private static func dms(_ value: Double, positive: String, negative: String, places: Int) -> String {
        let absolute = abs(value)
        var degrees = Int(absolute)
        var minutes = Int((absolute - Double(degrees)) * 60)
        var seconds = (absolute - Double(degrees) - Double(minutes) / 60) * 3600
        let rounded = Double(String(format: "%.\(places)f", seconds)) ?? seconds
        if rounded >= 60 { seconds = 0; minutes += 1 } else { seconds = rounded }
        if minutes >= 60 { minutes = 0; degrees += 1 }
        return "\(degrees)°\(minutes)′\(String(format: "%.\(places)f", seconds))″\(value < 0 ? negative : positive)"
    }

    private static func decimalMinutes(_ value: Double, positive: String, negative: String, places: Int) -> String {
        let absolute = abs(value)
        var degrees = Int(absolute)
        var minutes = (absolute - Double(degrees)) * 60
        let rounded = Double(String(format: "%.\(max(places - 2, 0))f", minutes)) ?? minutes
        if rounded >= 60 { minutes = 0; degrees += 1 } else { minutes = rounded }
        return "\(degrees)°\(String(format: "%.\(max(places - 2, 0))f", minutes))′\(value < 0 ? negative : positive)"
    }

    // MARK: Parsing

    /// Reads decimal degrees, DMS, decimal minutes, Apple/Google Maps links, geo: links, GeoJSON and WKT.
    static func parse(_ input: String) -> GeoPoint? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let point = parseLink(text) ?? parseJSON(text) ?? parseWKT(text) ?? parseHemispheres(text) ?? parsePair(text)
        return point?.isValid == true ? point : nil
    }

    /// Capture-group ranges (group 0 first) of every match of `pattern`.
    private static func captures(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) -> [[NSRange]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        return regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map { match in
            (0..<match.numberOfRanges).map { match.range(at: $0) }
        }
    }

    private static func doubles(in text: String) -> [Double] {
        let source = text as NSString
        return captures(#"-?\d+(?:\.\d+)?"#, in: text).compactMap { Double(source.substring(with: $0[0])) }
    }

    private static func parsePair(_ text: String) -> GeoPoint? {
        guard text.range(of: #"^\s*[-+]?\d+(\.\d+)?\s*[,;\s]\s*[-+]?\d+(\.\d+)?\s*$"#, options: .regularExpression) != nil else { return nil }
        let values = doubles(in: text.replacingOccurrences(of: "+", with: ""))
        return values.count == 2 ? GeoPoint(latitude: values[0], longitude: values[1]) : nil
    }

    /// Handles `37°49′11″N 122°28′43″W`, `37 49.183 N, 122 28.7 W`, `N 37.8197 W 122.4786` and similar.
    private static func parseHemispheres(_ text: String) -> GeoPoint? {
        let upper = text.uppercased()
        let pattern = #"([NSEW])?\s*(\d+(?:\.\d+)?)\s*(?:°|º|d|\s)?\s*(?:(\d+(?:\.\d+)?)\s*(?:['′’m]|\s)?\s*)?(?:(\d+(?:\.\d+)?)\s*(?:["″”s]|'')?\s*)?([NSEW])?"#
        guard upper.contains(where: { "NSEW".contains($0) }), let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        // Split into two halves at the end of the first hemisphere letter pair.
        var parts: [(value: Double, hemisphere: Character)] = []
        let ns = upper as NSString
        var cursor = 0
        while cursor < ns.length, let match = regex.firstMatch(in: upper, range: NSRange(location: cursor, length: ns.length - cursor)) {
            guard match.range.length > 0 else { cursor += 1; continue }
            func group(_ i: Int) -> String? { match.range(at: i).location == NSNotFound ? nil : ns.substring(with: match.range(at: i)) }
            cursor = NSMaxRange(match.range)
            guard let degrees = group(2).flatMap(Double.init), let hemisphere = (group(1) ?? group(5))?.first else { continue }
            let minutes = group(3).flatMap(Double.init) ?? 0
            let seconds = group(4).flatMap(Double.init) ?? 0
            guard minutes < 60, seconds < 60 else { return nil }
            parts.append((degrees + minutes / 60 + seconds / 3600, hemisphere))
            // "N 37.7 W 122.4": the trailing letter belongs to the next number, so let that match start with it.
            if group(1) != nil, group(5) != nil { cursor = match.range(at: 5).location }
        }
        guard parts.count == 2 else { return nil }
        var latitude: Double?, longitude: Double?
        for part in parts {
            switch part.hemisphere {
            case "N": latitude = part.value
            case "S": latitude = -part.value
            case "E": longitude = part.value
            default: longitude = -part.value
            }
        }
        guard let latitude, let longitude else { return nil }
        return GeoPoint(latitude: latitude, longitude: longitude)
    }

    private static func parseLink(_ text: String) -> GeoPoint? {
        let lower = text.lowercased()
        if lower.hasPrefix("geo:") {
            let values = doubles(in: String(text.dropFirst(4)).split(separator: ";").first.map(String.init) ?? "")
            return values.count >= 2 ? GeoPoint(latitude: values[0], longitude: values[1]) : nil
        }
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return nil }
        let decoded = text.removingPercentEncoding ?? text
        let patterns = [
            #"[?&](?:ll|sll|coordinate|q|center|query|destination|daddr|saddr)=(-?\d+(?:\.\d+)?)[, ]\s*(-?\d+(?:\.\d+)?)"#,
            #"!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)"#,
            #"@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)"#,
        ]
        let source = decoded as NSString
        for pattern in patterns {
            guard let groups = captures(pattern, in: decoded, options: [.caseInsensitive]).first, groups.count >= 3,
                  let lat = Double(source.substring(with: groups[1])), let lon = Double(source.substring(with: groups[2])) else { continue }
            return GeoPoint(latitude: lat, longitude: lon)
        }
        return nil
    }

    private static func parseJSON(_ text: String) -> GeoPoint? {
        guard text.hasPrefix("{"), let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func point(_ geometry: [String: Any]) -> GeoPoint? {
            guard geometry["type"] as? String == "Point", let c = geometry["coordinates"] as? [Double], c.count >= 2 else { return nil }
            return GeoPoint(latitude: c[1], longitude: c[0])
        }
        if let found = point(object) { return found }
        if let geometry = object["geometry"] as? [String: Any] { return point(geometry) }
        return nil
    }

    private static func parseWKT(_ text: String) -> GeoPoint? {
        let source = text as NSString
        guard let groups = captures(#"^\s*POINT\s*\(\s*(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)\s*\)\s*$"#, in: text, options: [.caseInsensitive]).first,
              let lon = Double(source.substring(with: groups[1])), let lat = Double(source.substring(with: groups[2])) else { return nil }
        return GeoPoint(latitude: lat, longitude: lon)
    }

    // MARK: Distance

    /// Great-circle distance in metres (haversine).
    static func distance(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dLat = lat2 - lat1, dLon = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadiusMeters * asin(min(1, sqrt(h)))
    }

    static func formatDistance(_ meters: Double, metric: Bool) -> String {
        if metric {
            return meters < 1000 ? String(format: "%.0f m", meters) : String(format: "%.2f km", meters / 1000)
        }
        let feet = meters / 0.3048
        return feet < 1000 ? String(format: "%.0f ft", feet) : String(format: "%.2f mi", meters / 1609.344)
    }

    // MARK: Batch

    static func csvField(_ text: String) -> String {
        text.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
    }

    static let csvHeader = "input,latitude,longitude,address"

    static func csvRow(input: String, point: GeoPoint?, address: String?, places: Int = 6) -> String {
        [csvField(input), point.map { number($0.latitude, places) } ?? "", point.map { number($0.longitude, places) } ?? "", csvField(address ?? "")]
            .joined(separator: ",")
    }
}
