import Foundation
import KitCore

/// The ffmpeg pipelines behind the tools: probe, build arguments, run, return the file written.
enum AudioJobs {
    typealias Progress = @Sendable (Double) -> Void

    private static func probeAudio(_ input: URL) async throws -> (info: MediaInfo, audio: AudioStreamInfo) {
        let info = try await FFmpeg.probe(input)
        guard info.hasAudio else { throw ToolError("\(input.lastPathComponent) has no audio track.") }
        return (info, AudioStreamInfo.parse(info.rawJSON))
    }

    static func cleanUp(_ input: URL, into folder: URL, options: CleanupOptions, progress: Progress? = nil) async throws -> URL {
        let (info, audio) = try await probeAudio(input)
        let ext = AudioArgs.cleanupExtension(for: input, isVideo: info.hasVideo, source: audio)
        let output = Output.url(for: input, in: folder, suffix: " cleaned", ext: ext)
        let args = AudioArgs.cleanup(input: input, output: output, options: options, isVideo: info.hasVideo, source: audio)
        try await FFmpeg.run(args, duration: info.duration, progress: progress)
        return output
    }

    static func convert(_ input: URL, into folder: URL, format: AudioFormat, bitrate: Int, sampleRate: Int?, progress: Progress? = nil) async throws -> URL {
        let (info, audio) = try await probeAudio(input)
        let output = Output.url(for: input, in: folder, ext: format.ext)
        let args = AudioArgs.convert(input: input, output: output, format: format, bitrate: bitrate, sampleRate: sampleRate, source: audio)
        try await FFmpeg.run(args, duration: info.duration, progress: progress)
        return output
    }

    static func extract(_ input: URL, into folder: URL, format: AudioFormat, bitrate: Int, progress: Progress? = nil) async throws -> URL {
        let (info, audio) = try await probeAudio(input)
        let output = Output.url(for: input, in: folder, ext: format.ext)
        let args = AudioArgs.extract(input: input, output: output, format: format, bitrate: bitrate, source: audio)
        try await FFmpeg.run(args, duration: info.duration, progress: progress)
        return output
    }

    static func trim(_ input: URL, into folder: URL, start: Double, end: Double, fadeIn: Double?, fadeOut: Double?, progress: Progress? = nil) async throws -> URL {
        guard end > start else { throw ToolError("The end point must be after the start point.") }
        let (_, audio) = try await probeAudio(input)
        let ext = AudioArgs.encoder(keeping: input.pathExtension, source: audio).ext
        let output = Output.url(for: input, in: folder, suffix: " trimmed", ext: ext)
        let args = AudioArgs.trim(input: input, output: output, start: start, end: end, fadeIn: fadeIn, fadeOut: fadeOut, source: audio)
        try await FFmpeg.run(args, duration: end - start, progress: progress)
        return output
    }

    /// Duration plus `buckets` peak levels (0...1) for drawing a waveform.
    static func waveform(of input: URL, buckets: Int) async throws -> (duration: Double, peaks: [Float]) {
        let (info, _) = try await probeAudio(input)
        let raw = FileManager.default.temporaryDirectory.appendingPathComponent("waveform-\(UUID().uuidString).raw")
        defer { try? FileManager.default.removeItem(at: raw) }
        try await FFmpeg.run(AudioArgs.waveformPCM(input: input, output: raw))
        let data = try Data(contentsOf: raw, options: .mappedIfSafe)
        let decoded = Double(data.count / 2) / Double(AudioArgs.waveformRate)
        return (info.duration > 0 ? info.duration : decoded, Waveform.peaks(pcm16: data, buckets: buckets))
    }
}

enum Waveform {
    /// Peak absolute level (0...1) of each of `buckets` equal slices of little-endian 16-bit mono PCM.
    static func peaks(pcm16 data: Data, buckets: Int) -> [Float] {
        let sampleCount = data.count / 2
        guard buckets > 0, sampleCount > 0 else { return [] }
        let count = min(buckets, sampleCount)
        return data.withUnsafeBytes { raw -> [Float] in
            (0..<count).map { bucket in
                let from = bucket * sampleCount / count
                let to = max((bucket + 1) * sampleCount / count, from + 1)
                var peak: Int32 = 0
                for index in from..<to {
                    let sample = Int32(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self)))
                    peak = max(peak, abs(sample))
                }
                return min(Float(peak) / Float(Int16.max), 1)
            }
        }
    }
}

enum TimeCode {
    /// "1:05.3", or "1:02:05.3" from an hour up.
    static func format(_ seconds: Double) -> String {
        let tenths = Int((max(seconds, 0) * 10).rounded())
        let (hours, minutes, secs, tenth) = (tenths / 36000, tenths / 600 % 60, tenths / 10 % 60, tenths % 10)
        return hours > 0
            ? String(format: "%d:%02d:%02d.%d", hours, minutes, secs, tenth)
            : String(format: "%d:%02d.%d", minutes, secs, tenth)
    }

    /// Accepts "75", "75.5", "1:15.5" and "1:01:15". Returns nil for anything else.
    static func parse(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var total = 0.0
        for part in parts {
            guard let value = Double(part), value >= 0, value.isFinite else { return nil }
            total = total * 60 + value
        }
        return total
    }
}
