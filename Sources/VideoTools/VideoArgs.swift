import Foundation

/// Pure builders for FFmpeg argument lists (everything after the global flags `FFmpeg.run` adds).
enum VideoArgs {
    // MARK: Shared pieces

    static func videoEncoder(_ codec: VideoCodec, _ quality: VideoQuality, hardware: Bool = false) -> [String] {
        let level = VideoQuality.allCases.firstIndex(of: quality) ?? 1
        var args: [String]
        switch (codec, hardware) {
        case (.h264, false): args = ["-c:v", "libx264", "-preset", "medium", "-crf", ["20", "24", "28"][level]]
        case (.hevc, false): args = ["-c:v", "libx265", "-preset", "medium", "-crf", ["23", "27", "31"][level]]
        case (.h264, true): args = ["-c:v", "h264_videotoolbox", "-q:v", ["68", "56", "44"][level]]
        case (.hevc, true): args = ["-c:v", "hevc_videotoolbox", "-q:v", ["68", "56", "44"][level]]
        }
        args += ["-pix_fmt", "yuv420p"]
        if codec == .hevc { args += ["-tag:v", "hvc1"] }
        return args
    }

    static func audioBitrate(_ quality: VideoQuality) -> String {
        switch quality {
        case .high: "192k"
        case .balanced: "128k"
        case .small: "96k"
        }
    }

    /// Whether `codec` can be stream-copied into a file with extension `ext`.
    static func videoFits(_ codec: String, ext: String) -> Bool {
        switch ext {
        case "mp4", "m4v": ["h264", "hevc", "av1", "mpeg4"].contains(codec)
        case "mov": ["h264", "hevc", "prores", "mjpeg", "mpeg4"].contains(codec)
        case "webm": ["vp8", "vp9", "av1"].contains(codec)
        case "mkv": true
        default: false
        }
    }

    static func audioFits(_ codec: String, ext: String) -> Bool {
        switch ext {
        case "mp4", "m4v": ["aac", "mp3", "ac3", "alac"].contains(codec)
        case "mov": ["aac", "mp3", "ac3", "alac", "pcm_s16le", "pcm_s24le"].contains(codec)
        case "webm": ["opus", "vorbis"].contains(codec)
        case "mkv": true
        default: false
        }
    }

    /// Audio arguments for a tool that leaves the sound alone: copy when the container takes it,
    /// otherwise encode. `-an` when the source has no audio.
    static func passthroughAudio(sourceCodec: String?, ext: String) -> [String] {
        guard let sourceCodec else { return ["-an"] }
        if audioFits(sourceCodec, ext: ext) { return ["-c:a", "copy"] }
        return ext == "webm" ? ["-c:a", "libopus", "-b:a", "128k"] : ["-c:a", "aac", "-b:a", "192k"]
    }

    static func faststart(ext: String) -> [String] {
        ["mp4", "m4v", "mov"].contains(ext) ? ["-movflags", "+faststart"] : []
    }

    /// Scale filter that caps the shorter side at `limit` pixels and never enlarges.
    static func capShortSide(_ limit: Int) -> String {
        "scale='if(gt(iw,ih),-2,min(\(limit),iw))':'if(gt(iw,ih),min(\(limit),ih),-2)'"
    }

    // MARK: Compress

    static func compress(
        input: String, output: String, codec: VideoCodec, quality: VideoQuality,
        maxShortSide: Int?, removeAudio: Bool, hardware: Bool
    ) -> [String] {
        var args = ["-i", input, "-map", "0:v:0", "-map", "0:a:0?", "-sn", "-dn"]
        if let maxShortSide { args += ["-vf", capShortSide(maxShortSide)] }
        args += videoEncoder(codec, quality, hardware: hardware)
        args += removeAudio ? ["-an"] : ["-c:a", "aac", "-b:a", audioBitrate(quality)]
        return args + faststart(ext: "mp4") + [output]
    }

    // MARK: Convert

    /// `ext` is the target extension (mp4, mov, m4v, webm). Streams are copied when `copyWhenPossible`
    /// and the source codec fits the container.
    static func convert(
        input: String, output: String, ext: String, codec: VideoCodec, quality: VideoQuality,
        copyWhenPossible: Bool, sourceVideo: String?, sourceAudio: String?
    ) -> [String] {
        var args = ["-i", input, "-map", "0:v:0", "-map", "0:a:0?", "-sn", "-dn"]
        let level = VideoQuality.allCases.firstIndex(of: quality) ?? 1
        if copyWhenPossible, let sourceVideo, videoFits(sourceVideo, ext: ext) {
            args += ["-c:v", "copy"]
            if sourceVideo == "hevc", ext != "webm" { args += ["-tag:v", "hvc1"] }
        } else if ext == "webm" {
            args += ["-c:v", "libvpx-vp9", "-crf", ["28", "33", "38"][level], "-b:v", "0", "-row-mt", "1", "-cpu-used", "4", "-pix_fmt", "yuv420p"]
        } else {
            args += videoEncoder(codec, quality)
        }
        if sourceAudio == nil {
            args += ["-an"]
        } else if copyWhenPossible, let sourceAudio, audioFits(sourceAudio, ext: ext) {
            args += ["-c:a", "copy"]
        } else if ext == "webm" {
            args += ["-c:a", "libopus", "-b:a", audioBitrate(quality)]
        } else {
            args += ["-c:a", "aac", "-b:a", audioBitrate(quality)]
        }
        return args + faststart(ext: ext) + [output]
    }

