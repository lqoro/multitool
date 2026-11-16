import SwiftUI
import KitCore

struct UninstallAppView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case app = "Uninstall", leftovers = "Leftovers"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .app
    @State private var search = ""
    @StateObject private var model = UninstallModel()

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                Picker("Mode", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 260)
                switch mode {
                case .app:
                    HStack(alignment: .top, spacing: Theme.spacing) {
                        appList.frame(width: 230)
                        details
                    }
                case .leftovers:
                    OrphansView(model: model)
                }
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                actionCard
                if let message = model.message { ResultBanner(message, urls: []) }
                if let error = model.error { ErrorBanner(error) }
                OptionNote("Everything goes to the Trash, so an uninstall can be undone until you empty it. Apple's shared data is never offered.")
                Spacer(minLength: 0)
            }
        }
        .confirms($model.pending)
        .onAppear { model.loadApps() }
    }

    private var filteredApps: [AppBundle] {
        search.isEmpty ? model.apps : model.apps.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    private var appList: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search apps", text: $search).textFieldStyle(.roundedBorder)
            List(filteredApps, selection: Binding(get: { model.app?.id }, set: { id in
                if let app = model.apps.first(where: { $0.id == id }) { model.select(app) }
            })) { app in
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 20, height: 20)
                    Text(app.name).lineLimit(1)
                }
                .tag(app.id)
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            Button("Choose Other App…") { if let app = AppBundle.pick() { model.select(app) } }.controlSize(.small)
        }
        .frame(maxHeight: .infinity)
        .card()
        .fileDrop { urls in
            if let url = urls.first, let app = AppBundle(url: url) { model.select(app) }
        }
    }

    @ViewBuilder private var details: some View {
        if let app = model.app {
            VStack(alignment: .leading, spacing: 10) {
                AppHeader(app: app)
                if model.isMeasuring {
                    ProgressView("Looking for related files…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        row(title: app.url.lastPathComponent, detail: "The app", size: model.appSize, isOn: .constant(true))
                            .disabled(true)
                        ForEach(model.leftovers) { item in
                            row(title: item.url.lastPathComponent, detail: "~/Library/" + item.place + (item.warning.map { " - " + $0 } ?? ""), size: item.size,
                                isOn: Binding(get: { !model.kept.contains(item.id) }, set: { _ in model.toggle(item) }))
                                .contextMenu { Button("Show in Finder") { Output.reveal([item.url]) } }
                        }
                    }
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                    if model.leftovers.isEmpty { OptionNote("No related files found in your Library folder.") }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .card()
        } else {
            AppDropZone(prompt: "Pick an app or drop one here") { model.select($0) }
        }
    }

    private func row(title: String, detail: String, size: Int64, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Toggle("Remove \(title)", isOn: isOn).labelsHidden()
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(Files.formatBytes(size)).font(.callout.monospacedDigit())
        }
    }

    @ViewBuilder private var actionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch mode {
            case .app:
                Text(Files.formatBytes(model.app == nil ? 0 : model.totalToRemove)).font(.system(size: 24, weight: .bold, design: .rounded))
                Text(model.app.map { "\($0.name) and \(model.selectedLeftovers.count) related items" } ?? "No app chosen")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Uninstall…") { model.requestUninstall() }
                    .buttonStyle(.borderedProminent).disabled(model.app == nil || model.isMeasuring)
            case .leftovers:
                let items = model.selectedOrphanItems
                Text(Files.formatBytes(items.reduce(0) { $0 + $1.size })).font(.system(size: 24, weight: .bold, design: .rounded))
                Text("in \(items.count) selected items").font(.callout).foregroundStyle(.secondary)
                Button("Move to Trash…") { model.requestTrashOrphans() }
                    .buttonStyle(.borderedProminent).disabled(items.isEmpty)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct OrphansView: View {
    @ObservedObject var model: UninstallModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if model.isScanningOrphans {
                    ProgressView().controlSize(.small)
                    Text("Searching your Library…").foregroundStyle(.secondary)
                } else {
                    Button(model.hasScannedOrphans ? "Rescan" : "Find Leftovers") { model.scanOrphans() }.buttonStyle(.borderedProminent)
                }
                Spacer()
            }
            if model.orphans.isEmpty {
                EmptyState(symbol: "tray", title: model.hasScannedOrphans ? "No leftovers found" : "Files from apps you already removed",
                           detail: "Looks in your Library for data named after apps that are no longer installed. Review each group before moving anything.")
            } else {
                List {
                    ForEach(model.orphans) { group in
                        Section {
                            ForEach(group.items) { item in
                                HStack(spacing: 8) {
                                    Toggle("Select \(item.url.lastPathComponent)", isOn: Binding(
                                        get: { model.orphanSelection.contains(item.id) }, set: { _ in model.toggleOrphan(item) }
                                    )).labelsHidden()
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                        Text("~/Library/" + item.place).font(.caption).foregroundStyle(.secondary)
                                        if let warning = item.warning {
                                            Label(warning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                    Text(Files.formatBytes(item.size)).font(.callout.monospacedDigit())
                                }
                                .contextMenu { Button("Show in Finder") { Output.reveal([item.url]) } }
                            }
                        } header: {
                            let all = group.items.allSatisfy { model.orphanSelection.contains($0.id) }
                            HStack {
                                Text(group.bundleID).font(.headline.monospaced())
                                Text(Files.formatBytes(group.totalSize)).foregroundStyle(.secondary)
                                Spacer()
                                Button(all ? "Select None" : "Select All") { model.setGroup(group, selected: !all) }.controlSize(.small)
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }
}
