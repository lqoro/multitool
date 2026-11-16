import Testing
import Foundation
import AVFoundation
@testable import AudioTools

private let input = URL(fileURLWithPath: "/tmp/in/My Song.mp3")
private let output = URL(fileURLWithPath: "/tmp/out/My Song.m4a")

@Test func registryHasUniqueIDs() async {
    let ids = await MainActor.run { AudioTools.all.map(\.id) }
    #expect(Set(ids).count == ids.count)
}

@Test func registryListsToolsInOrder() async {
    let tools = await MainActor.run { AudioTools.all.map { [$0.id, $0.name, $0.category.rawValue] } }
    #expect(tools == [
        ["audio.cleanup", "Clean Up Audio", "audio"],
        ["audio.record", "Record Audio", "audio"],
        ["audio.trim", "Trim Audio", "audio"],
        ["audio.extract", "Extract Audio", "audio"],
        ["audio.convert", "Convert Audio", "audio"],
    ])
}

// MARK: Stream info

@Test func parsesFirstAudioStreamFromProbeJSON() {
    let json = Data("""
    {"streams":[{"codec_type":"video","codec_name":"h264"},
    {"codec_type":"audio","codec_name":"flac","sample_rate":"96000","channels":2,"bits_per_sample":0,"bits_per_raw_sample":"24","bit_rate":"2800000"}]}
    """.utf8)
    let info = AudioStreamInfo.parse(json)
    #expect(info == AudioStreamInfo(codec: "flac", sampleRate: 96000, channels: 2, bitDepth: 24, bitrate: 2_800_000))
    #expect(info.isHighBitDepth)
}

@Test func streamInfoIsEmptyForUnreadableJSON() {
    #expect(AudioStreamInfo.parse(Data("nope".utf8)) == AudioStreamInfo())
    #expect(AudioStreamInfo.parse(Data(#"{"streams":[{"codec_type":"video"}]}"#.utf8)) == AudioStreamInfo())
}

// MARK: Encoders

@Test func encoderPicksCodecAndBitrateForLossyFormats() {
    #expect(AudioArgs.encoder(for: .mp3, bitrate: 320, highBitDepth: false) == ["-c:a", "libmp3lame", "-b:a", "320k"])
    #expect(AudioArgs.encoder(for: .m4a, bitrate: 128, highBitDepth: true) == ["-c:a", "aac", "-b:a", "128k"])
}

@Test func losslessEncodersKeep24BitSources() {
    #expect(AudioArgs.encoder(for: .wav, bitrate: 192, highBitDepth: false) == ["-c:a", "pcm_s16le"])
    #expect(AudioArgs.encoder(for: .wav, bitrate: 192, highBitDepth: true) == ["-c:a", "pcm_s24le"])
    #expect(AudioArgs.encoder(for: .aiff, bitrate: 192, highBitDepth: true) == ["-c:a", "pcm_s24be"])
    #expect(AudioArgs.encoder(for: .flac, bitrate: 192, highBitDepth: true).contains("s32"))
    #expect(AudioArgs.encoder(for: .flac, bitrate: 192, highBitDepth: false).contains("s16"))
}

@Test func matchedBitratePicksNearestOfferedValue() {
    #expect(AudioArgs.matchedBitrate(0) == 192)
    #expect(AudioArgs.matchedBitrate(64_000) == 128)
    #expect(AudioArgs.matchedBitrate(250_000) == 256)
    #expect(AudioArgs.matchedBitrate(1_411_000) == 320)
}

@Test func keepingEncoderFallsBackToM4AForUnknownFormats() {
    let source = AudioStreamInfo(codec: "wmav2", bitrate: 128_000)
    let kept = AudioArgs.encoder(keeping: "WMA", source: source)
    #expect(kept.ext == "m4a")
    #expect(kept.args == ["-c:a", "aac", "-b:a", "128k"])
    #expect(AudioArgs.encoder(keeping: "m4a", source: AudioStreamInfo(codec: "alac")).args == ["-c:a", "alac"])
    #expect(AudioArgs.encoder(keeping: "aif", source: AudioStreamInfo(bitDepth: 24)).args == ["-c:a", "pcm_s24be"])
    #expect(AudioArgs.encoder(keeping: "opus", source: source).args.contains("libopus"))
}

