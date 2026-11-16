import CryptoKit
import Foundation
import KitCore

enum HashAlgorithm: String, CaseIterable, Identifiable {
    case md5 = "MD5", sha1 = "SHA-1", sha256 = "SHA-256", sha384 = "SHA-384", sha512 = "SHA-512"
    var id: String { rawValue }
    var hexLength: Int {
        switch self {
        case .md5: 32
        case .sha1: 40
        case .sha256: 64
        case .sha384: 96
        case .sha512: 128
        }
    }
}

typealias Digests = [HashAlgorithm: String]

/// Feeds the same bytes to all five hash functions in one pass.
struct MultiHasher {
    private var md5 = Insecure.MD5()
    private var sha1 = Insecure.SHA1()
    private var sha256 = SHA256()
    private var sha384 = SHA384()
    private var sha512 = SHA512()

    mutating func update(_ data: Data) {
        md5.update(data: data)
        sha1.update(data: data)
        sha256.update(data: data)
        sha384.update(data: data)
        sha512.update(data: data)
    }

    /// Lowercase hex for every algorithm.
    func finalize() -> Digests {
        func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
            digest.map { String(format: "%02x", $0) }.joined()
        }
        return [
            .md5: hex(md5.finalize()), .sha1: hex(sha1.finalize()), .sha256: hex(sha256.finalize()),
            .sha384: hex(sha384.finalize()), .sha512: hex(sha512.finalize()),
        ]
    }
}

enum HashLogic {
    static let chunkSize = 4 * 1024 * 1024

    enum Comparison: Equatable {
        case empty
        /// The pasted text does not contain a hash of a known length.
        case unreadable
        case match(HashAlgorithm)
        case noMatch
    }

    static func hashes(of data: Data) -> Digests {
        var hasher = MultiHasher()
        hasher.update(data)
        return hasher.finalize()
    }

    /// Streams the file in 4 MB chunks, off the main thread. Cancelling the task throws `CancellationError`.
    static func hashFile(_ url: URL, progress: @Sendable (Double) -> Void = { _ in }) async throws -> Digests {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let total = max(Files.size(url), 1)
        var hasher = MultiHasher()
        var done: Int64 = 0
        while true {
            try Task.checkCancellation()
            let finished: Bool = try autoreleasepool {
                guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else { return true }
                hasher.update(chunk)
                done += Int64(chunk.count)
                return false
            }
            if finished { break }
            progress(min(Double(done) / Double(total), 1))
        }
        return hasher.finalize()
    }

    /// Pulls a hex hash out of pasted text: `shasum` output, `sha256:` prefixes, BSD `SHA256 (file) = …`,
    /// capitals, and hex split by spaces or colons. Returns lowercase hex, or nil.
    static func normalizeExpected(_ text: String) -> String? {
        let lengths = Set(HashAlgorithm.allCases.map(\.hexLength))
        func hash(_ candidate: String) -> String? {
            let lower = candidate.lowercased()
            return lengths.contains(lower.count) && lower.allSatisfy({ $0.isASCII && $0.isHexDigit }) ? lower : nil
        }
        let tokens = text.split { $0.isWhitespace || "=()".contains($0) }.map(String.init)
        for token in tokens {
            if let found = hash(token) ?? hash(token.replacingOccurrences(of: ":", with: "")) { return found }
            if let colon = token.firstIndex(of: ":"), let found = hash(String(token[token.index(after: colon)...])) { return found }
        }
        return hash(text.filter { !$0.isWhitespace && $0 != ":" && $0 != "-" })
    }

    static func compare(expected: String, with digests: Digests) -> Comparison {
        guard !expected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .empty }
        guard let wanted = normalizeExpected(expected) else { return .unreadable }
        if let hit = HashAlgorithm.allCases.first(where: { digests[$0] == wanted }) { return .match(hit) }
        return .noMatch
    }

    /// "MD5: …" lines for Copy All.
    static func report(_ digests: Digests, uppercase: Bool) -> String {
        HashAlgorithm.allCases.compactMap { algorithm in
            digests[algorithm].map { "\(algorithm.rawValue): \(uppercase ? $0.uppercased() : $0)" }
        }.joined(separator: "\n")
    }
}
