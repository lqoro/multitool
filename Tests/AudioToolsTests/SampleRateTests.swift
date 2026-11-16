import Testing
import Foundation
@testable import AudioTools

struct SampleRateTests {
    private let source = AudioStreamInfo(codec: "flac", sampleRate: 96000, channels: 2, bitDepth: 24, bitrate: 0)
    private let url = URL(fileURLWithPath: "/tmp/in.flac")

    @Test func mp3OffersNothingAbove48k() {
        #expect(AudioArgs.sampleRates(for: .mp3).max() == 48000)
        #expect(AudioArgs.sampleRates(for: .wav).contains(96000))
    }

    @Test func mp3ClampsRequestedAndSourceRate() {
        let requested = AudioArgs.convert(input: url, output: url, format: .mp3, bitrate: 192, sampleRate: 96000, source: source)
        #expect(requested.joined(separator: " ").contains("-ar 48000"))
        let inherited = AudioArgs.convert(input: url, output: url, format: .mp3, bitrate: 192, sampleRate: nil, source: source)
        #expect(inherited.joined(separator: " ").contains("-ar 48000"))
        let wav = AudioArgs.convert(input: url, output: url, format: .wav, bitrate: 192, sampleRate: 96000, source: source)
        #expect(wav.joined(separator: " ").contains("-ar 96000"))
    }
}
