import SwiftUI
import KitCore

@MainActor
private final class LoginItemsModel: ObservableObject {
    @Published var items: [LaunchItem] = []
    @Published var signatures: [String: SignatureInfo] = [:]
    @Published var userOverrides: [String: Bool] = [:]
    @Published var systemOverrides: [String: Bool] = [:]
    @Published var loaded: [String: Int?] = [:]
    @Published var loginApps: [LaunchItems.LoginApp] = []
    @Published var loginAppsLoaded = false
    @Published var showApple = false
    @Published var isLoading = false
    @Published var error: String?
    @Published var pending: PendingAction?
    private var signTask: Task<Void, Never>?
    private let domain = LaunchItems.userDomain()

    func isEnabled(_ item: LaunchItem) -> Bool {
        let overrides = item.scope.isUserDomain ? userOverrides : systemOverrides
        if let disabled = overrides[item.label] { return !disabled }
        return !item.disabledInPlist
    }

    func refresh() {
        isLoading = true
        let home = FileManager.default.homeDirectoryForCurrentUser
        let includeApple = showApple
        Task {
            items = await Task.detached { LaunchItems.load(home: home, includeApple: includeApple) }.value
            await reloadState()
            isLoading = false
            inspectSignatures()
        }
    }

    private func reloadState() async {
        if let result = try? await Shell.run(LaunchItems.launchctl, LaunchItems.printDisabledArguments(domain: domain)) {
            userOverrides = LaunchItems.parseDisabled(result.stdout)
        }
        if let result = try? await Shell.run(LaunchItems.launchctl, LaunchItems.printDisabledArguments(domain: "system")) {
            systemOverrides = LaunchItems.parseDisabled(result.stdout)
        }
        if let result = try? await Shell.run(LaunchItems.launchctl, LaunchItems.listArguments) {
            loaded = LaunchItems.parseList(result.stdout)
        }
    }

    private func inspectSignatures() {
        signTask?.cancel()
        let programs = items.compactMap(\.program).filter { signatures[$0] == nil }
        signTask = Task {
            for program in Set(programs) {
                if Task.isCancelled { return }
                guard FileManager.default.fileExists(atPath: program) else { continue }
                signatures[program] = await CodeSign.inspect(program)
            }
        }
    }

    func loadLoginApps() {
        Task {
            do {
                let result = try await Shell.runChecked(LaunchItems.osascript, ["-e", LaunchItems.loginItemsScript])
                loginApps = LaunchItems.parseLoginItems(result.stdout)
                loginAppsLoaded = true
            } catch {
                self.error = "Could not read Open at Login apps. Allow Multitool to control System Events in System Settings › Privacy & Security › Automation. (\(error.localizedDescription))"
            }
        }
    }

    func requestToggle(_ item: LaunchItem) {
        guard item.canToggle else { return }
        let enable = !isEnabled(item)
        pending = PendingAction(
            title: enable ? "Turn on \(item.label)?" : "Turn off \(item.label)?",
            message: enable
                ? "It will start again at login and is loaded now."
                : "It stops now and no longer starts at login. The file stays where it is, so you can turn it back on here at any time.",
            confirmLabel: enable ? "Turn On" : "Turn Off",
            isDestructive: !enable
        ) { [weak self] in self?.toggle(item, enable: enable) }
    }

    private func toggle(_ item: LaunchItem, enable: Bool) {
        error = nil
        Task {
            let commands = LaunchItems.toggleCommands(for: item, enable: enable, domain: domain)
            do {
                try await Shell.runChecked(LaunchItems.launchctl, commands[0])
                // Stopping or loading right away is best effort: the job may already be in that state.
                _ = try? await Shell.run(LaunchItems.launchctl, commands[1])
            } catch {
                self.error = "\(item.label): \(error.localizedDescription)"
            }
            await reloadState()
        }
    }
}

struct LoginItemsView: View {
    @StateObject private var model = LoginItemsModel()
    @State private var search = ""

    private var visible: [LaunchItem] {
        model.items.filter { (model.showApple || !$0.isApple) && (search.isEmpty || $0.label.localizedCaseInsensitiveContains(search) || ($0.program ?? "").localizedCaseInsensitiveContains(search)) }
    }

    var body: some View {
        ToolLayout {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("Filter", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                    Toggle("Show Apple items", isOn: $model.showApple).toggleStyle(.checkbox)
                    Spacer()
                    if model.isLoading { ProgressView().controlSize(.small) }
                    Button("Refresh") { model.refresh() }.disabled(model.isLoading)
                }
                List {
                    ForEach(LaunchItem.Scope.allCases, id: \.self) { scope in
                        let rows = visible.filter { $0.scope == scope }
                        if !rows.isEmpty {
                            Section("\(scope.rawValue) · \(scope.folder)") {
                                ForEach(rows) { LaunchItemRow(item: $0, model: model) }
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .card()
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                loginAppsCard
                if let error = model.error { ErrorBanner(error) }
                OptionNote("Turning off an agent can stop features such as syncing or updates. Turn off one at a time so you can tell what changed. System daemons and Apple items are shown for reference only.")
                Spacer(minLength: 0)
            }
        }
        .confirms($model.pending)
        .onAppear { model.refresh() }
        .onChange(of: model.showApple) { model.refresh() }
    }

    private var loginAppsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Open at Login").font(.headline)
            if model.loginAppsLoaded {
                if model.loginApps.isEmpty { Text("No apps open at login.").font(.callout).foregroundStyle(.secondary) }
                ForEach(model.loginApps) { app in
                    HStack(spacing: 8) {
                        if !app.path.isEmpty {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 18, height: 18)
                        }
                        Text(app.name).lineLimit(1)
                    }
                }
            } else {
                Button("List Apps") { model.loadLoginApps() }.controlSize(.small)
                OptionNote("Reads the list through System Events; macOS asks once for permission.")
            }
            Button("Open Login Items Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") { NSWorkspace.shared.open(url) }
            }
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct LaunchItemRow: View {
    let item: LaunchItem
    @ObservedObject var model: LoginItemsModel

    var body: some View {
        let enabled = model.isEnabled(item)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.label).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    if let pidEntry = model.loaded[item.label] {
                        badge(pidEntry == nil ? "Loaded" : "Running", .blue)
                    }
                    if !enabled { badge("Off", .secondary) }
                }
                Text(item.program ?? "No program listed").font(.caption.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                signer
            }
            Spacer(minLength: 8)
            if item.canToggle {
                Button(enabled ? "Turn Off…" : "Turn On…") { model.requestToggle(item) }.controlSize(.small)
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button("Show Plist in Finder") { Output.reveal([item.plist]) }
            if let program = item.program, FileManager.default.fileExists(atPath: program) {
                Button("Show Program in Finder") { Output.reveal([URL(fileURLWithPath: program)]) }
            }
        }
    }

    @ViewBuilder private var signer: some View {
        if let program = item.program {
            if !FileManager.default.fileExists(atPath: program) {
                Label("Program is missing: likely left over from a removed app", systemImage: "questionmark.circle")
                    .font(.caption).foregroundStyle(.orange)
            } else if let signature = model.signatures[program] {
                Label(signature.developer, systemImage: signature.isIdentified ? "checkmark.seal" : "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(signature.isIdentified ? Color.secondary : Color.orange)
            }
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption2.weight(.semibold)).padding(.horizontal, 5).padding(.vertical, 1)
            .background(color.opacity(0.15), in: Capsule()).foregroundStyle(color)
    }
}
