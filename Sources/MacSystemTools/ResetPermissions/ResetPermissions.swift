import SwiftUI
import KitCore

struct ResetPermissionsView: View {
    @State private var app: AppBundle?
    @State private var service = TCCService.services[0]
    @State private var pending: PendingAction?
    @State private var error: String?
    @State private var message: String?
    @State private var isRunning = false

    var body: some View {
        ToolLayout {
            if let app {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        AppHeader(app: app)
                        Button("Choose Another…") { if let next = AppBundle.pick() { choose(next) } }
                    }
                    Divider()
                    Text("Permission to reset").font(.headline)
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 8)], spacing: 8) {
                            ForEach(TCCService.services) { option in
                                Button { service = option } label: {
                                    Text(option.title).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6).padding(.horizontal, 10)
                                        .background(service == option ? Color.accentColor.opacity(0.18) : Theme.inset,
                                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(service == option ? Color.accentColor : .clear))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .card(padding: 18)
                .fileDrop { urls in if let url = urls.first, let next = AppBundle(url: url) { choose(next) } }
            } else {
                AppDropZone(prompt: "Drop the app whose access is stuck", onPick: choose)
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(service.title).font(.headline)
                    Text("macOS forgets its decision for this app and asks again the next time the app needs access. Files and settings are not touched.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        if let url = service.settingsURL {
                            Button("Open Settings") { NSWorkspace.shared.open(url) }
                        }
                        Spacer()
                        Button("Reset…", action: requestReset)
                            .buttonStyle(.borderedProminent).disabled(app?.bundleID == nil || isRunning)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
                if app != nil && app?.bundleID == nil { ErrorBanner("This app has no bundle identifier, so its permissions cannot be reset.") }
                if let message { ResultBanner(message, urls: []) }
                if let error { ErrorBanner(error) }
                OptionNote("After resetting, quit and reopen the app, then allow access when asked.")
                Spacer(minLength: 0)
            }
        }
        .confirms($pending)
    }

    private func choose(_ next: AppBundle) {
        app = next
        error = nil
        message = nil
    }

    private func requestReset() {
        guard let app, let args = TCCService.resetArguments(service: service, bundleID: app.bundleID) else { return }
        let what = service == .all ? "all privacy permissions" : "the \(service.title) permission"
        pending = PendingAction(
            title: "Reset \(what) for \(app.name)?",
            message: "The app loses that access until you allow it again.",
            confirmLabel: "Reset"
        ) { run(args, app: app, what: what) }
    }

    private func run(_ args: [String], app: AppBundle, what: String) {
        isRunning = true
        error = nil
        message = nil
        Task {
            do {
                try await Shell.runChecked(TCCService.tccutil, args)
                message = "Reset \(what) for \(app.name). Quit and reopen it."
            } catch {
                self.error = error.localizedDescription
            }
            isRunning = false
        }
    }
}
