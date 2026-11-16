import Foundation

struct CleanedLink: Equatable, Identifiable {
    let id: Int
    let original: String
    let cleaned: String
    /// Names of the removed parameters, in the order they appeared.
    let removed: [String]
    /// True when a redirect wrapper was replaced by its destination.
    let unwrapped: Bool
    /// False for lines that are not web links; those are passed through unchanged.
    let isLink: Bool
    var changed: Bool { original != cleaned }
}

enum CleanLinksLogic {
    private static let exactTrackers: Set<String> = [
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid",
        "li_fat_id", "igshid", "igsh", "mc_cid", "mc_eid", "_hsenc", "_hsmi", "hsctatracking", "mkt_tok",
        "vero_id", "vero_conv", "oly_enc_id", "oly_anon_id", "s_cid", "trk", "trkcampaign", "sc_campaign",
        "spm", "scm", "_ga", "_gl", "rb_clickid", "ncid", "cmpid", "fb_action_ids", "fb_action_types",
        "fb_source", "fb_ref", "ocid", "soc_src", "soc_trk", "at_medium", "at_campaign", "ef_id", "s_kwcid",
        "epik", "piwik_campaign", "piwik_kwd", "pk_campaign", "pk_kwd", "pk_medium", "pk_source", "pk_content",
        "mtm_campaign", "mtm_kwd", "mtm_medium", "mtm_source", "mtm_content", "_openstat", "ml_subscriber",
        "ml_subscriber_hash", "wickedid", "elqtrackid", "elq", "elqaid", "elqat", "elqcampaignid", "xtor",
        "ref_src", "ref_url", "tt_medium", "tt_content", "rdt_cid", "oborigurl", "irclickid", "ranmid",
        "raneaid", "ransiteid", "sscid", "gad_source", "gad_campaignid", "mibextid", "hsa_acc", "_branch_match_id",
        "__s", "bsft_eid", "bsft_clkid", "customer_id_tracking", "campaignid", "adgroupid", "ttclid",
    ]
    private static let trackerPrefixes = ["utm_", "pd_rd_", "pf_rd_", "__hs", "hsa_", "__cft__", "oly_", "vero_", "mc_"]

    /// Parameters that are only tracking on certain sites.
    private static let hostTrackers: [(hosts: [String], names: Set<String>)] = [
        (["youtube.com", "youtu.be"], ["si", "feature", "pp"]),
        (["spotify.com", "spotify.link"], ["si", "nd", "dlsi"]),
        (["twitter.com", "x.com"], ["s", "t"]),
        (["tiktok.com"], ["_t", "_r", "is_from_webapp", "sender_device", "sender_web_id", "share_app_id", "share_link_id", "share_item_id", "share_app_name", "u_code", "tt_from", "refer", "checksum", "_d", "timestamp", "user_id"]),
        (["instagram.com"], ["igsh", "igshid", "img_index"]),
        (["amazon."], ["tag", "linkcode", "linkid", "ascsubtag", "creative", "creativeasin", "camp", "qid", "sr", "content-id", "dib", "dib_tag", "psc", "ref", "ref_"]),
        (["linkedin.com"], ["trkinfo", "originalsubdomain", "lipi", "licu", "refid", "trackingid"]),
        (["facebook.com", "fb.com"], ["__tn__", "mibextid", "rdid", "sfnsn", "fref", "hc_ref", "_rdr", "ref", "refsrc"]),
        (["google."], ["ved", "ei", "sxsrf", "sca_esv", "gs_lcp", "gs_lp", "sclient", "iflsig", "uact", "aqs", "oq", "bih", "biw", "sourceid"]),
        (["medium.com"], ["source", "sk"]),
        (["reddit.com"], ["share_id", "ref", "ref_source", "$deep_link", "correlation_id", "post_index", "rdt", "onetap_auto"]),
    ]

    // MARK: Cleaning

