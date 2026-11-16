import SwiftUI
import KitCore

/// Registry for this module. Add one `Tool` per tool; keep each tool's view in its own file.
public enum AudioTools {
    @MainActor public static var all: [Tool] {
        [
            Tool(
                id: "audio.cleanup", name: "Clean Up Audio",
                summary: "Reduce background noise and hum in recordings and videos.",
                category: .audio, symbol: "wand.and.sparkles",
                keywords: ["noise", "denoise", "hum", "hiss", "rumble", "loudness", "silence", "podcast", "voice"]
            ) { CleanUpAudioView() },
            Tool(
                id: "audio.record", name: "Record Audio",
                summary: "Record from the microphone, then turn it into text on this Mac.",
                category: .audio, symbol: "mic",
                keywords: ["voice", "memo", "microphone", "recorder", "transcribe", "dictation", "m4a", "wav"]
            ) { RecordAudioView() },
            Tool(
                id: "audio.trim", name: "Trim Audio",
                summary: "Keep just the part of a song or recording you want.",
                category: .audio, symbol: "scissors",
                keywords: ["cut", "clip", "ringtone", "fade", "shorten", "waveform", "mp3"]
            ) { TrimAudioView() },
            Tool(
                id: "audio.extract", name: "Extract Audio",
                summary: "Save a video's soundtrack as an audio file.",
                category: .audio, symbol: "film.stack",
                keywords: ["video", "soundtrack", "mp4 to mp3", "rip", "m4a", "wav", "flac"]
            ) { ExtractAudioView() },
            Tool(
                id: "audio.convert", name: "Convert Audio",
                summary: "Change audio files to MP3, M4A, WAV, FLAC or AIFF.",
                category: .audio, symbol: "arrow.triangle.2.circlepath",
                keywords: ["mp3", "m4a", "aac", "wav", "flac", "aiff", "bitrate", "sample rate", "format"]
            ) { ConvertAudioView() },
        ]
    }
}