// MARK: Convert / extract

@Test func convertBuildsFullCommandLine() {
    let args = AudioArgs.convert(input: input, output: output, format: .m4a, bitrate: 256, sampleRate: 44100, source: AudioStreamInfo())
    #expect(args == ["-i", "/tmp/in/My Song.mp3", "-vn", "-map_metadata", "0", "-c:a", "aac", "-b:a", "256k", "-ar", "44100", "/tmp/out/My Song.m4a"])
}

@Test func convertLeavesSampleRateAloneWhenOriginal() {
    let args = AudioArgs.convert(input: input, output: output, format: .wav, bitrate: 192, sampleRate: nil, source: AudioStreamInfo(bitDepth: 24))
    #expect(!args.contains("-ar"))
    #expect(args.contains("pcm_s24le"))
}

@Test func extractCopiesOnlyMatchingCodecs() {
    #expect(AudioArgs.canCopy(codec: "aac", to: .m4a))
    #expect(AudioArgs.canCopy(codec: "mp3", to: .mp3))
    #expect(!AudioArgs.canCopy(codec: "aac", to: .mp3))
    #expect(!AudioArgs.canCopy(codec: "pcm_s16le", to: .wav))
    #expect(!AudioArgs.canCopy(codec: nil, to: .m4a))
}

@Test func extractArgsUseStreamCopyWhenPossible() {
    let video = URL(fileURLWithPath: "/tmp/clip.mp4")
    let copy = AudioArgs.extract(input: video, output: output, format: .m4a, bitrate: 192, source: AudioStreamInfo(codec: "aac"))
    #expect(copy == ["-i", "/tmp/clip.mp4", "-vn", "-map", "0:a:0", "-c:a", "copy", "/tmp/out/My Song.m4a"])
    let encode = AudioArgs.extract(input: video, output: output, format: .mp3, bitrate: 320, source: AudioStreamInfo(codec: "aac"))
    #expect(encode == ["-i", "/tmp/clip.mp4", "-vn", "-map", "0:a:0", "-c:a", "libmp3lame", "-b:a", "320k", "/tmp/out/My Song.m4a"])
}

// MARK: Clean up

@Test func cleanupFilterReflectsStrength() {
    func filter(_ strength: NoiseStrength) -> String {
        AudioArgs.cleanupFilter(CleanupOptions(strength: strength, cutRumbleAndHiss: false), isVideo: false, outputRate: 44100)
    }
    #expect(filter(.light) == "afftdn=nr=6:nf=-50:tn=1")
    #expect(filter(.medium) == "afftdn=nr=12:nf=-40:tn=1")
    #expect(filter(.strong) == "afftdn=nr=24:nf=-30:tn=1")
}

@Test func cleanupFilterChainsEveryOptionInOrder() {
    let options = CleanupOptions(strength: .medium, cutRumbleAndHiss: true, evenLoudness: true, removeSilences: true)
    let parts = AudioArgs.cleanupFilter(options, isVideo: false, outputRate: 44100).split(separator: ",").map { $0.prefix { $0 != "=" } }
    #expect(parts == ["highpass", "lowpass", "afftdn", "silenceremove", "loudnorm", "aresample"])
    #expect(AudioArgs.cleanupFilter(options, isVideo: false, outputRate: 44100).contains("loudnorm=I=-16"))
    #expect(AudioArgs.cleanupFilter(options, isVideo: false, outputRate: 44100).hasSuffix("aresample=44100"))
}

@Test func cleanupNeverRemovesSilencesFromVideo() {
    let options = CleanupOptions(removeSilences: true)
    #expect(!AudioArgs.cleanupFilter(options, isVideo: true, outputRate: 48000).contains("silenceremove"))
}

