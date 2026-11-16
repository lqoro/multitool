import SwiftUI
import KitCore

@MainActor
private final class EjectModel: ObservableObject {
    @Published var volumes: [EjectableVolume] = []
    @Published var busy = Set<String>()
    @Published var isLoading = false
    @Published var errors: [String] = []
    @Published var message: String?
    @Published var pending: PendingAction?

    func refresh() {
        isLoading = true
        Task {
            volumes = await Volumes.list()
            isLoading = false
        }
    }

    func eject(_ targets: [EjectableVolume]) {
        errors = []
        message = nil
        Task {
            var ejected = 0
            for volume in targets {
                busy.insert(volume.id)
                do {
                    try await Volumes.eject(volume)
                    ejected += 1
                } catch {
                    errors.append(error.localizedDescription)
                }
                busy.remove(volume.id)
            }
            if ejected > 0 { message = ejected == 1 ? "Ejected 1 disk. Safe to unplug." : "Ejected \(ejected) disks. Safe to unplug." }
            volumes = await Volumes.list()
        }
    }

    func requestEjectAll() {
        let targets = volumes
        guard !targets.isEmpty else { return }
        pending = PendingAction(
            title: "Eject \(targets.count) \(targets.count == 1 ? "disk" : "disks")?",
            message: targets.map(\.name).joined(separator: "\n") + "\n\nApps using files on these disks may lose unsaved work.",
            confirmLabel: "Eject All",
            isDestructive: false
        ) { [weak self] in self?.eject(targets) }
    }
}

struct EjectDisksView: View {
    @StateObject private var model = EjectModel()

    var body: some View {
        ToolLayout {
            VStack(alignment: .leading, spacing: 8) {
                if model.volumes.isEmpty {
                    EmptyState(symbol: "externaldrive", title: model.isLoading ? "Looking for disks…" : "Nothing to eject",
                               detail: "External drives, cards, disk images and network shares appear here.")
                } else {
                    List(model.volumes) { volume in
                        HStack(spacing: 10) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: volume.url.path)).resizable().frame(width: 32, height: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(volume.name).font(.body.weight(.medium)).lineLimit(1)
                                Text(detail(volume)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if model.busy.contains(volume.id) {
                                ProgressView().controlSize(.small)
                            } else {
                                Button("Eject") { model.eject([volume]) }
                            }
                        }
                        .padding(.vertical, 3)
                        .contextMenu { Button("Show in Finder") { Output.reveal([volume.url]) } }
                    }
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .card()
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(model.volumes.count)").font(.system(size: 30, weight: .bold, design: .rounded))
                        Text(model.volumes.count == 1 ? "disk connected" : "disks connected").foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("Refresh") { model.refresh() }.disabled(model.isLoading || !model.busy.isEmpty)
                        Spacer()
                        Button("Eject All…") { model.requestEjectAll() }
                            .buttonStyle(.borderedProminent).disabled(model.volumes.isEmpty || !model.busy.isEmpty)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
                if let message = model.message { ResultBanner(message, urls: []) }
                ForEach(model.errors, id: \.self) { ErrorBanner($0) }
                OptionNote("Wait until a disk leaves the list before unplugging it.")
                Spacer(minLength: 0)
            }
        }
        .confirms($model.pending)
        .onAppear { model.refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in model.refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            if model.busy.isEmpty { model.refresh() }
        }
    }

    private func detail(_ volume: EjectableVolume) -> String {
        var parts = [volume.kind.rawValue]
        if !volume.format.isEmpty { parts.append(volume.format) }
        if volume.totalBytes > 0 { parts.append("\(Files.formatBytes(volume.availableBytes)) free of \(Files.formatBytes(volume.totalBytes))") }
        return parts.joined(separator: " · ")
    }
}
