import Foundation
import UniformTypeIdentifiers

/// Output formats offered by Convert Audio and Extract Audio.
enum AudioFormat: String, CaseIterable, Identifiable {
    case mp3, m4a, wav, flac, aiff

    static let extractChoices: [AudioFormat] = [.m4a, .mp3, .wav, .flac]

    var id: String { rawValue }
    var ext: String { rawValue }
    var hasBitrate: Bool { self == .mp3 || self == .m4a }

    var label: String {
        switch self {
        case .mp3: "MP3"
        case .m4a: "M4A (AAC)"
        case .wav: "WAV"
        case .flac: "FLAC"
        case .aiff: "AIFF"
        }
    }
}

enum NoiseStrength: String, CaseIterable, Identifiable {
    case light, medium, strong
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

struct CleanupOptions: Equatable {
    var strength = NoiseStrength.medium
    var cutRumbleAndHiss = true
    var evenLoudness = false
    var removeSilences = false
}

/// What the tools need to know about the first audio stream of a file.
struct AudioStreamInfo: Equatable {
    var codec: String?
    var sampleRate = 0
    var channels = 0
    var bitDepth = 0
    var bitrate = 0

    var isHighBitDepth: Bool { bitDepth >= 24 }

    /// Reads the first audio stream out of ffprobe's JSON (`MediaInfo.rawJSON`).
    static func parse(_ json: Data) -> AudioStreamInfo {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let streams = root["streams"] as? [[String: Any]],
              let stream = streams.first(where: { $0["codec_type"] as? String == "audio" })
        else { return AudioStreamInfo() }
        func int(_ key: String) -> Int {
            if let value = stream[key] as? Int { return value }
            return Int(stream[key] as? String ?? "") ?? 0
        }
        return AudioStreamInfo(
            codec: stream["codec_name"] as? String,
            sampleRate: int("sample_rate"),
            channels: int("channels"),
            bitDepth: max(int("bits_per_raw_sample"), int("bits_per_sample")),
            bitrate: int("bit_rate")
        )
    }
}

enum AudioTypes {
    private static let matroska = [UTType(filenameExtension: "mkv")].compactMap { $0 }
    /// Matroska has no system type, so it is added by extension.
    static let video: [UTType] = [.movie] + matroska
    static let audioOrVideo: [UTType] = [.audiovisualContent] + matroska
}

/// Pure builders for every ffmpeg command line in this module.
enum AudioArgs {
    static let bitrates = [128, 192, 256, 320]
    static let sampleRates = [22050, 32000, 44100, 48000, 96000]
    /// MP3 cannot hold more than 48 kHz.
    static let mp3MaxSampleRate = 48000
    static let defaultBitrate = 192
    static let fadeRange: ClosedRange<Double> = 0.5...10
    static let targetLoudness = -16

    static func seconds(_ value: Double) -> String { String(format: "%.3f", value) }

    // MARK: Encoders

    static func encoder(for format: AudioFormat, bitrate: Int, highBitDepth: Bool) -> [String] {
        switch format {
        case .mp3: ["-c:a", "libmp3lame", "-b:a", "\(bitrate)k"]
        case .m4a: ["-c:a", "aac", "-b:a", "\(bitrate)k"]
        case .wav: ["-c:a", highBitDepth ? "pcm_s24le" : "pcm_s16le"]
        case .aiff: ["-c:a", highBitDepth ? "pcm_s24be" : "pcm_s16be"]
        case .flac:
            highBitDepth
                ? ["-c:a", "flac", "-sample_fmt", "s32", "-bits_per_raw_sample", "24"]
                : ["-c:a", "flac", "-sample_fmt", "s16"]
        }
    }

    /// Encoder that keeps a file in the format it came in. Formats ffmpeg cannot write back become M4A.
    static func encoder(keeping fileExtension: String, source: AudioStreamInfo) -> (ext: String, args: [String], isLossy: Bool) {
        let ext = fileExtension.lowercased()
        let bitrate = matchedBitrate(source.bitrate)
        let high = source.isHighBitDepth
        switch ext {
        case "mp3": return (ext, encoder(for: .mp3, bitrate: bitrate, highBitDepth: high), true)
        case "wav": return (ext, encoder(for: .wav, bitrate: bitrate, highBitDepth: high), false)
        case "flac": return (ext, encoder(for: .flac, bitrate: bitrate, highBitDepth: high), false)
        case "aiff", "aif": return (ext, encoder(for: .aiff, bitrate: bitrate, highBitDepth: high), false)
        case "opus", "ogg": return (ext, ["-c:a", "libopus", "-b:a", "\(bitrate)k"], true)
        case "m4a", "m4b", "mp4":
            if source.codec == "alac" { return (ext, ["-c:a", "alac"], false) }
            return (ext, encoder(for: .m4a, bitrate: bitrate, highBitDepth: high), true)
        default: return ("m4a", encoder(for: .m4a, bitrate: bitrate, highBitDepth: high), true)
        }
    }

    /// Nearest offered bitrate (kbps) to a source bitrate in bits per second.
    static func matchedBitrate(_ bitsPerSecond: Int) -> Int {
        guard bitsPerSecond > 0 else { return defaultBitrate }
        let kbps = Double(bitsPerSecond) / 1000
        return bitrates.min { abs(Double($0) - kbps) < abs(Double($1) - kbps) } ?? defaultBitrate
    }

    // MARK: Convert

    /// Sample rates offered for `format` (MP3 stops at 48 kHz).
    static func sampleRates(for format: AudioFormat) -> [Int] {
        format == .mp3 ? sampleRates.filter { $0 <= mp3MaxSampleRate } : sampleRates
    }