@Test func cleanupCopiesPictureForVideo() {
    let video = URL(fileURLWithPath: "/tmp/clip.mov")
    let out = URL(fileURLWithPath: "/tmp/out/clip cleaned.mov")
    let args = AudioArgs.cleanup(input: video, output: out, options: CleanupOptions(), isVideo: true, source: AudioStreamInfo(sampleRate: 44100))
    #expect(Array(args.prefix(8)) == ["-i", "/tmp/clip.mov", "-map", "0:v", "-map", "0:a:0", "-c:v", "copy"])
    #expect(Array(args.suffix(5)) == ["-c:a", "aac", "-b:a", "192k", "/tmp/out/clip cleaned.mov"])
    #expect(AudioArgs.cleanupExtension(for: video, isVideo: true, source: AudioStreamInfo()) == "mov")
}

@Test func cleanupUsesOpusAt48kForWebM() {
    let out = URL(fileURLWithPath: "/tmp/out/clip cleaned.webm")
    let args = AudioArgs.cleanup(
        input: URL(fileURLWithPath: "/tmp/clip.webm"), output: out, options: CleanupOptions(evenLoudness: true),
        isVideo: true, source: AudioStreamInfo(sampleRate: 44100)
    )
    #expect(args.contains("libopus"))
    #expect(args.contains { $0.hasSuffix("aresample=48000") })
}

@Test func cleanupKeepsAudioFormat() {
    let wav = URL(fileURLWithPath: "/tmp/voice.wav")
    let source = AudioStreamInfo(sampleRate: 44100, bitDepth: 24)
    #expect(AudioArgs.cleanupExtension(for: wav, isVideo: false, source: source) == "wav")
    let args = AudioArgs.cleanup(input: wav, output: URL(fileURLWithPath: "/tmp/o.wav"), options: CleanupOptions(), isVideo: false, source: source)
    #expect(args.contains("-vn") && args.contains("pcm_s24le") && !args.contains("-c:v"))
    #expect(AudioArgs.cleanupExtension(for: URL(fileURLWithPath: "/tmp/a.wma"), isVideo: false, source: source) == "m4a")
}

// MARK: Trim

@Test func trimFilterPlacesFades() {
    #expect(AudioArgs.trimFilter(length: 20, fadeIn: nil, fadeOut: nil) == nil)
    #expect(AudioArgs.trimFilter(length: 20, fadeIn: 2, fadeOut: nil) == "afade=t=in:st=0:d=2.000")
    #expect(AudioArgs.trimFilter(length: 20, fadeIn: 2, fadeOut: 5) == "afade=t=in:st=0:d=2.000,afade=t=out:st=15.000:d=5.000")
}

@Test func trimFilterShortensFadesThatDoNotFit() {
    #expect(AudioArgs.trimFilter(length: 4, fadeIn: 10, fadeOut: 10) == "afade=t=in:st=0:d=2.000,afade=t=out:st=2.000:d=2.000")
    #expect(AudioArgs.trimFilter(length: 4, fadeIn: nil, fadeOut: 10) == "afade=t=out:st=0.000:d=4.000")
}

@Test func trimCopiesLossyAudioWhenThereAreNoFades() {
    let args = AudioArgs.trim(input: input, output: URL(fileURLWithPath: "/tmp/o.mp3"), start: 1.5, end: 4, fadeIn: nil, fadeOut: nil, source: AudioStreamInfo(codec: "mp3"))
    #expect(args == ["-ss", "1.500", "-i", "/tmp/in/My Song.mp3", "-t", "2.500", "-vn", "-map", "0:a:0", "-c:a", "copy", "/tmp/o.mp3"])
}

@Test func trimReencodesForFadesAndLosslessFormats() {
    let source = AudioStreamInfo(codec: "mp3", bitrate: 256_000)
    let faded = AudioArgs.trim(input: input, output: URL(fileURLWithPath: "/tmp/o.mp3"), start: 0, end: 10, fadeIn: 1, fadeOut: nil, source: source)
    #expect(Array(faded.suffix(7)) == ["-af", "afade=t=in:st=0:d=1.000", "-c:a", "libmp3lame", "-b:a", "256k", "/tmp/o.mp3"])
    let wav = AudioArgs.trim(input: URL(fileURLWithPath: "/tmp/a.wav"), output: URL(fileURLWithPath: "/tmp/o.wav"), start: 0, end: 1, fadeIn: nil, fadeOut: nil, source: AudioStreamInfo())
    #expect(wav.contains("pcm_s16le") && !wav.contains("copy"))
    let unknown = AudioArgs.trim(input: URL(fileURLWithPath: "/tmp/a.wma"), output: URL(fileURLWithPath: "/tmp/o.m4a"), start: 0, end: 1, fadeIn: nil, fadeOut: nil, source: AudioStreamInfo())
    #expect(unknown.contains("aac") && !unknown.contains("copy"))
}

