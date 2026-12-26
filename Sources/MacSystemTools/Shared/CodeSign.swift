import Foundation
import KitCore

/// What `codesign -dv --verbose=2` says about a binary or bundle.
struct SignatureInfo: Equatable {
    enum Kind: Equatable { case unsigned, adHoc, apple, appStore, developerID, development, other }

    var identifier: String?
    var teamID: String?
    var authorities: [String] = []
    var isSigned = false
    var isAdHoc = false
    var hasStapledTicket = false

    var kind: Kind {
        guard isSigned else { return .unsigned }
        if isAdHoc { return .adHoc }
        guard let leaf = authorities.first else { return .other }
        if leaf == "Software Signing" || leaf == "macOS Software Signing" { return .apple }
        if leaf.hasPrefix("Apple Mac OS Application Signing") || leaf.hasPrefix("Apple iPhone OS Application Signing") { return .appStore }
        if leaf.hasPrefix("Developer ID Application") { return .developerID }
        if leaf.hasPrefix("Apple Development") || leaf.hasPrefix("Mac Developer") { return .development }
        return .other
    }

    /// Human-readable signer, e.g. "Rectangle Ltd (ABCDE12345)".
    var developer: String {
        switch kind {
        case .unsigned: return "Unsigned"
        case .adHoc: return "Ad-hoc signed (no developer identity)"
        case .apple: return "Apple"
        case .appStore: return teamID.map { "Mac App Store (team \($0))" } ?? "Mac App Store"
        case .developerID, .development, .other:
            guard let leaf = authorities.first else { return teamID.map { "Team \($0)" } ?? "Unknown signer" }
            return leaf.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? leaf
        }
    }

    var isIdentified: Bool { kind != .unsigned && kind != .adHoc }
}

/// Gatekeeper's verdict from `spctl -a -vv`.
struct GatekeeperVerdict: Equatable {
    var accepted = false
    var source: String?
    var origin: String?
    var reason: String?

    var isNotarized: Bool { source?.localizedCaseInsensitiveContains("Notarized") == true }
}

/// The download flag macOS attaches to files from the internet: `flags;hex time;agent;uuid`.
struct QuarantineFlag: Equatable {
    var flags: String
    var date: Date?
    var agent: String?
}

enum CodeSign {
    static let codesign = "/usr/bin/codesign"
    static let spctl = "/usr/sbin/spctl"
    static let xattr = "/usr/bin/xattr"
    static let quarantineAttribute = "com.apple.quarantine"

    static func describeArguments(path: String) -> [String] { ["-dv", "--verbose=2", path] }
    static func verifyArguments(path: String) -> [String] { ["--verify", "--strict", path] }
    static func assessArguments(path: String) -> [String] { ["-a", "-vv", "-t", "exec", path] }
    static func readQuarantineArguments(path: String) -> [String] { ["-p", quarantineAttribute, path] }
    /// Removes the quarantine flag from the bundle and everything inside it. `-s` acts on symlinks themselves, never on what they point to.
    static func clearQuarantineArguments(path: String) -> [String] { ["-s", "-dr", quarantineAttribute, path] }

    /// Same removal through an administrator prompt. The path travels as an argument and is quoted by
    /// AppleScript itself, so no character in it can change the command.
    static func clearQuarantineAsAdminArguments(path: String) -> [String] {
        [
            "-e", "on run argv",
            "-e", "do shell script \"\(xattr) -s -dr \(quarantineAttribute) \" & quoted form of (item 1 of argv) with administrator privileges",
            "-e", "end run",
            "--", path,
        ]
    }

    static func parse(_ output: String) -> SignatureInfo {
        var info = SignatureInfo()
        if output.contains("not signed at all") { return info }
        for line in output.split(whereSeparator: \.isNewline) {
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<equals])
            let value = String(line[line.index(after: equals)...])
            switch key {
            case "Identifier":
                info.identifier = value
                info.isSigned = true
            case "TeamIdentifier": info.teamID = value == "not set" ? nil : value
            case "Authority": info.authorities.append(value)
            case "Signature": if value == "adhoc" { info.isAdHoc = true }
            case "Notarization Ticket": info.hasStapledTicket = value == "stapled"
            default: break
            }
        }
        return info
    }

    static func parseAssessment(_ output: String) -> GatekeeperVerdict {
        var verdict = GatekeeperVerdict()
        for line in output.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("source=") {
                verdict.source = String(line.dropFirst("source=".count))
            } else if line.hasPrefix("origin=") {
                verdict.origin = String(line.dropFirst("origin=".count))
            } else if line.hasSuffix(": accepted") {
                verdict.accepted = true
            } else if let range = line.range(of: ": rejected") {
                let rest = line[range.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " ()"))
                if !rest.isEmpty { verdict.reason = rest }
            } else if verdict.reason == nil, let range = line.range(of: ": ", options: .backwards) {
                // e.g. "/path/App.app: code object is not signed at all"
                verdict.reason = String(line[range.upperBound...])
            }
        }
        return verdict
    }

    static func parseQuarantine(_ value: String) -> QuarantineFlag? {
        let parts = value.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        guard let flags = parts.first, !flags.isEmpty else { return nil }
        let date = parts.count > 1 ? UInt64(parts[1], radix: 16).flatMap { $0 == 0 ? nil : Date(timeIntervalSince1970: TimeInterval($0)) } : nil
        let agent = parts.count > 2 && !parts[2].isEmpty ? parts[2] : nil
        return QuarantineFlag(flags: flags, date: date, agent: agent)
    }

    /// Runs `codesign -dv` (read-only). codesign prints its report on stderr.
    static func inspect(_ path: String) async -> SignatureInfo {
        guard let result = try? await Shell.run(codesign, describeArguments(path: path)) else { return SignatureInfo() }
        return parse(result.stderr + "\n" + result.stdout)
    }
}