    static func convert(input: URL, output: URL, format: AudioFormat, bitrate: Int, sampleRate requested: Int?, source: AudioStreamInfo) -> [String] {
        var sampleRate = requested
        if format == .mp3, let rate = requested ?? (source.sampleRate > 0 ? source.sampleRate : nil), rate > mp3MaxSampleRate {
            sampleRate = mp3MaxSampleRate
        }
        return ["-i", input.path, "-vn", "-map_metadata", "0"]
            + encoder(for: format, bitrate: bitrate, highBitDepth: source.isHighBitDepth)
            + (sampleRate.map { ["-ar", "\($0)"] } ?? [])
            + [output.path]
    }

    // MARK: Extract

    /// True when the soundtrack can be copied into `format` untouched.
    static func canCopy(codec: String?, to format: AudioFormat) -> Bool {
        switch format {
        case .m4a: codec == "aac"
        case .mp3: codec == "mp3"
        default: false
        }
    }

    static func extract(input: URL, output: URL, format: AudioFormat, bitrate: Int, source: AudioStreamInfo) -> [String] {
        let codec = canCopy(codec: source.codec, to: format)
            ? ["-c:a", "copy"]
            : encoder(for: format, bitrate: bitrate, highBitDepth: source.isHighBitDepth)
        return ["-i", input.path, "-vn", "-map", "0:a:0"] + codec + [output.path]
    }

    // MARK: Clean up

    /// `outputRate` is only used after loudness normalisation, which resamples internally.
    static func cleanupFilter(_ options: CleanupOptions, isVideo: Bool, outputRate: Int) -> String {
        var filters: [String] = []
        if options.cutRumbleAndHiss { filters += ["highpass=f=80", "lowpass=f=12000"] }
        switch options.strength {
        case .light: filters.append("afftdn=nr=6:nf=-50:tn=1")
        case .medium: filters.append("afftdn=nr=12:nf=-40:tn=1")
        case .strong: filters.append("afftdn=nr=24:nf=-30:tn=1")
        }
        // Cutting silence out of a video would push the sound out of sync with the picture.
        if options.removeSilences && !isVideo {
            filters.append("silenceremove=start_periods=1:start_threshold=-45dB:stop_periods=-1:stop_duration=0.6:stop_threshold=-45dB")
        }
        if options.evenLoudness {
            filters += ["loudnorm=I=\(targetLoudness):TP=-1.5:LRA=11", "aresample=\(outputRate)"]
        }
        return filters.joined(separator: ",")
    }

    /// Output extension for a cleaned file: videos keep their container, audio keeps its format when possible.
    static func cleanupExtension(for input: URL, isVideo: Bool, source: AudioStreamInfo) -> String {
        isVideo ? input.pathExtension : encoder(keeping: input.pathExtension, source: source).ext
    }

    static func cleanup(input: URL, output: URL, options: CleanupOptions, isVideo: Bool, source: AudioStreamInfo) -> [String] {
        let usesOpus = isVideo ? output.pathExtension.lowercased() == "webm" : ["opus", "ogg"].contains(output.pathExtension.lowercased())
        let rate = usesOpus || source.sampleRate <= 0 ? 48000 : source.sampleRate
        let filter = cleanupFilter(options, isVideo: isVideo, outputRate: rate)
        if isVideo {
            let audio = usesOpus ? ["-c:a", "libopus", "-b:a", "160k"] : ["-c:a", "aac", "-b:a", "\(defaultBitrate)k"]
            return ["-i", input.path, "-map", "0:v", "-map", "0:a:0", "-c:v", "copy", "-af", filter] + audio + [output.path]
        }
        return ["-i", input.path, "-vn", "-map_metadata", "0", "-af", filter]
            + encoder(keeping: input.pathExtension, source: source).args
            + [output.path]
    }

    // MARK: Trim

    /// Fades are shortened so that together they never exceed the selection.
    static func trimFilter(length: Double, fadeIn: Double?, fadeOut: Double?) -> String? {
        var filters: [String] = []
        let limit = (fadeIn != nil && fadeOut != nil) ? length / 2 : length
        if let fadeIn {
            filters.append("afade=t=in:st=0:d=\(seconds(min(fadeIn, limit)))")
        }
        if let fadeOut {
            let duration = min(fadeOut, limit)
            filters.append("afade=t=out:st=\(seconds(length - duration)):d=\(seconds(duration))")
        }
        return filters.isEmpty ? nil : filters.joined(separator: ",")
    }

    /// Lossy files with no fades are cut without re-encoding; everything else is re-encoded in its own
    /// format. `output` must use the extension from `encoder(keeping:source:)`.
    static func trim(input: URL, output: URL, start: Double, end: Double, fadeIn: Double?, fadeOut: Double?, source: AudioStreamInfo) -> [String] {
        let length = max(end - start, 0)
        let kept = encoder(keeping: input.pathExtension, source: source)
        let head = ["-ss", seconds(start), "-i", input.path, "-t", seconds(length), "-vn", "-map", "0:a:0"]
        if let filter = trimFilter(length: length, fadeIn: fadeIn, fadeOut: fadeOut) {
            return head + ["-af", filter] + kept.args + [output.path]
        }
        let sameFormat = kept.ext == input.pathExtension.lowercased()
        return head + (kept.isLossy && sameFormat ? ["-c:a", "copy"] : kept.args) + [output.path]
    }

    // MARK: Waveform

    static let waveformRate = 4000

    /// Decodes to mono 16-bit raw PCM at a low rate, enough to draw a waveform.
    static func waveformPCM(input: URL, output: URL) -> [String] {
        ["-i", input.path, "-map", "0:a:0", "-ac", "1", "-ar", "\(waveformRate)", "-f", "s16le", output.path]
    }
}
