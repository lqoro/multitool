import CryptoKit
import Foundation
import KitCore

struct JWTClaim: Equatable, Identifiable {
    let name: String
    let meaning: String
    let value: String
    /// Set for time claims (exp, nbf, iat, auth_time).
    let date: Date?
    var id: String { name }
}

struct JWT: Equatable {
    /// Pretty-printed header JSON.
    let header: String
    /// Pretty-printed payload JSON. Nil for encrypted tokens, whose payload can't be read.
    let payload: String?
    let algorithm: String?
    let isEncrypted: Bool
    let claims: [JWTClaim]
    /// `header.payload` exactly as in the token: the bytes the signature covers.
    let signingInput: String
    let signature: Data
}

enum JWTLogic {
    enum Expiry: Equatable {
        case noExpiry
        case valid(until: Date)
        case expired(at: Date)
        case notYetValid(from: Date)
    }

    enum Verification: Equatable {
        case valid
        case invalid
        case badSecret
        case unsupported(String)
    }

    static let registeredClaims: [String: String] = [
        "iss": "Issuer: who created the token",
        "sub": "Subject: who the token is about",
        "aud": "Audience: who the token is meant for",
        "exp": "Expires: not accepted after this time",
        "nbf": "Not before: not accepted until this time",
        "iat": "Issued at: when the token was created",
        "jti": "Token ID: unique identifier",
        "auth_time": "When the user signed in",
    ]
    private static let timeClaims: Set<String> = ["exp", "nbf", "iat", "auth_time"]

    /// Removes a `Bearer` prefix, surrounding quotes and any whitespace.
    static func clean(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("authorization:") { text = String(text.dropFirst(14)).trimmingCharacters(in: .whitespaces) }
        if text.lowercased().hasPrefix("bearer ") { text = String(text.dropFirst(7)) }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`").union(.whitespacesAndNewlines))
        return text.filter { !$0.isWhitespace }
    }

    static func decode(_ raw: String) throws -> JWT {
        let token = clean(raw)
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 || parts.count == 5 else {
            throw ToolError("A token has three parts separated by dots (five if encrypted). This has \(parts.count).")
        }
        let (headerText, headerObject) = try jsonPart(parts[0], name: "header")
        let algorithm = headerObject["alg"] as? String
        if parts.count == 5 {
            return JWT(header: headerText, payload: nil, algorithm: algorithm, isEncrypted: true, claims: [],
                       signingInput: "", signature: Data())
        }
        let (payloadText, payloadObject) = try jsonPart(parts[1], name: "payload")
        guard case .success(let signature) = Base64Codec.decode(parts[2]) else {
            throw ToolError("The signature is not valid Base64URL.")
        }
        return JWT(header: headerText, payload: payloadText, algorithm: algorithm, isEncrypted: false,
                   claims: claims(in: payloadObject), signingInput: parts[0] + "." + parts[1], signature: signature.data)
    }

    private static func jsonPart(_ part: String, name: String) throws -> (String, [String: Any]) {
        guard case .success(let decoded) = Base64Codec.decode(part), !decoded.data.isEmpty else {
            throw ToolError("The \(name) is not valid Base64URL.")
        }
        guard let text = String(data: decoded.data, encoding: .utf8),
              case .success(let pretty) = JSONFormatter.format(text, style: .pretty(.two)),
              let object = try? JSONSerialization.jsonObject(with: decoded.data) as? [String: Any] else {
            throw ToolError("The \(name) is not a JSON object.")
        }
        return (pretty, object)
    }

    /// Registered claims first, in their usual order, then the rest alphabetically.
    static func claims(in payload: [String: Any]) -> [JWTClaim] {
        let order = ["iss", "sub", "aud", "exp", "nbf", "iat", "auth_time", "jti"]
        let names = order.filter { payload[$0] != nil } + payload.keys.filter { !order.contains($0) }.sorted()
        return names.map { name in
            let value = payload[name]
            let seconds = timeClaims.contains(name) ? (value as? NSNumber)?.doubleValue : nil
            return JWTClaim(
                name: name, meaning: registeredClaims[name] ?? "Custom claim",
                value: describe(value), date: seconds.map { Date(timeIntervalSince1970: $0) }
            )
        }
    }

    private static func describe(_ value: Any?) -> String {
        switch value {
        case let text as String: return text
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            return number.stringValue
        case is NSNull, nil: return "null"
        case let other?:
            let data = try? JSONSerialization.data(withJSONObject: other, options: [.sortedKeys, .withoutEscapingSlashes])
            return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\(other)"
        }
    }

    static func expiry(of token: JWT, now: Date = Date()) -> Expiry {
        func date(_ name: String) -> Date? { token.claims.first { $0.name == name }?.date }
        if let expires = date("exp"), expires <= now { return .expired(at: expires) }
        if let notBefore = date("nbf"), notBefore > now { return .notYetValid(from: notBefore) }
        if let expires = date("exp") { return .valid(until: expires) }
        return .noExpiry
    }

    /// Checks an HS256, HS384 or HS512 signature. Other algorithms are reported as unsupported.
    static func verify(_ token: JWT, secret: String, secretIsBase64: Bool) -> Verification {
        guard !token.isEncrypted else { return .unsupported("Encrypted tokens can't be verified here.") }
        let key: Data
        if secretIsBase64 {
            guard case .success(let decoded) = Base64Codec.decode(secret), !decoded.data.isEmpty else { return .badSecret }
            key = decoded.data
        } else {
            key = Data(secret.utf8)
        }
        let symmetric = SymmetricKey(data: key)
        let message = Data(token.signingInput.utf8)
        switch token.algorithm?.uppercased() {
        case "HS256": return HMAC<SHA256>.isValidAuthenticationCode(token.signature, authenticating: message, using: symmetric) ? .valid : .invalid
        case "HS384": return HMAC<SHA384>.isValidAuthenticationCode(token.signature, authenticating: message, using: symmetric) ? .valid : .invalid
        case "HS512": return HMAC<SHA512>.isValidAuthenticationCode(token.signature, authenticating: message, using: symmetric) ? .valid : .invalid
        case "NONE": return .unsupported("This token is unsigned (alg none). Nothing to verify.")
        case let other?: return .unsupported("\(other) uses a public key. It is decoded but not verified here.")
        case nil: return .unsupported("The header has no alg, so the signature can't be checked.")
        }
    }
}