    // MARK: Speed

    /// Splits a tempo change into `atempo` steps that each stay within 0.5...2.
    static func atempoChain(_ speed: Double) -> [Double] {
        var remaining = speed
        var steps: [Double] = []
        while remaining > 2 { steps.append(2); remaining /= 2 }
        while remaining < 0.5 { steps.append(0.5); remaining /= 0.5 }
        if abs(remaining - 1) > 0.0001 || steps.isEmpty { steps.append(remaining) }
        return steps
    }

    /// `sampleRate` is the source audio rate, or nil when there is no audio track.
    static func speed(
        input: String, output: String, ext: String, speed: Double,
        keepPitch: Bool, mute: Bool, sampleRate: Int?
    ) -> [String] {
        var args = ["-i", input, "-map", "0:v:0", "-map", "0:a:0?", "-sn", "-dn",
                    "-filter:v", "setpts=PTS/\(fmt(speed))"]
        args += videoEncoder(.h264, .high)
        if mute || sampleRate == nil {
            args += ["-an"]
        } else if keepPitch {
            args += ["-filter:a", atempoChain(speed).map { "atempo=\(fmt($0))" }.joined(separator: ","), "-c:a", "aac", "-b:a", "192k"]
        } else if let sampleRate {
            let shifted = Int((Double(sampleRate) * speed).rounded())
            args += ["-filter:a", "asetrate=\(shifted),aresample=\(sampleRate)", "-c:a", "aac", "-b:a", "192k"]
        }
        return args + faststart(ext: ext) + [output]
    }

    // MARK: Mute, trim

    static func mute(input: String, output: String) -> [String] {
        ["-i", input, "-map", "0:v", "-c", "copy", "-an", "-sn", "-dn", output]
    }

    /// `exact` re-encodes (H.264 + AAC) so the cut lands on the requested frame. Without it the streams are
    /// copied, and the cut snaps back to the keyframe before `start`.
    static func trim(input: String, output: String, start: Double, end: Double, exact: Bool = false) -> [String] {
        if exact {
            return ["-ss", VideoKit.seconds(start), "-i", input, "-t", VideoKit.seconds(end - start),
                    "-map", "0:v:0", "-map", "0:a:0?", "-sn", "-dn"]
                + videoEncoder(.h264, .high) + ["-c:a", "aac", "-b:a", "192k"] + faststart(ext: "mp4") + [output]
        }
        return ["-ss", VideoKit.seconds(start), "-i", input, "-t", VideoKit.seconds(end - start),
         "-map", "0:v", "-map", "0:a?", "-c", "copy", "-sn", "-dn", "-avoid_negative_ts", "make_zero", output]
    }

    // MARK: GIF

    /// `width` nil keeps the original width. `range` limits the conversion to (start, duration).
    static func gif(input: String, output: String, fps: Int, width: Int?, loopForever: Bool, range: (start: Double, duration: Double)?) -> [String] {
        var args: [String] = []
        if let range { args += ["-ss", VideoKit.seconds(range.start), "-t", VideoKit.seconds(range.duration)] }
        var chain = "fps=\(fps)"
        if let width { chain += ",scale='min(\(width),iw)':-1:flags=lanczos" }
        chain += ",split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle"
        return args + ["-i", input, "-filter_complex", chain, "-loop", loopForever ? "0" : "-1", output]
    }

    // MARK: Replace audio

    /// `originalVolume` 0...1; 0 (or a video without sound) drops the original audio.
    static func replaceAudio(
        video: String, audio: String, output: String, ext: String, videoDuration: Double,
        loop: Bool, originalVolume: Double, videoHasAudio: Bool
    ) -> [String] {
        var args = ["-i", video]
        if loop { args += ["-stream_loop", "-1"] }
        args += ["-i", audio]
        let pad = loop ? "anull" : "apad"
        if videoHasAudio && originalVolume > 0 {
            args += ["-filter_complex",
                     "[0:a:0]volume=\(fmt(originalVolume))[orig];[1:a:0]\(pad)[new];[orig][new]amix=inputs=2:duration=first:normalize=0[mix]",
                     "-map", "0:v:0", "-map", "[mix]"]
        } else {
            args += ["-filter_complex", "[1:a:0]\(pad)[new]", "-map", "0:v:0", "-map", "[new]"]
        }
        args += ["-c:v", "copy"]
        args += ext == "webm" ? ["-c:a", "libopus", "-b:a", "160k"] : ["-c:a", "aac", "-b:a", "192k"]
        return args + ["-t", VideoKit.seconds(videoDuration), "-sn", "-dn"] + faststart(ext: ext) + [output]
    }

    /// Short decimal without trailing zeros: 2, 0.5, 1.25.
    static func fmt(_ value: Double) -> String {
        var text = String(format: "%.4f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}
