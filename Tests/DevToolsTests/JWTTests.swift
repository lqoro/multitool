import CryptoKit
import Foundation
import Testing
@testable import DevTools

struct JWTTests {
    private func b64url(_ data: Data) -> String { Base64Codec.encode(data, urlSafe: true) }
    private func b64url(_ text: String) -> String { b64url(Data(text.utf8)) }

    /// Builds a signed token with CryptoKit so the tests don't depend on pasted fixtures.
    private func token(alg: String = "HS256", payload: String = #"{"sub":"1234","name":"Ada","exp":2000000000}"#, secret: String = "secret") -> String {
        let signingInput = b64url(#"{"alg":"\#(alg)","typ":"JWT"}"#) + "." + b64url(payload)
        let key = SymmetricKey(data: Data(secret.utf8))
        let message = Data(signingInput.utf8)
        let signature: Data
        switch alg {
        case "HS384": signature = Data(HMAC<SHA384>.authenticationCode(for: message, using: key))
        case "HS512": signature = Data(HMAC<SHA512>.authenticationCode(for: message, using: key))
        default: signature = Data(HMAC<SHA256>.authenticationCode(for: message, using: key))
        }
        return signingInput + "." + b64url(signature)
    }

    @Test func decodesKnownTokenFromRFC7519Style() throws {
        // The well-known jwt.io example, secret "your-256-bit-secret".
        let raw = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
        let jwt = try JWTLogic.decode(raw)
        #expect(jwt.algorithm == "HS256")
        #expect(jwt.payload?.contains("John Doe") == true)
        #expect(jwt.claims.map(\.name) == ["sub", "iat", "name"])
        #expect(jwt.claims[1].date == Date(timeIntervalSince1970: 1_516_239_022))
        #expect(JWTLogic.verify(jwt, secret: "your-256-bit-secret", secretIsBase64: false) == .valid)
        #expect(JWTLogic.verify(jwt, secret: "wrong", secretIsBase64: false) == .invalid)
    }
    @Test func verifiesAllHMACAlgorithms() throws {
        for alg in ["HS256", "HS384", "HS512"] {
            let jwt = try JWTLogic.decode(token(alg: alg))
            #expect(jwt.algorithm == alg)
            #expect(JWTLogic.verify(jwt, secret: "secret", secretIsBase64: false) == .valid, "\(alg) should verify")
            #expect(JWTLogic.verify(jwt, secret: "Secret", secretIsBase64: false) == .invalid, "\(alg) wrong secret")
        }
    }
    @Test func verifiesWithBase64Secret() throws {
        let raw = Data([1, 2, 3, 250, 251, 252])
        let signingInput = b64url(#"{"alg":"HS256"}"#) + "." + b64url("{}")
        let mac = Data(HMAC<SHA256>.authenticationCode(for: Data(signingInput.utf8), using: SymmetricKey(data: raw)))
        let jwt = try JWTLogic.decode(signingInput + "." + b64url(mac))
        #expect(JWTLogic.verify(jwt, secret: raw.base64EncodedString(), secretIsBase64: true) == .valid)
        #expect(JWTLogic.verify(jwt, secret: "!!!", secretIsBase64: true) == .badSecret)
        #expect(JWTLogic.verify(jwt, secret: "", secretIsBase64: true) == .badSecret)
    }
    @Test func tamperedPayloadFailsVerification() throws {
        let parts = token().split(separator: ".").map(String.init)
        let forged = [parts[0], b64url(#"{"sub":"admin"}"#), parts[2]].joined(separator: ".")
        #expect(JWTLogic.verify(try JWTLogic.decode(forged), secret: "secret", secretIsBase64: false) == .invalid)
    }
    @Test func nonHMACAlgorithmsAreUnsupported() throws {
        let rs = b64url(#"{"alg":"RS256"}"#) + "." + b64url("{}") + ".c2ln"
        if case .unsupported = JWTLogic.verify(try JWTLogic.decode(rs), secret: "x", secretIsBase64: false) {} else { Issue.record("RS256 should be unsupported") }
        let none = b64url(#"{"alg":"none"}"#) + "." + b64url("{}") + "."
        if case .unsupported = JWTLogic.verify(try JWTLogic.decode(none), secret: "x", secretIsBase64: false) {} else { Issue.record("none should be unsupported") }
    }
    @Test func cleanStripsBearerQuotesAndWhitespace() {
        #expect(JWTLogic.clean("Bearer a.b.c") == "a.b.c")
        #expect(JWTLogic.clean("Authorization: Bearer a.b.c") == "a.b.c")
        #expect(JWTLogic.clean("  \"a.b\n.c\"  ") == "a.b.c")
        #expect(JWTLogic.clean("'a.b.c'") == "a.b.c")
    }
    @Test func decodesTokenPastedWithBearerPrefix() throws {
        #expect(try JWTLogic.decode("Bearer " + token()).algorithm == "HS256")
    }
    @Test func rejectsWrongPartCount() {
        #expect(throws: (any Error).self) { _ = try JWTLogic.decode("abc") }
        #expect(throws: (any Error).self) { _ = try JWTLogic.decode("a.b") }
        #expect(throws: (any Error).self) { _ = try JWTLogic.decode("a.b.c.d") }
    }
    @Test func rejectsNonJSONParts() {
        let bad = b64url("not json") + "." + b64url("{}") + ".c2ln"
        #expect(throws: (any Error).self) { _ = try JWTLogic.decode(bad) }
        let array = b64url("[1]") + "." + b64url("{}") + ".c2ln"
        #expect(throws: (any Error).self) { _ = try JWTLogic.decode(array) }
    }
    @Test func fiveSegmentTokenIsEncrypted() throws {
        let jwe = b64url(#"{"alg":"RSA-OAEP","enc":"A128GCM"}"#) + ".k.iv.ct.tag"
        let jwt = try JWTLogic.decode(jwe)
        #expect(jwt.isEncrypted)
        #expect(jwt.payload == nil)
        if case .unsupported = JWTLogic.verify(jwt, secret: "x", secretIsBase64: false) {} else { Issue.record("expected unsupported") }
    }
    @Test func claimsAreOrderedAndDescribed() {
        let claims = JWTLogic.claims(in: ["zeta": 1, "alpha": true, "exp": 10, "iss": "me", "obj": ["b": 1, "a": 2], "n": NSNull()])
        #expect(claims.map(\.name) == ["iss", "exp", "alpha", "n", "obj", "zeta"])
        #expect(claims.first { $0.name == "alpha" }?.value == "true")
        #expect(claims.first { $0.name == "n" }?.value == "null")
        #expect(claims.first { $0.name == "obj" }?.value == #"{"a":2,"b":1}"#)
        #expect(claims.first { $0.name == "iss" }?.meaning.hasPrefix("Issuer") == true)
        #expect(claims.first { $0.name == "zeta" }?.meaning == "Custom claim")
        #expect(claims.first { $0.name == "exp" }?.date == Date(timeIntervalSince1970: 10))
    }
    @Test func expiryStates() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        func state(_ payload: String) throws -> JWTLogic.Expiry { JWTLogic.expiry(of: try JWTLogic.decode(token(payload: payload)), now: now) }
        #expect(try state(#"{"sub":"x"}"#) == .noExpiry)
        #expect(try state(#"{"exp":2000}"#) == .valid(until: Date(timeIntervalSince1970: 2_000)))
        #expect(try state(#"{"exp":500}"#) == .expired(at: Date(timeIntervalSince1970: 500)))
        #expect(try state(#"{"exp":1000}"#) == .expired(at: Date(timeIntervalSince1970: 1_000)))
        #expect(try state(#"{"nbf":1500,"exp":2000}"#) == .notYetValid(from: Date(timeIntervalSince1970: 1_500)))
        #expect(try state(#"{"nbf":500,"exp":2000}"#) == .valid(until: Date(timeIntervalSince1970: 2_000)))
    }
}