    /// Cleans every non-empty line. Lines that are not http(s) links pass through unchanged.
    static func clean(lines text: String) -> [CleanedLink] {
        var results: [CleanedLink] = []
        for line in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            results.append(clean(trimmed, id: results.count))
        }
        return results
    }

    static func clean(_ link: String, id: Int = 0) -> CleanedLink {
        guard isWebLink(link) else {
            return CleanedLink(id: id, original: link, cleaned: link, removed: [], unwrapped: false, isLink: false)
        }
        var current = link
        var unwrapped = false
        for _ in 0..<5 {
            guard let inner = unwrap(current) else { break }
            current = inner
            unwrapped = true
        }
        let (cleaned, removed) = strip(current)
        return CleanedLink(id: id, original: link, cleaned: cleaned, removed: removed, unwrapped: unwrapped, isLink: true)
    }

    static func isWebLink(_ text: String) -> Bool {
        let lower = text.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://"), !text.contains(where: \.isWhitespace) else { return false }
        return host(of: text) != nil
    }

    /// Lowercase host without port or credentials.
    static func host(of link: String) -> String? {
        guard let schemeEnd = link.range(of: "://") else { return nil }
        var rest = link[schemeEnd.upperBound...]
        if let end = rest.firstIndex(where: { "/?#".contains($0) }) { rest = rest[..<end] }
        if let at = rest.lastIndex(of: "@") { rest = rest[rest.index(after: at)...] }
        if let colon = rest.lastIndex(of: ":"), !rest.contains("]") { rest = rest[..<colon] }
        return rest.isEmpty ? nil : rest.lowercased()
    }

    private static func hostMatches(_ host: String, _ pattern: String) -> Bool {
        if pattern.hasSuffix(".") { return host.hasPrefix(pattern) || host.contains("." + pattern) }
        return host == pattern || host.hasSuffix("." + pattern)
    }

    private static func isTracker(_ name: String, host: String) -> Bool {
        let lower = name.lowercased()
        if exactTrackers.contains(lower) || trackerPrefixes.contains(where: lower.hasPrefix) { return true }
        return hostTrackers.contains { entry in
            entry.hosts.contains { hostMatches(host, $0) } && entry.names.contains(lower)
        }
    }

    /// Removes tracking parameters without re-encoding anything else. Returns the link and the removed names.
    static func strip(_ link: String) -> (String, [String]) {
        guard let host = host(of: link) else { return (link, []) }
        var base = link
        var fragment = ""
        if let hash = base.firstIndex(of: "#") {
            fragment = String(base[hash...])
            base = String(base[..<hash])
        }
        var query = ""
        if let question = base.firstIndex(of: "?") {
            query = String(base[base.index(after: question)...])
            base = String(base[..<question])
        }
        var removed: [String] = []
        // Amazon puts a tracking code in the path: /dp/B000/ref=sr_1_1
        if hostMatches(host, "amazon."), let range = base.range(of: #"/ref=[^/?#]*"#, options: .regularExpression) {
            base.removeSubrange(range)
            removed.append("ref")
        }
        var kept: [Substring] = []
        for part in query.split(separator: "&", omittingEmptySubsequences: true) {
            let rawName = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)[0]
            let name = String(rawName).removingPercentEncoding ?? String(rawName)
            if isTracker(name, host: host) { removed.append(name) } else { kept.append(part) }
        }
        let rebuilt = base + (kept.isEmpty ? "" : "?" + kept.joined(separator: "&")) + fragment
        return (rebuilt, removed)
    }

    // MARK: Redirects

    /// The destination inside a redirect wrapper from Google, Facebook, Instagram, Outlook, LinkedIn and others.
    static func unwrap(_ link: String) -> String? {
        guard let host = host(of: link) else { return nil }
        let path = pathOnly(link)
        let candidates: [String]
        if hostMatches(host, "google.") || host.hasPrefix("google."), path == "/url" {
            candidates = ["url", "q"]
        } else if (host == "l.facebook.com" || host == "lm.facebook.com"), path == "/l.php" {
            candidates = ["u"]
        } else if host == "l.instagram.com" {
            candidates = ["u"]
        } else if hostMatches(host, "safelinks.protection.outlook.com") {
            candidates = ["url"]
        } else if hostMatches(host, "linkedin.com"), path == "/redir/redirect" || path == "/safety/go" || path == "/safety/go/" {
            candidates = ["url"]
        } else if hostMatches(host, "youtube.com"), path == "/redirect" {
            candidates = ["q"]
        } else if host == "duckduckgo.com", path.hasPrefix("/l") {
            candidates = ["uddg"]
        } else {
            return nil
        }
        for name in candidates {
            if let value = queryValue(link, name), isWebLink(value) { return value }
        }
        return nil
    }

    private static func pathOnly(_ link: String) -> String {
        guard let schemeEnd = link.range(of: "://") else { return "" }
        let rest = link[schemeEnd.upperBound...]
        guard let slash = rest.firstIndex(of: "/") else { return "" }
        var path = rest[slash...]
        if let end = path.firstIndex(where: { "?#".contains($0) }) { path = path[..<end] }
        return String(path)
    }

    /// Percent-decoded value of the first query parameter called `name`.
    static func queryValue(_ link: String, _ name: String) -> String? {
        guard let question = link.firstIndex(of: "?") else { return nil }
        var query = link[link.index(after: question)...]
        if let hash = query.firstIndex(of: "#") { query = query[..<hash] }
        for part in query.split(separator: "&") {
            let pair = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if pair.count == 2, pair[0] == name {
                let value = String(pair[1]).replacingOccurrences(of: "+", with: "%20")
                return value.removingPercentEncoding ?? value
            }
        }
        return nil
    }

    /// For clean-on-copy: the cleaned text if every non-empty line is a web link and something changed, else nil.
    static func cleanedClipboard(_ text: String) -> String? {
        let lines = text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty, lines.allSatisfy(isWebLink) else { return nil }
        let results = lines.enumerated().map { clean($1, id: $0) }
        guard results.contains(where: \.changed) else { return nil }
        return results.map(\.cleaned).joined(separator: "\n")
    }
}
