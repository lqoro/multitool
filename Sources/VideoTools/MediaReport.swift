import Foundation
import KitCore

/// A readable report built from ffprobe JSON.
struct MediaReport: Equatable {
    struct Section: Equatable, Identifiable {
        var title: String
        var rows: [(String, String)]
        var id: String { title }
        static func == (a: Section, b: Section) -> Bool {
            a.title == b.title && a.rows.map { "\($0.0)=\($0.1)" } == b.rows.map { "\($0.0)=\($0.1)" }
        }
    }

    var sections: [Section] = []
    /// Latitude and longitude, when the file stores a location.
    var location: (latitude: Double, longitude: Double)?

    static func == (a: MediaReport, b: MediaReport) -> Bool {
        a.sections == b.sections && a.location?.latitude == b.location?.latitude && a.location?.longitude == b.location?.longitude
    }

    var hasRecordingMetadata: Bool { sections.contains { $0.title == "Recording" } }

    var text: String {
        sections.map { section in
            ([section.title] + section.rows.map { "  \($0.0): \($0.1)" }).joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    init(fileName: String, sizeBytes: Int64, json: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            throw ToolError("Could not read media information.")
        }
        let format = root["format"] as? [String: Any] ?? [:]
        var summary: [(String, String)] = [("File", fileName)]
        let size = Int64(format["size"] as? String ?? "") ?? sizeBytes
        if size > 0 { summary.append(("Size", Files.formatBytes(size))) }
        if let duration = Double(format["duration"] as? String ?? ""), duration > 0 {
            summary.append(("Duration", VideoKit.formatTime(duration)))
        }
        if let bitrate = Int(format["bit_rate"] as? String ?? ""), bitrate > 0 { summary.append(("Overall bitrate", Self.bitrate(bitrate))) }
        if let name = format["format_long_name"] as? String ?? format["format_name"] as? String { summary.append(("Container", name)) }
        sections.append(Section(title: "Summary", rows: summary))

        var counts: [String: Int] = [:]
        for stream in root["streams"] as? [[String: Any]] ?? [] {
            let type = stream["codec_type"] as? String ?? "data"
            counts[type, default: 0] += 1
            let title = "\(type.capitalized) track \(counts[type]!)"
            sections.append(Section(title: title, rows: Self.streamRows(stream, type: type)))
        }

        var tags: [String: String] = [:]
        for (key, value) in format["tags"] as? [String: Any] ?? [:] { tags[key.lowercased()] = "\(value)" }
        var recording: [(String, String)] = []
        if let date = tags["com.apple.quicktime.creationdate"] ?? tags["creation_time"] ?? tags["date"] { recording.append(("Created", date)) }
        let make = tags["com.apple.quicktime.make"] ?? tags["make"]
        let model = tags["com.apple.quicktime.model"] ?? tags["model"]
        if let device = [make, model].compactMap({ $0 }).joined(separator: " ").nilIfEmpty { recording.append(("Device", device)) }
        if let software = tags["com.apple.quicktime.software"] ?? tags["encoder"] { recording.append(("Software", software)) }
        if let iso = tags["com.apple.quicktime.location.iso6709"] ?? tags["location"], let point = Self.parseISO6709(iso) {
            location = point
            recording.append(("Location", String(format: "%.5f, %.5f", point.latitude, point.longitude)))
        }
        if !recording.isEmpty { sections.append(Section(title: "Recording", rows: recording)) }
        let skip: Set<String> = ["creation_time", "encoder", "location", "major_brand", "minor_version", "compatible_brands"]
        let other = tags.filter { !skip.contains($0.key) && !$0.key.hasPrefix("com.apple.quicktime.") }
            .sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        if !other.isEmpty { sections.append(Section(title: "Other metadata", rows: other)) }
    }

    private static func streamRows(_ stream: [String: Any], type: String) -> [(String, String)] {
        var rows: [(String, String)] = []
        func add(_ label: String, _ value: String?) { if let value, !value.isEmpty { rows.append((label, value)) } }
        let codec = stream["codec_name"] as? String
        let long = stream["codec_long_name"] as? String
        add("Codec", [codec?.uppercased(), long.map { "(\($0))" }].compactMap { $0 }.joined(separator: " "))
        add("Profile", stream["profile"] as? String)
        switch type {
        case "video":
            if let w = stream["width"] as? Int, let h = stream["height"] as? Int { add("Resolution", "\(w) × \(h)") }
            if let fps = rate(stream["avg_frame_rate"] as? String), fps > 0 { add("Frame rate", "\(VideoArgs.fmt((fps * 100).rounded() / 100)) fps") }
            add("Pixel format", stream["pix_fmt"] as? String)
            add("Color", [stream["color_primaries"], stream["color_transfer"]].compactMap { $0 as? String }.joined(separator: " / "))
            for side in stream["side_data_list"] as? [[String: Any]] ?? [] {
                if let rotation = side["rotation"] as? Int, rotation != 0 { add("Rotation", "\(rotation)°") }
                if let rotation = side["rotation"] as? Double, rotation != 0 { add("Rotation", "\(Int(rotation))°") }
            }
        case "audio":
            if let rate = Int(stream["sample_rate"] as? String ?? "") { add("Sample rate", "\(VideoArgs.fmt(Double(rate) / 1000)) kHz") }
            if let channels = stream["channels"] as? Int { add("Channels", "\(channels)" + ((stream["channel_layout"] as? String).map { " (\($0))" } ?? "")) }
        default: break
        }
        if let rate = Int(stream["bit_rate"] as? String ?? ""), rate > 0 { add("Bitrate", bitrate(rate)) }
        if let duration = Double(stream["duration"] as? String ?? ""), duration > 0 { add("Duration", VideoKit.formatTime(duration)) }
        let tags = stream["tags"] as? [String: Any] ?? [:]
        if let language = tags["language"] as? String, language != "und" { add("Language", language) }
        add("Title", tags["title"] as? String ?? tags["handler_name"] as? String)
        return rows
    }

    static func rate(_ text: String?) -> Double? {
        let parts = (text ?? "").split(separator: "/").compactMap { Double($0) }
        guard parts.count == 2, parts[1] != 0 else { return nil }
        return parts[0] / parts[1]
    }

    static func bitrate(_ bitsPerSecond: Int) -> String {
        bitsPerSecond >= 1_000_000 ? String(format: "%.1f Mb/s", Double(bitsPerSecond) / 1_000_000) : "\(bitsPerSecond / 1000) kb/s"
    }

    /// "+37.7858-122.4064+010.000/" → (37.7858, -122.4064).
    static func parseISO6709(_ text: String) -> (latitude: Double, longitude: Double)? {
        guard let regex = try? NSRegularExpression(pattern: #"^([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)"#),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let latRange = Range(match.range(at: 1), in: text), let lonRange = Range(match.range(at: 2), in: text),
              let lat = Double(text[latRange]), let lon = Double(text[lonRange]),
              abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        return (lat, lon)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