// MARK: Waveform and time codes

@Test func waveformPeaksTakeLoudestSamplePerBucket() {
    let samples: [Int16] = [0, 16384, -32768, 100, 0, 0, 8192, -4096]
    let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }
    let peaks = Waveform.peaks(pcm16: data, buckets: 4)
    #expect(peaks.count == 4)
    #expect(abs(peaks[0] - 0.5) < 0.001)
    #expect(peaks[1] == 1)
    #expect(peaks[2] == 0)
    #expect(abs(peaks[3] - 0.25) < 0.001)
}

@Test func waveformPeaksHandleEmptyAndTinyInput() {
    #expect(Waveform.peaks(pcm16: Data(), buckets: 10).isEmpty)
    #expect(Waveform.peaks(pcm16: Data([0, 64]), buckets: 0).isEmpty)
    #expect(Waveform.peaks(pcm16: Data([0, 64, 0, 64, 7]), buckets: 10).count == 2)
}

@Test func timeCodeFormats() {
    #expect(TimeCode.format(0) == "0:00.0")
    #expect(TimeCode.format(65.34) == "1:05.3")
    #expect(TimeCode.format(59.96) == "1:00.0")
    #expect(TimeCode.format(3725.5) == "1:02:05.5")
    #expect(TimeCode.format(-3) == "0:00.0")
}

@Test func timeCodeParses() {
    #expect(TimeCode.parse("75") == 75)
    #expect(TimeCode.parse(" 1:15.5 ") == 75.5)
    #expect(TimeCode.parse("1:01:15") == 3675)
    #expect(TimeCode.parse("0:07,5") == 7.5)
    #expect(TimeCode.parse("") == nil)
    #expect(TimeCode.parse("abc") == nil)
    #expect(TimeCode.parse("1:-5") == nil)
    #expect(TimeCode.parse("1:2:3:4") == nil)
}

// MARK: Recorder

@Test func recorderSettingsMatchFormatAndChannels() throws {
    let m4a = RecorderSettings.settings(format: .m4a, stereo: false)
    #expect(m4a[AVFormatIDKey] as? Int == Int(kAudioFormatMPEG4AAC))
    #expect(m4a[AVNumberOfChannelsKey] as? Int == 1)
    let wav = RecorderSettings.settings(format: .wav, stereo: true)
    #expect(wav[AVFormatIDKey] as? Int == Int(kAudioFormatLinearPCM))
    #expect(wav[AVNumberOfChannelsKey] as? Int == 2)
    #expect(wav[AVLinearPCMBitDepthKey] as? Int == 16)
    // The settings must describe formats Core Audio can actually write.
    for (format, stereo) in [(RecordFormat.m4a, false), (.m4a, true), (.wav, false), (.wav, true)] {
        let settings = RecorderSettings.settings(format: format, stereo: stereo)
        #expect(AVAudioFormat(settings: settings) != nil)
    }
}

@Test func meterLevelMapsDecibelsToUnitRange() {
    #expect(RecorderSettings.meterLevel(decibels: 0) == 1)
    #expect(RecorderSettings.meterLevel(decibels: 6) == 1)
    #expect(RecorderSettings.meterLevel(decibels: -25) == 0.5)
    #expect(RecorderSettings.meterLevel(decibels: -160) == 0)
    #expect(RecorderSettings.meterLevel(decibels: -.infinity) == 0)
}

@Test func clockFormatsElapsedTime() {
    #expect(RecorderSettings.clock(0) == "0:00")
    #expect(RecorderSettings.clock(7.9) == "0:07")
    #expect(RecorderSettings.clock(754) == "12:34")
    #expect(RecorderSettings.clock(3723) == "1:02:03")
}
