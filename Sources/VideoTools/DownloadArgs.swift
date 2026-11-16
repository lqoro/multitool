import Foundation

enum DownloadFormat: String, CaseIterable, Identifiable {
    case best, p1080, p720, audio
    var id: String { rawValue }
    var title: String {
        switch self {
        case .best: "Best quality"
        case .p1080: "1080p"
        case .p720: "720p"
        case .audio: "Audio only (M4A)"
        }
    }
    var maxHeight: Int? {
        switch self {
        case .p1080: 1080
        case .p720: 720
        default: nil
        }
    }
}

/// Pure helpers for the yt-dlp command line.
enum DownloadArgs {
    /// Web links found in pasted text, in order, without duplicates.
    static func links(in text: String) -> [URL] {
        var seen = Set<String>()
        return text.split(whereSeparator: { $0.isWhitespace || $0 == "," }).compactMap { token in
            let raw = String(token).trimmingCharacters(in: CharacterSet(charactersIn: "<>\"'()"))
            guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https", url.host?.isEmpty == false,
                  seen.insert(raw).inserted else { return nil }
            return url
        }
    }

    /// yt-dlp format selector. With `preferH264`, H.264 video and AAC audio are tried first so the
    /// result plays in QuickTime; any other codec is the fallback.
    static func formatSelector(_ format: DownloadFormat, preferH264: Bool) -> String {
        if format == .audio { return "ba[ext=m4a]/ba/b" }
        let cap = format.maxHeight.map { "[height<=\($0)]" } ?? ""
        let any = "bv*\(cap)+ba/b\(cap)"
        guard preferH264 else { return any }
        return "bv*\(cap)[vcodec^=avc1]+ba[ext=m4a]/b\(cap)[vcodec^=avc1]/\(any)"
    }

    static func arguments(url: URL, folder: URL, format: DownloadFormat, preferH264: Bool, ffmpegFolder: String?) -> [String] {
        var args = [
            "--newline", "--no-playlist", "--no-mtime", "--no-part",
            "-f", formatSelector(format, preferH264: preferH264),
            "-o", folder.appendingPathComponent("%(title).150B [%(id)s].%(ext)s").path,
        ]
        if let ffmpegFolder { args += ["--ffmpeg-location", ffmpegFolder] }
        if format == .audio {
            args += ["-x", "--audio-format", "m4a"]
        } else {
            args += ["--merge-output-format", "mp4", "--remux-video", "mp4"]
        }
        return args + ["--", url.absoluteString]
    }

    /// 0...1 from a yt-dlp progress line such as "[download]  42.7% of 10.00MiB at ...".
    static func parseProgress(_ line: String) -> Double? {
        guard line.hasPrefix("[download]"),
              let range = line.range(of: #"(\d+(?:\.\d+)?)%"#, options: .regularExpression) else { return nil }
        return Double(line[range].dropLast()).map { min(max($0 / 100, 0), 1) }
    }

    /// A short, readable reason from yt-dlp's error output.
    static func errorMessage(_ output: String) -> String {
        let lines = output.split(whereSeparator: \.isNewline).map(String.init)
        if let error = lines.last(where: { $0.hasPrefix("ERROR:") }) {
            return error.dropFirst("ERROR:".count).trimmingCharacters(in: .whitespaces)
        }
        return lines.suffix(2).joined(separator: "\n")
    }
}
