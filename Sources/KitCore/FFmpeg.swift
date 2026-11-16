import Foundation

public struct MediaInfo: Sendable {
    public var duration: Double = 0
    public var width: Int = 0
    public var height: Int = 0
    public var fps: Double = 0
    public var rotation: Int = 0
    public var videoCodec: String?
    public var audioCodec: String?
    public var bitrate: Int = 0
    public var sizeBytes: Int64 = 0
    public var formatName: String = ""
    public var hasVideo: Bool { videoCodec != nil }
    public var hasAudio: Bool { audioCodec != nil }
    /// Full ffprobe JSON (`format` and `streams`), for tools that need more.
    public var rawJSON: Data = Data()

    /// Display size after applying rotation metadata.
    public var displaySize: (width: Int, height: Int) {
        abs(rotation) % 180 == 90 ? (height, width) : (width, height)
    }
}

public enum FFmpeg {
    public static var ffmpegPath: String? { Shell.which("ffmpeg") }
    public static var ffprobePath: String? { Shell.which("ffprobe") }
    public static var isInstalled: Bool { ffmpegPath != nil && ffprobePath != nil }

    /// Runs ffmpeg with `args` (inputs, filters, output). Adds `-hide_banner -nostdin -y` and progress
    /// reporting itself. Pass the input `duration` in seconds to get 0...1 progress callbacks.
    public static func run(
        _ args: [String],
        duration: Double? = nil,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        guard let ffmpeg = ffmpegPath else { throw ToolError("FFmpeg is not installed.") }
        let full = ["-hide_banner", "-nostdin", "-y", "-nostats", "-progress", "pipe:1"] + args
        let result = try await Shell.run(ffmpeg, full) { line in
            guard let progress, let duration, duration > 0 else { return }
            if let seconds = parseProgress(line) { progress(min(max(seconds / duration, 0), 1)) }
        }
        guard result.succeeded else {
            throw ToolError(result.errorTail.isEmpty ? "FFmpeg failed (exit \(result.status))." : result.errorTail)
        }
        progress?(1)
    }

    /// Seconds processed, from a `-progress` line such as `out_time_us=1234567`.
    public static func parseProgress(_ line: String) -> Double? {
        for key in ["out_time_us=", "out_time_ms="] where line.hasPrefix(key) {
            // Both keys carry microseconds (an old FFmpeg quirk).
            if let value = Double(line.dropFirst(key.count)) { return value / 1_000_000 }
        }
        return nil
    }

    public static func probe(_ url: URL) async throws -> MediaInfo {
        guard let ffprobe = ffprobePath else { throw ToolError("FFmpeg is not installed.") }
        let result = try await Shell.runChecked(ffprobe, [
            "-v", "error", "-print_format", "json", "-show_format", "-show_streams", url.path,
        ])
        return try parseProbe(Data(result.stdout.utf8))
    }

    public static func parseProbe(_ json: Data) throws -> MediaInfo {
        guard let root = try JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            throw ToolError("Could not read media information.")
        }
        var info = MediaInfo()
        info.rawJSON = json
        let format = root["format"] as? [String: Any] ?? [:]
        info.duration = Double(format["duration"] as? String ?? "") ?? 0
        info.bitrate = Int(format["bit_rate"] as? String ?? "") ?? 0
        info.sizeBytes = Int64(format["size"] as? String ?? "") ?? 0
        info.formatName = format["format_name"] as? String ?? ""
        for stream in root["streams"] as? [[String: Any]] ?? [] {
            let codec = stream["codec_name"] as? String
            switch stream["codec_type"] as? String {
            case "video" where info.videoCodec == nil:
                // Cover art shows up as a video stream; skip it.
                let disposition = stream["disposition"] as? [String: Any] ?? [:]
                if (disposition["attached_pic"] as? Int) == 1 { continue }
                info.videoCodec = codec
                info.width = stream["width"] as? Int ?? 0
                info.height = stream["height"] as? Int ?? 0
                info.fps = parseRate(stream["avg_frame_rate"] as? String) ?? parseRate(stream["r_frame_rate"] as? String) ?? 0
                for side in stream["side_data_list"] as? [[String: Any]] ?? [] {
                    if let rotation = side["rotation"] as? Int { info.rotation = rotation }
                    if let rotation = side["rotation"] as? Double { info.rotation = Int(rotation) }
                }
                if info.duration == 0 { info.duration = Double(stream["duration"] as? String ?? "") ?? 0 }
            case "audio" where info.audioCodec == nil:
                info.audioCodec = codec
                if info.duration == 0 { info.duration = Double(stream["duration"] as? String ?? "") ?? 0 }
            default:
                break
            }
        }
        return info
    }

    static func parseRate(_ text: String?) -> Double? {
        guard let text else { return nil }
        let parts = text.split(separator: "/").compactMap { Double($0) }
        if parts.count == 2, parts[1] != 0 { return parts[0] / parts[1] }
        return parts.count == 1 ? parts[0] : nil
    }
}
