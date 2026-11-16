import SwiftUI
import KitCore

struct JWTView: View {
    @State private var input = ""
    @State private var secret = ""
    @State private var secretIsBase64 = false
    @State private var loadError: String?

    private var decoded: Result<JWT, ToolError>? {
        guard !JWTLogic.clean(input).isEmpty else { return nil }
        do { return .success(try JWTLogic.decode(input)) } catch { return .failure(ToolError(error.localizedDescription)) }
    }

    var body: some View {
        ToolLayout {
            ScrollView {
                VStack(spacing: Theme.spacing) {
                    DevInputCard(title: "Token", text: $input, placeholder: "Paste a JWT. A Bearer prefix and quotes are fine.", loadError: $loadError)
                        .frame(height: 130)
                    switch decoded {
                    case .success(let token)?: tokenParts(token)
                    case .failure(let error)?: ErrorBanner(error.message)
                    case nil: EmptyView()
                    }
                }
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                if case .success(let token)? = decoded {
                    expiryCard(token)
                    verifyCard(token)
                } else {
                    OptionsPanel("About") { OptionNote("Tokens are decoded on this Mac and never sent anywhere. Decoding does not prove a token is genuine; verify the signature for that.") }
                }
                if let loadError { ErrorBanner(loadError) }
                Spacer(minLength: 0)
            }
        }
    }

    private func tokenParts(_ token: JWT) -> some View {
        VStack(spacing: Theme.spacing) {
            TextPane("Header", text: .constant(token.header), editable: false).frame(height: 150)
            if let payload = token.payload {
                TextPane("Payload", text: .constant(payload), editable: false).frame(height: 220)
                claimsCard(token)
            } else {
                OptionsPanel("Encrypted token") { OptionNote("Only the header of an encrypted token can be read.") }
            }
        }
    }

    private func claimsCard(_ token: JWT) -> some View {
        DevCard(title: "Claims") {
            ForEach(token.claims) { claim in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(claim.name).font(.system(.callout, design: .monospaced).weight(.semibold))
                        Text(claim.meaning).font(.caption).foregroundStyle(.secondary)
                    }
                    if let date = claim.date {
                        Text("\(TimestampLogic.readable(Instant(date), zone: .current)) · \(TimestampLogic.relative(Instant(date)))")
                            .font(.callout).textSelection(.enabled)
                    } else {
                        Text(claim.value).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    }
                }
                .padding(.vertical, 2)
            }
            if token.claims.isEmpty { OptionNote("The payload has no claims.") }
        }
    }

    private func expiryCard(_ token: JWT) -> some View {
        let expiry = JWTLogic.expiry(of: token)
        let line: (String, String, Color) = {
            switch expiry {
            case .noExpiry: return ("No expiry", "This token has no exp claim.", .secondary)
            case .valid(let until): return ("Not expired", "Expires \(TimestampLogic.relative(Instant(until)))", .green)
            case .expired(let at): return ("Expired", "Expired \(TimestampLogic.relative(Instant(at)))", .red)
            case .notYetValid(let from): return ("Not valid yet", "Becomes valid \(TimestampLogic.relative(Instant(from)))", .orange)
            }
        }()
        return OptionsPanel("Status") {
            Text(line.0).font(.title3.weight(.semibold)).foregroundStyle(line.2)
            Text(line.1).font(.callout).foregroundStyle(.secondary)
            if let algorithm = token.algorithm { OptionRow("Algorithm") { Text(algorithm).font(.system(.callout, design: .monospaced)) } }
            HStack {
                if let payload = token.payload { CopyButton("Copy Payload", text: payload) }
                CopyButton("Copy Header", text: token.header)
            }
            .controlSize(.small)
        }
    }

    private func verifyCard(_ token: JWT) -> some View {
        OptionsPanel("Verify signature", subtitle: "HS256, HS384 and HS512") {
            SecureField("Shared secret", text: $secret).textFieldStyle(.roundedBorder)
            OptionRow("Secret is Base64") { Toggle("Secret is Base64", isOn: $secretIsBase64).toggleStyle(.switch) }
            if !secret.isEmpty || !(token.algorithm?.uppercased().hasPrefix("HS") ?? false) {
                switch JWTLogic.verify(token, secret: secret, secretIsBase64: secretIsBase64) {
                case .valid: Label("Signature is valid", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                case .invalid: Label("Signature does not match", systemImage: "xmark.seal.fill").foregroundStyle(.red)
                case .badSecret: Label("The secret is not valid Base64", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                case .unsupported(let reason): OptionNote(reason)
                }
            }
        }
    }
}
