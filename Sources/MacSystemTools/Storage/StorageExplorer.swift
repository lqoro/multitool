import SwiftUI
import KitCore

struct StorageExplorerView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case explore = "Explore", hogs = "Space Hogs"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .explore
    @StateObject private var explore = ExploreModel()
    @StateObject private var hogs = HogsModel()

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                Picker("Mode", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 280)
                switch mode {
                case .explore: ExploreView(model: explore)
                case .hogs: SpaceHogsView(model: hogs)
                }
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                DiskOverviewCard()
                switch mode {
                case .explore:
                    TrashCard(count: explore.selectedItems.count, bytes: explore.selectedItems.reduce(0) { $0 + $1.size }) { explore.requestTrash() }
                    if let error = explore.error { ErrorBanner(error) }
                case .hogs:
                    TrashCard(count: hogs.selectedItems.count, bytes: hogs.selectedItems.reduce(0) { $0 + $1.size }) { hogs.requestTrash() }
                    if let error = hogs.error { ErrorBanner(error) }
                }
                OptionNote("Protected folders such as Mail can only be measured when Multitool has Full Disk Access (System Settings › Privacy & Security). Without it, totals may be smaller than what macOS reports.")
                Spacer(minLength: 0)
            }
        }
        .confirms($explore.pending)
        .confirms($hogs.pending)
    }
}

private struct DiskOverviewCard: View {
    @State private var total: Int64 = 0
    @State private var available: Int64 = 0
    @State private var name = "Startup Disk"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.headline)
            ProgressView(value: total > 0 ? Double(total - available) / Double(total) : 0)
                .tint(total > 0 && Double(available) / Double(total) < 0.1 ? .red : .accentColor)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(Files.formatBytes(available)).font(.system(size: 24, weight: .bold, design: .rounded))
                Text("free of \(Files.formatBytes(total))").foregroundStyle(.secondary).font(.callout)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .onAppear(perform: load)
    }

    private func load() {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeNameKey]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys) else { return }
        total = Int64(values.volumeTotalCapacity ?? 0)
        available = values.volumeAvailableCapacityForImportantUsage ?? 0
        name = values.volumeName ?? name
    }
}

private struct TrashCard: View {
    let count: Int
    let bytes: Int64
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(Files.formatBytes(bytes)).font(.system(size: 24, weight: .bold, design: .rounded))
                Text(count == 1 ? "in 1 selected item" : "in \(count) selected items").foregroundStyle(.secondary).font(.callout)
            }
            Button("Move to Trash…", action: action).buttonStyle(.borderedProminent).disabled(count == 0)
            OptionNote("Items go to the Trash and stay recoverable until you empty it.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct ExploreView: View {
    @ObservedObject var model: ExploreModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Scan", selection: $model.target) {
                    ForEach(ExploreModel.Target.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().fixedSize()
                if model.target == .other {
                    Button(model.otherFolder?.lastPathComponent ?? "Choose…") { model.chooseFolder() }
                }
                if model.isScanning {
                    Button("Cancel") { model.cancel() }
                } else {
                    Button(model.scan == nil ? "Scan" : "Rescan") { model.startScan() }
                        .buttonStyle(.borderedProminent).disabled(model.scanRoot == nil)
                }
                Spacer()
                if model.scan != nil {
                    Picker("View", selection: $model.showLargestFiles) {
                        Text("Folders").tag(false)
                        Text("Largest Files").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
        .onChange(of: model.showLargestFiles) { model.selection = [] }
    }

    @ViewBuilder private var content: some View {
        if model.isScanning {
            VStack(spacing: 10) {
                ProgressView()
                Text(model.progress).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let scan = model.scan {
            if model.showLargestFiles {
                rows(scan.largestFiles.map { StorageEntry(url: $0.url, size: $0.size, node: nil) }, showsFolder: true)
            } else {
                breadcrumb
                rows(model.entries, showsFolder: false)
                if scan.unreadableFolders > 0 {
                    OptionNote("\(scan.unreadableFolders) folders could not be read and are not counted.")
                }
            }
        } else {
            EmptyState(symbol: "chart.pie", title: "See what fills your disk",
                       detail: "Pick what to scan and press Scan. Nothing is changed until you choose to move something to the Trash.")
        }
    }

    private var breadcrumb: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(model.breadcrumb) { node in
                    if node !== model.breadcrumb.first { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                    Button(node.parent == nil ? node.url.path : node.url.lastPathComponent) { model.open(node) }
                        .buttonStyle(.link).disabled(node === model.current)
                }
                if let current = model.current {
                    Text("· \(Files.formatBytes(current.size))").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
        }
    }

    private func rows(_ entries: [StorageEntry], showsFolder: Bool) -> some View {
        let largest = max(entries.first?.size ?? 1, 1)
        return List(entries) { entry in
            HStack(spacing: 8) {
                Toggle("Select \(entry.url.lastPathComponent)", isOn: Binding(get: { model.selection.contains(entry.url.path) }, set: { _ in model.toggle(entry.url) }))
                    .labelsHidden().disabled(!model.canTrash(entry.url))
                    .help(model.canTrash(entry.url) ? "Select to move to the Trash" : "Protected location: not offered for removal")
                Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path)).resizable().frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    if let node = entry.node {
                        Button(entry.url.lastPathComponent) { model.open(node) }.buttonStyle(.link).lineLimit(1)
                    } else {
                        Text(entry.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    }
                    if showsFolder {
                        Text(entry.url.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                }
                Spacer(minLength: 8)
                ProgressView(value: Double(entry.size) / Double(largest)).frame(width: 90)
                Text(Files.formatBytes(entry.size)).font(.callout.monospacedDigit()).frame(width: 84, alignment: .trailing)
            }
            .contextMenu { Button("Show in Finder") { Output.reveal([entry.url]) } }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
    }
}
