import SwiftUI
import KitCore

/// Everything the tool checks about one app.
struct AppCheck {
    var signature = SignatureInfo()
    var signatureValid = false
    var signatureError: String?
    var gatekeeper = GatekeeperVerdict()
    var quarantine: QuarantineFlag?
}

enum AppChecker {
    static func check(_ app: AppBundle) async -> AppCheck {
        let path = app.url.path
        var check = AppCheck()
        check.signature = await CodeSign.inspect(path)
        if let verify = try? await Shell.run(CodeSign.codesign, CodeSign.verifyArguments(path: path)) {
            check.signatureValid = verify.succeeded
            if !verify.succeeded { check.signatureError = verify.errorTail }
        }
        if let assess = try? await Shell.run(CodeSign.spctl, CodeSign.assessArguments(path: path)) {
            check.gatekeeper = CodeSign.parseAssessment(assess.stderr + "\n" + assess.stdout)
        }
        if let flag = try? await Shell.run(CodeSign.xattr, CodeSign.readQuarantineArguments(path: path)), flag.succeeded {
            check.quarantine = CodeSign.parseQuarantine(flag.stdout)
        }
        return check
    }

    static func isPermissionError(_ text: String) -> Bool {
        text.localizedCaseInsensitiveContains("Permission denied") || text.localizedCaseInsensitiveContains("Operation not permitted")
    }
}

@MainActor
private final class FixDamagedModel: ObservableObject {
    @Published var app: AppBundle?
    @Published var check: AppCheck?
    @Published var isChecking = false
    @Published var error: String?
    @Published var message: String?
    @Published var pending: PendingAction?

    func load(_ app: AppBundle) {
        self.app = app
        check = nil
        error = nil
        message = nil
        recheck()
    }

    func recheck() {
        guard let app else { return }
        isChecking = true
        Task {
            let result = await AppChecker.check(app)
            guard self.app == app else { return }
            check = result
            isChecking = false
        }
    }

    func requestClear() {
        guard let app, let check else { return }
        let warning = check.signature.isIdentified
            ? "Signed by \(check.signature.developer)."
            : "This app is not signed by an identified developer. Only continue if you trust where it came from."
        pending = PendingAction(
            title: "Remove the download quarantine from \(app.name)?",
            message: "\(warning)\n\nmacOS will stop blocking it at launch. You can add the check back by downloading the app again.",
            confirmLabel: "Remove Quarantine"
        ) { [weak self] in self?.clear(app) }
    }

    private func clear(_ app: AppBundle) {
        error = nil
        Task {
            do {
                let result = try await Shell.run(CodeSign.xattr, CodeSign.clearQuarantineArguments(path: app.url.path))
                if !result.succeeded {
                    guard AppChecker.isPermissionError(result.errorTail) else { throw ToolError(result.errorTail) }
                    // Owned by another user (for instance installed by an installer): ask for an admin password.
                    try await Shell.runChecked("/usr/bin/osascript", CodeSign.clearQuarantineAsAdminArguments(path: app.url.path))
                }
                message = "Quarantine removed. Try opening \(app.name) again."
            } catch {
                self.error = error.localizedDescription
            }
            recheck()
        }
    }
}

struct FixDamagedView: View {
    @StateObject private var model = FixDamagedModel()

    var body: some View {
        ToolLayout {
            if let app = model.app {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        AppHeader(app: app)
                        Button("Choose Another…") { if let next = AppBundle.pick() { model.load(next) } }
                    }
                    Divider()
                    if let check = model.check {
                        report(check)
                    } else {
                        ProgressView("Checking…").frame(maxWidth: .infinity)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .card(padding: 18)
                .fileDrop { urls in if let url = urls.first, let next = AppBundle(url: url) { model.load(next) } }
            } else {
                AppDropZone(prompt: "Drop the app that will not open") { model.load($0) }
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Quarantine").font(.headline)
                    if let check = model.check {
                        Text(check.quarantine == nil ? "No quarantine flag. macOS is not blocking this app as a download." : "This app carries the download quarantine flag.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Button("Check Again") { model.recheck() }.disabled(model.app == nil || model.isChecking)
                        Spacer()
                        Button("Remove Quarantine…") { model.requestClear() }
                            .buttonStyle(.borderedProminent).disabled(model.check?.quarantine == nil)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
                if let message = model.message { ResultBanner(message, urls: []) }
                if let error = model.error { ErrorBanner(error) }
                OptionNote("Only clear the flag for apps from a source you trust. If an app still will not open, download a fresh copy: it may really be damaged or not support this Mac.")
                Spacer(minLength: 0)
            }
        }
        .confirms($model.pending)
    }

    @ViewBuilder private func report(_ check: AppCheck) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Signature").font(.headline)
            InfoRow("Developer", check.signature.developer, tint: check.signature.isIdentified ? nil : .orange)
            if let team = check.signature.teamID { InfoRow("Team ID", team) }
            if let identifier = check.signature.identifier { InfoRow("Identifier", identifier) }
            InfoRow("Signature check", check.signature.isSigned ? (check.signatureValid ? "Intact" : "Broken or modified") : "Not signed",
                    tint: check.signatureValid ? .green : .orange)
            if let detail = check.signatureError, check.signature.isSigned { OptionNote(detail) }
            InfoRow("Notarization ticket", check.signature.hasStapledTicket ? "Stapled" : "Not stapled (may be checked online)")
        }
        VStack(alignment: .leading, spacing: 8) {
            Text("Gatekeeper").font(.headline)
            InfoRow("Verdict", check.gatekeeper.accepted ? "Allowed" : "Blocked", tint: check.gatekeeper.accepted ? .green : .orange)
            if let source = check.gatekeeper.source { InfoRow("Source", source) }
            if let reason = check.gatekeeper.reason, !check.gatekeeper.accepted { InfoRow("Reason", reason) }
        }
        if let flag = check.quarantine {
            VStack(alignment: .leading, spacing: 8) {
                Text("Download").font(.headline)
                if let agent = flag.agent { InfoRow("Downloaded by", agent) }
                if let date = flag.date { InfoRow("Downloaded", date.formatted(date: .abbreviated, time: .shortened)) }
            }
        }
    }
}
