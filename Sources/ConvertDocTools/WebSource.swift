import Foundation
import KitCore

/// Something the Web Page to PDF tool can render.
enum WebSource: Equatable {
    case remote(URL)
    case local(URL)

    var url: URL {
        switch self {
        case .remote(let url), .local(let url): url
        }
    }

    /// File name (without extension) for the PDF.
    var baseName: String {
        switch self {
        case .local(let url): return url.deletingPathExtension().lastPathComponent
        case .remote(let url):
            let path = url.pathComponents.filter { $0 != "/" }.last.map { ($0 as NSString).deletingPathExtension } ?? ""
            let raw = [url.host ?? "page", path].filter { !$0.isEmpty }.joined(separator: " - ")
            return raw.replacingOccurrences(of: #"[/:\\?*"<>|]"#, with: "-", options: .regularExpression)
        }
    }

    /// Parses pasted text: one address per line. Bare hosts get https://.
    static func parse(addresses text: String) -> (sources: [WebSource], invalid: [String]) {
        var sources: [WebSource] = []
        var invalid: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let candidate = trimmed.contains("://") ? trimmed : "https://" + trimmed
            if let url = URL(string: candidate), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
               let host = url.host, host.contains(".") || host == "localhost" {
                sources.append(.remote(url))
            } else {
                invalid.append(trimmed)
            }
        }
        return (sources, invalid)
    }

    /// Reads a dropped file: .html/.htm/.webarchive render directly, .webloc points to a web address.
    static func from(file url: URL) throws -> WebSource {
        guard url.pathExtension.lowercased() == "webloc" else { return .local(url) }
        let data = try Data(contentsOf: url)
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let text = plist["URL"] as? String, let target = URL(string: text), target.scheme?.hasPrefix("http") == true else {
            throw ToolError("\(url.lastPathComponent) does not contain a web address.")
        }
        return .remote(target)
    }
}
