import Foundation
import UniformTypeIdentifiers
import KitCore

enum VideoCodec: String, CaseIterable, Identifiable {
    case h264, hevc
    var id: String { rawValue }
    var title: String { self == .h264 ? "H.264" : "HEVC" }
}

enum VideoQuality: String, CaseIterable, Identifiable {
    case high, balanced, small
    var id: String { rawValue }
    var title: String {
        switch self {
        case .high: "High"
        case .balanced: "Balanced"
        case .small: "Small"
        }
    }
}

/// Output container for tools that re-encode to H.264.
enum ContainerChoice: String, CaseIterable, Identifiable {
    case same, mp4, mov
    var id: String { rawValue }
    var title: String {
        switch self {
        case .same: "Same as original"
        case .mp4: "MP4"
        case .mov: "MOV"
        }
    }

    /// File extension to write for an input with extension `inputExt`.
    func ext(forInput inputExt: String) -> String {
        switch self {
        case .mp4: return "mp4"
        case .mov: return "mov"
        case .same:
            let lower = inputExt.lowercased()
            return ["mp4", "mov", "m4v", "mkv"].contains(lower) ? lower : "mp4"
        }
    }
}

enum VideoKit {
    /// Everything FFmpeg is likely to open as a video.
    static let videoTypes: [UTType] = [.movie, .video]
    static let audioOrVideoTypes: [UTType] = [.audio, .movie, .video]

    /// Rounds down to an even number (video encoders need even dimensions), never below 2.
    static func even(_ value: Int) -> Int { max(2, value - value % 2) }

    /// "1:05.3", "1:02:03.0".
    static func formatTime(_ seconds: Double) -> String {
        let clamped = max(seconds, 0)
        let tenths = Int((clamped * 10).rounded())
        let hours = tenths / 36000, minutes = (tenths / 600) % 60, secs = (tenths / 10) % 60
        let tail = String(format: "%02d.%d", secs, tenths % 10)
        return hours > 0 ? String(format: "%d:%02d:", hours, minutes) + tail : "\(minutes):" + tail
    }

    /// Accepts "12.5", "1:23", "1:02:03.5". Returns nil for anything else or negative values.
    static func parseTime(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var total = 0.0
        for part in parts {
            guard let value = Double(part), value >= 0, value.isFinite else { return nil }
            total = total * 60 + value
        }
        return total
    }

    /// Seconds as an FFmpeg argument.
    static func seconds(_ value: Double) -> String { String(format: "%.3f", value) }

    /// Probes `url` and fails with a clear message when it has no video track.
    static func probeVideo(_ url: URL) async throws -> MediaInfo {
        let info = try await FFmpeg.probe(url)
        guard info.hasVideo else { throw ToolError("\(url.lastPathComponent) has no video track.") }
        return info
    }

    /// Index of the first real video stream, skipping cover art (attached pictures). Nil when unknown.
    static func videoStreamIndex(_ info: MediaInfo) -> Int? {
        guard let root = try? JSONSerialization.jsonObject(with: info.rawJSON) as? [String: Any] else { return nil }
        for stream in root["streams"] as? [[String: Any]] ?? [] where stream["codec_type"] as? String == "video" {
            let attached = ((stream["disposition"] as? [String: Any])?["attached_pic"] as? NSNumber)?.intValue ?? 0
            if attached == 0, let index = stream["index"] as? Int { return index }
        }
        return nil
    }

    /// Sample rate of the first audio stream in ffprobe JSON, if any.
    static func audioSampleRate(_ info: MediaInfo) -> Int? {
        guard let root = try? JSONSerialization.jsonObject(with: info.rawJSON) as? [String: Any] else { return nil }
        for stream in root["streams"] as? [[String: Any]] ?? [] where stream["codec_type"] as? String == "audio" {
            return Int(stream["sample_rate"] as? String ?? "")
        }
        return nil
    }
}
