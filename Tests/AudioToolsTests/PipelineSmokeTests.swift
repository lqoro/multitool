import Testing
import Foundation
import KitCore
@testable import AudioTools

/// Runs every real ffmpeg pipeline against 2-second generated files. Skipped when ffmpeg is missing.
@Suite(.enabled(if: FFmpeg.isInstalled), .serialized)
struct PipelineSmokeTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AudioToolsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Generates a 2 s, 440 Hz stereo sine wave (plus a test picture for video containers).
    private func fixture(_ name: String, _ codecArgs: [String], video: Bool = false) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        var args = ["-f", "lavfi", "-i", "sine=frequency=440:duration=2:sample_rate=44100", "-ac", "2"]
        if video { args = ["-f", "lavfi", "-i", "testsrc=duration=2:size=160x120:rate=10"] + args + ["-c:v", "mpeg4"] }
        try await FFmpeg.run(args + codecArgs + [url.path])
        return url
    }

    private func audio(_ url: URL) async throws -> (info: MediaInfo, stream: AudioStreamInfo) {
        let info = try await FFmpeg.probe(url)
        return (info, AudioStreamInfo.parse(info.rawJSON))
    }

    private func cleanUpTemp() { try? FileManager.default.removeItem(at: folder) }

    @Test func convertsToEveryFormat() async throws {
        defer { cleanUpTemp() }
        let wav = try await fixture("tone.wav", ["-c:a", "pcm_s16le"])
        let expected: [AudioFormat: String] = [.mp3: "mp3", .m4a: "aac", .wav: "pcm_s16le", .flac: "flac", .aiff: "pcm_s16be"]
        for format in AudioFormat.allCases {
            let out = try await AudioJobs.convert(wav, into: folder, format: format, bitrate: 128, sampleRate: nil)
            let (info, stream) = try await audio(out)
            #expect(out.pathExtension == format.ext)
            #expect(stream.codec == expected[format])
            #expect(stream.sampleRate == 44100)
            #expect(abs(info.duration - 2) < 0.15)
        }
    }

    @Test func convertKeeps24BitAndChangesSampleRate() async throws {
        defer { cleanUpTemp() }
        let wav24 = try await fixture("tone24.wav", ["-c:a", "pcm_s24le"])
        let flac = try await AudioJobs.convert(wav24, into: folder, format: .flac, bitrate: 192, sampleRate: 48000)
        let flacStream = try await audio(flac).stream
        #expect(flacStream.bitDepth == 24)
        #expect(flacStream.sampleRate == 48000)
        let aiff = try await AudioJobs.convert(flac, into: folder, format: .aiff, bitrate: 192, sampleRate: nil)
        #expect(try await audio(aiff).stream.codec == "pcm_s24be")
        let wav = try await AudioJobs.convert(flac, into: folder, format: .wav, bitrate: 192, sampleRate: nil)
        #expect(try await audio(wav).stream.codec == "pcm_s24le")
        #expect(wav.lastPathComponent == "tone24 2.wav" || wav.lastPathComponent == "tone24.wav")
        #expect(wav != wav24)
    }

    @Test func convertReportsProgressAndRejectsFilesWithoutAudio() async throws {
        defer { cleanUpTemp() }
        let wav = try await fixture("tone.wav", ["-c:a", "pcm_s16le"])
        let last = Box()
        _ = try await AudioJobs.convert(wav, into: folder, format: .mp3, bitrate: 192, sampleRate: nil) { last.value = $0 }
        #expect(last.value == 1)

        let silent = folder.appendingPathComponent("silent.mp4")
        try await FFmpeg.run(["-f", "lavfi", "-i", "testsrc=duration=1:size=160x120:rate=10", "-c:v", "mpeg4", silent.path])
        await #expect(throws: ToolError.self) {
            try await AudioJobs.extract(silent, into: folder, format: .mp3, bitrate: 192)
        }
    }

    @Test func extractCopiesMatchingCodecAndEncodesOthers() async throws {
        defer { cleanUpTemp() }
        let video = try await fixture("clip.mp4", ["-c:a", "aac", "-b:a", "96k"], video: true)
        let source = try await audio(video)

        let m4a = try await AudioJobs.extract(video, into: folder, format: .m4a, bitrate: 320)
        let copied = try await audio(m4a)
        #expect(copied.stream.codec == "aac")
        #expect(!copied.info.hasVideo)
        // A stream copy keeps the source bitrate instead of the requested 320 kbps.
        #expect(abs(copied.stream.bitrate - source.stream.bitrate) < 8000)

        let expected: [AudioFormat: String] = [.mp3: "mp3", .wav: "pcm_s16le", .flac: "flac"]
        for (format, codec) in expected {
            let out = try await AudioJobs.extract(video, into: folder, format: format, bitrate: 128)
            let result = try await audio(out)
            #expect(result.stream.codec == codec)
            #expect(abs(result.info.duration - 2) < 0.15)
        }

        let mkv = try await fixture("clip.mkv", ["-c:a", "libmp3lame"], video: true)
        let mp3 = try await AudioJobs.extract(mkv, into: folder, format: .mp3, bitrate: 128)
        #expect(try await audio(mp3).stream.codec == "mp3")
    }

    @Test func cleansUpAudioWithEveryOption() async throws {
        defer { cleanUpTemp() }
        let wav = try await fixture("voice.wav", ["-c:a", "pcm_s16le"])
        for strength in NoiseStrength.allCases {
            let options = CleanupOptions(strength: strength, cutRumbleAndHiss: true, evenLoudness: true, removeSilences: true)
            let out = try await AudioJobs.cleanUp(wav, into: folder, options: options)
            let result = try await audio(out)
            #expect(out.lastPathComponent.hasPrefix("voice cleaned"))
            #expect(result.stream.codec == "pcm_s16le")
            #expect(result.stream.sampleRate == 44100)
            #expect(abs(result.info.duration - 2) < 0.2)
        }
        let mp3 = try await fixture("voice.mp3", ["-c:a", "libmp3lame", "-b:a", "128k"])
        let cleaned = try await AudioJobs.cleanUp(mp3, into: folder, options: CleanupOptions())
        #expect(try await audio(cleaned).stream.codec == "mp3")
    }

    @Test func cleanUpRemovesSilenceFromAudio() async throws {
        defer { cleanUpTemp() }
        // 1 s tone, 2 s silence, 1 s tone.
        let gappy = folder.appendingPathComponent("gappy.wav")
        try await FFmpeg.run([
            "-f", "lavfi", "-i", "sine=frequency=440:duration=1", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono:d=2",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=1",
            "-filter_complex", "[0][1][2]concat=n=3:v=0:a=1", "-t", "4", gappy.path,
        ])
        let kept = try await AudioJobs.cleanUp(gappy, into: folder, options: CleanupOptions(removeSilences: false))
        let cut = try await AudioJobs.cleanUp(gappy, into: folder, options: CleanupOptions(removeSilences: true))
        #expect(abs(try await audio(kept).info.duration - 4) < 0.2)
        #expect(try await audio(cut).info.duration < 3.2)
    }

    @Test func cleanUpVideoCopiesPictureAndKeepsLength() async throws {
        defer { cleanUpTemp() }
        let video = try await fixture("talk.mp4", ["-c:a", "aac"], video: true)
        let options = CleanupOptions(strength: .strong, cutRumbleAndHiss: true, evenLoudness: true, removeSilences: true)
        let out = try await AudioJobs.cleanUp(video, into: folder, options: options)
        let result = try await audio(out)
        #expect(out.pathExtension == "mp4")
        #expect(result.info.videoCodec == "mpeg4")
        #expect(result.stream.codec == "aac")
        #expect(result.stream.sampleRate == 44100)
        #expect(abs(result.info.duration - 2) < 0.2)
    }

    @Test func trimsWithAndWithoutFades() async throws {
        defer { cleanUpTemp() }
        let mp3 = try await fixture("song.mp3", ["-c:a", "libmp3lame", "-b:a", "128k"])
        let copied = try await AudioJobs.trim(mp3, into: folder, start: 0.5, end: 1.5, fadeIn: nil, fadeOut: nil)
        let copiedResult = try await audio(copied)
        #expect(copied.lastPathComponent == "song trimmed.mp3")
        #expect(copiedResult.stream.codec == "mp3")
        #expect(abs(copiedResult.info.duration - 1) < 0.15)

        let faded = try await AudioJobs.trim(mp3, into: folder, start: 0.25, end: 1.75, fadeIn: 0.5, fadeOut: 0.5)
        #expect(abs(try await audio(faded).info.duration - 1.5) < 0.15)

        let wav = try await fixture("take.wav", ["-c:a", "pcm_s24le"])
        let wavOut = try await AudioJobs.trim(wav, into: folder, start: 1, end: 2, fadeIn: 10, fadeOut: 10)
        let wavResult = try await audio(wavOut)
        #expect(wavResult.stream.codec == "pcm_s24le")
        #expect(abs(wavResult.info.duration - 1) < 0.01)

        let m4a = try await fixture("memo.m4a", ["-c:a", "aac"])
        let m4aOut = try await AudioJobs.trim(m4a, into: folder, start: 0.5, end: 1.5, fadeIn: nil, fadeOut: nil)
        #expect(abs(try await audio(m4aOut).info.duration - 1) < 0.15)

        await #expect(throws: ToolError.self) {
            try await AudioJobs.trim(mp3, into: folder, start: 1, end: 1, fadeIn: nil, fadeOut: nil)
        }
    }

    @Test func fadeInStartsQuiet() async throws {
        defer { cleanUpTemp() }
        let wav = try await fixture("loud.wav", ["-c:a", "pcm_s16le"])
        let out = try await AudioJobs.trim(wav, into: folder, start: 0, end: 2, fadeIn: 1, fadeOut: nil)
        let peaks = try await AudioJobs.waveform(of: out, buckets: 10).peaks
        #expect(peaks.count == 10)
        #expect(peaks[0] < peaks[9] * 0.3)
    }

    @Test func waveformMatchesSignal() async throws {
        defer { cleanUpTemp() }
        let wav = try await fixture("tone.wav", ["-c:a", "pcm_s16le"])
        let wave = try await AudioJobs.waveform(of: wav, buckets: 50)
        #expect(abs(wave.duration - 2) < 0.05)
        #expect(wave.peaks.count == 50)
        // lavfi's sine source has an amplitude of 1/8.
        #expect(wave.peaks.allSatisfy { $0 > 0.08 && $0 < 0.2 })
    }
}

private final class Box: @unchecked Sendable {
    var value = 0.0
}
